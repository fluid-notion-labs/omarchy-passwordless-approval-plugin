// PolkitAgent.qml - Approve Gate polkit agent (service entry point)
//
// Flow (see DESIGN.md): polkitd hands us a request (flow.cookie). Quickshell starts the
// PAM session right away, which runs /usr/local/libexec/approve-gate; the gate connects
// to our socket and we answer with `COOKIE <cookie>`. The user clicks Approve/Reject and
// we send `OK <cookie>` / `DENY <cookie>`. The gate's exit code is the PAM result.
// Quickshell serialises requests, so the gate that connects always belongs to the
// current polkitAgent.flow.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Polkit
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import QtQuick.Controls as QQC
import qs.Ui

Item {
  id: root

  // Read by BarWidget.qml.
  readonly property bool requestActive: polkitAgent.isActive && !dismissed

  property string fontFamily: Style.font.menuFamily
  property color accent: Commons.Color.polkit.accent
  property color background: Commons.Color.polkit.background
  property color foreground: Commons.Color.polkit.text
  property color border: Commons.Color.polkit.border
  property color borderError: Commons.Color.polkit.borderError
  property color errorText: Commons.Color.polkit.textError
  property var borderSpec: Border.surfaceSpec("polkit", errorFlash ? "border-error" : "border", errorFlash ? borderError : border, Math.max(1, Style.space(2)), "border-alpha")
  readonly property int cornerRadius: Style.cornerRadius
  property int contentMargin: Style.spacing.panelPadding
  property int buttonHeight: Math.max(Style.space(36), Style.spacing.controlHeight)

  // Unattended requests are rejected after this long (the gate waits 70s, so we decide first).
  readonly property int decisionMs: 60000
  // Ignore clicks for this long after the gate attaches, so a click aimed at the window
  // underneath cannot land on Approve as the toast appears.
  readonly property int armMs: 600

  property bool dismissed: false
  property bool decided: false
  property bool armed: false
  property bool submitted: false
  property bool errorFlash: false
  property string currentMessage: ""
  property string currentSupplementary: ""
  property bool responseRequired: false
  property bool responseVisible: false

  // The gate connection attached to the current flow, and the cookie we told it.
  property var gate: null
  property string gateCookie: ""
  property string currentContext: ""

  readonly property string runtimeDir: String(Quickshell.env("XDG_RUNTIME_DIR") || "")
  readonly property string socketDir: runtimeDir !== "" ? runtimeDir + "/omarchy-approve" : ""
  readonly property string socketPath: socketDir !== "" ? socketDir + "/verdict.sock" : ""
  property bool socketDirReady: false

  readonly property bool dialogVisible: polkitAgent.isActive && !dismissed

  // Requests waiting behind the active one. Needs a Quickshell whose PolkitAgent has `queue`;
  // on one without it this stays empty and the list is hidden (one request at a time).
  readonly property var queued: polkitAgent.isRegistered && polkitAgent.queue ? polkitAgent.queue.values : []

  // The shell gives services no `settings` (only bar widgets get them), so read this plugin's
  // bar layout entry from the shell's bar config, e.g. { "id": "nick.approve-gate", "maxQueueRows": 6 }.
  property var shell: null
  readonly property int maxQueueRows: {
    var layout = shell && shell.barConfig && shell.barConfig.layout ? shell.barConfig.layout : {}
    for (var section in layout) {
      var entries = layout[section]
      if (!Array.isArray(entries)) continue
      for (var i = 0; i < entries.length; i++)
        if (entries[i] && entries[i].id === "nick.approve-gate" && entries[i].maxQueueRows !== undefined)
          return Math.max(1, Math.floor(Number(entries[i].maxQueueRows) || 4))
    }
    return 4
  }
  readonly property int queueRowHeight: Style.space(26)
  readonly property int queueRowSpacing: Style.space(6)
  readonly property int queuedCount: queued ? queued.length : 0
  readonly property bool canApprove: gate !== null && armed && !decided && !responseRequired
  readonly property string heading: {
    var base = singleLine(currentMessage) !== "" ? singleLine(currentMessage) : "Authentication required"
    if (currentContext !== "") return base + "\n" + currentContext
    return base
  }
  readonly property string statusText: {
    if (responseRequired) return "Approval gate unavailable. Enter your password:"
    if (decided) return "Waiting for the system..."
    if (gate === null) return "Waiting for the approval gate..."
    return ""
  }

  function singleLine(text) {
    return String(text || "").replace(/\s+/g, " ").trim()
  }

  function resetSnapshot() {
    currentMessage = ""
    currentSupplementary = ""
    responseRequired = false
    responseVisible = false
    errorFlash = false
    submitted = false
    decided = false
    armed = false
    armTimer.stop()
    decideTimer.stop()
    passwordInput.text = ""
  }

  function syncFromFlow() {
    var flow = polkitAgent.flow
    if (!flow) return
    currentMessage = String(flow.message || "")
    currentSupplementary = String(flow.supplementaryMessage || "")
    responseRequired = !!flow.isResponseRequired
    responseVisible = !!flow.responseVisible
    if (responseRequired) {
      submitted = false
      decideTimer.stop() // a person is typing a password; no approval timeout
    }
  }

  // ---- gate socket -------------------------------------------------------------

  function gateSend(conn, line) {
    if (!conn || !conn.connected) return
    conn.write(line + "\n")
    conn.flush()
  }

  // Tell the gate "no" and drop it (used whenever a flow ends without our verdict).
  function releaseGate() {
    var g = gate
    gate = null
    if (g && g.connected) {
      gateSend(g, "DENY " + (gateCookie !== "" ? gateCookie : "-"))
      g.connected = false
    }
    gateCookie = ""
  }

  function onGateConnected(conn) {
    var flow = polkitAgent.flow
    var cookie = flow ? String(flow.cookie || "") : ""
    if (!requestActive || !flow || gate !== null || decided || cookie === "" || /\s/.test(cookie)) {
      gateSend(conn, "DENY -")
      conn.connected = false
      return
    }
    gate = conn
    gateCookie = cookie
    gateSend(conn, "COOKIE " + cookie)
    armTimer.restart()
  }

  function onGateGone(conn) {
    if (conn !== gate) return
    gate = null
    gateCookie = ""
    armed = false
    armTimer.stop()
  }

  // ---- decisions ---------------------------------------------------------------

  function approve() {
    var flow = polkitAgent.flow
    if (!canApprove || !flow) return
    // The cookie we told the gate must still be this flow's cookie.
    if (String(flow.cookie || "") !== gateCookie) { reject(); return }
    decided = true
    decideTimer.stop()
    gateSend(gate, "OK " + gateCookie)
    // No flow.submit(): the gate exits 0, PAM succeeds, and the flow reports success.
  }

  function reject() {
    approveAllMode = false
    var flow = polkitAgent.flow
    decideTimer.stop()
    decided = true
    releaseGate()
    if (polkitAgent.isActive) dismissed = true
    resetSnapshot()
    if (flow) flow.cancelAuthenticationRequest()
  }

  // While true, every request that becomes approvable is approved at once (set by Approve All,
  // cleared when the toast closes or on any reject).
  property bool approveAllMode: false
  onCanApproveChanged: if (canApprove && approveAllMode) approve()
  onDialogVisibleChanged: if (!dialogVisible) approveAllMode = false

  function approveAll() {
    if (!canApprove) return
    approveAllMode = true
    approve()
  }

  function rejectAll() {
    approveAllMode = false
    // Deny the queued ones first; rejecting the active one promotes the next queued request.
    var q = root.queued.slice ? root.queued.slice() : Array.from(root.queued)
    for (var i = 0; i < q.length; i++) {
      if (q[i] && typeof q[i].deny === "function") q[i].deny()
    }
    reject()
  }

  function dismissPolkit() {
    releaseGate()
    dismissed = true
    resetSnapshot()
  }

  FileView { id: ctxView; blockLoading: true }
  Process {
    id: ctxRemoveProc
    command: ["rm", "-f", root.socketDir + "/context-newest"]
  }

  function beginFlow() {
    releaseGate() // a gate left over from the previous request must never carry over
    dismissed = false
    decided = false
    armed = false
    submitted = false
    // Read context written by pkexec-context wrapper
    var ctx = ""
    if (socketDir !== "") {
      ctxView.path = ""
      ctxView.path = socketDir + "/context-newest"
      try { ctx = String(ctxView.text()).trim() } catch (e) {}
    }
    currentContext = ctx
    if (ctx !== "") ctxRemoveProc.running = true
    syncFromFlow()
    if (!responseRequired) decideTimer.restart()
    Qt.callLater(refocus)
  }

  function refocus() {
    if (!dialogVisible) return
    if (responseRequired) passwordInput.forceActiveFocus()
    else keyCatcher.forceActiveFocus()
  }

  function submitResponse() {
    var flow = polkitAgent.flow
    if (!flow || !flow.isResponseRequired) return
    submitted = true
    errorFlash = false
    flow.submit(passwordInput.text)
    passwordInput.text = ""
  }

  function triggerFailureFeedback() {
    submitted = false
    errorFlash = true
    passwordInput.text = ""
    errorTimer.restart()
    Qt.callLater(refocus)
  }

  // ---- plumbing ----------------------------------------------------------------

  Timer { id: armTimer; interval: root.armMs; repeat: false; onTriggered: root.armed = true }
  Timer { id: decideTimer; interval: root.decisionMs; repeat: false; onTriggered: if (!root.decided) root.reject() }
  Timer { id: errorTimer; interval: 1200; repeat: false; onTriggered: root.errorFlash = false }

  // 0700 directory: only our user can reach the socket (the gate also checks this).
  Process {
    id: mkdirProc
    command: ["install", "-d", "-m", "700", root.socketDir]
    onExited: function(exitCode) { root.socketDirReady = exitCode === 0 }
  }
  Component.onCompleted: { if (root.socketDir !== "") mkdirProc.running = true }

  SocketServer {
    id: server
    active: root.socketDirReady
    path: root.socketPath
    handler: Socket {
      id: conn
      parser: SplitParser {
        splitMarker: "\n"
        // The gate never sends anything; ignore (and note) whatever arrives.
        onRead: function(line) { console.warn("approve-gate: unexpected data from gate ignored") }
      }
      onConnectionStateChanged: {
        if (connected) root.onGateConnected(conn)
        else root.onGateGone(conn)
      }
    }
  }

  PolkitAgent {
    id: polkitAgent
    path: "/org/omarchy/ApproveGateAgent"

    onAuthenticationRequestStarted: root.beginFlow()
    onIsActiveChanged: {
      if (isActive) {
        root.syncFromFlow()
      } else {
        root.releaseGate()
        root.dismissed = false
        root.resetSnapshot()
      }
    }
    onIsRegisteredChanged: {
      if (isRegistered) console.log("omarchy approve-gate agent registered")
      else console.warn("omarchy approve-gate agent is not registered; another polkit agent (omarchy.polkit?) may be running")
    }
  }

  Connections {
    target: polkitAgent.flow

    function onIsResponseRequiredChanged() {
      root.syncFromFlow()
      if (!polkitAgent.flow || !polkitAgent.flow.isResponseRequired) passwordInput.text = ""
      Qt.callLater(root.refocus)
    }
    function onInputPromptChanged() { root.syncFromFlow() }
    function onResponseVisibleChanged() { root.syncFromFlow() }
    function onSupplementaryMessageChanged() { root.syncFromFlow() }
    function onFailedChanged() { root.syncFromFlow() }
    function onAuthenticationFailed() { root.syncFromFlow(); root.triggerFailureFeedback() }
    function onAuthenticationSucceeded() { root.dismissPolkit() }
    function onAuthenticationRequestCancelled() { root.dismissPolkit() }
  }

  // ---- UI: a compact toast under the bar --------------------------------------------

      PanelWindow {
    id: panel
    visible: root.dialogVisible
    anchors { top: true }
    margins { top: Style.space(56) }
    implicitWidth: card.width
    implicitHeight: card.height
    color: "transparent"
    WlrLayershell.namespace: "omarchy-approve-gate"
    WlrLayershell.layer: WlrLayer.Overlay
    // Never Exclusive unless a password is being typed: a stray keypress meant for another
    // window must not be able to approve anything. (Approve is click-only anyway.)
    WlrLayershell.keyboardFocus: root.responseRequired ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore

    BorderSurface {
      id: card
      width: Style.space(420)
      height: col.implicitHeight + card.contentTopInset + card.contentBottomInset
      radius: root.cornerRadius
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) { root.rejectAll(); event.accepted = true }
        }
      }

      Column {
        id: col
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: card.contentTopInset
        anchors.leftMargin: card.contentLeftInset
        anchors.rightMargin: card.contentRightInset
        spacing: Style.space(10)

        Row {
          spacing: Style.space(12)

          Text {
            text: ""
            color: root.errorFlash ? root.errorText : root.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.iconLarge
          }

          Column {
            width: col.width - Style.space(38)
            spacing: Style.space(4)

            Text {
              width: parent.width
              text: root.heading
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }
            Text {
              width: parent.width
              visible: root.currentSupplementary.length > 0
              text: root.currentSupplementary
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              color: root.foreground
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
            Text {
              width: parent.width
              visible: root.statusText !== ""
              text: root.statusText
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              color: root.foreground
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }

        // Fallback only: shown when PAM falls through to a password (gate not installed, etc.).
        TextInput {
          id: passwordInput
          width: col.width
          height: root.buttonHeight
          visible: root.responseRequired
          verticalAlignment: TextInput.AlignVCenter
          activeFocusOnPress: true
          clip: true
          font.family: root.fontFamily
          font.pixelSize: Style.font.iconLarge
          echoMode: root.responseVisible ? TextInput.Normal : TextInput.Password
          passwordCharacter: "•"
          color: root.errorFlash ? root.errorText : root.foreground
          readOnly: root.submitted || root.errorFlash
          enabled: root.dialogVisible
          onAccepted: root.submitResponse()
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) { root.rejectAll(); event.accepted = true }
          }
        }

        // All requests (active + queued) in a single list
        Column {
          id: requestList
          width: col.width
          spacing: Style.space(6)
          visible: !root.responseRequired

          // Unified model: active request (index 0) + queued requests
          property var allRequests: (polkitAgent.isActive ? [{isActive: true, flow: polkitAgent.flow}] : []).concat(root.queued)

          ListView {
            id: requestView
            width: requestList.width
            height: Math.min(contentHeight, root.maxQueueRows * root.queueRowHeight + (root.maxQueueRows - 1) * root.queueRowSpacing)
            clip: true
            spacing: root.queueRowSpacing
            model: requestList.allRequests
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            QQC.ScrollBar.vertical: QQC.ScrollBar {
              policy: requestView.contentHeight > requestView.height ? QQC.ScrollBar.AlwaysOn : QQC.ScrollBar.AlwaysOff
            }

            delegate: Row {
              id: requestRow
              required property var modelData
              width: requestView.width - Style.space(12)
              height: root.queueRowHeight
              spacing: Style.space(8)
              property bool isActive: modelData.isActive === true

              Text {
                id: msgText
                width: requestRow.width - (isActive ? (approveBtn.width + denyBtn.width + requestRow.spacing * 2) : denyBtn.width - requestRow.spacing)
                anchors.verticalCenter: parent.verticalCenter
                text: root.singleLine(modelData.flow ? modelData.flow.message : modelData.message) !== "" ? root.singleLine(modelData.flow ? modelData.flow.message : modelData.message) : "Authentication required"
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: isActive
              }

              // Active request: Approve / Reject
              Rectangle {
                id: approveBtn
                visible: requestRow.isActive
                width: Style.space(80)
                height: root.queueRowHeight
                radius: root.cornerRadius
                color: root.accent
                opacity: root.canApprove ? 1.0 : 0.35
                Text {
                  anchors.centerIn: parent
                  text: "Approve"
                  color: root.background
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                MouseArea {
                  anchors.fill: parent
                  enabled: root.canApprove
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.approve()
                }
              }

              Rectangle {
                id: denyBtn
                width: Style.space(64)
                height: root.queueRowHeight
                radius: root.cornerRadius
                color: "transparent"
                border.width: 1
                border.color: root.errorText
                Text {
                  anchors.centerIn: parent
                  text: requestRow.isActive ? "Reject" : "Deny"
                  color: root.errorText
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: requestRow.isActive ? root.reject() : modelData.deny()
                }
              }

              // Queued request: Approve button (only if we can add it to C++)
              // Currently only Deny is exposed on QueuedAuthRequest
              // Rectangle {
              //   id: approveQueuedBtn
              //   visible: !requestRow.isActive
              //   width: Style.space(64)
              //   height: root.queueRowHeight
              //   radius: root.cornerRadius
              //   color: root.accent
              //   opacity: 0.85
              //   Text {
              //     anchors.centerIn: parent
              //     text: "Approve"
              //     color: root.background
              //     font.family: root.fontFamily
              //     font.pixelSize: Style.font.caption
              //   }
              //   MouseArea {
              //     anchors.fill: parent
              //     cursorShape: Qt.PointingHandCursor
              //     onClicked: modelData.approve()
              //   }
              // }
            }
          }
        }

        // Approve All / Reject All buttons (only when queue has items)
        Row {
          id: allButtons
          spacing: Style.space(10)
          visible: !root.responseRequired && root.queuedCount > 0

          Rectangle {
            id: approveAllBtn
            width: (col.width - allButtons.spacing) / 2
            height: root.buttonHeight
            radius: root.cornerRadius
            color: root.accent
            opacity: root.canApprove ? 1.0 : 0.35
            Text {
              anchors.centerIn: parent
              text: "Approve All"
              color: root.background
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }
            MouseArea {
              anchors.fill: parent
              enabled: root.canApprove
              cursorShape: Qt.PointingHandCursor
              onClicked: root.approveAll()
            }
          }

          Rectangle {
            id: rejectAllBtn
            width: (col.width - allButtons.spacing) / 2
            height: root.buttonHeight
            radius: root.cornerRadius
            color: "transparent"
            border.width: 1
            border.color: root.errorText
            Text {
              anchors.centerIn: parent
              text: "Reject All"
              color: root.errorText
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.rejectAll()
            }
          }
        }
      }
    }
  }
}
