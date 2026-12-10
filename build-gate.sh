#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/gate"
cargo build --release --target x86_64-unknown-linux-musl
sudo cp target/x86_64-unknown-linux-musl/release/approve-gate /usr/local/libexec/approve-gate
sudo chown root:root /usr/local/libexec/approve-gate
sudo chmod 755 /usr/local/libexec/approve-gate
echo "Installed approve-gate"
