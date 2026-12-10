// BarWidget.qml - padlock shown while a privileged request awaits approval.
// Display only: the approval itself happens in the toast.
import QtQuick
import qs.Ui
import qs.Commons

BarWidget {
  id: root
  moduleName: "nick.approve-gate"

  // Own-service lookup, same pattern as omarchy.media. Null-safe: if the host does not
  // hand us the service, the widget simply stays hidden.
  readonly property var approveService: bar?.shell?.firstPartyServiceFor("nick.approve-gate")
  readonly property bool pending: !!approveService && !!approveService.requestActive

  visible: pending
  implicitWidth: pending ? glyph.implicitWidth + Style.space(14) : 0
  implicitHeight: barSize

  Text {
    id: glyph
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: "\uf023"
    color: root.bar.barForeground
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.body
  }
}
