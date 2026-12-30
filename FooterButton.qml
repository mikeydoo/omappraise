import QtQuick
import qs.Commons
import qs.Commons as Commons

// A flat text button for the panel's footer.
Rectangle {
  id: button

  property string label: ""
  property bool highlighted: false
  property real textScale: 1.3
  signal activated()

  implicitWidth: text.implicitWidth + Style.spacing.controlPaddingX * 2
  implicitHeight: Style.spacing.controlHeight
  radius: Math.min(4, Style.cornerRadius)
  color: !enabled ? "transparent"
    : tap.pressed ? Style.pressedFill
    : hover.hovered ? Style.hoverFill
    : highlighted ? Util.alpha(Commons.Color.accent, 0.22)
    : "transparent"
  border.width: highlighted && enabled ? 1 : 0
  border.color: Commons.Color.accent
  opacity: enabled ? 1 : 0.4

  Text {
    id: text
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: button.label
    color: button.highlighted && button.enabled ? Commons.Color.accent : Commons.Color.popups.text
    font.family: Style.font.menuFamily
    font.pixelSize: Math.round(Style.font.body * button.textScale)
    font.bold: true
  }
  HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
  TapHandler { id: tap; enabled: button.enabled; onTapped: button.activated() }
}
