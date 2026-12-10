// BarWidget.qml - Approve Gate bar widget
import QtQuick
import qs.Ui
import qs.Commons

BarWidget {
    id: root
    moduleName: "nick.approve-gate"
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
                root.bar.run("omarchy-shell shell summon nick.approve-gate-panel")
            }
        }
    }

    Connections {
        target: root.bar.shell.serviceFor("nick.approve-gate")
        function onPendingChanged(count) { root.pendingCount = count }
    }
}
