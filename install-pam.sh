#!/usr/bin/env bash
set -euo pipefail

GATE_PATH="/usr/local/libexec/approve-gate"
PAM_LINE="auth sufficient pam_exec.so quiet expose_authtok $GATE_PATH"

install_pam_line() {
    local file="$1"
    local line="$2"

    if grep -q "pam_exec.so.*approve-gate" "$file" 2>/dev/null; then
        echo "Already installed in $file"
        return 0
    fi

    cp "$file" "${file}.bak.$(date +%s)"

    if grep -q "pam_fprintd\|pam_u2f" "$file"; then
        sed -i "/pam_fprintd\|pam_u2f/a $line" "$file"
    elif grep -q "pam_unix" "$file"; then
        sed -i "/pam_unix/i $line" "$file"
    else
        echo "$line" >> "$file"
    fi

    echo "Installed in $file"
}

install_pam_line "/etc/pam.d/polkit-1" "$PAM_LINE"
install_pam_line "/etc/pam.d/sudo" "$PAM_LINE"

if [ -f /etc/pam.d/sudo-i ]; then
    install_pam_line "/etc/pam.d/sudo-i" "$PAM_LINE"
fi

echo "Done. polkitd auto-reloads rules. Test with: pkexec true"
