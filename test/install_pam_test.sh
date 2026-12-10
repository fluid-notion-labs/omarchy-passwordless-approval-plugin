#!/usr/bin/env bash
# Exercise install-pam.sh on fixture files (never touches /etc).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
ok()   { echo "PASS $1"; }
bad()  { echo "FAIL $1"; fails=$((fails+1)); }
chk()  { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

GATE="$T/approve-gate"; printf '#!/bin/sh\nexit 2\n' > "$GATE"; chmod 755 "$GATE"
DROPIN="$T/dropin"
I() { ./install-pam.sh --gate "$GATE" --dropin-dir "$DROPIN" --pam-file "$1" "${@:2}"; }

arch() { cat > "$1" <<'F'
#%PAM-1.0
auth       include      system-auth
account    include      system-auth
password   include      system-auth
session    include      system-auth
F
chmod 644 "$1"; }
omarchy() { cat > "$1" <<'F'
auth      sufficient pam_u2f.so cue authfile=/etc/fido2/fido2
auth      sufficient pam_fprintd.so
# auth    required   pam_deny.so   (commented)
auth      include system-auth

account   include system-auth
password  include system-auth
session   include system-auth
F
chmod 640 "$1"; }

# 1. arch-style: inserted before first auth line, exactly once, perms kept
arch "$T/a"; cp "$T/a" "$T/a.orig"
I "$T/a" >/dev/null
chk "arch: rule present exactly once"        '[ "$(grep -c "pam_exec.so quiet" "$T/a")" = 1 ]'
chk "arch: rule precedes first auth line"    '[ "$(grep -n "pam_exec" "$T/a" | cut -d: -f1)" -lt "$(grep -n "auth       include" "$T/a" | cut -d: -f1)" ]'
chk "arch: no expose_authtok"                '! grep -q expose_authtok "$T/a"'
chk "arch: header comment line still first"  '[ "$(head -1 "$T/a")" = "#%PAM-1.0" ]'
chk "arch: backup created"                   '[ -f "$T/a.pre-approve-gate" ] && cmp -s "$T/a.pre-approve-gate" "$T/a.orig"'
chk "arch: perms preserved (644)"            '[ "$(stat -c %a "$T/a")" = 644 ]'
chk "arch: no temp files left"               '[ "$(ls "$T" | grep -c "^a\.[A-Za-z0-9]\{6\}$")" = 0 ]'

# 2. idempotent
cp "$T/a" "$T/a.once"; I "$T/a" >/dev/null
chk "idempotent: second install is a no-op"  'cmp -s "$T/a" "$T/a.once"'

# 3. uninstall restores byte-for-byte
I "$T/a" uninstall >/dev/null
chk "uninstall restores original exactly"    'cmp -s "$T/a" "$T/a.orig"'
I "$T/a" uninstall >/dev/null; chk "uninstall twice is a no-op" 'cmp -s "$T/a" "$T/a.orig"'

# 4. omarchy-style (u2f + fprintd + a commented auth line): ONE rule, before first ACTIVE auth
omarchy "$T/o"; cp "$T/o" "$T/o.orig"
I "$T/o" >/dev/null
chk "omarchy: exactly one rule (no per-match dupes)" '[ "$(grep -c "pam_exec.so quiet" "$T/o")" = 1 ]'
chk "omarchy: rule is first (before u2f)"    '[ "$(grep -n "pam_exec" "$T/o" | cut -d: -f1)" -lt "$(grep -n "pam_u2f" "$T/o" | cut -d: -f1)" ]'
chk "omarchy: perms preserved (640)"         '[ "$(stat -c %a "$T/o")" = 640 ]'
I "$T/o" uninstall >/dev/null
chk "omarchy: uninstall restores exactly"    'cmp -s "$T/o" "$T/o.orig"'

# 5. omarchy edits made AFTER install survive uninstall (we only remove our lines)
omarchy "$T/p"; I "$T/p" >/dev/null
sed -i '1i auth      sufficient pam_fprintd.so   # added later by omarchy' "$T/p"
I "$T/p" uninstall >/dev/null
chk "later edits survive uninstall"          'grep -q "added later by omarchy" "$T/p" && ! grep -q approve-gate "$T/p"'

# 6. refusals
printf '# nothing active\naccount include system-auth\n' > "$T/n"; cp "$T/n" "$T/n.orig"
I "$T/n" >/dev/null 2>&1; rc=$?
chk "refuses file with no auth line"         '[ $rc -ne 0 ] && cmp -s "$T/n" "$T/n.orig"'
arch "$T/m"; ./install-pam.sh --gate "$T/nope" --dropin-dir "$DROPIN" --pam-file "$T/m" >/dev/null 2>&1; rc=$?
chk "refuses when gate binary missing"       '[ $rc -ne 0 ] && ! grep -q approve-gate "$T/m"'
./install-pam.sh --gate "$GATE" --dropin-dir "$DROPIN" --pam-file "$T/absent" >/dev/null 2>&1; rc=$?
chk "refuses missing pam file"               '[ $rc -ne 0 ]'
arch "$T/w"; chmod 444 "$T/w"
if [ "$(id -u)" != 0 ]; then I "$T/w" >/dev/null 2>&1; chk "refuses unwritable file" '[ $? -ne 0 ]'; else echo "SKIP unwritable-file test (root bypasses perms)"; fi
./install-pam.sh --bogus >/dev/null 2>&1; chk "rejects unknown argument" '[ $? -ne 0 ]'

# 6b. systemd drop-in is written on install and removed on uninstall
arch "$T/d"; I "$T/d" >/dev/null
chk "install writes the helper drop-in"      'grep -q "^ProtectHome=read-only" "$DROPIN/approve-gate.conf"'
I "$T/d" uninstall >/dev/null
chk "uninstall removes the drop-in"          '[ ! -e "$DROPIN/approve-gate.conf" ]'

# 7. uninstall that would empty the auth stack aborts
printf 'auth sufficient pam_exec.so quiet %s\n# omarchy-approve-gate x\naccount include system-auth\n' "$GATE" > "$T/e"
I "$T/e" uninstall >/dev/null 2>&1; rc=$?   # used by chk via eval
chk "uninstall refuses to leave zero auth lines" '[ $rc -ne 0 ] && grep -q approve-gate "$T/e"'

echo; [ $fails = 0 ] && echo "all installer tests passed" || echo "FAILED: $fails"
exit $((fails>0))
