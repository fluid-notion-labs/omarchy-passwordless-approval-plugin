# Omarchy Polkit Agent: Password Once, Then Approve/Reject

## Goal

Design a custom Omarchy polkit agent plugin that:
1. Asks for password **once per login session** (or configurable window)
2. Shows **Approve / Reject dialog for every privileged request** thereafter
3. No password re-entry until session ends or window expires

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│  Polkit Rule (AUTH_ADMIN_KEEP_SESSION)                          │
│  /etc/polkit-1/rules.d/50-session-auth.rules                   │
└──────────────────────────┬──────────────────────────────────────┘
                           │
                           ▼
┌─────────────────────────────────────────────────────────────────┐
│  Custom Polkit Agent (replaces omarchy.polkit)                  │
│  kinds: ["service"]                                             │
│  Entry: PolkitAgent.qml                                         │
│                                                                  │
│  on authenticationRequestStarted:                               │
│    if flow.isResponseRequired:  # First request in session      │
│        show: Password field + [Approve] [Reject]                │
│        on Approve: flow.submit(password)                        │
│    else:  # Cached auth                                         │
│        show: Command details + [Approve] [Reject] (NO password) │
│        on Approve: flow.submit("")  // empty works when cached  │
│        on Reject: flow.cancelAuthenticationRequest()            │
└──────────────────────────┬──────────────────────────────────────┘
                           │
                           ▼
┌─────────────────────────────────────────────────────────────────┐
│  Bar Widget (optional, kind: "bar-widget")                      │
│  Entry: BarWidget.qml                                           │
│  Shows: 🔒 count of pending requests                            │
│  Click → Panel with list, per-request Approve/Reject            │
└─────────────────────────────────────────────────────────────────┘
```

## Polkit Rule

```javascript
// /etc/polkit-1/rules.d/50-session-auth.rules
polkit.addRule(function(action, subject) {
    if (subject.active && subject.local && subject.user == "youruser") {
        // Cache authentication for entire login session
        return polkit.Result.AUTH_ADMIN_KEEP_SESSION;
    }
});
```

**Requires polkit ≥ 0.119** (has `AUTH_ADMIN_KEEP_SESSION`). Fallback for older:
```javascript
// Long timeout fallback (~8 hours)
polkit.addRule(function(action, subject) {
    if (subject.active && subject.local && subject.user == "youruser") {
        return {
            result: polkit.Result.AUTH_ADMIN_KEEP,
            retain_authorization: true,
            timeout: 28800000  // milliseconds
        };
    }
});
```

## Quickshell PolkitAgent API

| Property | Meaning | Your Handling |
|----------|---------|---------------|
| `polkitAgent.isActive` | Request queued/processing | **Always show dialog** |
| `flow.isResponseRequired` | Password needed (first time) | Show password field + Approve/Reject |
| `flow.isResponseRequired === false` | Cached auth | **Hide password, show only Approve/Reject** |
| `flow.submit("")` | Empty string | Works when cached — polkit ignores password |
| `flow.actionId` | Action being authorized | Display to user (e.g., `org.freedesktop.policykit.exec`) |
| `flow.message` | Main message | "Authentication required to run..." |
| `flow.supplementaryMessage` | Extra detail | Often contains the actual command |
| `flow.cookie` | Unique per request | For tracking/debugging |

## Minimal PolkitAgent.qml

```qml
// PolkitAgent.qml
import QtQuick
import Quickshell.Services.Polkit
import qs.Ui

Item {
    id: root
    property bool closing: false
    property bool needsPassword: false

    PolkitAgent {
        id: polkitAgent
        path: "/org/omarchy/PolkitAgent"

        onAuthenticationRequestStarted: {
            closing = false
            passwordInput.text = ""
            syncFromFlow()
        }
        onIsActiveChanged: {
            if (isActive) syncFromFlow()
            else if (!closing) resetSnapshot()
        }
    }

    function syncFromFlow() {
        var flow = polkitAgent.flow
        if (!flow) return
        needsPassword = flow.isResponseRequired
        // Update UI: show/hide password field based on needsPassword
    }

    function resetSnapshot() {
        needsPassword = false
        passwordInput.text = ""
    }

    function onApprove() {
        var flow = polkitAgent.flow
        if (!flow) return
        flow.submit(needsPassword ? passwordInput.text : "")
    }

    function onReject() {
        polkitAgent.flow?.cancelAuthenticationRequest()
    }

    PanelWindow {
        id: panel
        visible: polkitAgent.isActive || closing
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        WlrLayershell.namespace: "omarchy-polkit-approve"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        Rectangle { anchors.fill: parent; color: "#000000cc" }

        BorderSurface {
            id: card
            anchors.centerIn: parent
            width: 400
            padding: 24
            radius: 12

            Column {
                spacing: 16
                Text { text: polkitAgent.flow?.message || "Authentication Required"; font.bold: true; font.pixelSize: 16; wrapMode: Text.Wrap }
                Text { text: polkitAgent.flow?.supplementaryMessage || ""; wrapMode: Text.Wrap; color: "#888" }

                TextInput {
                    id: passwordInput
                    visible: needsPassword
                    echoMode: TextInput.Password
                    placeholderText: "Password (once per session)"
                    Layout.fillWidth: true
                }

                Row {
                    spacing: 12
                    Layout.fillWidth: true
                    Button {
                        text: "Approve"
                        Layout.fillWidth: true
                        onClicked: root.onApprove()
                    }
                    Button {
                        text: "Reject"
                        Layout.fillWidth: true
                        onClicked: root.onReject()
                    }
                }
            }
        }
    }
}
```

## Plugin Structure

```
~/.config/omarchy/plugins/yourname.polkit-approve/
├── manifest.json
├── PolkitAgent.qml          # service entry point
├── BarWidget.qml            # bar-widget entry point (optional)
├── install-rule.sh          # installs polkit rule
└── i18n/
    └── en_US.ts
