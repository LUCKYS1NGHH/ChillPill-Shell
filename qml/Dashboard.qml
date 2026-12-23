import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import PillBackend

// Dashboard (no longer mini :|) -- bento layout
//   left  : identity (basic profile), square-cell calendar, disk ring
//   right : battery, weather, network

Item {
  id: root

  implicitWidth: body.implicitWidth + 15
  implicitHeight: body.implicitHeight + 18

  // bandwidth sampling only while the dashboard is open with the toggle on
  Binding {
    target: BandwidthMonitor
    property: "active"
    value: Config.internetSpeedTestInDashboard && box.dashboard
  }

  property string username: Quickshell.env("USER") || "IDK YOU"
  property string hostname: Quickshell.env("HOST") || ""
  property string uptime: ""
  readonly property int avatar: 58
  readonly property int cell: 26          // calendar cells are cell x cell squares

  // kept so existing handlers in shell.qml don't break
  signal toggleCalendar()
  signal toggleWeather()

  // ===== helpers =====

  function greeting() {
    const h = new Date().getHours()
    return h < 5 ? "still up," : h < 12 ? "good morning," : h < 17 ? "good afternoon," : h < 22 ? "good evening," : "late night,"
  }

  function shortUptime(s) {
    return s.trim().replace(/^up\s+/, "")
      .replace(/\s*(\d+)\s+years?/, "$1y").replace(/\s*(\d+)\s+weeks?/, "$1w")
      .replace(/\s*(\d+)\s+days?/, "$1d").replace(/\s*(\d+)\s+hours?/, "$1h")
      .replace(/\s*(\d+)\s+minutes?/, "$1m").replace(/,/g, " ")
  }

  function fmtBytes(b) {
    const g = b / 1073741824
    return g >= 100 ? Math.round(g) + "G" : g >= 1 ? g.toFixed(1) + "G" : Math.round(b / 1048576) + "M"
  }

  function fmtRate(b) {
    if (b >= 1048576) return (b / 1048576).toFixed(1) + " M/s"
    if (b >= 1024) return Math.round(b / 1024) + " K/s"
    return Math.round(b) + " B/s"
  }

  function usageColor(v) { return v > 0.9 ? Theme.usageHigh : v > 0.75 ? Theme.usageMed : Theme.ok }

  // ---- battery (same wording/rules as TooltipPopup.qml) ----
  function formatMinutes(seconds) {
    const mins = Math.round(seconds / 60)
    const h = Math.floor(mins / 60)
    const m = mins % 60
    return h > 0 ? h + "h " + m + "m" : m + "m"
  }

  // at ~0W (battery protection) the estimate jumps to thousands of hours
  function isUsableEstimate(sec) { return sec > 0 && sec <= 24 * 3600 }

  readonly property string batteryTelemetry: {
    if (box.charging && isUsableEstimate(box.battery.timeToFull))
      return "Charging • " + formatMinutes(box.battery.timeToFull) + " until full"
    if (!box.charging && isUsableEstimate(box.battery.timeToEmpty))
      return formatMinutes(box.battery.timeToEmpty) + " remaining"
    return box.charging ? "Plugged in • Charging" : "Plugged in"
  }

  // optional extras, only shown when UPower reports them
  readonly property string batteryExtra: {
    if (!box.hasBattery) return ""
    const b = box.battery
    const parts = []
    if (b.changeRate !== undefined && Math.abs(b.changeRate) >= 0.1) parts.push(Math.abs(b.changeRate).toFixed(1) + " W")
    if (b.healthSupported && b.healthPercentage > 0) parts.push(Math.round(b.healthPercentage) + "% health")
    return parts.join(" • ")
  }
  readonly property color batteryColor: box.batteryIconColor

  // ---- weather tile data ----
  readonly property var weatherToday: WeatherModule.forecast.length > 0 ? WeatherModule.forecast[0] : null

  // ===== calendar state =====

  property int viewYear: new Date().getFullYear()
  property int viewMonth: new Date().getMonth()
  property int selectedDay: -1
  property var holidays: ({})         // "YYYY-M-D" -> name
  property bool fetchFailed: false
  property bool holidaysEnabled: Config.holidaysUsable()
  property string cachePath: holidaysEnabled
    ? `${Quickshell.env("HOME")}/.cache/chillpill-shell/${Config.holidaysCacheName(viewYear)}` : ""

  // ---- tasks / to-dos (right-click a date) ----
  property var tasks: ({})        // "YYYY-M-D" -> [{ title, done }]
  property int editDay: -1            // day of the viewed month being edited, -1 = editor closed
  // blue-violet accent shared by the task layer and the calendar dots (darker variant on the "today" cell)
  readonly property color taskAccent: Theme.taskAccent
  readonly property color taskAccentOnToday: Theme.taskAccentOnToday
  readonly property string tasksDir: `${Quickshell.env("HOME")}/.cache/chillpill-shell`
  readonly property string tasksPath: `${tasksDir}/tasks.json`
  readonly property string editKey: editDay === -1 ? "" : dateKey(viewYear, viewMonth, editDay)
  // days of the viewed month that still have an open task; the 42 cells read this one table
  // instead of each re-scanning the data whenever anything changes
  readonly property var pendingDays: {
    const out = []
    for (let d = 1; d <= daysInMonth; d++) {
      const list = tasks[dateKey(viewYear, viewMonth, d)]
      if (list && list.some(t => !t.done)) out[d] = true
    }
    return out
  }

  // "today" is read once each time the dashboard opens (also fixes a stale highlight after midnight)
  property var today: new Date()
  readonly property int todayY: today.getFullYear()
  readonly property int todayM: today.getMonth()
  readonly property int todayD: today.getDate()
  Connections {
    target: box
    function onDashboardChanged() { if (box.dashboard) root.today = new Date() }
  }

  readonly property var monthNames: ["January","February","March","April","May","June","July","August","September","October","November","December"]
  readonly property var dayNames: ["Su","Mo","Tu","We","Th","Fr","Sa"]
  readonly property int firstDay: new Date(viewYear, viewMonth, 1).getDay()
  readonly property int daysInMonth: new Date(viewYear, viewMonth + 1, 0).getDate()
  readonly property bool viewingCurrent:
    viewYear === new Date().getFullYear() && viewMonth === new Date().getMonth()

  function holidayFor(d) {
    if (d.getFullYear() !== viewYear) return ""
    return holidays[`${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}`] || ""
  }
  function dateKey(y, m, d) { return `${y}-${m + 1}-${d}` }   // m is 0-based, same key shape as holidays
  function tasksFor(y, m, d) { return tasks[dateKey(y, m, d)] || [] }
  // keeps only well-formed entries, so a hand-edited file can't break the bindings that read it
  function cleanTasks(j) {
    const out = ({})
    if (!j || typeof j !== "object") return out
    for (const key in j) {
      if (!Array.isArray(j[key])) continue
      const list = j[key]
        .filter(t => t && typeof t.title === "string")
        .map(t => ({ title: t.title, done: t.done === true }))
      if (list.length > 0) out[key] = list
    }
    return out
  }

  // writes are coalesced: several quick edits cost one file write
  function saveTasks() { saveTimer.restart() }
  function flushTasks() {
    if (!saveTimer.running) return
    saveTimer.stop()
    tasksFile.setText(JSON.stringify(tasks, null, 1))
  }

  // applies fn to the day's list (fn returns a new list); a day left empty is dropped from the file
  function updateDay(key, fn) {
    if (key === "") return
    const list = fn(tasks[key] || [])
    const next = Object.assign({}, tasks)    // new object so bindings re-evaluate
    if (list.length > 0) next[key] = list
    else delete next[key]
    tasks = next
    saveTasks()
  }
  function addTask(key, title) {
    const t = title.trim()
    if (t !== "") updateDay(key, list => list.concat([{ title: t, done: false }]))
  }
  function toggleTask(key, i) {
    updateDay(key, list => list.map((t, j) => j === i ? { title: t.title, done: !t.done } : t))
  }
  function removeTask(key, i) {
    updateDay(key, list => list.filter((_, j) => j !== i))
  }
  function shiftMonth(delta) {
    let m = viewMonth + delta, y = viewYear
    while (m < 0) { m += 12; y-- }
    while (m > 11) { m -= 12; y++ }
    selectedDay = -1
    editDay = -1
    viewMonth = m
    viewYear = y
  }
  function resetView() {
    selectedDay = -1
    editDay = -1
    viewYear = new Date().getFullYear()
    viewMonth = new Date().getMonth()
  }

  // next upcoming holiday in the viewed year, for the countdown footer
  readonly property var nextHoliday: {
    if (!holidaysEnabled || fetchFailed) return null
    const now = new Date()
    const today = new Date(now.getFullYear(), now.getMonth(), now.getDate())
    let best = null
    for (const key in holidays) {
      const parts = key.split("-")
      const d = new Date(+parts[0], parts[1] - 1, +parts[2])
      if (d < today) continue
      if (!best || d < best.date) best = { name: holidays[key], date: d }
    }
    if (!best) return null
    best.days = Math.round((best.date - today) / 86400000)
    return best
  }

  // footer: clicked day shows its event name alone; otherwise the next
  // holiday countdown, or today's date as fallback
  readonly property string footerText: {
    if (selectedDay === -1 && nextHoliday) {
      const h = nextHoliday
      if (h.days === 0) return h.name + " · today"
      return h.name + " in " + h.days + " day" + (h.days === 1 ? "" : "s")
    }
    const d = selectedDay !== -1 ? new Date(viewYear, viewMonth, selectedDay) : new Date()
    const name = holidayFor(d)
    if (selectedDay !== -1) {
      const list = tasksFor(viewYear, viewMonth, selectedDay)
      if (list.length > 0) {
        const first = list.find(t => !t.done) || list[0]
        return (name !== "" ? name + " · " : "") + first.title + (list.length > 1 ? "  +" + (list.length - 1) : "")
      }
    }
    if (selectedDay !== -1 && name !== "") return name
    let s = Qt.formatDate(d, "ddd, MMM d")
    if (name !== "") s = name
    else if (fetchFailed && holidaysEnabled) s += " • holidays unavailable"
    return s
  }

  onHolidaysEnabledChanged: {
    if (!holidaysEnabled) { holidays = ({}); fetchFailed = false }
    else { fetchFailed = false; holidaysFile.reload() }
  }
  onCachePathChanged: { fetchFailed = false; if (holidaysEnabled) holidaysFile.reload() }
  Component.onCompleted: if (holidaysEnabled) holidaysFile.reload()
  Component.onDestruction: flushTasks()
  onEditDayChanged: if (editDay === -1) flushTasks()

  FileView {
    id: holidaysFile
    path: root.cachePath
    watchChanges: false
    onLoaded: { try { root.holidays = JSON.parse(text()) } catch (e) { root.holidays = ({}) } }
    onLoadFailed: { if (root.holidaysEnabled && !root.fetchFailed) holidayFetcher.running = true }
  }

  function holidayArgs() {
    const a = ["/usr/share/chillpill-shell/scripts/calendar_events.py",
               Config.country.trim(), root.viewYear.toString(), root.cachePath]
    if (Config.holidaysAllCategories) a.push("--all")
    else if (Config.holidaysCategories.trim()) a.push("--categories", Config.holidaysCategories.trim())
    const sub = Config.holidaysSubdiv.trim()
    if (sub) a.push("--subdiv", sub)
    return a
  }

  Process {
    id: holidayFetcher
    command: root.holidayArgs()
    onExited: (code) => {
      if (code === 0) { root.fetchFailed = false; holidaysFile.reload() }
      else root.fetchFailed = true
    }
  }

  // FileView doesn't create parent directories, so the cache dir must exist before the first save
  Process { running: true; command: ["mkdir", "-p", root.tasksDir] }

  FileView {
    id: tasksFile
    path: root.tasksPath
    watchChanges: false
    onLoaded: {
      try { root.tasks = root.cleanTasks(JSON.parse(text())) }
      catch (e) { root.tasks = ({}) }
    }
  }
  Timer { id: saveTimer; interval: 250; onTriggered: tasksFile.setText(JSON.stringify(root.tasks, null, 1)) }

  // ===== system stats =====

  property real diskTotal: 0
  property real diskUsed: 0
  property real diskFree: 0
  property string diskDev: ""
  property string diskLabel: ""
  property string diskMount: "/"
  readonly property string diskDevShort: diskDev.replace(/^\/dev\//, "")
  readonly property string diskPathLabel: diskDev === "" ? "/"
    : diskDevShort + "  " + diskMount + (diskLabel !== "" ? "  " + diskLabel : "")
  readonly property real diskPct: diskTotal > 0 ? diskUsed / diskTotal : 0

  Process {
    id: diskProc
    command: ["df", "-B1", "--output=used,size,avail", "/"]
    stdout: StdioCollector {
      onStreamFinished: {
        const lines = this.text.trim().split("\n")
        if (lines.length < 2) return
        const p = lines[1].trim().split(/\s+/)
        root.diskUsed = parseFloat(p[0]) || 0
        root.diskTotal = parseFloat(p[1]) || 0
        root.diskFree = parseFloat(p[2]) || 0
      }
    }
  }
  Process {
    id: diskIdProc
    command: ["findmnt", "--json", "-no", "SOURCE,LABEL,TARGET", "/"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          const fs = JSON.parse(this.text.trim()).filesystems[0]
          root.diskDev = fs.source || ""
          root.diskLabel = fs.label || ""
          root.diskMount = fs.target || "/"
        } catch (e) { console.log("findmnt parse error:", e) }
      }
    }
  }
  Timer {
    interval: 30000; repeat: true; triggeredOnStart: true
    running: box.dashboard
    onTriggered: {
      diskProc.running = false; diskProc.running = true
      diskIdProc.running = false; diskIdProc.running = true
    }
  }

  // ---- identity ----
  Process {
    id: hostnameProc
    command: ["sh", "-c", "cat /etc/hostname"]
    running: root.hostname === ""
    stdout: StdioCollector {
      onStreamFinished: {
        const name = this.text.trim()
        if (name !== "") root.hostname = name
        hostnameProc.running = false
      }
    }
  }
  Process {
    id: uptimeProc
    command: ["uptime", "-p"]
    stdout: StdioCollector { onStreamFinished: root.uptime = root.shortUptime(this.text) }
  }
  Timer {
    interval: 60000; repeat: true; triggeredOnStart: true
    running: box.dashboard
    onTriggered: { uptimeProc.running = false; uptimeProc.running = true }
  }

  // ==== building blocks =====

  // surface that fades + slides in; `order` staggers the entrance
  component Card: Rectangle {
    id: card
    property int order: 0
    property bool hoverable: false
    property color baseColor: Theme.bg2
    property color hoverColor: Qt.lighter(Theme.bg2, 1.25)

    radius: 14
    property real blRadius: radius
    property real brRadius: radius
    topLeftRadius: radius
    topRightRadius: radius
    bottomLeftRadius: blRadius
    bottomRightRadius: brRadius
    color: hoverable && hh.hovered ? hoverColor : baseColor
    // hairline edge gives the tile definition without shadows/blur (those are what hurt on an iGPU)
    border.width: baseColor.a > 0 ? 1 : 0
    border.color: Qt.alpha(Theme.fg, 0.06)
    opacity: 0
    transform: Translate { id: shift; y: 12 }
    Behavior on color { ColorAnimation { duration: 140 } }
    HoverHandler { id: hh; enabled: card.hoverable }

    SequentialAnimation {
      id: reveal
      PauseAnimation { duration: card.order * 50 }
      ParallelAnimation {
        NumberAnimation { target: card; property: "opacity"; to: 1; duration: 220 }
        NumberAnimation { target: shift; property: "y"; to: 0; duration: 300; easing.type: Easing.OutCubic }
      }
    }
    Component.onCompleted: reveal.start()
  }

  component Caption: Text {
    color: Theme.fg5
    font { family: Theme.fontFamily; pixelSize: 9; weight: 600; letterSpacing: 1 }
  }

  // tile heading: small square glyph chip + caption
  component TileHead: RowLayout {
    property string glyph: ""
    property string label: ""
    property color accent: Theme.todayFg
    spacing: 7
    Rectangle {
      implicitWidth: 20; implicitHeight: 20; radius: 6
      color: Theme.bg
      Text {
        anchors.centerIn: parent
        text: parent.parent.glyph
        color: parent.parent.accent
        font { family: Theme.nerdFontFamily; pixelSize: 11 }
      }
    }
    Caption { text: parent.label }
  }

  component Meter: Rectangle {
    id: m
    property real value: 0
    property color fill: Theme.todayFg
    implicitHeight: 5
    radius: 3
    color: Theme.bg
    Rectangle {
      width: m.width * Math.max(0, Math.min(1, m.value))
      height: m.height
      radius: 3
      color: m.fill
      Behavior on width { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
      Behavior on color { ColorAnimation { duration: 100 } }
    }
  }

  // circular gauge, animates to its value.
  // Shape arcs live on the GPU: animating sweepAngle just updates a tiny path, where the old Canvas
  // repainted on the CPU and re-uploaded a texture on every frame of the animation.
  component Ring: Item {
    id: r
    property real value: 0
    property color accent: Theme.todayFg
    property real shown: value
    Behavior on shown { NumberAnimation { duration: 450; easing.type: Easing.OutCubic } }
    implicitWidth: 48; implicitHeight: 48
    readonly property real lw: Math.max(4, width * 0.13)
    readonly property real rad: width / 2 - lw / 2

    Shape {
      anchors.fill: parent
      // smooth edges without MSAA (Qt 6.6+); delete this line on an older Qt
      preferredRendererType: Shape.CurveRenderer

      ShapePath {   // track
        strokeColor: Theme.bg
        strokeWidth: r.lw
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathAngleArc {
          centerX: r.width / 2; centerY: r.height / 2
          radiusX: r.rad; radiusY: r.rad
          startAngle: -90; sweepAngle: 359.9
        }
      }
      ShapePath {   // value
        strokeColor: r.shown > 0.005 ? r.accent : "transparent"
        strokeWidth: r.lw
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathAngleArc {
          centerX: r.width / 2; centerY: r.height / 2
          radiusX: r.rad; radiusY: r.rad
          startAngle: -90; sweepAngle: 360 * Math.min(1, r.shown)
        }
      }
    }
    Text {
      anchors.centerIn: parent
      text: Math.round(Math.min(1, r.value) * 100)
      color: Theme.fg
      font { family: Theme.fontFamily; pixelSize: Math.max(10, Math.round(width * 0.28)); weight: 600 }
    }
  }

  component NavButton: Item {
    id: nb
    property string glyph: ""
    signal clicked()
    implicitWidth: 24; implicitHeight: 24
    Text {
      anchors.centerIn: parent
      text: nb.glyph
      color: na.pressed ? Theme.fg : Theme.fg6
      Behavior on color { ColorAnimation { duration: 100 } }
      font { family: "Symbols Nerd Font"; pixelSize: 11 }
      scale: na.pressed ? 0.85 : 1.0
      Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutQuad } }
    }
    MouseArea {
      id: na
      anchors.fill: parent
      anchors.margins: -8
      cursorShape: Qt.PointingHandCursor
      onClicked: nb.clicked()
    }
  }

  // ==== layout =====

  RowLayout {
    id: body
    anchors.fill: parent
    anchors.margins: 4.04
    spacing: 7.07

    // ---------- left: identity + calendar ----------
    ColumnLayout {
      Layout.preferredWidth: root.cell * 7 + 12 + 16
      Layout.fillHeight: true
      Layout.alignment: Qt.AlignTop
      spacing: 7.07

      Card {
        id: profileCard
        order: 0
        baseColor: Theme.transparent
        Layout.fillWidth: true
        Layout.preferredHeight: root.avatar + 10

        ClippingRectangle {
          id: avatarClip
          width: root.avatar; height: root.avatar
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          radius: width / 2
          property string imgPath: Config.displayPicture
            ? "file://" + Config.displayPicture.replace("~", Quickshell.env("HOME")) : ""
          color: (imgPath === "" || avatarImg.status !== Image.Ready) ? Theme.bg5 : Theme.transparent
          border.width: 2
          border.color: Theme.bg2

          Image {
            id: avatarImg
            anchors.fill: parent
            source: avatarClip.imgPath
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
            mipmap: true
            sourceSize: Qt.size(root.avatar, root.avatar)
          }
          Text {
            anchors.centerIn: parent
            visible: avatarImg.status !== Image.Ready
            text: root.username.charAt(0).toUpperCase()
            color: Theme.fg
            font { family: Theme.fontFamily; pixelSize: root.avatar * 0.45; weight: 600 }
          }
        }

        ColumnLayout {
          anchors.left: avatarClip.right
          anchors.leftMargin: 10
          anchors.verticalCenter: parent.verticalCenter
          spacing: 0

          Text {
            text: root.greeting()
            color: Theme.fg5
            font { family: Theme.fontFamily; pixelSize: 11; weight: 400 }
          }
          Text {
            Layout.bottomMargin: 6
            Layout.alignment: Qt.AlignBottom
            text: root.username
            color: Theme.fg
            font { family: Theme.fontFamily; pixelSize: 17; weight: 600 }
          }
          RowLayout {
            id: profileRow
            spacing: 6
            Rectangle {
              // hide rules: no battery tile (weather takes its row), or the
              // hostname chip wouldn't fit next to the priority uptime chip
              readonly property bool fits: profileCard.width - root.avatar - 18
                  >= upChip.implicitWidth + 6 + implicitWidth
              visible: root.hostname !== "" && box.hasBattery
                  && (root.uptime === "" || fits)
              color: Theme.bg2
              radius: 4
              implicitHeight: 15
              implicitWidth: hostText.implicitWidth + 10
              Text {
                id: hostText
                anchors.centerIn: parent
                text: root.hostname
                color: Theme.fg4
                font { family: Theme.fontFamily; pixelSize: 10; weight: 500 }
              }
            }
            Rectangle {
              id: upChip
              visible: root.uptime !== ""
              color: Theme.bg2
              radius: 4
              implicitHeight: 16
              implicitWidth: upText.implicitWidth + 10
              Text {
                id: upText
                anchors.centerIn: parent
                text: "󰔟 " + root.uptime
                color: Theme.fg4
                font { family: Theme.fontFamily; pixelSize: 10; weight: 400 }
              }
            }
          }
        }
      }

      // ----- calendar: square cells -----
      Card {
        order: 1
        radius: 12
        Layout.fillWidth: true
        Layout.preferredHeight: calCol.implicitHeight + 16

        WheelHandler {
          onWheel: (e) => root.shiftMonth(e.angleDelta.y < 0 ? 1 : -1)
        }

        ColumnLayout {
          id: calCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: 8
          spacing: 4
          // drifts left while the task layer slides over it (stays inside the 8px margin)
          transform: Translate { x: -6 * editor.shown }

          // month header
          RowLayout {
            id: headerRow
            Layout.fillWidth: true
            spacing: 5

            Text {
              id: monthLbl
              Layout.leftMargin: 4
              // hug the month name; only elide from the right when it would
              // crowd the year / today chip / nav buttons
              Layout.maximumWidth: Math.max(24,
                headerRow.width - 4 - 48 - 5 * (todayChip.visible ? 4 : 3) - 8
                - yrLbl.implicitWidth
                - (todayChip.visible ? todayChip.implicitWidth : 0))
              elide: Text.ElideRight
              text: root.monthNames[root.viewMonth]
              color: Theme.fg
              font { family: Theme.fontFamily; pixelSize: 13; weight: 600 }
            }
            Text {
              id: yrLbl
              text: root.viewYear
              color: Theme.fg5
              font { family: Theme.fontFamily; pixelSize: 11; weight: 400 }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
              id: todayChip
              visible: !root.viewingCurrent
              implicitWidth: todayLbl.implicitWidth + 8
              implicitHeight: 17
              radius: 6
              color: Theme.todayFg
              scale: todayArea.pressed ? 0.90 : 1
              Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
              Text {
                id: todayLbl
                anchors.centerIn: parent
                text: "today"
                color: Theme.bg
                font { family: Theme.fontFamily; pixelSize: 9; weight: 600 }
              }
              MouseArea {
                id: todayArea
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.resetView()
              }
            }

            NavButton { glyph: "\uf053"; onClicked: root.shiftMonth(-1) }
            NavButton { glyph: "\uf054"; onClicked: root.shiftMonth(1) }
          }

          // weekday row
          RowLayout {
            Layout.fillWidth: true
            spacing: 2
            Repeater {
              model: root.dayNames
              Text {
                Layout.preferredWidth: root.cell
                horizontalAlignment: Text.AlignHCenter
                text: modelData
                color: Theme.fg5
                font { family: Theme.fontFamily; pixelSize: 10; weight: 600 }
              }
            }
          }

          // 6 fixed rows of true squares; neighbouring-month days are dimmed
          GridLayout {
            Layout.alignment: Qt.AlignHCenter
            columns: 7
            columnSpacing: 2
            rowSpacing: 2

            Repeater {
              model: 42
              delegate: Rectangle {
                id: cell
                readonly property var cellDate: new Date(root.viewYear, root.viewMonth, index - root.firstDay + 1)
                readonly property int dayNum: cellDate.getDate()
                readonly property bool inMonth: cellDate.getMonth() === root.viewMonth
                readonly property bool isToday: cellDate.getFullYear() === root.todayY
                  && cellDate.getMonth() === root.todayM && dayNum === root.todayD
                readonly property bool isHoliday: inMonth && root.holidayFor(cellDate) !== ""
                readonly property bool hasTask: inMonth && root.pendingDays[dayNum] === true
                readonly property bool isSelected: inMonth && root.selectedDay === dayNum
                readonly property bool weekend: index % 7 === 0 || index % 7 === 6

                Layout.preferredWidth: root.cell
                Layout.preferredHeight: root.cell
                visible: index < root.firstDay + root.daysInMonth  // hide next-month filler, saves a row
                radius: 7
                color: isToday ? Theme.todayFg
                     : isSelected ? Theme.bg5
                     : (cellArea.containsMouse && inMonth) ? Theme.bg3
                     : Theme.transparent
                scale: cellArea.pressed ? 0.9 : 1
                Behavior on color { ColorAnimation { duration: 100 } }
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                Text {
                  anchors.centerIn: parent
                  anchors.verticalCenterOffset: (cell.isHoliday || cell.hasTask) ? -2 : 0
                  text: cell.dayNum
                  color: cell.isToday ? Theme.bgD
                       : !cell.inMonth ? Theme.fg5
                       : cell.isHoliday ? Theme.todayFg
                       : cell.weekend ? Theme.fg4 : Theme.fg
                  opacity: cell.inMonth ? 1 : 0.35
                  font { family: Theme.fontFamily; pixelSize: 11; weight: (cell.isToday || cell.isHoliday) ? 600 : 400 }
                }

                // markers: holiday dot + pending-task dot, centred as a pair when both show.
                // Plain items instead of a Row, so none of the 42 cells carries a positioner.
                Rectangle {
                  visible: cell.isHoliday
                  x: (cell.width - (cell.hasTask ? 9 : 3)) / 2
                  y: cell.height - 7
                  width: 3; height: 3; radius: 3
                  color: cell.isToday ? Theme.bgD : Theme.todayFg
                }
                Rectangle {
                  visible: cell.hasTask
                  x: (cell.width - (cell.isHoliday ? 9 : 3)) / 2 + (cell.isHoliday ? 6 : 0)
                  y: cell.height - 7
                  width: 3; height: 3; radius: 3
                  color: cell.isToday ? root.taskAccentOnToday : root.taskAccent
                }

                MouseArea {
                  id: cellArea
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: cell.inMonth
                  cursorShape: cell.inMonth ? Qt.PointingHandCursor : Qt.ArrowCursor
                  acceptedButtons: Qt.LeftButton | Qt.RightButton
                  onClicked: (mouse) => {
                    if (mouse.button === Qt.RightButton) {
                      root.selectedDay = cell.dayNum
                      root.editDay = cell.dayNum
                    } else {
                      root.selectedDay = (root.selectedDay === cell.dayNum) ? -1 : cell.dayNum
                    }
                  }
                }
              }
            }
          }

          // inset footer: selected day, or next-holiday countdown, marquee on overflow
          Rectangle {
            Layout.fillWidth: true
            Layout.rightMargin: 3
            implicitHeight: 22
            radius: 6
            color: Theme.bg
            MarqueeText {
              anchors.verticalCenter: parent.verticalCenter
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.leftMargin: 8
              anchors.rightMargin: 8
              maxWidth: width
              text: root.footerText
              color: Theme.fg4
              font { family: Theme.fontFamily; pixelSize: 10; weight: 500 }
            }
          }
        }

        // ----- task layer: covers the calendar tile at its exact size, slides in from the right -----
        Item {
          id: editor
          // 0 = parked off the right edge, 1 = in place. This is the only animated value and it
          // only drives transforms (no opacity layers, blur or shaders), so the slide stays cheap
          // on an iGPU. The curve is a long ease-out: fast start, soft landing.
          property real shown: root.editDay !== -1 ? 1 : 0
          Behavior on shown {
            NumberAnimation {
              duration: root.editDay !== -1 ? 340 : 240      // leaves a little quicker than it arrives
              easing.type: Easing.BezierSpline
              easing.bezierCurve: [0.32, 0.72, 0, 1, 1, 1]
            }
          }

          anchors.fill: parent             // same size as the tile, never contributes to it
          visible: shown > 0.001           // fully parked = no rendering cost
          enabled: root.editDay !== -1     // clicks reach the grid again while sliding out
          clip: shown < 0.999              // only needed mid-slide; at rest the panel fits exactly
          z: 10

          // last edited day and its items, kept so the layer doesn't go blank while sliding out
          property var items: []
          property date shownDate: new Date()
          function syncItems() {
            if (root.editDay === -1) return
            items = root.tasks[root.dateKey(root.viewYear, root.viewMonth, root.editDay)] || []
          }
          Connections {
            target: root
            function onEditDayChanged() {
              if (root.editDay === -1) return
              editor.shownDate = new Date(root.viewYear, root.viewMonth, root.editDay)
              editor.syncItems()
            }
            function onTasksChanged() { editor.syncItems() }
          }

          readonly property int total: items.length
          readonly property int doneCount: items.filter(t => t.done).length
          readonly property string holiday: root.holidayFor(shownDate)
          readonly property string relative: {
            const n = Math.round((shownDate - new Date(root.todayY, root.todayM, root.todayD)) / 86400000)
            return n === 0 ? "today" : n === 1 ? "tomorrow" : n === -1 ? "yesterday"
                 : n > 0 ? "in " + n + " days" : -n + " days ago"
          }

          Keys.onEscapePressed: root.editDay = -1
          onVisibleChanged: if (visible) { titleInput.text = ""; titleInput.forceActiveFocus() }

          function submit() {
            root.addTask(root.editKey, titleInput.text)
            titleInput.text = ""
          }

          Rectangle {
            id: panel
            anchors.fill: parent
            radius: 12
            color: Theme.bg2                              // same surface + hairline as Card
            border.width: 1
            border.color: Qt.alpha(Theme.fg, 0.06)
            transform: Translate { x: (1 - editor.shown) * panel.width }

            // keeps clicks and wheel from reaching the calendar grid underneath
            MouseArea {
              anchors.fill: parent
              acceptedButtons: Qt.AllButtons
              onWheel: (w) => w.accepted = true
            }

            // Everything below is anchored to this one inset box, so the left and right
            // margins are identical by construction (no layout min-size surprises).
            Item {
              id: content
              anchors.fill: parent
              anchors.margins: 10

              // header: glyph chip + caption on the left, mirrored close chip on the right
              Item {
                id: head
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 20

                TileHead {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  glyph: "\uf0ae"; label: "TASKS"; accent: root.taskAccent
                }
                Rectangle {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  width: 20; height: 20; radius: 6
                  color: closeArea.containsMouse ? Theme.bg3 : Theme.bg
                  scale: closeArea.pressed ? 0.90 : 1
                  Behavior on color { ColorAnimation { duration: 100 } }
                  Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                  Text {
                    anchors.centerIn: parent
                    text: "\uf00d"
                    color: closeArea.containsMouse ? Theme.fg : Theme.fg5
                    font { family: Theme.nerdFontFamily; pixelSize: 9 }
                  }
                  MouseArea {
                    id: closeArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.editDay = -1
                  }
                }
              }

              // day line: date chip, then the holiday name if there is one, else how far away the day is
              Item {
                id: meta
                anchors.top: head.bottom
                anchors.topMargin: 6
                anchors.left: parent.left
                anchors.right: parent.right
                height: 15

                Rectangle {
                  id: dateChip
                  anchors.left: parent.left
                  height: 15
                  width: dateLbl.implicitWidth + 10
                  radius: 6
                  color: Theme.bg
                  Text {
                    id: dateLbl
                    anchors.centerIn: parent
                    text: Qt.formatDate(editor.shownDate, "ddd, MMM d")
                    color: Theme.fg4
                    font { family: Theme.fontFamily; pixelSize: 9; weight: 500 }
                  }
                }
                Caption {
                  anchors.left: dateChip.right
                  anchors.leftMargin: 8
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  elide: Text.ElideRight
                  text: (editor.holiday !== "" ? editor.holiday : editor.relative).toUpperCase()
                  color: editor.holiday !== "" ? Theme.todayFg : Theme.fg5
                }
              }

              ListView {
                id: taskList
                anchors.top: meta.bottom
                anchors.topMargin: 6
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: progress.visible ? progress.top : titleBox.top
                anchors.bottomMargin: 6
                clip: true
                spacing: 3
                boundsBehavior: Flickable.StopAtBounds
                model: editor.items.length     // count only: an edit updates its row in place, no rebuild or scroll reset

                Caption {
                  anchors.centerIn: parent
                  visible: taskList.count === 0
                  text: "nothing planned"
                }

                delegate: Rectangle {
                  id: row
                  required property int index
                  readonly property var item: editor.items[index] || ({ title: "", done: false })
                  width: ListView.view.width
                  height: 24
                  radius: 6
                  color: rowHover.hovered ? Theme.bg3 : Theme.bg   // inset row, like the footer
                  Behavior on color { ColorAnimation { duration: 100 } }
                  HoverHandler { id: rowHover }

                  Rectangle {
                    id: tick
                    anchors.left: parent.left
                    anchors.leftMargin: 7
                    anchors.verticalCenter: parent.verticalCenter
                    width: 12; height: 12; radius: 6
                    color: row.item.done ? root.taskAccent : "transparent"
                    border.width: 1.5
                    border.color: row.item.done ? root.taskAccent : Theme.fg5
                    Behavior on color { ColorAnimation { duration: 100 } }
                    MouseArea {
                      anchors.fill: parent
                      anchors.margins: -4
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.toggleTask(root.editKey, row.index)
                    }
                  }
                  Text {
                    anchors.left: tick.right
                    anchors.leftMargin: 7
                    anchors.right: del.left
                    anchors.rightMargin: 4
                    anchors.verticalCenter: parent.verticalCenter
                    elide: Text.ElideRight
                    text: row.item.title
                    color: row.item.done ? Theme.fg5 : Theme.fg
                    font { family: Theme.fontFamily; pixelSize: 10; weight: 500; strikeout: row.item.done }
                  }
                  Text {
                    id: del
                    anchors.right: parent.right
                    anchors.rightMargin: 7                    // mirrors the tick's left margin
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\uf00d"
                    color: delArea.containsMouse ? Theme.dangerHover : Theme.fg5
                    Behavior on color { ColorAnimation { duration: 100 } }
                    font { family: Theme.nerdFontFamily; pixelSize: 9 }
                    MouseArea {
                      id: delArea
                      anchors.fill: parent
                      anchors.margins: -4
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.removeTask(root.editKey, row.index)
                    }
                  }
                }
              }

              // progress: done / total with a thin meter; hidden when the day is empty
              Item {
                id: progress
                anchors.bottom: titleBox.top
                anchors.bottomMargin: 6
                anchors.left: parent.left
                anchors.right: parent.right
                height: 12
                visible: editor.total > 0

                Caption {
                  id: progressLbl
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: editor.doneCount + " / " + editor.total + " DONE"
                }
                Meter {
                  anchors.left: progressLbl.right
                  anchors.leftMargin: 8
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  value: editor.total > 0 ? editor.doneCount / editor.total : 0
                  fill: root.taskAccent
                }
              }

              // inset input, same surface as the calendar footer
              Rectangle {
                id: titleBox
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 24
                radius: 6
                color: Theme.bg
                border.width: 1
                border.color: titleInput.activeFocus ? root.taskAccent : "transparent"
                Behavior on border.color { ColorAnimation { duration: 120 } }

                TextInput {
                  id: titleInput
                  anchors.left: parent.left
                  anchors.right: addBtn.left
                  anchors.leftMargin: 8
                  anchors.rightMargin: 4
                  anchors.verticalCenter: parent.verticalCenter
                  clip: true
                  maximumLength: 80
                  color: Theme.fg
                  selectionColor: root.taskAccent
                  selectedTextColor: Theme.bgD
                  font { family: Theme.fontFamily; pixelSize: 10; weight: 500 }
                  onAccepted: editor.submit()

                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: titleInput.text === ""
                    text: "add task.."
                    color: Theme.fg5
                    font: titleInput.font
                  }
                }

                Rectangle {                                // same chip shape as the "today" button
                  id: addBtn
                  anchors.right: parent.right
                  anchors.rightMargin: 3
                  anchors.verticalCenter: parent.verticalCenter
                  width: 22; height: 17
                  radius: 4
                  color: root.taskAccent
                  scale: addArea.pressed ? 0.90 : 1
                  Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                  Text {
                    anchors.centerIn: parent
                    text: "\uf067"
                    color: Theme.bgD
                    font { family: Theme.nerdFontFamily; pixelSize: 9 }
                  }
                  MouseArea {
                    id: addArea
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: editor.submit()
                  }
                }
              }
            }
          }
        }
      }

      // ----- disk: ring left, values right, meter pinned to the bottom -----
      Card {
        order: 2
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: 95
        blRadius: 18

        ColumnLayout {
          anchors.fill: parent
          anchors.margins: 10
          anchors.bottomMargin: 9
          spacing: 4

          RowLayout {
            Layout.fillWidth: true
            TileHead { glyph: "\uf0a0"; label: "DISK"; accent: root.usageColor(root.diskPct) }
            Item { Layout.fillWidth: true }
            Rectangle {
              radius: 6
              implicitHeight: 15
              implicitWidth: diskPath.implicitWidth + 10
              color: Theme.bg
              Text {
                id: diskPath
                anchors.centerIn: parent
                text: root.diskPathLabel
                color: Theme.fg4
                font { family: Theme.fontFamily; pixelSize: 9; weight: 500 }
              }

              Behavior on implicitWidth {
                NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
              }
            }
          }
          Item { Layout.fillHeight: true }

          RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Ring {
              implicitWidth: 35; implicitHeight: 35
              value: root.diskPct
              accent: root.usageColor(value)
            }
            Item { Layout.fillWidth: true }
            ColumnLayout {
              spacing: 0
              Layout.alignment: Qt.AlignVCenter

              Text {
                Layout.alignment: Qt.AlignRight
                elide: Text.ElideRight
                text: root.diskTotal > 0 ? root.fmtBytes(root.diskUsed) : "…"
                color: Theme.fg
                font { family: Theme.fontFamily; pixelSize: 14; weight: 600 }
              }
              Text {
                Layout.alignment: Qt.AlignRight
                elide: Text.ElideRight
                text: root.diskTotal > 0 ? Math.round(root.diskPct * 100) + "% of " + root.fmtBytes(root.diskTotal) : ""
                color: Theme.fg4
                font { family: Theme.fontFamily; pixelSize: 10; weight: 400 }
              }
              Text {
                Layout.alignment: Qt.AlignRight
                elide: Text.ElideRight
                text: root.diskTotal > 0 ? root.fmtBytes(root.diskTotal - root.diskUsed) + " free" : ""
                color: Theme.fg5
                font { family: Theme.fontFamily; pixelSize: 10; weight: 400 }
              }
            }
          }
        }
      }
    }

    // ---------- right: bento tiles ----------
    ColumnLayout {
      Layout.preferredWidth: 270
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.minimumWidth: 270
      spacing: 7.07

      // battery: header + telemetry chip, big % + status, meter pinned to the bottom
      Card {
        order: 1
        visible: box.hasBattery
        Layout.fillWidth: false
        Layout.preferredWidth: 200
        Layout.preferredHeight: 68
        Layout.alignment: Qt.AlignRight

        ColumnLayout {
          anchors.fill: parent
          anchors.margins: 10
          anchors.bottomMargin: 8
          spacing: 3

          RowLayout {
            Layout.fillWidth: true
            spacing: 6
            TileHead { glyph: "\uf240"; label: "BATTERY"; accent: root.batteryColor }
            Item { Layout.fillWidth: true }
            Text {
              text: box.batteryLevel + "%"
              color: root.batteryColor
              font { family: Theme.fontFamily; pixelSize: 11; weight: 500 }
            }
            Rectangle {
              visible: root.batteryExtra !== ""
              radius: 7
              implicitWidth: batChip.implicitWidth + 10
              implicitHeight: 15
              color: Theme.bg
              Text {
                id: batChip
                anchors.centerIn: parent
                text: root.batteryExtra
                color: Theme.fg4
                font { family: Theme.fontFamily; pixelSize: 9; weight: 400 }
              }
            }
          }

          Text {
            Layout.fillWidth: true
            Layout.bottomMargin: 2
            elide: Text.ElideRight
            text: root.batteryTelemetry
            color: Theme.fg4
            font { family: Theme.fontFamily; pixelSize: 9; weight: 400 }
          }

          Meter {
            Layout.fillWidth: true
            value: box.batteryLevel / 100
            fill: root.batteryColor
          }
        }
      }

      // ----- weather: header + temp/condition + aligned stat grid -----
      Card {
        order: 2
        Layout.fillWidth: true
        Layout.preferredHeight: weatherCol.implicitHeight + 25

        ColumnLayout {
          id: weatherCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: 10
          spacing: 4

          RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 20
            spacing: 8

            TileHead {
              Layout.alignment: Qt.AlignVCenter
              glyph: WeatherModule.iconGlyph
              label: "WEATHER"
              accent: WeatherModule.isError ? Theme.warning : WeatherModule.iconColor
            }

            Item { Layout.fillWidth: true }

            RowLayout {
              Layout.alignment: Qt.AlignVCenter
              visible: !WeatherModule.isError
              spacing: 4

              Text {
                text: "\uf124"
                color: Theme.fg2
                font { family: Config.nerdFontFamily; pixelSize: 11 }
              }
              Text {
                elide: Text.ElideRight
                text: Config.weatherLocation
                color: Theme.fg4
                font { family: Theme.fontFamily; pixelSize: 9; weight: 500 }
              }
            }

            Rectangle {
              implicitWidth: 20; implicitHeight: 20; radius: 9
              color: refreshArea.containsMouse ? Theme.bg3 : Theme.bg
              Text {
                id: refreshIcon
                anchors.centerIn: parent
                text: "\uf021"
                color: WeatherModule.loading ? Theme.fg5 : Theme.fg4
                font { family: Theme.nerdFontFamily; pixelSize: 9 }

                RotationAnimation {
                  id: spinAnim
                  target: refreshIcon
                  property: "rotation"
                  from: 0
                  to: 360
                  duration: 700
                  direction: RotationAnimation.Clockwise
                  easing.type: Easing.InOutCubic
                }
              }
              scale: refreshArea.pressed ? 0.92 : (refreshArea.containsMouse ? 1.03 : 1)
              Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
              MouseArea {
                id: refreshArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  WeatherModule.refresh()
                  refreshIcon.rotation = 0
                  spinAnim.restart()
                }
              }
            }
          }

          RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.topMargin: 7
            spacing: 8

            Text {
              text: WeatherModule.loading ? "--"
                  : WeatherModule.isError ? "!"
                  : Math.round(WeatherModule.temp) + WeatherModule.tempUnit
              color: WeatherModule.isError ? Theme.warning : Theme.fg
              font { family: Theme.fontFamily; pixelSize: 18; weight: 600 }
            }
            Text {
              Layout.fillWidth: true
              elide: Text.ElideRight
              text: WeatherModule.loading ? "checking…"
                  : WeatherModule.isError ? "unavailable"
                  : WeatherModule.condition
              color: Theme.fg5
              font { family: Theme.fontFamily; pixelSize: 12 }
            }
          }

          GridLayout {
            visible: !WeatherModule.loading && !WeatherModule.isError
            columns: 3
            columnSpacing: 13
            rowSpacing: 5
            Layout.fillWidth: true
            Layout.leftMargin: 11
            Layout.topMargin: 12

            Repeater {
              model: [
                { icon: "\ue34e", color: Theme.weatherFeels, label: "feels",
                  value: Math.round(WeatherModule.feelsLike) + "°" },
                { icon: "\ue373", color: Theme.weatherHumidity, label: "humidity",
                  value: WeatherModule.humidity + "%" },
                { icon: "\ue34b", color: Theme.weatherWind, label: "wind" + (WeatherModule.windDir ? " " + WeatherModule.windDir : ""),
                  value: Math.round(WeatherModule.windSpeed) + " " + WeatherModule.speedUnit },
                { icon: "", color: Theme.weatherClear, label: "uv", value: String(WeatherModule.uvIndex) },
                { icon: "\ue34c", color: Theme.weatherSunrise, label: "sunrise", value: WeatherModule.sunrise },
                { icon: "\ue34d", color: Theme.weatherSunset, label: "sunset", value: WeatherModule.sunset }
              ]
              delegate: ColumnLayout {
                spacing: 0
                RowLayout {
                  spacing: 7
                  Text {
                    text: modelData.icon
                    color: modelData.color
                    font { family: Config.nerdFontFamily; pixelSize: 12 }
                  }
                  Text {
                    text: modelData.value
                    color: Theme.fg
                    font { family: Theme.fontFamily; pixelSize: 11; weight: 600 }
                  }
                }
                Text {
                  text: modelData.label
                  color: Theme.fg4
                  font { family: Theme.fontFamily; pixelSize: 9 }
                }
              }
            }
          }
        }
      }
      Card {
        order: 4
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: 90
        brRadius: 18

        ColumnLayout {
          anchors.fill: parent
          anchors.margins: 10
          spacing: 6

          RowLayout {
            Layout.fillWidth: true
            spacing: 3

            TileHead { glyph: "\uf1eb"; label: "NETWORK"; accent: Theme.netFg }
            Item { Layout.fillWidth: true }
            Rectangle {
              visible: Config.internetSpeedTestInDashboard && BandwidthMonitor.active
              implicitHeight: 15
              implicitWidth: speedText.implicitWidth + 12
              radius: 6
              color: Theme.bg
              Behavior on implicitWidth { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
              Text {
                id: speedText
                anchors.centerIn: parent
                text: "\uf063 " + root.fmtRate(BandwidthMonitor.downloadSpeed)
                    + "  \uf062 " + root.fmtRate(BandwidthMonitor.uploadSpeed)
                color: Theme.fg4
                font { family: Theme.fontFamily; pixelSize: 9; weight: 600 }
              }
            }
            Rectangle {
              visible: netIp.vpn
              implicitWidth: vpnPill.implicitWidth + 12
              implicitHeight: 15
              radius: 7
              color: Qt.alpha(Theme.vpnOkFg, 0.15)
              Text {
                id: vpnPill
                anchors.centerIn: parent
                text: "VPN"
                color: Theme.vpnOkFg
                font { family: Theme.fontFamily; pixelSize: 8; weight: 600; letterSpacing: 1 }
              }
            }
          }

          RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 6
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            spacing: 10
            IpStatus {
              id: netIp
              Layout.alignment: Qt.AlignVCenter
            }
            Item { Layout.fillWidth: true }
            DataUsage {
              id: usageWeek
              Layout.alignment: Qt.AlignVCenter
            }
          }

          // weekly usage graph: one bar per day, today highlighted; hover a bar
          // for that day's down/up breakdown
          RowLayout {
            id: graphRow
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            Layout.bottomMargin: 3
            spacing: 3
            Repeater {
              model: usageWeek.bars.length > 0 ? usageWeek.bars.length : 7
              delegate: Item {
                id: dayBar
                readonly property real val: usageWeek.bars.length > index ? usageWeek.bars[index] : 0
                readonly property var detail: usageWeek.barDetails.length > index ? usageWeek.barDetails[index] : null
                readonly property bool isToday: index === usageWeek.barMark
                readonly property var dayDate: new Date(Date.now() - ((new Date().getDay() + 6) % 7) * 86400000 + index * 86400000)
                readonly property string dayName: usageWeek.barLabels.length > index ? usageWeek.barLabels[index] : ""
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignBottom
                Layout.preferredHeight: 24

                Rectangle {
                  width: parent.width
                  anchors.bottom: parent.bottom
                  height: parent.val > 0
                    ? Math.max(3, Math.min(1, parent.val / Math.max(0.001, usageWeek.barMax)) * 24)
                    : 2
                  radius: 3
                  color: dayArea.containsMouse ? Theme.fg
                       : parent.isToday ? Theme.todayFg
                       : parent.val > 0 ? Theme.fg4
                       : Theme.bg5
                  Behavior on height { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                  Behavior on color { ColorAnimation { duration: 150 } }
                }

                MouseArea {
                  id: dayArea
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: parent.val > 0
                  cursorShape: parent.val > 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                }

                // per-day tooltip: day/date + down/up/total, clamped to the graph row
                Rectangle {
                  id: tip
                  visible: dayArea.containsMouse && dayBar.detail !== null
                  z: 20
                  width: Math.max(tipCol.width, tipCol.implicitWidth) + 14
                  height: tipCol.implicitHeight + 10
                  x: Math.max(-dayBar.x,
                      Math.min(dayBar.width / 2 - width / 2,
                               graphRow.width - dayBar.x - width))
                  y: -height - 5
                  radius: 6
                  color: Theme.bg
                  border.width: 1
                  border.color: Theme.bg5

                  ColumnLayout {
                    id: tipCol
                    anchors.centerIn: parent
                    spacing: 1

                    Text {
                      text: usageWeek.range !== "thisweek" ? dayBar.dayName
                          : dayBar.dayName + "  " + dayBar.dayDate.getDate() + "/" + (dayBar.dayDate.getMonth() + 1)
                      color: Theme.fg5
                      font { family: Theme.fontFamily; pixelSize: 8; weight: 600; letterSpacing: 1 }
                    }
                    Text {
                      text: "\uf063 " + usageWeek.fmtVal(dayBar.detail ? dayBar.detail.down : 0)
                      color: Theme.fg
                      font { family: Theme.fontFamily; pixelSize: 9; weight: 600 }
                    }
                    Text {
                      text: "\uf062 " + usageWeek.fmtVal(dayBar.detail ? dayBar.detail.up : 0)
                      color: Theme.fg4
                      font { family: Theme.fontFamily; pixelSize: 9 }
                    }
                    Text {
                      text: "total " + usageWeek.fmtVal(dayBar.val)
                      color: dayBar.isToday ? Theme.todayFg : Theme.fg5
                      font { family: Theme.fontFamily; pixelSize: 8; weight: 600 }
                    }
                  }
                }
              }
            }
          }

          // week summary
          RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 6
            Layout.rightMargin: 6
            Layout.bottomMargin: 5
            spacing: 6
            Row {
              spacing: 2
              Repeater {
                model: [
                  { key: "thisweek", label: "WEEK" },
                  { key: "today", label: "TODAY" },
                  { key: "year", label: "YEAR" }
                ]
                delegate: Rectangle {
                  readonly property bool active: usageWeek.range === modelData.key
                  width: chipText.implicitWidth + 10
                  height: 15
                  radius: 6
                  color: active ? Theme.bg : (chipArea.containsMouse ? Theme.bg5 : Theme.transparent)
                  Behavior on color { ColorAnimation { duration: 120 } }
                  Text {
                    id: chipText
                    anchors.centerIn: parent
                    text: modelData.label
                    color: parent.active ? Theme.fg : Theme.fg5
                    font { family: Theme.fontFamily; pixelSize: 8; weight: 600; letterSpacing: 1 }
                  }
                  MouseArea {
                    id: chipArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: usageWeek.range = modelData.key
                  }
                }
              }
            }
            Item { Layout.fillWidth: true }
            Text {
              text: usageWeek.summaryText
              color: Theme.fg4
              font { family: Theme.fontFamily; pixelSize: 10; weight: 600 }
            }
          }
        }
      }
    }
  }
}
