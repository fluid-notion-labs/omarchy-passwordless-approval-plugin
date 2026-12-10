// PolkitAgent.qml - Approve Gate Polkit Agent
import QtQuick
import Quickshell
import Quickshell.Services.Polkit
import Quickshell.Wayland
import QtNetwork
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "PolkitModel.js" as PolkitModel

Item {
    id: root
    property string fontFamily: Style.font.menuFamily
    property color accent: Commons.Color.polkit.accent
    property color background: Commons.Color.polkit.background
    property color foreground: Commons.Color.polkit.text
    property color border: Commons.Color.polkit.border
    property color borderError: Commons.Color.polkit.borderError
    property var borderSpec: Border.surfaceSpec("polkit", errorFlash ? "border-error" : "border", errorFlash ? borderError : border, Math.max(1, Style.space(2)), "border-alpha")
    property color scrim: Commons.Color.polkit.scrim
    readonly property int cornerRadius: Style.cornerRadius
    property int contentMargin: Style.spacing.panelPadding
    property int fieldHeight: Math.max(Style.space(42), Style.spacing.controlHeight)

    property bool closing: false
    property bool submitted: false
    property string currentMessage: ""
    property string currentPrompt: ""
    property string currentSupplementary: ""
    property bool responseRequired: false
    property bool responseVisible: false
    property bool failed: false
    property bool errorFlash: false
    property bool fingerprintConfigured: false
    property bool laptopClosed: false
    property int shakeOffset: 0

    property var pendingRequests: ({})
    property string socketPath: ""

    readonly property bool dialogVisible: polkitAgent.isActive || closing

    function authorizationLabel(message) {
        return message ? PolkitModel.authorizationLabel(message, I18n.t) : I18n.t("polkit.authenticationNeeded")
    }

    function loadPamConfig(raw) {
        fingerprintConfigured = PolkitModel.fingerprintConfiguredFromPamConfig(raw)
    }

    function refreshLidState() {
        if (!laptopClosedProc.running) laptopClosedProc.running = true
    }

    function resetSnapshot() {
        currentMessage = ""
        currentPrompt = ""
        currentSupplementary = ""
        responseRequired = false
        responseVisible = false
        failed = false
        errorFlash = false
        submitted = false
        passwordInput.text = ""
    }

    function syncFromFlow() {
        var flow = polkitAgent.flow
        if (!flow) return
        currentMessage = String(flow.message || "")
        currentPrompt = String(flow.inputPrompt || "")
        currentSupplementary = String(flow.supplementaryMessage || "")
        responseRequired = !!flow.isResponseRequired
        responseVisible = !!flow.responseVisible
        failed = !!flow.failed
        if (responseRequired) submitted = false
    }

    function beginFlow() {
        closeTimer.stop()
        closing = false
        submitted = false
        passwordInput.text = ""
        refreshLidState()
        syncFromFlow()
        Qt.callLater(refocus)
        if (flow) startApproveGate(flow)
    }

    function startApproveGate(flow) {
        var cookie = flow.cookie
        if (!cookie) return
        var nonce = Qt.btoa(Qt.md5(Math.random().toString() + Date.now().toString())).substring(0, 16)
        if (!verdictServer.listening) {
            var runtimeDir = Qt.getenv("XDG_RUNTIME_DIR")
            if (runtimeDir) {
                socketPath = runtimeDir + "/omarchy-approve/verdict.sock"
                verdictServer.listen(socketPath)
            }
        }
        pendingRequests[cookie] = { nonce: nonce, socket: null, timer: null, flow: flow }
        var timer = Qt.createQmlObject('import QtQuick; Timer { interval: 30000; repeat: false; onTriggered: approveGateTimeout(cookie) }', root)
        timer.running = true
        pendingRequests[cookie].timer = timer
    }

    function approveGateTimeout(cookie) {
        var req = pendingRequests[cookie]
        if (!req) return
        if (req.socket) { req.socket.write("DENY" + req.nonce + "\n"); req.socket.disconnectFromServer() }
        delete pendingRequests[cookie]
        if (req.flow) req.flow.cancelAuthenticationRequest()
    }

    function onApprove(cookie) {
        var req = pendingRequests[cookie]
        if (!req || !req.socket) return
        req.socket.write("OK" + req.nonce + "\n")
        req.socket.disconnectFromServer()
        if (req.timer) req.timer.stop()
        delete pendingRequests[cookie]
        if (req.flow) req.flow.submit("")
    }

    function onReject(cookie) {
        var req = pendingRequests[cookie]
        if (!req || !req.socket) return
        req.socket.write("DENY" + req.nonce + "\n")
        req.socket.disconnectFromServer()
        if (req.timer) req.timer.stop()
        delete pendingRequests[cookie]
        if (req.flow) req.flow.cancelAuthenticationRequest()
    }

    function refocus() {
        if (!dialogVisible) return
        if (fingerprintMode) keyCatcher.forceActiveFocus()
        else passwordInput.forceActiveFocus()
    }

    function submitResponse() {
        var flow = polkitAgent.flow
        if (!flow || !flow.isResponseRequired) return
        submitted = true
        errorFlash = false
        flow.submit(passwordInput.text)
        passwordInput.text = ""
        keyCatcher.forceActiveFocus()
    }

    function cancelRequest() {
        var flow = polkitAgent.flow
        passwordInput.text = ""
        submitted = false
        closing = true
        closeTimer.restart()
        if (flow) flow.cancelAuthenticationRequest()
    }

    function triggerFailureFeedback() {
        submitted = false
        errorFlash = true
        passwordInput.text = ""
        errorTimer.restart()
        shakeAnimation.restart()
        Qt.callLater(refocus)
    }

    Timer { id: closeTimer; interval: 300; repeat: false; onTriggered: { closing = false; resetSnapshot() } }
    Timer { id: errorTimer; interval: 1200; repeat: false; onTriggered: root.errorFlash = false }

    SequentialAnimation {
        id: shakeAnimation
        NumberAnimation { target: root; property: "shakeOffset"; to: -10; duration: 50; easing.type: Easing.OutQuad }
        NumberAnimation { target: root; property: "shakeOffset"; to: 10; duration: 50; easing.type: Easing.OutQuad }
        NumberAnimation { target: root; property: "shakeOffset"; to: -5; duration: 50; easing.type: Easing.OutQuad }
        NumberAnimation { target: root; property: "shakeOffset"; to: 5; duration: 50; easing.type: Easing.OutQuad }
        NumberAnimation { target: root; property: "shakeOffset"; to: 0; duration: 50; easing.type: Easing.OutQuad }
    }

    FileView { path: "/etc/pam.d/polkit-1"; watchChanges: true; printErrors: false; onLoaded: root.loadPamConfig(text()); onLoadFailed: root.fingerprintConfigured = false; onFileChanged: reload() }

    Process { id: laptopClosedProc; command: ["bash", "-c", "omarchy-hw-laptop-closed && echo closed || echo open"]; stdout: StdioCollector { id: laptopClosedOut; waitForEnd: true }; onExited: root.laptopClosed = String(laptopClosedOut.text || "").trim() === "closed" }

    SocketServer {
        id: verdictServer
        onNewConnection: {
            var socket = verdictServer.nextPendingConnection()
            socket.readyRead.connect(function() {
                var data = socket.readAll()
                var parts = data.split("\0")
                if (parts.length >= 2) {
                    var cookie = parts[0]
                    var nonce = parts[1].trim()
                    var req = pendingRequests[cookie]
                    if (req && req.nonce === nonce) {
                        req.socket = socket
                        socket.disconnected.connect(function() { if (pendingRequests[cookie] && pendingRequests[cookie].socket === socket) delete pendingRequests[cookie] })
                    } else { socket.write("DENY" + nonce + "\n"); socket.disconnectFromServer() }
                }
            })
        }
    }

    PolkitAgent { id: polkitAgent; path: "/org/omarchy/PolkitAgent"
        onAuthenticationRequestStarted: root.beginFlow()
        onIsActiveChanged: { if (isActive) root.syncFromFlow(); else if (!root.closing) root.resetSnapshot() }
        onIsRegisteredChanged: { if (isRegistered) console.log("omarchy approve-gate agent registered"); else console.warn("omarchy approve-gate agent is not registered; another agent may be running") }
    }

    Connections {
        target: polkitAgent.flow
        function onIsResponseRequiredChanged() { root.syncFromFlow(); if (!polkitAgent.flow || !polkitAgent.flow.isResponseRequired) passwordInput.text = ""; Qt.callLater(root.refocus) }
        function onInputPromptChanged() { root.syncFromFlow() }
        function onResponseVisibleChanged() { root.syncFromFlow() }
        function onSupplementaryMessageChanged() { root.syncFromFlow() }
        function onFailedChanged() { root.syncFromFlow() }
        function onAuthenticationFailed() { root.syncFromFlow(); root.triggerFailureFeedback() }
        function onAuthenticationSucceeded() { root.closing = true; closeTimer.restart() }
        function onAuthenticationRequestCancelled() { root.closing = true; closeTimer.restart() }
    }

    PanelWindow {
        id: panel
        visible: root.dialogVisible
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        WlrLayershell.namespace: "omarchy-approve-gate"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
        exclusionMode: ExclusionMode.Ignore

        Rectangle { anchors.fill: parent; color: root.scrim }
        MouseArea { anchors.fill: parent; onClicked: root.refocus() }

        BorderSurface {
            id: card
            width: Math.min(Style.space(400), parent.width - Style.gapsOut * 2)
            height: root.fieldHeight * 3 + root.contentMargin * 2
            radius: root.cornerRadius
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.topMargin: Style.space(80)
            color: root.background
            borderSpec: root.borderSpec
            padding: root.contentMargin

            MouseArea { anchors.fill: parent; onClicked: root.refocus() }

            Item { id: keyCatcher; anchors.fill: parent; focus: true
                Keys.priority: Keys.BeforeItem
                Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Escape) { root.cancelRequest(); event.accepted = true }
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { if (root.responseRequired) root.submitResponse(); event.accepted = true }
                }
            }

            Column { spacing: Style.space(12); anchors.fill: parent
                Row { spacing: Style.space(12)
                    Text { text: "\uf023"; color: root.errorFlash ? Commons.Color.polkit.textError : root.accent; font.family: root.fontFamily; font.pixelSize: Style.font.iconLarge }
                    Column { spacing: 4
                        Text { text: root.currentMessage || "Authentication Required"; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.body; font.bold: true; wrapMode: Text.Wrap; width: parent.width }
                        Text { visible: root.currentSupplementary.length > 0; text: root.currentSupplementary; color: root.foreground; opacity: 0.7; font.family: root.fontFamily; font.pixelSize: Style.font.caption; wrapMode: Text.Wrap; width: parent.width }
                    }
                }

                TextInput { id: passwordInput; visible: root.responseRequired; echoMode: TextInput.Password; placeholderText: "Password (fallback)"; Layout.fillWidth: true; height: root.fieldHeight; font.family: root.fontFamily; font.pixelSize: Style.font.iconLarge; color: root.errorFlash ? Commons.Color.polkit.textError : root.foreground; selectionColor: Util.alpha(root.accent, 0.45); selectedTextColor: root.foreground; cursorVisible: activeFocus && !root.submitted && !root.errorFlash; readOnly: root.submitted || root.errorFlash; enabled: root.dialogVisible; onAccepted: root.submitResponse(); Keys.onPressed: function(event) { if (event.key === Qt.Key_Escape) { root.cancelRequest(); event.accepted = true } } }

                Row { spacing: Style.space(12); Layout.fillWidth: true
                    WidgetButton { id: approveBtn; text: "Approve"; Layout.fillWidth: true; height: root.fieldHeight; onClicked: { var flow = polkitAgent.flow; if (flow) root.onApprove(flow.cookie) } }
                    WidgetButton { id: rejectBtn; text: "Reject"; Layout.fillWidth: true; height: root.fieldHeight; variant: "destructive"; onClicked: { var flow = polkitAgent.flow; if (flow) root.onReject(flow.cookie) } }
                }
            }
        }
    }
}
