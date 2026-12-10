# Quickshell polkit queue bug and patches

Source: subagent `quickshell-queue-patch` (report), plus VM tests by the main session.
Files: [quickshell-patches/](quickshell-patches/) (`0001`, `0002`, `UPSTREAM-ISSUE.md`).

## Finding
Overlapping `pkexec` requests break the Quickshell polkit agent. The cause is in
`src/services/polkit/agentimpl.cpp`: `initiateAuthentication` activates a request when
`queuedRequests.size() == 1`, but the active request has already been popped. So a second request
always activates at once and replaces `bActiveFlow`. The old flow stays connected to
`finishAuthenticationRequest`, so finishing or cancelling it ends the *current* flow.

- The subagent confirmed it. `src/services/polkit` is identical at `2b4501a` (guest build) and
  master `9b0f339`.
- Extra finding: if an activated request has no supported identity, the next queued request is
  never tried.
- DESIGN.md earlier claimed Quickshell serialises requests. That was wrong and is corrected.

## Patches (local commits in `~/src/quickshell`, not pushed anywhere)
- `0001`: activate only when `bActiveFlow` is null; after dropping an identity-less request,
  activate the next one.
- `0002`: `PolkitAgent.queue`, an `ObjectModel<QueuedAuthRequest>` (oldest first).
  `QueuedAuthRequest` has constant `message`, `iconName`, `actionId`, `cookie` and `deny()` (fails
  that `pkexec` as `POLKIT_ERROR_CANCELLED`). Wrappers are `deleteLater`'d. `deny()` after removal
  is a no-op. Cancels from the polkit daemon remove the entry.

## Verification
- Subagent: **not built**. It ran `g++ -std=c++23 -fsyntax-only -Wall -Wextra` on `agentimpl.cpp`,
  `qml.cpp`, `flow.cpp` (clean) and `moc` on `qml.hpp`/`agentimpl.hpp` (pass). No polkit tests exist
  upstream (only `test/manual`).
- Main session, in the Omarchy 4.6.0 VM: patched Quickshell built there (needed `ninja`,
  `qt6-shadertools`, `cli11`, `vulkan-headers`; `-DCRASH_HANDLER=OFF`), bind-mounted over
  `/usr/bin/quickshell`, shell restarted. Two overlapping `pkexec` calls (`~/pk.sh & ~/pk.sh & wait`)
  **both ran and finished with `exit=0`**. This was one run, on the user's report plus `~/pkexec.log`.
- **Not verified:** the waiting-list UI in the plugin (user saw no list of two; `pk.sh` does not
  exit, so only one request was ever queued at a time in that test), `deny()` from the list,
  and the `maxQueueRows` scroll.

## Open points
- `queue` is a CONSTANT property resolved via `tryGet`: it is an empty model before `componentComplete`.
- Upstream may want `QueuedAuthRequest` in its own file.
- Reporting upstream needs the user's OK. Not done.
- Restarting the shell from SSH: the `restart-cover` instance aborted (`SIGABRT`, no Wayland
  display in the SSH environment). Set `WAYLAND_DISPLAY=wayland-1`; the main shell was fine.
