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

---

# Status after the rewrite (commit following 1794ff4)

All blockers above are addressed in code, and verified where it can be done off-target:

| Item | Resolution | Verified by |
|---|---|---|
| 1 gate has no cookie / `XDG_RUNTIME_DIR` | socket path from real uid; agent sends the cookie | gate_test (hello/verdict paths) |
| 2 `expose_authtok` | removed everywhere; `PAM_AUTHTOK` fallback deleted | installer test `no expose_authtok` |
| 3 protocol mismatch / nonce | single protocol, no nonce, cookie echoed | 26 gate scenarios |
| 4 which flow does a gate belong to | Quickshell serialises flows (read `agentimpl.cpp`); extra connections get `DENY -` | source read; gate_test `DENY -` |
| 5-6 QML used non-existent APIs / runtime errors | rewritten on `Quickshell.Io` `SocketServer`/`Socket`/`SplitParser` | parsed by qmlformat; names checked in Quickshell source; **not run live** |
| 7 `flow.submit("")` | removed | code |
| 8 reject falls through to password | `DENY` sent then `cancelAuthenticationRequest()`; any flow end releases the gate | code (live behaviour untested) |
| nix features, unused deps, lockfile, NUL byte | `nix =0.28.0` + `socket,user`; `uuid`/`socket2` dropped; `Cargo.lock` | `cargo test --locked` (5 pass) |
| installer dupes / wrong insertion / no uninstall / sudo | one insert before first active `auth`; `uninstall`; polkit-1 only | installer fixture test (20 pass) |
| manifest / widget | no bogus capability (third parties cannot hold it); own D-Bus path; widget uses `firstPartyServiceFor` own-service pattern from `omarchy.media` | source read |

New issues found while rewriting (not in the first review):

- Nemotron registered **the stock agent's own D-Bus path** `/org/omarchy/PolkitAgent` (two agents cannot share it).
- The "authentication" capability in the manifest would have been ignored for a third party.
- A cancelled flow orphans the PAM child (gate stays blocked until its timeout) unless the agent closes the socket. Handled via `releaseGate()`.
- A stray Enter could approve if the toast grabbed exclusive keyboard focus. Approve is click-only with a 600ms arming delay.

Remaining risks: see DESIGN.md "Not yet verified". No code here has run inside a live Omarchy session.
