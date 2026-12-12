import Quickshell
import Quickshell.Hyprland
import QtQuick
import QtQuick.Layouts

RowLayout {
  Layout.fillWidth: false
  spacing: 4 * Config.paddingScale
 
  Repeater {
    // Show workspaces dynamically, ignore maxWorkspaces if active workspaces are more than maxWorkspaces 
    model: Math.max(Config.maxWorkspaces, Hyprland.workspaces.values.reduce((max, w) => Math.max(max, w.id), 0))

    delegate: Rectangle {
      id: wsButton

      required property int index
      property var ws: Hyprland.workspaces.values.find(w => w.id === index + 1)
      property bool isActive: Hyprland.focusedWorkspace?.id === (index + 1)
      property string activeBg: Theme.wsActiveBg
      property string inactiveBg: Theme.wsInactiveBg

      Layout.preferredWidth: 17.5 * Config.pillScale
      Layout.preferredHeight: Layout.preferredWidth
      radius: 8 * Config.pillScale
      color: isActive ? activeBg : (ws ? inactiveBg : Theme.transparent)

      // animate color transition on workspace switch
      Behavior on color { ColorAnimation { duration: 120 } }

      Text {
        anchors.centerIn: parent
        text: wsButton.index + 1
        color: wsButton.isActive ? Theme.white : Theme.wsInactiveFg
        font {
          family: Theme.fontFamily
          pixelSize: 10 * Config.pillScale
          weight: 400
        }
      }

      // clickable text buttons
      MouseArea {
        anchors.fill: parent
        onClicked: Hyprland.dispatch("hl.dsp.focus({ workspace = " + (wsButton.index + 1 + "})"))
        cursorShape: Qt.PointingHandCursor
      }
    }
  }
}
