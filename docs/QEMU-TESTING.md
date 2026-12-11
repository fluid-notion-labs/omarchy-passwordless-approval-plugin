# Testing in a throwaway Omarchy VM (QEMU/KVM)

Try the plugin without touching your own system. Omarchy publishes a ready-made VM image
(`.qcow2`) from CI. `vm-boot` runs it on a copy-on-write overlay that is deleted on exit,
so nothing you do in the guest survives.

Why QEMU/KVM: the Omarchy field manual lists it as the smoothest hypervisor (virtio-gpu).
VirtualBox is "probably not great" per the official manual; VMware crash-loops Quickshell.

## One-time setup

```sh
sudo pacman -S qemu-desktop              # the only host change; /dev/kvm must be usable
mkdir -p ~/vm && cd ~/vm
BASE=https://nightly.omarchy.org/stable/4.6.0/532
curl -fLO $BASE/omarchy-4.6.0.qcow2      # ~4.8 GB
for f in vm-boot vmlinuz initrd cmdline; do curl -fLO $BASE/unpacked/$f; done
chmod +x vm-boot
sha256sum omarchy-4.6.0.qcow2            # expect 11ac0024c725a3a3c714345f97b668a52bd0158ef6739fe07ce4091d2ecd3ced
```

Newer builds: `https://nightly.omarchy.org/stable/latest.json` (or `/edge/latest.json` for
nightlies) gives the current `vm.url`, `vm.sha256` and `vm.unpacked` folder.

Login: user `omarchy`, password `omarchy` (also the `sudo` password). SSH is key-only;
`vm-boot` makes a new key on every boot.

## Copy the image from another machine on the LAN

The files are stored on `mbpro` in `/home/nick/vm/` (`omarchy-4.6.0.qcow2`, `vm-boot`,
`vmlinuz`, `initrd`, `cmdline`). To fetch them on another machine (for example the Mac Pro)
instead of downloading 4.8 GB again, run this there. It needs `sshd` running on `mbpro`
(it is) and can be resumed if interrupted:

```sh
mkdir -p ~/vm && rsync -avP nick@mbpro.local:/home/nick/vm/ ~/vm/
sha256sum ~/vm/omarchy-4.6.0.qcow2   # expect 11ac0024c725a3a3c714345f97b668a52bd0158ef6739fe07ce4091d2ecd3ced
```

If `mbpro.local` does not resolve, use the IP: `nick@192.168.1.172` (Wi-Fi, DHCP, may change).
Only copy after the download on `mbpro` has finished and its checksum matches.

## Boot

`vm-boot` starts QEMU with `-display none`. Add a window with `QEMU_EXTRA`:

```sh
cd ~/vm
QEMU_EXTRA="-display gtk" SSH_PORT=2222 ./vm-boot omarchy-4.6.0.qcow2
```

It prints an `ssh ...` command when the guest is up. Ctrl-C powers off and deletes the
overlay. Other env vars: `SMP` (4), `MEM` (4G), `VM_STATE_DIR` (`/var/tmp`, holds the overlay).

Isolation: user-mode networking, one SSH port forwarded on `127.0.0.1` only, no shared
folders, nothing written to the base image.

## Get the plugin into the guest

The guest has no Rust, so build the gate on the host and copy the binary to where the tests
and installer expect it. From another host terminal, using the options `vm-boot` printed
(`$SSH` below stands for `ssh -i <key> -p 2222 -o BatchMode=yes -o IdentitiesOnly=yes
-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null omarchy@127.0.0.1`):

```sh
(cd gate && cargo build --release --locked)
tar -C .. --exclude=target --exclude=.git -cf - omarchy-passwordless-approval-plugin | $SSH 'tar -xf - -C ~'
D=omarchy-passwordless-approval-plugin/gate/target/release
cat gate/target/release/approve-gate | $SSH "mkdir -p \$D && cat > \$D/approve-gate && chmod 755 \$D/approve-gate"
```

Then, **in the guest** (sudo password `omarchy`):

