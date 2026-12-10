# Approve Gate: approve/reject every polkit request with one click, no password

## Goal

A Quickshell polkit agent plugin for Omarchy that replaces the stock "type your password"
card with a compact toast: the request text and **Approve / Reject**. No password, no
polkit caching rule, nothing stored. Polkit still asks for every single request.

## Architecture

```
 pkexec / app
     |  (1) request
     v
 polkitd ---------------- cookie (unique per request) ---------------+
     |  (2) D-Bus BeginAuthentication(action, message, cookie)       |
     v                                                               |
 Quickshell agent (this plugin, runs as YOU)                         |
     |  (3) Quickshell queues requests: ONE active flow at a time    |
     |      flow.cookie == the polkit cookie                         |
     |  (4) creating the flow starts a PAM session immediately       |
     v                                                               |
 polkit-agent-helper-1 (setuid root; clears env; reads cookie from stdin)
     |  (5) PAM stack /etc/pam.d/polkit-1                            |
     v                                                               |
 auth sufficient pam_exec.so quiet /usr/local/libexec/approve-gate   |
     |  (6) gate runs as YOUR uid, connects to                       |
     |      /run/user/<uid>/omarchy-approve/verdict.sock             |
     v                                                               |
 agent  --(7) "COOKIE <cookie>\n"-->  gate        (gate blocks)      |
 toast shown; user clicks                                            |
 agent  --(8) "OK <cookie>\n" or "DENY <cookie>\n"-->  gate          |
     |                                                               |
     v  (9) gate exit 0 = PAM success, 1 = deny, 2 = error           |
 polkit-agent-helper-1 --(10) AuthenticationAgentResponse2(cookie)---+
     v
 polkitd: cookie matches the pending request -> grants authorization
```

### Who knows the cookie

| Component | Knows cookie? | How |
|---|---|---|
| polkitd | yes | generates it |
| Quickshell agent / QML | yes | `flow.cookie` (D-Bus) |
| polkit-agent-helper-1 | yes | stdin; it calls polkitd back with it at the end |
| **PAM stack / pam_exec** | **no** | the helper clears its environment and never puts it in PAM |
| approve-gate | only what the agent tells it | line 1 on the socket |

The cookie is purely a polkitd <-> agent correlation ID. The gate does not need to learn
it from PAM; the agent *tells* it (step 7) and the verdict must echo it (step 8). That echo
is an integrity check, not authentication (see Security model). No nonce: it would add
nothing the same-uid socket does not already give.

### Ordering matters

PAM starts when the flow is created (step 4), **not** when you click. So the gate is
already connected and blocked when the toast appears; Approve only sends a line. The agent
never calls `flow.submit()` for approval (nothing is waiting on a prompt). Gate exit 0
makes PAM succeed, the flow reports `authenticationSucceeded`, the toast closes.

### Concurrency

**Known limitation (v0.0.1): one request at a time.** Quickshell's docs say requests are
queued, but `initiateAuthentication` only checks that its (private) queue has one entry, and
the active request has already been removed from it. A second request therefore replaces the
active flow; the replaced flow is never finished and its `pkexec` hangs. Completing the
orphan would also finish the *current* flow (every flow is connected to the same finish
handler). The plugin cannot work around this safely, and a gate cannot be matched to a flow
without the cookie. The fix belongs in Quickshell (queue properly, expose the queue).

With one request at a time, the gate that connects belongs to `polkitAgent.flow`. The agent
attaches at most one gate per flow; any other connection (no active flow, second connection,
`pkttyagent`-style text agents) gets `DENY -` and the gate exits 1.

## Protocol (line based, `\n`, max 512 bytes/line)

```
agent -> gate   COOKIE <cookie>   right after accept   (cookie: 1..256 printable, no spaces)
             |  DENY -            no active/unattached flow
agent -> gate   OK <cookie>       user clicked Approve        -> gate exit 0
             |  DENY <cookie>     user clicked Reject/timeout -> gate exit 1
anything else, EOF, timeout, bad peer, bad dir                -> gate exit 2
```

