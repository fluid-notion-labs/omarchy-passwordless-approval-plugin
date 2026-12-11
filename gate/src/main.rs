//! approve-gate: `pam_exec` helper for `auth sufficient` in /etc/pam.d/polkit-1.
//!
//! Protocol (line based, over a unix socket owned by the user's Quickshell agent):
//!
//!   gate  connects.
//!   agent -> gate   `COOKIE <cookie>\n`   immediately after accept (active flow's polkit cookie)
//!                   or `DENY -\n`          if there is no active/unattached flow
//!   agent -> gate   `OK <cookie>\n`        user clicked Approve
//!                   or `DENY <cookie>\n`   user clicked Reject (or timeout)
//!
//! Exit status: 0 = approved (PAM success), 1 = denied, 2 = error.
//! Anything other than an exact `OK <cookie>` never exits 0, so every failure falls
//! through to the next PAM factor (fingerprint / password).
//!
//! The gate never learns the cookie from PAM (polkit's helper clears its environment
//! and keeps the cookie to itself); it only relays what the agent says.
//! The target user is `PAM_USER` when set (polkit's helper runs as root), else our uid.
//! Optional argv (from the root-owned PAM file, not from the user):
//!   --socket PATH   --timeout SECS (verdict wait, 1..=600, default 70)

use nix::sys::socket::{getsockopt, sockopt::PeerCredentials};
use nix::unistd::{getuid, User};
use std::io::{ErrorKind, Read, Write};
use std::os::unix::fs::MetadataExt;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

const EXIT_APPROVED: i32 = 0;
const EXIT_DENIED: i32 = 1;
const EXIT_ERROR: i32 = 2;

const MAX_LINE: usize = 512;
const MAX_COOKIE: usize = 256;
const HELLO_TIMEOUT: Duration = Duration::from_secs(5);
const DEFAULT_VERDICT_TIMEOUT: u64 = 70; // agent's own decision timer is 60s

struct Config {
    socket: PathBuf,
    verdict_timeout: Duration,
}

fn parse_args(uid: u32) -> Result<Config, String> {
    let mut socket = PathBuf::from(format!("/run/user/{uid}/omarchy-approve/verdict.sock"));
    let mut timeout = DEFAULT_VERDICT_TIMEOUT;
    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--socket" => socket = PathBuf::from(args.next().ok_or("--socket needs a value")?),
            "--timeout" => {
                timeout = args
                    .next()
                    .ok_or("--timeout needs a value")?
                    .parse::<u64>()
                    .map_err(|_| "bad --timeout")?;
                if !(1..=600).contains(&timeout) {
                    return Err("--timeout out of range".into());
                }
            }
            other => return Err(format!("unknown argument: {other}")),
        }
    }
    Ok(Config { socket, verdict_timeout: Duration::from_secs(timeout) })
}

/// The socket must live in a directory that is a real directory, owned by us, and
/// inaccessible to group/other.
fn check_dir(sock: &Path, uid: u32) -> Result<(), String> {
    let dir = sock.parent().ok_or("socket path has no parent")?;
    let md = std::fs::symlink_metadata(dir).map_err(|e| format!("stat {}: {e}", dir.display()))?;
    if !md.file_type().is_dir() {
        return Err(format!("{} is not a directory", dir.display()));
    }
    if md.uid() != uid {
        return Err(format!("{} not owned by uid {uid}", dir.display()));
    }
    if md.mode() & 0o077 != 0 {
        return Err(format!("{} is accessible by group/other", dir.display()));
    }
    Ok(())
}

/// Read one '\n'-terminated line (max MAX_LINE bytes) before `deadline`.
fn read_line<R: Read, F: Fn(Option<Duration>) -> std::io::Result<()>>(
    r: &mut R,
    set_timeout: F,
    deadline: Instant,
) -> Result<String, String> {
    let mut line = Vec::with_capacity(128);
    let mut b = [0u8; 1];
    loop {
        let now = Instant::now();
        if now >= deadline {
            return Err("timeout".into());
        }
        set_timeout(Some(deadline - now)).map_err(|e| format!("set_read_timeout: {e}"))?;
        match r.read(&mut b) {
            Ok(0) => return Err("connection closed".into()),
            Ok(_) => {
                if b[0] == b'\n' {
                    break;
                }
                if line.len() >= MAX_LINE {
                    return Err("line too long".into());
                }
                line.push(b[0]);
            }
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {
                return Err("timeout".into())
            }
            Err(e) => return Err(format!("read: {e}")),
        }
    }
    String::from_utf8(line).map_err(|_| "non-utf8 line".to_string())
}

