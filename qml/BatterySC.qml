import QtQuick
import QtQuick.Layouts

// Battery status coverage (SC): the pill grows to this card when the charger
// is plugged/unplugged or the battery hits a low-level threshold.
// shell.qml owns the sizing (batteryScWidth / batteryScHeight) and the timer,
// this item only draws the content and fades in/out with `active`.
Item {
  id: root

  property bool active: false
  property int level: 0             // 0-100
  property bool charging: false
  property bool lowAlert: false     // true when shown because of a low-battery threshold
  property real timeToFull: 0       // seconds, 0 = unknown
  property real timeToEmpty: 0      // seconds, 0 = unknown
  property real energyRate: 0       // watts, 0 = unknown
  property string idleIcon: ""      // glyph used when not charging (shell's battery icon)
  property string accent: Theme.ok  // icon tile + bar color, decided by shell.qml

  property real shownLevel: 0
  readonly property int displayLevel: Math.round(shownLevel)
  readonly property string boltGlyph: String.fromCodePoint(0xf140c) // nf-md-lightning_bolt

  TextMetrics {
    id: pctMetrics
    font.family: Theme.fontFamily
    font.pixelSize: 15
    font.weight: 500
    text: "100%"
  }

  anchors.fill: parent
  visible: active

  onActiveChanged: {
    if (active) {
      shownLevel = 0
      chargeAnim.restart()
    } else {
      chargeAnim.stop()
      shimmerAnim.stop()
      shimmer.visible = false
      shownLevel = level
    }
  }

  function fmtTime(sec) {
    const m = Math.round(sec / 60)
    if (m < 1) return ""
    const h = Math.floor(m / 60)
    return h > 0 ? h + "h " + ("0" + (m % 60)).slice(-2) + "m" : m + "m"
  }

  readonly property string title: charging ? "Charging"
                                : (lowAlert ? "Low Battery" : "On Battery")

  // "1h 05m until full  ·  18.4 W", every part is optional
  readonly property string subtitle: {
    const parts = []
    if (charging) {
      const tf = fmtTime(timeToFull)
      if (tf !== "") parts.push(tf + " until full")
    } else {
      const te = fmtTime(timeToEmpty)
      if (te !== "") parts.push(te + " remaining")
    }
    if (energyRate > 0.1) parts.push(Math.round(energyRate * 10) / 10 + " W")
    return parts.join("  ·  ")
  }

  ColumnLayout {
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.leftMargin: 22
    anchors.rightMargin: 22
    anchors.verticalCenter: parent.verticalCenter
    spacing: 12

    // header: icon tile, title + details, percent
    RowLayout {
      Layout.fillWidth: true
      spacing: 11

      // soft tinted tile, the accent only tints it, so it stays quiet
      Rectangle {
        implicitWidth: 30
        implicitHeight: 30
        radius: 9
        color: Qt.alpha(root.accent, 0.16)
        Layout.alignment: Qt.AlignVCenter
        Behavior on color { ColorAnimation { duration: 200 } }

        Text {
          id: bolt
          anchors.centerIn: parent
          text: root.charging ? root.boltGlyph : root.idleIcon
          color: root.accent
          transformOrigin: Item.Center
          font { family: Theme.nerdFontFamily; pixelSize: 15 }
          Behavior on color { ColorAnimation { duration: 200 } }
        }
      }

      ColumnLayout {
        spacing: 1
        Layout.alignment: Qt.AlignVCenter
        Layout.fillWidth: true

        Text {
          text: root.title
          color: Theme.fg
          font { family: Theme.fontFamily; pixelSize: 11; weight: 600 }
        }

        Text {
          text: root.subtitle
          visible: text !== ""
          color: Theme.fg3
          elide: Text.ElideRight
          Layout.fillWidth: true
          font { family: Theme.fontFamily; pixelSize: 9; weight: 500 }
        }
      }

      Item { Layout.fillWidth: true }

      Text {
        text: root.displayLevel + "%"
        color: Theme.fg
        Layout.preferredWidth: pctMetrics.advanceWidth
        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
        horizontalAlignment: Text.AlignRight
        font { family: Theme.fontFamily; pixelSize: 15; weight: 500 }
      }
    }

    // charge bar, thin like the macOS battery HUD
    Rectangle {
      id: track
      Layout.fillWidth: true
      height: 4
      radius: 2
      color: Theme.bg3

      Rectangle {
        id: fill
        width: Math.max(parent.radius * 2, parent.width * Math.min(root.shownLevel, 100) / 100)
        height: parent.height
        radius: parent.radius
        color: root.accent
        clip: true
        Behavior on color { ColorAnimation { duration: 200 } }

        // one shimmer pass after the charge-up, clipped to the filled width
        Rectangle {
          id: shimmer
          width: 46
          height: parent.height
          radius: parent.radius
          visible: false
          opacity: 0.55
          gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 0.5; color: "#ffffff" }
            GradientStop { position: 1.0; color: "transparent" }
          }
        }
      }
    }
  }

  // bolt pops while charging, only runs while the card is visible
  SequentialAnimation {
    running: root.active && root.charging
    loops: Animation.Infinite
    ScaleAnimator { target: bolt; from: 1; to: 1.3; duration: 260; easing.type: Easing.OutBack; easing.overshoot: 2.4 }
    ScaleAnimator { target: bolt; from: 1.3; to: 1; duration: 360; easing.type: Easing.OutCubic }
    PauseAnimation { duration: 300 }
    onRunningChanged: if (!running) bolt.scale = 1
  }

  // charge-up: count the percent up and fill the bar with it
  NumberAnimation {
    id: chargeAnim
    target: root
    property: "shownLevel"
    from: 0
    to: root.level
    duration: 750
    easing.type: Easing.OutCubic
    onFinished: shimmerAnim.restart()
  }

  // shimmer sweep on the bar after the charge-up
  SequentialAnimation {
    id: shimmerAnim
    PropertyAction { target: shimmer; property: "visible"; value: true }
    XAnimator { target: shimmer; from: -shimmer.width; to: fill.width; duration: 650; easing.type: Easing.InOutSine }
    PropertyAction { target: shimmer; property: "visible"; value: false }
  }
}
