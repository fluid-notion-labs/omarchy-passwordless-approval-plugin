#!/usr/bin/env bash
# Install / remove the approve-gate rule in /etc/pam.d/polkit-1 (polkit only; NOT sudo:
# sudo does not go through the polkit agent, so there is no flow or command to show).
#
#   sudo ./install-pam.sh [install]     add the rule (idempotent)
#   sudo ./install-pam.sh uninstall     remove exactly what install added
#
# Options (for testing):  --pam-file PATH   --gate PATH
#
# Safety: keep a root shell open (sudo -s) until `pkexec true` works. The rule is
# `sufficient`, and the gate fails closed, so if the gate or the shell is down PAM just
# falls through to your normal factors (fingerprint / password).
set -euo pipefail

PAM_FILE=/etc/pam.d/polkit-1
GATE=/usr/local/libexec/approve-gate
MARK="# omarchy-approve-gate (managed by omarchy-passwordless-approval-plugin)"
action=install

die() { echo "install-pam: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    install|uninstall) action=$1 ;;
    --pam-file) PAM_FILE=${2:?--pam-file needs a value}; shift ;;
    --gate)     GATE=${2:?--gate needs a value}; shift ;;
    -h|--help)  sed -n '2,13p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done

RULE="auth      sufficient pam_exec.so quiet $GATE"

[ -f "$PAM_FILE" ] || die "$PAM_FILE not found"
[ -w "$PAM_FILE" ] || die "cannot write $PAM_FILE (run with sudo)"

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
  echo "Installed in $PAM_FILE (backup: $PAM_FILE.pre-approve-gate)"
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
  echo "Removed from $PAM_FILE"
  ;;
esac
