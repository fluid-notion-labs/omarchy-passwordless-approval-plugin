# Omarchy approval agent: approve/reject every privileged request, no password re-entry

## Goal

A polkit agent plugin for Omarchy (Quickshell) that shows an **Approve / Reject**
card with the command details for **every** privileged request, without asking
for the password each time.

## Why the first design was dropped

The first draft cached auth with a polkit rule and then expected a dialog per request.
That cannot work:

- A warm polkit cache (`AUTH_ADMIN_KEEP`, ~5 min, not rule-configurable) means polkitd
  grants the request **without calling the agent**. No request, no dialog.
  `tarides/sudo-proxy/docs/pkexec.md` says the same: "no middle ground in polkit".
- `AUTH_ADMIN_KEEP_SESSION` and the `{retain_authorization, timeout}` return object are
  not part of the documented rules API.
- `flow.isResponseRequired == false` does **not** mean "cached". In the stock
  `omarchy.polkit` agent it means PAM is waiting on a non-text factor (fingerprint).
- "Cookie is per-request, so replaying a password fails" was wrong:
  `AuthFlow::submit()` -> `polkit_agent_session_respond()` on a session created for that
  flow. Replay into each new flow is how any agent works.

## Chosen design (A): approval as a PAM factor

Polkit stays in the loop and asks every time. The approval click *is* the factor.

```
 pkexec / app
     |
 polkitd --(no cache, always asks)--> Quickshell agent (this plugin)
                                          |  flow active, isResponseRequired=false
                                          |  card: command + [Approve] [Reject]
     polkit-agent-helper-1 (setuid root)  |
     PAM: /etc/pam.d/polkit-1             |
       auth sufficient pam_exec.so quiet /usr/local/libexec/approve-gate
                |                         |
                +---- unix socket <-------+  Approve -> "ok" ; Reject -> cancelAuthenticationRequest()
```

1. `approve-gate` (run by `pam_exec`, as root) connects to a socket owned by the user's
   shell and blocks for a verdict, with a timeout. Exit 0 on approve, non-zero otherwise
   so PAM falls through to the next factor (password / fingerprint).
2. The plugin shows the card whenever `polkitAgent.isActive`. If PAM falls through and
   `isResponseRequired` becomes true, it reveals a password field (same as stock).
3. Reject calls `flow.cancelAuthenticationRequest()`.
4. No polkit rule is installed. No password is stored anywhere.

### Components

| File | Role |
|------|------|
| `manifest.json` | `service` plugin, `keepLoaded: true`, capability `authentication` |
| `PolkitAgent.qml` | cloned from `omarchy.polkit`, card gains Approve/Reject |
| `gate/approve-gate` | `pam_exec` helper: socket client, blocks for verdict |
| `gate/verdict-socket` (in QML via `SocketServer`) | per-request verdict channel |
| `install-pam.sh` | idempotent insert of the `pam_exec` line, with backup |

### Security model (be honest about it)

- Approval is authentication here: anything running as the user that can reach the
  verdict socket can approve. Mitigate with a socket under `$XDG_RUNTIME_DIR` (0600),
  `SO_PEERCRED` check on the shell's uid/exe, and a per-request nonce tied to the flow
  `cookie`.
- A same-uid attacker can still ptrace/inject into the shell. Same exposure as holding
  a password in the shell (option B). Not worse, no stored secret.
- Gate must fail closed (timeout, no socket, bad nonce -> exit non-zero).
- Show the real command: parse `flow.message` / `supplementaryMessage`, reuse
  `PolkitModel.promptProgram` and `requester.py` from the stock plugin.

## Risks to validate on a real Omarchy machine

1. **Helper sandbox.** `polkit-agent-helper-1` may run socket-activated in a restricted
   systemd sandbox. The gate might not reach `$XDG_RUNTIME_DIR`. May need a drop-in
   override or a system-level socket (`/run/omarchy-approve/`).
2. **PAM order** against Omarchy's `pam_fprintd` / `pam_u2f` lines in `polkit-1`
   (`omarchy-apply-fingerprint-pam` rewrites this file; our line must survive it).
3. **Concurrent requests**: queue cards; verdicts keyed by cookie.
4. **Agent registration**: disable `omarchy.polkit` when enabling this plugin.

## Fallback (B): stored password window

If the sandbox blocks the gate: prompt once, hold the password in the agent for a TTL
(zeroed on expiry/lock/suspend), and on Approve call `flow.submit(stored)` on each new
flow. No PAM or polkit changes. Cost: secret lives in the shell process.

## Rejected

- Polkit caching rule: defeats the dialog (see above).
- `polkit.spawn()` approval helper in a rule: runs as polkitd, outside the user session,
  and blocks polkitd.

## References

- Stock agent: `omacom/omarchy` `shell/plugins/polkit/` (quattro)
- Quickshell `Services.Polkit`: `src/services/polkit/flow.cpp`, `session.cpp`
- `tarides/sudo-proxy/docs/pkexec.md`
- `Jackman3005/sudo-touch-dialog` (sudo analogue: cached / yubikey / password states)
