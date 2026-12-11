# Waiting-list test in the VM (screenshots taken in the guest with grim)

Setup: Omarchy 4.6.0 VM, patched Quickshell (fork branch `feat/polkit-expose-request-queue`, built in guest),
plugin + gate installed, `maxQueueRows: 2` on the bar layout entry. Clicks/keys sent with QMP `input-send-event`
and `wtype`. Requests made with `test/vm/pk-many.sh N` started from the desktop session.

| Test | Result | Evidence |
|---|---|---|
| a. 1 request, Approve | pass, exit 0 | 02a-one-request, 02b-after-approve |
| b. 4 requests: active + "Waiting (3)", 2 rows + scrollbar | pass (list shows; wheel scroll not visibly checked, rows look the same) | 03b-four-requests-fixed |
| c. Deny a waiting row | pass: count 3->2, active unchanged, that pkexec "Request dismissed" (exit code lost by an old helper bug, since fixed; 126 seen in e/f) | 03c-after-deny-waiting |
| d. Approve active until empty | pass: next promoted each time, list shrinks to none, 4 outcomes for 4 requests | 03d1, 03d2, 03d3 |
| e. Reject click and Esc on active | pass: exit=126, next promoted | 04e1, 04e2, 04e3 |
| f. 60 s timeout on active | pass: exit=126 at +60.3 s, next promoted | 05f1, 05f2 |
| control: without the `isRegistered` guard | list does NOT show (3 requests, no "Waiting") | 06-queue-without-isRegistered-guard |

Not run: stock Quickshell check; wheel-scroll offset of the list; the 00:xx first-run shots are setup only.
