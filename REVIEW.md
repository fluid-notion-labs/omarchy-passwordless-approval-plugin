# Review of scaffold 72424af (paranoid pass)

Verified against polkit, Quickshell and Linux-PAM sources/man pages, plus a scratch
`cargo check` (rustc 1.75). Nothing here has been run on a live Omarchy session.

## Agreed protocol (nonce dropped; do not reintroduce)

polkitd -> QML (flow.cookie) -> user clicks -> QML writes `status + cookie` to the gate
socket; gate (blocked in read) exits 0 on OK, non-zero otherwise.
The gate NEVER sends a cookie and never generates a nonce.

## Blockers (gate cannot work as written)

1. **Gate has no cookie and no XDG_RUNTIME_DIR.** polkit-agent-helper-1 calls
   `_polkit_clearenv()` and reads the cookie from stdin; it is never put in PAM env.
   pam_exec only exports PAM_RHOST/RUSER/SERVICE/TTY/USER/TYPE plus the PAM env list.
   So `XDG_RUNTIME_DIR` is unset -> gate errors out every time (fails closed, but useless).
   Fix: fixed socket path (e.g. `/run/user/<uid>/omarchy-approve/verdict.sock`, uid
   derived from `getuid()`, since pam_exec runs with the REAL uid by default, i.e. the
   user, not root, unless `seteuid` is given). DESIGN.md "runs as root" is wrong.
2. **`expose_authtok` in install-pam.sh.** It makes pam_exec obtain the password
   (prompting for one) and pipe it to the command on stdin. That forces a password prompt
   and defeats the goal. Remove it. `PAM_AUTHTOK` env fallback in main.rs must also go:
   it would forward a password over the socket.
3. **Protocol mismatch.** main.rs sends `cookie\0<own uuid>`; QML expects its own
   pre-generated nonce. Never matches. Rewrite per the agreed protocol above.
4. **Gate cannot know which flow it belongs to.** PAM starts when the request starts
   (not when Approve is clicked), the gate has no id. Concurrent requests are
   ambiguous. Options: serialize (one active flow, queue the rest), or accept the
   oldest unmatched connection. Needs a decision.
5. **QML uses APIs that do not exist.** `import QtNetwork`, `verdictServer.listen`,
   `.listening`, `nextPendingConnection`, `socket.readyRead.connect`, `disconnectFromServer`
   are Qt C++ APIs. Quickshell.Io has `SocketServer { active, path, handler: Component }`
   and `Socket { connected, write(), flush(), parser }`. Also `Qt.getenv` does not exist.
6. **QML runtime errors even if the APIs existed:** `beginFlow()` references an undefined
   `flow` (so startApproveGate never runs); the Timer string uses `cookie`, not in scope;
   `TextInput` has no `placeholderText`; `Layout.*` used without `import QtQuick.Layouts`;
   the nonce uses `Math.random()` (moot once dropped).
7. **Approve calls `flow.submit("")`** with no pending PAM prompt. Not needed: gate exit 0
   completes PAM and the flow emits authenticationSucceeded. Remove.
8. **Reject:** gate exit != 0 makes PAM fall through to the password stage. Cancel the
   flow first (`cancelAuthenticationRequest()`), then close the socket.

## Build / supply chain

- `nix = "0.28"` without features does not compile (`socket` module and `getuid` missing).
  Needs `features = ["socket", "user"]` (verified: compiles with warnings only).
- `socket2` is unused; `uuid` becomes unnecessary. Drop both (smaller trusted binary).
- No `Cargo.lock`; unpinned tree failed on rustc 1.75 (uuid fast-rng -> edition2024 crate).
  Commit a lockfile.
- main.rs contains one literal NUL byte inside a format string (git treats the file as
  binary). rustc 1.75 accepts it; replace with `\0` or drop with the protocol rewrite.
- `build-gate.sh` needs `rustup target add x86_64-unknown-linux-musl`; not documented.

## install-pam.sh

- `sed '/pam_fprintd\|pam_u2f/a ...'` inserts after EVERY match (including commented lines
  and both fprintd and u2f) -> duplicate gate lines -> multiple prompts.
- Fallback `echo >> file` appends AFTER `auth include system-auth` (Arch sudo/polkit-1),
  where it is never reached. Insert before the first active auth line instead.
- Edits /etc/pam.d/sudo with no syntax check and no uninstall script. Add `--uninstall`,
  keep a root shell open when testing.
- sudo does not go through polkit/the agent: no flow, no cookie, no command text. The
  card cannot show the command for sudo; DESIGN.md flow diagram is wrong for sudo.
- Backups `*.bak.<ts>` accumulate in /etc/pam.d.
- Final message "polkitd auto-reloads rules" is irrelevant (no rules); PAM changes apply at once.

## Manifest / widget

- Manifest lacks `"omarchy": {"capabilities": ["authentication"]}` (stock has it; DESIGN.md claims it).
- BarWidget summons `nick.approve-gate-panel` (does not exist) and listens for
  `pendingChanged(count)`, which PolkitAgent.qml never emits.

## UI

- Still the stock full-screen scrim with exclusive keyboard focus; the goal was a compact
  toast / bar-anchored card with no password field unless PAM falls through.

## Good

- Gate fails closed: any error, timeout, or signal (panic=abort) is non-zero; only an
  exact OK verdict exits 0. `AuthFlow.cookie` exists in Quickshell, as assumed.
