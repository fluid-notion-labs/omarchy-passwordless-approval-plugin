# omarchy-passwordless-approval-plugin

Approve/Reject toast for polkit requests on Omarchy (Quickshell): one click, no password.
See [DESIGN.md](DESIGN.md) for the architecture and cookie flow, and
[REVIEW.md](REVIEW.md) for the audit trail.

**Status: v0.0.1, one command at a time.** Run a single privileged command (`pkexec ...`),
approve or reject it, then run the next. Do not start a second one while a toast is open.

Why: Quickshell's polkit service starts a new request immediately, even when one is
already active, and the older request is left in a broken state. The older `pkexec` then
hangs until you kill it. This is in Quickshell (`PolkitAgentImpl::initiateAuthentication`
in `src/services/polkit/agentimpl.cpp`), not in this plugin, and a plugin cannot fix it:
completing the replaced request would end the current one. Quickshell also does not expose
its queue to QML, so the plugin cannot show a list of waiting requests yet.

Planned: a Quickshell patch so requests queue properly and the queue is visible, then a
pending list here with a Deny button per request. Nothing is dropped silently.

Tested so far, in a throwaway VM (Omarchy 4.6.0): single request approved; the gate and the
installer tests pass. Reject, Esc and the 60 s timeout are not yet confirmed there.

```sh
./build-gate.sh && sudo ./install-pam.sh      # see DESIGN.md "Install" first
python3 test/gate_test.py && sudo bash test/install_pam_test.sh
```

Try it safely in a throwaway VM: [docs/QEMU-TESTING.md](docs/QEMU-TESTING.md).
