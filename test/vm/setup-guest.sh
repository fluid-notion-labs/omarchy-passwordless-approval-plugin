#!/bin/bash
# Re-runnable guest setup for the Omarchy VM test. Run IN THE GUEST (over SSH is fine).
# Needs: repo copy in ~/omarchy-passwordless-approval-plugin with gate/target/release/approve-gate (built on host).
# Optional first run: BUILD_QS=1 builds patched Quickshell into ~/qs-install (slow, ~20+ min).
set -e
export OMARCHY_PATH=/usr/share/omarchy XDG_RUNTIME_DIR=/run/user/$(id -u) WAYLAND_DISPLAY=wayland-1
export HYPRLAND_INSTANCE_SIGNATURE=$(ls $XDG_RUNTIME_DIR/hypr | head -1) PATH=$PATH:/usr/share/omarchy/bin
S() { printf 'omarchy\n' | sudo -S -p '' "$@"; }
R=~/omarchy-passwordless-approval-plugin
cd "$R"

if [ -n "$BUILD_QS" ]; then
  S pacman -S --needed --noconfirm ninja qt6-shadertools cli11 vulkan-headers cmake pkgconf
  [ -d ~/qs-src ] || git clone -b feat/polkit-expose-request-queue https://github.com/fluid-notion-labs/quickshell ~/qs-src
  cd ~/qs-src
  cmake -GNinja -B build -DCMAKE_BUILD_TYPE=Release -DCRASH_HANDLER=OFF -DCMAKE_INSTALL_PREFIX=$HOME/qs-install
  cmake --build build -j3 && cmake --install build
  cd "$R"
fi

S mkdir -p /usr/local/libexec
S install -m 0755 -o root -g root gate/target/release/approve-gate /usr/local/libexec/approve-gate
S ./install-pam.sh
install -m 0755 pkexec-context ~/pkexec-context

rm -rf .git && git init -q && git add -A && git -c user.email=a@b -c user.name=t commit -qm vm
rm -rf ~/.config/omarchy/plugins/nick.approve-gate
omarchy plugin add file://$R --yes
omarchy plugin disable omarchy.polkit || true
omarchy plugin enable nick.approve-gate || true

[ -f ~/shell.json.bak ] || cp ~/.config/omarchy/shell.json ~/shell.json.bak
python3 - <<'EOF'
import json,os
p=os.path.expanduser('~/.config/omarchy/shell.json'); d=json.load(open(p))
d['idle']={"screensaver":86400,"lock":86400}   # no idle lock during tests
for sec in d['bar']['layout'].values():
    for e in sec:
        if e.get('id')=='nick.approve-gate': e['maxQueueRows']=2   # services get no settings; the plugin reads the bar entry
json.dump(d,open(p,'w'),indent=2)
EOF

if [ -x ~/qs-install/bin/quickshell ]; then
  mountpoint -q /usr/bin/quickshell && S umount /usr/bin/quickshell || true
  S mount --bind ~/qs-install/bin/quickshell /usr/bin/quickshell
fi
omarchy restart shell || true
sleep 6
cmp /proc/$(pgrep -x quickshell | head -1)/exe ~/qs-install/bin/quickshell && echo "patched quickshell running"