The gate **never exits 0** except for an exact `OK <cookie>` matching its `COOKIE` line.
Gate argv (from the root-owned PAM file): `--socket PATH`, `--timeout SECS` (1..600,
default 70; the agent's own decision timer is 60s so the agent always decides first).

## Components

| File | Role |
|---|---|
| `gate/` (Rust, `nix` only, pinned + `Cargo.lock`) | `approve-gate`: `pam_exec` helper |
| `PolkitAgent.qml` | service: socket server, toast, approve/reject, password fallback |
| `BarWidget.qml` | padlock while a request is active (display only) |
| `manifest.json` | `nick.approve-gate`, kinds `service` + `bar-widget` |
| `install-pam.sh` | add/remove the PAM rule in `/etc/pam.d/polkit-1` only |
| `build-gate.sh` | build and install the gate root-owned |
| `test/` | gate integration test (mock agent), installer test (fixtures) |

Agent D-Bus path is `/org/omarchy/ApproveGateAgent` (the stock agent owns
`/org/omarchy/PolkitAgent`; one agent per session, so the stock plugin must be disabled).

## Security model (honest version)

- Approval **is** authentication here. Anything running as your user that can reach the
  socket and speak the protocol can approve its own request. The directory is `0700`, the
  gate checks the directory (real dir, owned by you, no group/other bits) and `SO_PEERCRED`
  (server uid == your uid). That stops other users and stale/foreign sockets, **not**
  hostile code running as you. Same exposure as holding a password in the shell, minus a
  stored secret. This protects against accidents and ordinary misbehaving agents, not an
  adversarial same-user process. (A FIDO tap would add a factor a process cannot fake.)
- Plugins run unsandboxed inside `omarchy-shell`; this one can approve root actions. Review
  the code before `omarchy plugin enable` (Omarchy lands plugins disabled for this reason).
- Third-party plugins cannot hold the `authentication` capability (the host stamps it only
  from trusted first-party manifests), so enabling this does not auto-disable the stock
  agent. Disable `omarchy.polkit` yourself.
- No keyboard approve: the toast only takes keyboard focus while a password is being typed,
  and Approve is click-only (+600ms arming delay), so a stray Enter or a click aimed at the
  window underneath cannot approve. Esc (rejects) is the only key binding.
- The gate usually runs as **root**: polkit's socket-activated helper
  (`polkit-agent-helper@.service`) is a root service. It takes the user from `PAM_USER`
  (set by `pam_exec`), looks up that uid, and checks the socket directory and `SO_PEERCRED`
  against it. Without `PAM_USER` it uses its own uid (tests). It is root-owned and not
  user-writable (`build-gate.sh`), since it runs inside PAM.
- The helper's sandbox hides `/run/user` (`ProtectHome=yes`), so `install-pam.sh` adds a
  drop-in `polkit-agent-helper@.service.d/approve-gate.conf` with `ProtectHome=read-only`
  (the gate only connects to an existing socket) and removes it on uninstall.
- Every failure path is non-zero and falls through to the next factor.
- sudo is **not** covered: it does not go through the polkit agent (no flow, no command).

## What happens when...

| Situation | Result |
|---|---|
| Approve clicked | `OK`, gate 0, request granted |
| Reject / Esc / 60s timeout | `DENY`, gate 1, flow cancelled, toast closes |
| Shell not running / socket missing | gate exits 2 instantly, PAM falls through to fingerprint/password; stock-like password field appears in our toast if our agent is the registered one |
| Gate binary missing | `install-pam.sh` refuses; if removed later, pam_exec errors -> falls through |
| Another connection mid-request | gets `DENY -` |
| polkitd/app cancels the request | agent sends `DENY` to the gate and closes it; gate exits immediately (no orphan until timeout) |
| Fingerprint/FIDO line sits above ours | Omarchy inserts those at line 1; they get first go, ours is next. Toast shows "waiting for gate" until PAM reaches us. Fine, we are `sufficient` |
| Omarchy fingerprint/FIDO enable/disable | its seds only touch `pam_fprintd`/`pam_u2f`/laptop-closed lines; our two lines survive |

## Install

```sh
./build-gate.sh                              # builds, installs /usr/local/libexec/approve-gate (root:root)
omarchy plugin add <this repo> && omarchy plugin disable omarchy.polkit && omarchy plugin enable nick.approve-gate
sudo -s                                      # keep a root shell open while testing
sudo ./install-pam.sh                        # adds the rule + helper sandbox drop-in (backup: polkit-1.pre-approve-gate)
pkexec true                                  # should show the toast
sudo ./install-pam.sh uninstall              # exact undo
```

## Verification status

Verified in a throwaway Omarchy 4.6.0 VM (see docs/QEMU-TESTING.md): the helper runs the gate
as root (item 1 below was a real failure, fixed with `PAM_USER` + the drop-in), and a
single `pkexec true` is approved through the toast path. Reject, Esc, the 60 s timeout and the
bar widget are not yet confirmed there. The list below is the original pre-VM list.

## Not yet verified (original list, pre-VM)

Verified before the VM: gate behaviour (26 integration scenarios incl. `SO_PEERCRED`, 5 unit tests),
installer on fixtures, QML parses, and every Quickshell/Omarchy API name used was checked
against the actual sources. **Not** run end to end:

1. Whether `polkit-agent-helper-1`'s systemd sandbox (when socket-activated) lets the gate
   reach `/run/user/<uid>/`. If not: drop-in override or a system socket path.
2. QML runtime behaviour in the real shell (toast placement under the bar, theming keys
   `Commons.Color.polkit.*`, `BorderSurface` insets, `Quickshell.env`).
3. BarWidget reaching its own service via `firstPartyServiceFor` (degrades to hidden).
4. Quickshell calling `flow.cancelAuthenticationRequest()` when the gate is mid-PAM.

## Fallback (B): stored-password window

If the helper sandbox blocks the gate: prompt once, hold the password in the agent for a
short TTL (zeroed on expiry/lock/suspend), `flow.submit(stored)` on Approve. No PAM changes.
Cost: the secret lives in the shell process.

## Rejected

- Polkit auth-caching rule (`AUTH_ADMIN_KEEP`): a warm cache means polkitd never calls the
  agent, so no dialog. `sudo-proxy/docs/pkexec.md`: "no middle ground in polkit".
- `polkit.spawn()` approval helper in a rule: runs as polkitd, outside the session, blocks polkitd.
- Broker daemon (root executes commands): only covers routed commands, adds a root daemon.
- Nonce: cookie echo + `0700` dir + `SO_PEERCRED` + one gate per flow is equivalent.
- `expose_authtok`: makes pam_exec demand a password, defeating the point.

## References

- Stock agent: `omacom/omarchy` `shell/plugins/polkit/` (quattro)
- Quickshell `Services.Polkit` (`flow.cpp`, `agentimpl.cpp`) and `Io` (`socket.cpp`)
- polkit `src/polkitagent/polkitagenthelper-pam.c` (env cleared, cookie via stdin)
- `pam_exec(8)`: real uid by default; exports only PAM_RHOST/RUSER/SERVICE/TTY/USER/TYPE
- `tarides/sudo-proxy/docs/pkexec.md`, `Jackman3005/sudo-touch-dialog`
