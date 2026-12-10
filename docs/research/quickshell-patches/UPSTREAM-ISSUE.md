# Polkit agent: overlapping authentication requests replace the active flow

Affected: quickshell master (9b0f339) and 0.3.2.r7.g2b4501a. `src/services/polkit` is identical at both commits.

## Reproduce
1. Run a shell with a `PolkitAgent` and a UI bound to `PolkitAgent.flow`.
2. In one terminal: `pkexec true`. The dialog appears; do not answer.
3. In a second terminal: `pkexec true`.

Expected: the second request waits; it is shown after the first one finishes.
Actual: the second request replaces `PolkitAgent.flow` at once. The first AuthFlow is orphaned but still connected to `finishAuthenticationRequest`. Finishing or cancelling the orphan (for example when the first pkexec is interrupted) finishes the *current* flow, so the new request is dropped, or the first pkexec hangs.

## Root cause (src/services/polkit/agentimpl.cpp)
- `initiateAuthentication` appends to `queuedRequests` and activates when `queuedRequests.size() == 1`.
- `activateAuthenticationRequest` does `pop_front()`, so the queue is empty while a flow is active. Every new request therefore sees size 1 and activates immediately, overwriting `bActiveFlow` without finishing the old flow.
- Related: if the activated request has no supported identity, it is cancelled but the next queued request is not tried.

## Fix (patch 0001)
Activate only when `bActiveFlow` is null; after a request with no usable identity is discarded, activate the next one.

## API addition (patch 0002)
The queue was private, so QML could neither see nor reject waiting requests.
- `PolkitAgent.queue`: `ObjectModel<QueuedAuthRequest>`, oldest first.
- `QueuedAuthRequest`: constant `message`, `iconName`, `actionId`, `cookie`; `deny()` removes it from the queue and fails that pkexec as cancelled.
- Requests cancelled by polkit, activated, or denied are removed from the model. Objects are `deleteLater`'d; `deny()` after removal is a no-op.

Status: syntax-checked with g++ and moc only; not linked or run (see report).
