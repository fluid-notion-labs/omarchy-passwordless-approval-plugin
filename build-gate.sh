#!/usr/bin/env bash
# Build approve-gate and install it root-owned (it runs inside the polkit PAM stack,
# so it must not be writable by the user).
set -euo pipefail
cd "$(dirname "$0")/gate"
cargo build --release --locked
sudo install -D -m 0755 -o root -g root target/release/approve-gate /usr/local/libexec/approve-gate
echo "Installed /usr/local/libexec/approve-gate"