```

### manifest.json

```json
{
  "schemaVersion": 1,
  "id": "yourname.polkit-approve",
  "name": "Polkit Approve",
  "version": "1.0.0",
  "author": "yourname",
  "description": "Password once per session, then approve/reject every request",
  "kinds": ["service", "bar-widget"],
  "entryPoints": {
    "service": "PolkitAgent.qml",
    "barWidget": "BarWidget.qml"
  },
  "barWidget": {
    "displayName": "Polkit Approve",
    "description": "Shows pending authentication requests",
    "category": "System",
    "allowMultiple": false,
    "defaultSection": "right"
  }
}
```

## BarWidget.qml (Optional)

```qml
// BarWidget.qml
import QtQuick
import qs.Ui
import qs.Commons

BarWidget {
    id: root
    moduleName: "yourname.polkit-approve"
    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    property int pendingCount: 0

    WidgetButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        text: pendingCount > 0 ? "🔒 " + pendingCount : "🔓"
        tooltipText: pendingCount > 0 ? qsTr("%1 pending requests").arg(pendingCount) : qsTr("No pending requests")
        active: pendingCount > 0

        onPressed: function(mouseButton) {
            if (mouseButton === Qt.LeftButton) {
                root.bar.run("omarchy-shell shell summon yourname.polkit-approve-panel")
            }
        }
    }

    // Listen to polkit agent for pending count (via service or shared state)
    Connections {
        target: root.bar.shell.serviceFor("yourname.polkit-approve")
        function onPendingChanged(count) { root.pendingCount = count }
    }
}
```

## Panel for Bar Widget (Optional)

Separate panel plugin (`kind: "panel"`) with `open(payloadJson)` / `close()` showing list of pending requests with per-request Approve/Reject.

## Install & Enable

```bash
# Clone plugin
git clone <repo> ~/.config/omarchy/plugins/yourname.polkit-approve

# Install polkit rule (requires sudo once)
~/.config/omarchy/plugins/yourname.polkit-approve/install-rule.sh

# Validate & enable
omarchy plugin validate ~/.config/omarchy/plugins/yourname.polkit-approve
omarchy plugin enable yourname.polkit-approve

# Disable built-in polkit agent
omarchy plugin disable omarchy.polkit

# Restart shell
omarchy restart shell
```

## install-rule.sh

```bash
#!/usr/bin/env bash
set -euo pipefail

RULE_FILE="/etc/polkit-1/rules.d/50-session-auth.rules"
cat <<'EOF' | sudo tee "$RULE_FILE" >/dev/null
polkit.addRule(function(action, subject) {
    if (subject.active && subject.local && subject.user == "youruser") {
        return polkit.Result.AUTH_ADMIN_KEEP_SESSION;
    }
});
EOF
echo "Installed $RULE_FILE"
echo "polkitd will auto-reload (no restart needed)"
```

## Key Insights from Research

### What Works (Native Polkit Design)
- `AUTH_ADMIN_KEEP_SESSION` caches credentials until logout
- Custom agent receives **every request** (`isActive = true`)
- `isResponseRequired` tells you if password needed
- `submit("")` works when cached — no credential passing needed

### What Doesn't Work (Credential Passing)
| Approach | Why It Fails |
|----------|--------------|
| Store password, replay later | Each request has unique `cookie`; agent can't call `AuthenticationAgentResponse2` directly (requires setuid helper) |
| Pass cookie between requests | Cookie is per-request; polkitd issues new one each time |
| Programmatic PAM injection | Agent runs PAM via `/run/polkit/agent-helper.socket` (setuid root); no API to inject credentials |
| Keyring/secret service | Only works for `sudo -A` / `SSH_ASKPASS`, not polkit |

### Existing Omarchy Plugins Using Similar Patterns

| Plugin | Pattern |
|--------|---------|
| **omasudo** | Custom polkit agent + verdict cache (10 min); shows dialog with SAFE/CAUTION/DANGEROUS |
| **onceroot** | Bar widget → approve opens **Omarchy's native polkit dialog** (uses polkit cache) |
| **omarchy-agent-sudo** | Separate broker daemon (passwordless sudo for broker only); phone/code opens time window |
| **sudo-popup** | Floating window with explicit "Run as root? [y/N]" every time; uses plain `sudo` |

## References

- [Quickshell PolkitAgent API](https://quickshell.org/docs/v0.3.2/types/Quickshell.Services.Polkit/PolkitAgent/)
- [Quickshell AuthFlow API](https://quickshell.org/docs/v0.3.2/types/Quickshell.Services.Polkit/AuthFlow/)
- [polkit Authentication Agents](https://freedesktop.org/software/polkit/docs/latest/polkit-agents.html)
- [Omarchy Plugin Development](https://plugins.omarchy.org/develop.html)
- [Omarchy Shell Plugin Contract](https://github.com/omacom/omarchy/blob/quattro/shell/plugins/README.md)
- [sudo-proxy pkexec mode docs](https://github.com/tarides/sudo-proxy/blob/main/docs/pkexec.md) — explains polkit caching limitation
