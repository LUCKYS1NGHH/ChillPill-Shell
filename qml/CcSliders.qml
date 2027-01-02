import QtQuick
import QtQuick.Layouts

Column {
  id: sliderColumnRoot
  spacing: 5

  // exposed properties
  property real sliderHeight: 4
  property real sliderRadius: 4
  property string sliderColor: Theme.sliderBg
  property real sliderHitSlop: 8

  property string volIcon: ""
  property bool volMuted: false
  property real volPercent: 0   // 0-100
  property real volMax: 100
  // where 100% sits on the volume track; 1 means there is no boost range
  readonly property real volMark: volMax > 100 ? 100 / volMax : 1

  property string brightnessIcon: ""
  property real brightnessPercent: 0  // 0-1

  signal volumeChangeRequested(real fraction)
  signal brightnessChangeRequested(real fraction)

  Timer { id: brightnessThrottle; interval: 80; repeat: false }

  // volume
  RowLayout {
    width: parent.width
    spacing: 14

    Text {
      id: volIconText
      text: volIcon
      color: volMuted ? Theme.mutedFgSlider : Theme.fg
      font.family: Theme.nerdFontFamily
      font.pixelSize: 13
      Layout.preferredWidth: 16
      horizontalAlignment: Text.AlignHCenter
      Behavior on color { ColorAnimation { duration: 100 } }

      onTextChanged: volPulse.restart()
      scale: 1.0
      SequentialAnimation {
          id: volPulse
          NumberAnimation { target: volIconText; property: "scale"; to: 1.15; duration: 60 }
          NumberAnimation { target: volIconText; property: "scale"; to: 1.0; duration: 100 }
      }
    }

    Rectangle {
      Layout.fillWidth: true
      height: sliderColumnRoot.sliderHeight
      radius: sliderColumnRoot.sliderRadius
      color: Theme.bg5

      // faint tint so the boost range is visible before you use it
      Rectangle {
        visible: sliderColumnRoot.volMark < 1
        x: parent.width * sliderColumnRoot.volMark
        width: parent.width - x
        height: parent.height
        radius: sliderColumnRoot.sliderRadius
        color: Qt.alpha(Theme.warnMed, 0.3)
      }

      Rectangle {
        id: volFill
        width: parent.width * Math.min(volPercent / volMax, 1.0)
        height: parent.height
        radius: sliderColumnRoot.sliderRadius
        color: sliderColumnRoot.sliderColor
        Behavior on width {
          SpringAnimation {
            spring: 15.5
            damping: 1.8
            epsilon: 0.40
          }
        }
      }

      // boosted part of the fill; it tracks volFill, so it animates along with it
      Rectangle {
        visible: width > 0
        x: parent.width * sliderColumnRoot.volMark
        width: Math.max(0, volFill.width - x)
        height: parent.height
        radius: sliderColumnRoot.sliderRadius
        color: volMuted ? sliderColumnRoot.sliderColor : Theme.warnMed
      }

      // separator at 100%
      Rectangle {
        visible: sliderColumnRoot.volMark < 1
        x: parent.width * sliderColumnRoot.volMark - width / 2
        anchors.verticalCenter: parent.verticalCenter
        width: 2
        height: parent.height
        radius: 1
        color: Theme.fg
        opacity: 0.35
      }

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true 
        cursorShape: Qt.PointingHandCursor
        anchors.topMargin: -sliderColumnRoot.sliderHitSlop
        anchors.bottomMargin: -sliderColumnRoot.sliderHitSlop
        onClicked: (mouse) => {
          volumeChangeRequested(Math.max(0, Math.min(1, mouse.x / width)))
        }
        onPositionChanged: (mouse) => {
          if (pressed)
            volumeChangeRequested(Math.max(0, Math.min(1, mouse.x / width)))
        }
      }
    }

    Text {
      id: volVal
      text: volMuted ? "muted" : Math.round(volPercent) + "%"
      color: Theme.fg
      font.family: Theme.fontFamily
      font.pixelSize: 10
      Layout.preferredWidth: 35 // Standardize uniform widths across both slider labels
      horizontalAlignment: Text.AlignLeft
      onTextChanged: valPulse.restart()
      SequentialAnimation {
        id: valPulse
        NumberAnimation { target: volVal; property: "scale"; to: 0.9; duration: 60; easing.type: Easing.OutQuad }
        NumberAnimation { target: volVal; property: "scale"; to: 1.0; duration: 120; easing.type: Easing.OutQuad }
      }
    }
  }

  // brightness
  RowLayout {
    width: parent.width
    spacing: 14

    Text {
      id: blIcon
      text: brightnessIcon
      color: Theme.fg
      font.family: Theme.nerdFontFamily
      font.pixelSize: 13
      Layout.preferredWidth: 16 // Force matching bounding box for the icons
      horizontalAlignment: Text.AlignHCenter

      onTextChanged: blPulse.restart()
      scale: 1.0
      SequentialAnimation {
          id: blPulse
          NumberAnimation { target: blIcon; property: "scale"; to: 1.15; duration: 60 }
          NumberAnimation { target: blIcon; property: "scale"; to: 1.0; duration: 100 }
      }
    }

    Rectangle {
      Layout.fillWidth: true
      height: sliderColumnRoot.sliderHeight
      radius: sliderColumnRoot.sliderRadius
      color: Theme.bg5

      Rectangle {
        width: parent.width * brightnessPercent
        height: parent.height
        radius: sliderColumnRoot.sliderRadius
        color: sliderColumnRoot.sliderColor
        Behavior on width {
          SpringAnimation {
            spring: 15.5
            damping: 1.8
            epsilon: 0.40
          }
        }
      }

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true 
        cursorShape: Qt.PointingHandCursor
        anchors.topMargin: -sliderColumnRoot.sliderHitSlop
        anchors.bottomMargin: -sliderColumnRoot.sliderHitSlop
        onClicked: (mouse) => {
          brightnessChangeRequested(Math.max(0, Math.min(1, mouse.x / width)))
        }
        onPositionChanged: (mouse) => {
          if (pressed && !brightnessThrottle.running) {
            brightnessChangeRequested(Math.max(0, Math.min(1, mouse.x / width)))
            brightnessThrottle.start()
          }
        }
      }
    }

    Text {
      id: btVal
      text: Math.round(brightnessPercent * 100) + "%"
      color: Theme.fg
      font.family: Theme.fontFamily
      font.pixelSize: 10
      Layout.preferredWidth: 35
      horizontalAlignment: Text.AlignLeft
      onTextChanged: btPulse.restart()
      SequentialAnimation {
          id: btPulse
          NumberAnimation { target: btVal; property: "scale"; to: 0.9; duration: 60; easing.type: Easing.OutQuad }
          NumberAnimation { target: btVal; property: "scale"; to: 1.0; duration: 120; easing.type: Easing.OutQuad }
      }
    }
  }
}
