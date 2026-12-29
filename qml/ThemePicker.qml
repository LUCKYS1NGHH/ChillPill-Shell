import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

// theme picker pill state. a darker inset panel inside the pill frame (same language as
// the wallpaper switcher and spotlight): header (title + status, reset), then the
// preset list on the left and a live miniature of the highlighted preset on the right,
// with the key hints under it.
// selection is a single pill that slides between rows (spotlight style), the list scrolls with it.
// keys: up/down or j/k move (wraps), home/end jump, enter/space apply, 1-9 apply directly,
//       r reset, esc close

Item {
  id: root
  // the host adds a 10px frame on every side (box = implicit size + 20)
  implicitWidth: 400
  implicitHeight: 270

  // darker panel inside the lighter pill frame
  Rectangle {
    anchors.fill: parent
    radius: 22
    color: Theme.bgD
  }

  signal closeRequested()
  signal applyRequested(string name)

  readonly property int count: Theme.themeNames.length
  readonly property real rowH: 29
  readonly property real pad: 6          // edge margin on every side
  readonly property real listWidth: 190  // the preview pane takes the rest
  // selection is tracked by theme NAME, so a rescan / reorder of the list can never
  // make enter or a click apply a different theme than the one highlighted
  property string currentName: ""
  readonly property int current: {
    const i = Theme.themeNames.indexOf(currentName)
    return i < 0 ? 0 : i
  }
  property bool userMoved: false
  property bool applying: false   // one apply per open: ignores key repeat / double click
  property bool kbLock: false     // true while keyboard scrolling, hover must not steal selection

  // staged reveal: header -> list -> hint
  property real reveal: 0
  Behavior on reveal { NumberAnimation { duration: 460; easing.type: Easing.OutCubic } }
  function stage(i) { return Math.max(0, Math.min(1, reveal * 1.5 - i * 0.2)) }

  readonly property string statusLine: count === 0 ? ""
    : (Theme.activeTheme ? Theme.activeTheme : "default") + " \u2022 " + count + (count === 1 ? " preset" : " presets")

  function activeIndex() {
    const i = Theme.themeNames.indexOf(Theme.activeTheme)
    return i < 0 ? 0 : i
  }

  // smooth scroll so the row is fully in view (rows are uniform, so y is just index * step)
  function scrollTo(i) {
    const step = rowH + list.spacing
    const y = i * step
    let target = list.contentY
    if (y < list.contentY) target = y
    else if (y + rowH > list.contentY + list.height) target = y + rowH - list.height
    target = Math.max(0, Math.min(target, list.contentHeight - list.height))
    if (Math.abs(target - list.contentY) < 1) return
    scrollAnim.to = target
    scrollAnim.restart()
  }
  // up/down: wraps around like spotlight
  function step(d) {
    if (count === 0) return
    if (applying) return
    userMoved = true
    kbLock = true
    kbLockTimer.restart()
    currentName = Theme.themeNames[(current + d + count) % count]
    scrollTo(current)
  }
  function jumpTo(i) {
    if (count === 0) return
    if (applying) return
    userMoved = true
    kbLock = true
    kbLockTimer.restart()
    currentName = Theme.themeNames[Math.max(0, Math.min(count - 1, i))]
    scrollTo(current)
  }
  function applyName(name) {
    if (applying) return
    applying = true
    applyRequested(name)
    closeTimer.restart()          // close a tick later so the apply is never torn down mid-flight
  }
  function applyAt(i) {
    if (i < 0 || i >= count) return
    applyName(Theme.themeNames[i])
  }
  function resetTheme() { applyName("") }

  Timer { id: closeTimer; interval: 60; onTriggered: { root.closeRequested(); root.applying = false } }
  Timer { id: kbLockTimer; interval: 320; onTriggered: root.kbLock = false }

  // fresh scan every open, so presets dropped into the dir show up without a restart
  Component.onCompleted: {
    Theme.scanThemes()
    currentName = Theme.activeTheme
    reveal = 1
    Qt.callLater(() => { root.forceActiveFocus(); root.scrollTo(root.current) })
  }

  // scan is async: once the list lands, start on the active theme (unless you already moved)
  Connections {
    target: Theme
    function onThemeNamesChanged() {
      if (!root.userMoved) { root.currentName = Theme.activeTheme; Qt.callLater(() => root.scrollTo(root.current)) }
    }
  }

  focus: true
  Keys.enabled: true
  property bool pendingG: false
  Keys.onPressed: (e) => {
    const k = e.key
    e.accepted = true
    if (k !== Qt.Key_G && pendingG) { pendingG = false; gSeqTimer.stop() }
    if (k === Qt.Key_Escape) closeRequested()
    else if (k === Qt.Key_Up   || k === Qt.Key_K) step(-1)
    else if (k === Qt.Key_Down || k === Qt.Key_J) step(1)
    else if (k === Qt.Key_Home) jumpTo(0)
    else if (k === Qt.Key_End) jumpTo(count - 1)
    else if (k === Qt.Key_G && (e.modifiers & Qt.ShiftModifier)) jumpTo(count - 1)
    else if (k === Qt.Key_G && pendingG) { jumpTo(0); pendingG = false; gSeqTimer.stop() }
    else if (k === Qt.Key_G) { pendingG = true; gSeqTimer.restart() }
    else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) applyAt(current)
    else if (k === Qt.Key_R) resetTheme()
    else if (k >= Qt.Key_1 && k <= Qt.Key_9) applyAt(k - Qt.Key_1)
    else e.accepted = false
  }

  Timer {
    id: gSeqTimer
    interval: 600
    onTriggered: root.pendingG = false
  }

  // ---------------------------------------------------------------------------
  // preview of the highlighted preset: its palette is read from the preset json,
  // the miniature below is painted in those colors (the active theme stays the UI)
  // ---------------------------------------------------------------------------
  property var sel: ({})
  readonly property color pvBg: sel.bg || Theme.bg
  readonly property color pvBgD: sel.bgD || Theme.bgD
  readonly property color pvBg1: sel.bg1 || Theme.bg1
  readonly property color pvBg2: sel.bg2 || Theme.bg2
  readonly property color pvBg3: sel.bg3 || Theme.bg3
  readonly property color pvBg4: sel.bg4 || Theme.bg4
  readonly property color pvFg: sel.fg || Theme.fg
  readonly property color pvFg4: sel.fg4 || Theme.fg4
  readonly property color pvAccent: sel.accent || Theme.accent
  readonly property color pvBorder: sel.borderBg3 || Theme.borderBg3
  readonly property color pvOk: sel.okShell || Theme.okShell
  readonly property color pvNet: sel.netFg || Theme.netFg
  readonly property color pvWs: sel.wsActiveBg || Theme.wsActiveBg
  readonly property color pvDanger: sel.deleting || Theme.deleting
  readonly property bool selIsActive: Theme.activeTheme === currentName

  FileView {
    id: selView
    path: Theme.themeDir + "/" + root.currentName + ".json"
    preload: true
    onLoaded: root.parseSel()
    onFileChanged: root.parseSel()
  }
  function parseSel() {
    let o = {}
    try { o = JSON.parse(selView.text()) } catch (e) { o = {} }
    root.sel = o
  }

  // key cap + label, used by the hints under the preview pane
  component KeyHint: Row {
    id: kh
    property string keyText: ""
    property string label: ""
    spacing: 4

    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      width: capText.implicitWidth + 8
      height: 14
      radius: 5
      color: Theme.bg1
      border.color: Theme.borderBg3
      border.width: 1
      Text {
        id: capText
        anchors.centerIn: parent
        text: kh.keyText
        color: Theme.fg3
        font { family: Theme.fontFamily; pixelSize: 9 }
      }
    }
    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: kh.label
      color: Theme.fg5
      font { family: Theme.fontFamily; pixelSize: 9 }
    }
  }

  // header button: flat until hovered
  component HeaderButton: Rectangle {
    id: hb
    property string glyph: ""
    property color tone: Theme.fg4
    property color toneHover: Theme.fg
    signal clicked

    implicitWidth: 28
    implicitHeight: 28
    radius: height / 2
    color: ma.containsMouse ? Theme.bg1 : "transparent"
    scale: ma.pressed ? 0.92 : 1

    Behavior on color { ColorAnimation { duration: 120 } }
    Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

    Text {
      anchors.centerIn: parent
      text: hb.glyph
      color: ma.containsMouse ? hb.toneHover : hb.tone
      font { family: Theme.nerdFontFamily; pixelSize: 12 }
      Behavior on color { ColorAnimation { duration: 120 } }
    }

    MouseArea {
      id: ma
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: hb.clicked()
    }
  }

  // ---------------------------------------------------------------------------
  // layout: header, then list (left) + preview pane with hints under it (right)
  // ---------------------------------------------------------------------------
  ColumnLayout {
    id: content
    anchors.fill: parent
    anchors.margins: root.pad
    spacing: 6

    // header: back | title + status | reset
    RowLayout {
      Layout.fillWidth: true
      Layout.preferredHeight: 34
      Layout.leftMargin: 2
      spacing: 8
      opacity: root.stage(0)
      transform: Translate { y: (1 - root.stage(0)) * 8 } 

      Column {
        Layout.fillWidth: true
        Layout.leftMargin: 7
        spacing: 2

        Text {
          text: "Themes"
          color: Theme.fg
          font { family: Theme.fontFamily; pixelSize: 14 }
        }
        Text {
          width: parent.width
          visible: text.length > 0
          text: root.statusLine
          color: Theme.fg4
          elide: Text.ElideRight
          font { family: Theme.fontFamily; pixelSize: 10 }
        }
      }

      HeaderButton {
        glyph: "\uf0e2" // nf-fa-rotate_left (reset to default)
        onClicked: root.resetTheme()
      }
    }

    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.minimumHeight: 0
      spacing: 8

      // ---- preset list ----------------------------------------------------
      ListView {
        id: list
        Layout.preferredWidth: root.listWidth
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        visible: root.count > 0
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        model: Theme.themeNames
        currentIndex: root.current
        highlightFollowsCurrentItem: false
        opacity: root.stage(1)
        transform: Translate { y: (1 - root.stage(1)) * 8 }

        onMovementStarted: scrollAnim.stop()

        NumberAnimation {
          id: scrollAnim
          target: list
          property: "contentY"
          duration: 220
          easing.type: Easing.OutExpo
        }

        // sliding selection pill with a slight overshoot (same feel as spotlight);
        // no slide-in while the panel is still revealing
        highlight: Rectangle {
          x: 0
          y: list.currentItem ? list.currentItem.y : 0
          width: list.width
          height: root.rowH
          radius: 10
          color: Theme.bg1
          opacity: list.currentItem ? 1 : 0
          Behavior on y {
            enabled: root.reveal >= 1
            NumberAnimation { duration: 220; easing.type: Easing.OutBack; easing.overshoot: 1.1 }
          }
        }

        delegate: Rectangle {
          id: row
          required property int index
          required property string modelData

          readonly property bool selected: root.current === index
          readonly property bool isActive: Theme.activeTheme === modelData
          property var d: ({})
          readonly property color pvBg: d.bg || Theme.bg
          readonly property color pvFg: d.fg || Theme.fg
          readonly property color pvAccent: d.accent || Theme.accent

          width: list.width
          height: root.rowH
          radius: 10
          color: "transparent"            // the sliding pill does the highlighting
          scale: rowMa.pressed ? 0.985 : 1
          Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

          FileView {
            id: presetView
            path: Theme.themeDir + "/" + row.modelData + ".json"
            preload: true
            onLoaded: row.refresh()
            onFileChanged: row.refresh()
          }
          function refresh() {
            let o = {}
            try { o = JSON.parse(presetView.text()) } catch (e) { o = {} }
            row.d = o
          }
          Component.onCompleted: refresh()

          // mini "desktop" icon painted in the preset's own colors
          Rectangle {
            id: preview
            width: 24
            height: 20
            radius: 6
            anchors.left: parent.left
            anchors.leftMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            color: row.pvBg
            border.width: 1
            border.color: Qt.rgba(row.pvFg.r, row.pvFg.g, row.pvFg.b, 0.18)
            scale: row.selected ? 1.05 : 1
            Behavior on scale { NumberAnimation { duration: 250; easing.type: Easing.OutBack; easing.overshoot: 1.6 } }

            Rectangle {   // accent pill
              id: pvBar
              x: 4; y: 3
              width: 6; height: 3
              radius: height / 2
              color: row.pvAccent
            }
            Rectangle {   // text line 1
              id: pvLine1
              anchors.left: parent.left
              anchors.leftMargin: 4
              anchors.top: pvBar.bottom
              anchors.topMargin: 3
              width: 10; height: 2
              radius: height / 2
              color: row.pvFg; opacity: 0.6
            }
            Rectangle {   // text line 2
              anchors.left: pvLine1.left
              anchors.top: pvLine1.bottom
              anchors.topMargin: 2
              width: 7; height: 2
              radius: height / 2
              color: row.pvFg; opacity: 0.3
            }
            Rectangle {   // accent dot
              width: 4; height: width
              radius: width / 2
              anchors.right: parent.right
              anchors.rightMargin: 3
              anchors.bottom: parent.bottom
              anchors.bottomMargin: 3
              color: row.pvAccent
            }
          }

          // applied marker
          Text {
            id: rowState
            visible: row.isActive
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: "\uf00c" // nf-fa-check
            color: Theme.accent
            font { family: Theme.nerdFontFamily; pixelSize: 11 }
          }

          Text {
            anchors.left: preview.right
            anchors.leftMargin: 9 + (row.selected ? 2 : 0)   // nudge selected text right a touch
            anchors.right: row.isActive ? rowState.left : parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            text: row.d.name || row.modelData
            color: row.selected || row.isActive ? Theme.fg : Theme.fg4
            elide: Text.ElideRight
            font { family: Theme.fontFamily; pixelSize: 12; weight: row.isActive ? 500 : 400 }
            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on anchors.leftMargin { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
          }

          MouseArea {
            id: rowMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            // hover moves the selection pill, like spotlight
            onEntered: {
              if (root.kbLock || list.moving || scrollAnim.running) return
              root.userMoved = true
              root.currentName = row.modelData
            }
            onClicked: root.applyName(row.modelData)
          }
        }

        // scroll thumb
        Rectangle {
          visible: list.contentHeight > list.height
          width: 3
          radius: 1.5
          anchors.right: parent.right
          y: list.height * list.visibleArea.yPosition
          height: Math.max(16, list.height * list.visibleArea.heightRatio)
          color: Theme.fg4
          opacity: (list.moving || scrollAnim.running) ? 0.7 : 0
          Behavior on opacity { NumberAnimation { duration: 250 } }
        }
      }

      // ---- right column: preview pane + key hints ---------------------------
      ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        visible: root.count > 0
        spacing: 4
        opacity: root.stage(1)
        transform: Translate { y: (1 - root.stage(1)) * 8 }

        Rectangle {
          id: pane
          Layout.fillWidth: true
          Layout.fillHeight: true
          radius: 12
          color: root.pvBg1
          border.color: root.pvBorder
          border.width: 1
          Behavior on color { ColorAnimation { duration: 200 } }
          Behavior on border.color { ColorAnimation { duration: 200 } }

          ColumnLayout {
            anchors.fill: parent
            anchors.margins: 8
            spacing: 6

            // name + variant
            RowLayout {
              Layout.fillWidth: true
              spacing: 8
              Text {
                Layout.leftMargin: 5
                text: root.sel.name || root.currentName
                color: root.pvFg
                Behavior on color { ColorAnimation { duration: 200 } }
                elide: Text.ElideRight
                font { family: Theme.fontFamily; pixelSize: 11 }
              }
              Text {
                text: root.sel.variant ? "(" + root.sel.variant + ")" : ""
                color: root.pvFg4
                Behavior on color { ColorAnimation { duration: 200 } }
                font { family: Theme.fontFamily; pixelSize: 10 }
              }
            }

            // miniature desktop: pill bar + control center card in the preset's colors
            Rectangle {
              Layout.fillWidth: true
              Layout.preferredHeight: 96
              radius: 8
              clip: true
              color: root.pvBgD
              Behavior on color { ColorAnimation { duration: 200 } }

              // pill bar
              Rectangle {
                anchors.top: parent.top
                anchors.topMargin: 6
                anchors.horizontalCenter: parent.horizontalCenter
                width: 118; height: 13
                radius: height / 2
                color: root.pvBg
                Behavior on color { ColorAnimation { duration: 200 } }

                Row {   // workspaces
                  anchors.left: parent.left
                  anchors.leftMargin: 6
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: 3
                  Rectangle { width: 9; height: 4; radius: 2; color: Theme.fg4 }
                  Rectangle { width: 4; height: 4; radius: 2; color: root.pvBg3 }
                  Rectangle { width: 4; height: 4; radius: 2; color: root.pvBg3 }
                }
                Row {   // battery / network / clock
                  anchors.right: parent.right
                  anchors.rightMargin: 6
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: 4
                  Rectangle { width: 8; height: 4; radius: 2; color: root.pvOk }
                  Rectangle { width: 8; height: 4; radius: 2; color: root.pvNet }
                  Rectangle { width: 12; height: 4; radius: 2; color: root.pvFg }
                }
              }

              // control center card
              Rectangle {
                anchors.top: parent.top
                anchors.topMargin: 26
                anchors.horizontalCenter: parent.horizontalCenter
                width: 104; height: 56
                radius: 9
                color: root.pvBg
                Behavior on color { ColorAnimation { duration: 200 } }

                Column {
                  anchors.fill: parent
                  anchors.margins: 5
                  spacing: 4

                  Row {   // cover + two text lines
                    spacing: 5
                    Rectangle { width: 14; height: 14; radius: 3; color: root.pvBg4 }
                    Column {
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: 3
                      Rectangle { width: 44; height: 3; radius: 1.5; color: root.pvFg }
                      Rectangle { width: 28; height: 3; radius: 1.5; color: root.pvFg4 }
                    }
                  }
                  Rectangle {   // progress
                    width: parent.width; height: 1.5; radius: 0.75; color: root.pvBg3
                    Rectangle { width: parent.width * 0.4; height: parent.height; radius: 0.75; color: root.pvFg }
                  }
                  Row {   // buttons, the first one active
                    width: parent.width
                    spacing: 3
                    Repeater {
                      model: 4
                      Rectangle {
                        required property int index
                        width: (parent.width - 9) / 4
                        height: 9
                        radius: 3
                        color: root.pvBg2
                      }
                    }
                  }
                  Rectangle {   // volume bar
                    width: parent.width; height: 1.5; radius: 0.75; color: root.pvBg3
                    Rectangle { width: parent.width * 0.55; height: parent.height; radius: 0.75; color: root.pvFg }
                    anchors.bottomMargin: 5
                  }
                  Rectangle {   // slider
                    width: parent.width; height: 1.5; radius: 0.75; color: root.pvBg3
                    Rectangle { width: parent.width * 0.67; height: parent.height; radius: 0.75; color: root.pvFg }
                    anchors.bottomMargin: 5
                  }
                }
              }
            }

            // palette swatches, centred in the room between the miniature and Apply
            Item {
              Layout.fillWidth: true
              Layout.fillHeight: true

              // round pill strip behind the color previews
              Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                width: 14 + 12 * 7 + 6 * 6
                height: 20
                radius: height / 2
                color: root.pvBgD
              }

              Row {
                anchors.centerIn: parent
                spacing: 6
                Repeater {
                  model: [root.pvBg, Theme.bg2, root.pvBg3, root.pvFg, root.pvAccent, root.pvOk, root.pvDanger]
                  Rectangle {
                    required property var modelData
                    width: 12; height: 12; radius: 6
                    color: modelData
                  }
                }
              }
            }

            // apply button, painted with the previewed accent
            Rectangle {
              Layout.fillWidth: true
              Layout.preferredHeight: 26
              radius: 9
              color: root.pvAccent
              opacity: applyMa.containsMouse ? 0.88 : 1
              Behavior on color { ColorAnimation { duration: 200 } }
              Behavior on opacity { NumberAnimation { duration: 120 } }

              Row {
                anchors.centerIn: parent
                spacing: 6
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: root.selIsActive
                  text: "\uf00c"
                  color: root.pvBg
                  font { family: Theme.nerdFontFamily; pixelSize: 11 }
                }
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.selIsActive ? "Applied" : "Apply"
                  color: root.pvBg
                  font { family: Theme.fontFamily; pixelSize: 11 }
                }
              }

              MouseArea {
                id: applyMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.applyName(root.currentName)
              }
            }
          }
        }

        // key hints under the pane
        Item {
          Layout.fillWidth: true
          Layout.preferredHeight: 18
          opacity: root.stage(2)

          Row {
            anchors.centerIn: parent
            spacing: 9
            KeyHint { keyText: "enter"; label: "apply" }
            KeyHint { keyText: "r"; label: "reset" }
            KeyHint { keyText: "esc"; label: "back" }
          }
        }
      }

      // empty state
      Text {
        visible: root.count === 0
        Layout.fillWidth: true
        Layout.fillHeight: true
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.WordWrap
        text: "No presets around. drop some JSON in\n~/.cache/chillpill-shell/themes/\n\nesc to go back"
        color: Theme.fg4
        font { family: Theme.fontFamily; pixelSize: 10 }
      }
    }
  }
}
