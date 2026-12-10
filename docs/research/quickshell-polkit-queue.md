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

## Build and test commands run by the subagent (host, not VM)
Clone: `git clone https://github.com/quickshell-mirror/quickshell ~/src/quickshell` (full history; `2b4501a` is reachable).
Patches are on top of master `9b0f339`; `git format-patch -2 -o ~/src/quickshell-patches`.

- Configure (failed; host lacks `ninja` and `cli11`; nothing installed):
  `cmake -S . -B build -DWAYLAND=OFF -DX11=OFF -DI3=OFF -DHYPRLAND=OFF -DSERVICE_STATUS_NOTIFIER=OFF -DSERVICE_PIPEWIRE=OFF -DSERVICE_MPRIS=OFF -DSERVICE_PAM=OFF -DSERVICE_GREETD=OFF -DSERVICE_UPOWER=OFF -DSERVICE_NOTIFICATIONS=OFF -DBLUETOOTH=OFF -DNETWORK=OFF -DCRASH_HANDLER=OFF -DUSE_JEMALLOC=OFF -DNO_PCH=ON -DCMAKE_BUILD_TYPE=Debug`
  Error: `src/launch/CMakeLists.txt:1 find_package(CLI11)` not found. `SERVICE_POLKIT` stays ON. The `build/` dir was deleted afterwards.
- Syntax check (passed, no warnings), from `src/services/polkit`:
  `g++ -std=c++23 -fPIC -fsyntax-only -Wall -Wextra <Qt6 -I dirs under /usr/include/qt6> $(pkg-config --cflags polkit-agent-1 polkit-gobject-1 glib-2.0 gobject-2.0) agentimpl.cpp` (same for `qml.cpp`, `flow.cpp`).
- `/usr/lib/qt6/moc` on `qml.hpp` and `agentimpl.hpp`: ran with no errors. Compiling the moc output was not done (my check failed on an include path, so it proves nothing).

## Upstream layout notes (src/services/polkit)
- `listener.cpp` (GObject): `initiate_authentication` builds an `AuthRequest` and calls `cb->initiateAuthentication`. A `GCancellable` callback calls `cb->cancelAuthentication`.
- `AuthRequest::cancel(reason)` returns `POLKIT_ERROR_CANCELLED` on the GTask. The caller must `delete` the request afterwards.
- `agentimpl.*` (`PolkitAgentImpl`, singleton) owns the queue and `bActiveFlow`. `qml.*` is the QML `PolkitAgent`. `flow.*` is `AuthFlow` (it owns its `AuthRequest`).
- `core/model.hpp` `ObjectModel<T>` is the repo's pattern for lists (used by Mpris `players`); docs use `QSDOC_TYPE_OVERRIDE` with `UntypedObjectModel*`.
- `module.md` says requests are queued; the code did not do that before 0001.

## Design choices (reasoning only, not tested)
- Chose `ObjectModel<QueuedAuthRequest>` as the queue itself (replaces `std::deque`): one source of truth, no second list to sync.
- Rejected: a snapshot `QList` property rebuilt on each change (extra sync code); exposing `AuthFlow` for queued items (would create PAM sessions early); a `deny(cookie)` method on `PolkitAgent` (string lookup, easy to misuse).
- `QueuedAuthRequest` owns the raw `AuthRequest` until `take()` (on activation). A request is never freed twice: removal calls `take()`, cancels, deletes, then `deleteLater()` on the wrapper.
- Fix 0001 keeps `activateAuthenticationRequest` recursion for identity-less requests (depth = number of such requests).

## Risks
- `QueuedAuthRequest` holds a raw `PolkitAgentImpl*`. It is safe only because `~PolkitAgentImpl` empties the queue and wrappers are `deleteLater`'d, so a late `deny()` sees a null request. Not tested with a QML reload (agent takeover between generations).
- `queue` is CONSTANT and read at binding time; before `componentComplete` it is the empty model. A QML reload that takes over the impl keeps the same model.
- `ObjectModel` signals are emitted during `cancelAllRequests` in the destructor path; unverified that this is harmless at shutdown.
- No automated tests exist or were added.

## How to continue
Rebuild in the VM as above, then run two overlapping `pkexec` calls that wait for input, and check `PolkitAgent.queue.values`, `deny()`, and a daemon-side cancel (Ctrl-C the queued `pkexec`). To upstream: ask the user first, then file `UPSTREAM-ISSUE.md` and PR the two commits.

## Fork and branches (added later)
- Fork: https://github.com/fluid-notion-labs/quickshell (from the mirror `quickshell-mirror/quickshell`). Local clone `~/src/quickshell`: remote `origin` = fork, `upstream` = mirror.
- `fix/polkit-queue-overlapping-requests` = `b0b590d` (patch 0001 only).
- `feat/polkit-expose-request-queue` = `5fe8350` (0001 + 0002).
- Both are on master `9b0f339`; no rebase was needed, patches are unchanged. Commit subjects follow upstream style (`service/polkit: ...`).
- No issue or PR was opened upstream; nothing pushed to upstream. The user decides on upstream contact.
- Build (main session, Omarchy 4.6.0 VM, on top of `2b4501a`): cmake Ninja Release, `-DCRASH_HANDLER=OFF`; guest needed `ninja`, `qt6-shadertools`, `cli11`, `vulkan-headers`. Bind-mounted over `/usr/bin/quickshell`. Two overlapping `pkexec true` both exited 0 (before: the second replaced the first and hung). One run only.
- **Not verified:** the QML side of 0002. The plugin (`PolkitAgent.qml`, commit `9d4d0c2`) reads `polkitAgent.queue.values` and calls `modelData.deny()`; nobody has seen the list render or `deny()` work. `queue.values` reactivity is untested. The plugin treats a missing `queue` as "single request only", so it also runs on stock Quickshell.