fn valid_cookie(c: &str) -> bool {
    !c.is_empty() && c.len() <= MAX_COOKIE && c.bytes().all(|b| b.is_ascii_graphic())
}

/// The user being authenticated. polkit's socket-activated helper runs as root, so our own
/// uid is not the user; `pam_exec` exports `PAM_USER`. Without it (tests, direct use) we
/// are the user.
fn target_uid() -> Result<u32, String> {
    match std::env::var("PAM_USER") {
        Ok(name) if !name.is_empty() => match User::from_name(&name) {
            Ok(Some(u)) => Ok(u.uid.as_raw()),
            Ok(None) => Err(format!("unknown PAM_USER {name}")),
            Err(e) => Err(format!("lookup {name}: {e}")),
        },
        _ => Ok(getuid().as_raw()),
    }
}

/// Ok(true) = approved, Ok(false) = denied.
fn run() -> Result<bool, String> {
    let uid = target_uid()?;
    let cfg = parse_args(uid)?;
    check_dir(&cfg.socket, uid)?;

    let mut stream =
        UnixStream::connect(&cfg.socket).map_err(|e| format!("connect {}: {e}", cfg.socket.display()))?;

    // The server must be the target user's process.
    let peer = getsockopt(&stream, PeerCredentials).map_err(|e| format!("SO_PEERCRED: {e}"))?;
    if peer.uid() != uid {
        return Err(format!("peer uid {} != {uid}", peer.uid()));
    }

    let s2 = stream.try_clone().map_err(|e| format!("clone: {e}"))?;
    let set_timeout = |d: Option<Duration>| s2.set_read_timeout(d);

    let hello = read_line(&mut stream, &set_timeout, Instant::now() + HELLO_TIMEOUT)?;
    if hello == "DENY -" {
        return Ok(false); // agent has no active request for us
    }
    let cookie = hello.strip_prefix("COOKIE ").ok_or("expected COOKIE line")?;
    if !valid_cookie(cookie) {
        return Err("malformed cookie".into());
    }

    let verdict = read_line(&mut stream, &set_timeout, Instant::now() + cfg.verdict_timeout)?;
    if verdict == format!("OK {cookie}") {
        Ok(true)
    } else if verdict == format!("DENY {cookie}") {
        Ok(false)
    } else {
        Err("unexpected verdict".into())
    }
}

fn main() {
    let code = match run() {
        Ok(true) => EXIT_APPROVED,
        Ok(false) => EXIT_DENIED,
        Err(e) => {
            eprintln!("approve-gate: {e}");
            EXIT_ERROR
        }
    };
    std::process::exit(code);
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn rl(data: &[u8]) -> Result<String, String> {
        let (mut a, mut b) = UnixStream::pair().unwrap();
        b.write_all(data).unwrap();
        drop(b);
        let a2 = a.try_clone().unwrap();
        read_line(&mut a, |d| a2.set_read_timeout(d), Instant::now() + Duration::from_millis(300))
    }

    #[test]
    fn reads_a_line() {
        assert_eq!(rl(b"COOKIE abc\n").unwrap(), "COOKIE abc");
    }
    #[test]
    fn eof_before_newline_is_error() {
        assert!(rl(b"OK abc").is_err());
    }
    #[test]
    fn over_long_line_rejected() {
        let mut d = vec![b'a'; MAX_LINE + 10];
        d.push(b'\n');
        assert_eq!(rl(&d).unwrap_err(), "line too long");
    }
    #[test]
    fn silent_peer_times_out() {
        let (mut a, _b) = UnixStream::pair().unwrap();
        let a2 = a.try_clone().unwrap();
        let r = read_line(&mut a, |d| a2.set_read_timeout(d), Instant::now() + Duration::from_millis(100));
        assert_eq!(r.unwrap_err(), "timeout");
    }
    #[test]
    fn cookie_validation() {
        assert!(valid_cookie("3-abc_DEF.1"));
        assert!(!valid_cookie(""));
        assert!(!valid_cookie("a b"));
        assert!(!valid_cookie("a\u{0}b"));
        assert!(!valid_cookie(&"x".repeat(MAX_COOKIE + 1)));
    }
}
