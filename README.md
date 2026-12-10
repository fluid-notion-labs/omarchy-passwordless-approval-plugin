# omarchy-passwordless-approval-plugin

Approve/Reject toast for polkit requests on Omarchy (Quickshell): one click, no password.
See [DESIGN.md](DESIGN.md) for the architecture and cookie flow, and
[REVIEW.md](REVIEW.md) for the audit trail.

```sh
./build-gate.sh && sudo ./install-pam.sh      # see DESIGN.md "Install" first
python3 test/gate_test.py && bash test/install_pam_test.sh
```
