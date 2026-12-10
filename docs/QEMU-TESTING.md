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

From another host terminal, using the `ssh ...` command that `vm-boot` printed:

```sh
tar -C ~/Projects/omarchy -cf - omarchy-passwordless-approval-plugin | ssh <printed options> omarchy@127.0.0.1 'tar -xf - -C ~'
```

Then follow "Install" in [DESIGN.md](../DESIGN.md) **inside the guest**: `./build-gate.sh`,
`omarchy plugin add`, disable `omarchy.polkit`, enable `nick.approve-gate`,
`sudo ./install-pam.sh`, then `pkexec true`.

Run `python3 test/gate_test.py && bash test/install_pam_test.sh` in the guest first.

## What this checks

The "Not yet verified" list in DESIGN.md: helper sandbox reaching the socket, QML in the
real shell, bar widget, cancel while PAM is running.

## Not verified yet

- `-display gtk` overriding `-display none` in `vm-boot`.
- Whether `virtio-vga` (no GL) is enough for Hyprland, or `virtio-vga-gl` with
  `-display gtk,gl=on` is needed.
- Whether Rust is installed in the guest for `build-gate.sh`.
