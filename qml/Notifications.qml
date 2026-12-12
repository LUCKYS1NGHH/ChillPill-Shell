import QtQuick
import QtQuick.Layouts

RowLayout {
  Layout.alignment: Qt.AlignVCenter

  Text {
    text: "\uf0f3"
    font { family: Config.nerdFontFamily; pixelSize: 11 * box.dpi }
    color: notificationModule.notifications.length > 0 ? Theme.notifFg : Theme.netFgOff
  }

  Text {
    text: notificationModule.notifications.length
    font { family: Config.textFontFamily; pixelSize: 11 * box.dpi }
    color: Theme.fg
  }

}
