#!/usr/bin/env bash
# Install / remove the approve-gate rule in /etc/pam.d/polkit-1 (polkit only; NOT sudo:
# sudo does not go through the polkit agent, so there is no flow or command to show).
#
#   sudo ./install-pam.sh [install]     add the rule (idempotent)
#   sudo ./install-pam.sh uninstall     remove exactly what install added
#
# Also adds a systemd drop-in for polkit-agent-helper@.service (ProtectHome=read-only):
# the helper runs as root in a sandbox that hides /run/user, where the agent's socket is.
#
# Options (for testing):  --pam-file PATH   --gate PATH   --dropin-dir PATH
#
# Safety: keep a root shell open (sudo -s) until `pkexec true` works. The rule is
# `sufficient`, and the gate fails closed, so if the gate or the shell is down PAM just
# falls through to your normal factors (fingerprint / password).
set -euo pipefail

PAM_FILE=/etc/pam.d/polkit-1
VENDOR_PAM_FILE=/usr/lib/pam.d/polkit-1
GATE=/usr/local/libexec/approve-gate
DROPIN_DEFAULT=/etc/systemd/system/polkit-agent-helper@.service.d
DROPIN_DIR=$DROPIN_DEFAULT
MARK="# omarchy-approve-gate (managed by omarchy-passwordless-approval-plugin)"
action=install

die() { echo "install-pam: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    install|uninstall) action=$1 ;;
    --pam-file) PAM_FILE=${2:?--pam-file needs a value}; shift ;;
    --gate)     GATE=${2:?--gate needs a value}; shift ;;
    --dropin-dir) DROPIN_DIR=${2:?--dropin-dir needs a value}; shift ;;
    -h|--help)  sed -n '2,16p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done

RULE="auth      sufficient pam_exec.so quiet $GATE"

# Stock Arch ships polkit-1 only under /usr/lib/pam.d; an /etc copy overrides it.
if [ "$action" = install ] && [ ! -f "$PAM_FILE" ] && [ "$PAM_FILE" = /etc/pam.d/polkit-1 ] && [ -f "$VENDOR_PAM_FILE" ]; then
  cp -p "$VENDOR_PAM_FILE" "$PAM_FILE"
fi
[ -f "$PAM_FILE" ] || die "$PAM_FILE not found"
[ -w "$PAM_FILE" ] || die "cannot write $PAM_FILE (run with sudo)"

reload_systemd() { [ "$DROPIN_DIR" = "$DROPIN_DEFAULT" ] && systemctl daemon-reload || true; }

replace_file() { # $1 = tmp file already containing new content
  chmod --reference="$PAM_FILE" "$1"
  chown --reference="$PAM_FILE" "$1" 2>/dev/null || true
  mv -f "$1" "$PAM_FILE"   # same directory -> atomic rename
}

case "$action" in
install)
  if grep -qF "omarchy-approve-gate" "$PAM_FILE"; then
    echo "Already installed in $PAM_FILE"; exit 0
  fi
  [ -x "$GATE" ] || die "$GATE is missing or not executable; run ./build-gate.sh first"
  [ "$(stat -c %u "$GATE")" = 0 ] || die "$GATE must be owned by root"
  grep -Eq '^[[:space:]]*auth[[:space:]]' "$PAM_FILE" || die "no active 'auth' line in $PAM_FILE; refusing to guess where to insert"

  [ -e "$PAM_FILE.pre-approve-gate" ] || cp -p "$PAM_FILE" "$PAM_FILE.pre-approve-gate"

  tmp=$(mktemp "$PAM_FILE.XXXXXX")
  trap 'rm -f "$tmp"' EXIT
  # Insert once, before the FIRST active auth line.
  awk -v mark="$MARK" -v rule="$RULE" '
    !done && $0 ~ /^[[:space:]]*auth[[:space:]]/ { print mark; print rule; done = 1 }
    { print }
  ' "$PAM_FILE" > "$tmp"

  # Verify before replacing: exactly one rule, exactly two extra lines.
  [ "$(grep -cF "$GATE" "$tmp")" = 1 ] || die "internal error: rule count != 1"
  [ "$(wc -l < "$tmp")" = "$(( $(wc -l < "$PAM_FILE") + 2 ))" ] || die "internal error: unexpected line count"
  replace_file "$tmp"; trap - EXIT
  mkdir -p "$DROPIN_DIR"
  printf '[Service]\nProtectHome=read-only\n' > "$DROPIN_DIR/approve-gate.conf"
  reload_systemd
  echo "Installed in $PAM_FILE (backup: $PAM_FILE.pre-approve-gate) and $DROPIN_DIR/approve-gate.conf"
  echo "Test:   pkexec true     Undo:   sudo $0 uninstall"
  ;;
uninstall)
  if ! grep -qF "omarchy-approve-gate" "$PAM_FILE"; then
    echo "Not installed in $PAM_FILE"; exit 0
  fi
  tmp=$(mktemp "$PAM_FILE.XXXXXX")
  trap 'rm -f "$tmp"' EXIT
  # Remove only our marker and our rule line.
  grep -vE 'omarchy-approve-gate|^[[:space:]]*auth[[:space:]]+sufficient[[:space:]]+pam_exec\.so[[:space:]].*approve-gate' "$PAM_FILE" > "$tmp" || true
  grep -Eq '^[[:space:]]*auth[[:space:]]' "$tmp" || die "removal would leave no auth lines; aborting (restore from $PAM_FILE.pre-approve-gate)"
  replace_file "$tmp"; trap - EXIT
  rm -f "$DROPIN_DIR/approve-gate.conf"; rmdir "$DROPIN_DIR" 2>/dev/null || true
  reload_systemd
  echo "Removed from $PAM_FILE"
  ;;
esac