```sh
cd ~/omarchy-passwordless-approval-plugin
sudo bash test/install_pam_test.sh && sudo python3 test/gate_test.py   # need root (root-owned fixtures, SO_PEERCRED)
sudo install -m 0755 -o root -g root gate/target/release/approve-gate /usr/local/libexec/approve-gate
git init -q && git add -A && git -c user.email=a@b -c user.name=t commit -qm vm   # omarchy plugin add wants a git URL
export OMARCHY_PATH=/usr/share/omarchy
omarchy plugin add file://$PWD --yes
omarchy plugin disable omarchy.polkit && omarchy plugin enable nick.approve-gate
sudo ./install-pam.sh      # PAM rule + helper sandbox drop-in; seeds /etc/pam.d/polkit-1
```

Open a terminal **from the desktop session**, not from SSH. Polkit matches agents by login
session, so a terminal started over SSH falls back to the text password prompt. From SSH:

```sh
export XDG_RUNTIME_DIR=/run/user/$(id -u) WAYLAND_DISPLAY=wayland-1
export HYPRLAND_INSTANCE_SIGNATURE=$(ls $XDG_RUNTIME_DIR/hypr | head -1)
hyprctl dispatch 'hl.dsp.exec_cmd("foot")'      # Hyprland 4 uses Lua dispatch syntax
```

## Run the test

Run **one** `pkexec` at a time (see the README limitation). This helper logs to
`~/pkexec.log`, so the result can be read from outside the VM:

```sh
cat > ~/pk.sh <<'EOF'
#!/bin/bash
{ date; echo "session: $(cat /proc/$$/sessionid)"; pkexec true; echo "exit=$?"; date; } 2>&1 | tee -a ~/pkexec.log
EOF
chmod +x ~/pk.sh && ~/pk.sh
```

Expected: a toast with Approve/Reject and no password field. Approve gives `exit=0`; Reject
or Esc fails with "Not authorized"; 60 s with no click rejects. A password prompt in the
terminal means the gate did not answer: check `journalctl -b | grep approve-gate` as root.
`pam_exec ... failed: exit code 2` means a gate error (for example the wrong uid).

## What this checks

The "Not yet verified" list in DESIGN.md: helper sandbox reaching the socket, QML in the
real shell, bar widget, cancel while PAM is running.

## Known issues

- `-display gtk` works through `QEMU_EXTRA`. A screenshot taken through the QMP `screendump`
  command comes out garbled (scaling); use a screenshot of the VM window instead.
- Two overlapping `pkexec` calls hang the older one (Quickshell bug, see README).

## Automated-ish run (added later)

- Guest setup in one script: `test/vm/setup-guest.sh` (run in the guest; `BUILD_QS=1` also builds the patched
  Quickshell, about 20 min with 3 CPUs). Helper `test/vm/pk-many.sh [N]` starts N overlapping `pkexec true`.
  Both were copied/used by hand in the first run; the full script was not re-run end to end.
- `-display gtk` needs `QEMU_EXTRA="-display gtk"`; vm-boot still prints `-display none` but the window opens.
- Snapshots work: `savevm ready` / `loadvm ready` via QMP `human-monitor-command` (took ~10 s, 3.7 GiB in the overlay).
- The guest locks after 300 s idle and `omarchy restart shell` refuses while locked. Unlock with `wtype omarchy; wtype -k Return`
  (from the desktop env) or set `idle` to a large value in shell.json.
- Run `pkexec` from the desktop session: `hyprctl dispatch 'hl.dsp.exec_cmd("/home/omarchy/pk-many.sh 4")'`.
- Screenshots: `grim` in the guest (env `XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1`); QMP abs pointer 0..32767
  maps to the whole guest screen (682x823 in this run).
- Services get no `settings` from the shell (only bar widgets do). `maxQueueRows` is read from the plugin's
  bar layout entry in shell.json (`{"id":"nick.approve-gate","maxQueueRows":2}`).
- Patched Quickshell: `PolkitAgent.queue` is CONSTANT and empty before the agent is registered, so the plugin
  binds `queued` only after `isRegistered`.
