import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell.Widgets

Item {
    id: root
    clip: true

    property bool shown: false
    // preview description expanded (Tab)
    property bool descShown: false
    property int selectedIndex: 0
    property string searchQuery: ""
    property bool pendingG: false
    property var appsCache: []

    // launch counts, persisted to ~/.cache so the most used apps sit on top
    property var usage: ({}) // desktop entry id -> launch count
    readonly property string usagePath: Quickshell.env("HOME") + "/.cache/chillpill-shell/app-usage.json"

    function usageCount(id) {
        const n = root.usage[id]
        return n ? n : 0
    }

    Timer {
        id: gSeqTimer
        interval: 600
        onTriggered: root.pendingG = false
    }

    // keeps the list scrollbar on screen briefly while moving with the keys
    Timer {
        id: scrollHintTimer
        interval: 700
    }

    function recordUsage(id) {
        if (!id) return
        const u = Object.assign({}, root.usage)
        u[id] = (u[id] || 0) + 1
        root.usage = u
        usageFile.setText(JSON.stringify(u))
    }

    // ---- mode prefixes: = math, ? web, > shell ----
    readonly property string mode: {
        const c = searchQuery.charAt(0)
        if (c === "=") return "math"
        if (c === "?") return "web"
        if (c === ">") return "shell"
        return "apps"
    }
    readonly property string modeArg: searchQuery.slice(1).trim()
    readonly property var calc: mode === "math" ? Calc.evaluate(modeArg) : null

    // last ">" command and its output; editing modeArg hides stale output
    property string shellCmd: ""
    property string shellOut: ""
    property string shellErr: ""
    property var shellExit: null
    readonly property bool shellBusy: shellProc.running
    readonly property string shellText: shellOut + shellErr
    readonly property bool shellShown: mode === "shell" && modeArg === shellCmd
        && (shellBusy || shellExit !== null)

    function webUrl(q) {
        const tpl = Config.webSearchUrl && Config.webSearchUrl.length > 0
            ? Config.webSearchUrl : "https://duckduckgo.com/?q=%s"
        const enc = encodeURIComponent(q)
        return tpl.indexOf("%s") >= 0 ? tpl.split("%s").join(enc) : tpl + enc
    }

    // the single row non-app modes put in the list (null = show nothing)
    readonly property var actionRow: {
        if (mode === "math") {
            if (modeArg === "") return { glyph: "", name: "type an expression", comment: "e.g. 12 * (3 + 4)", action: "none" }
            if (!calc.ok) return { glyph: "", name: modeArg, comment: calc.error, action: "none" }
            return { glyph: "", name: modeArg, comment: "= " + calc.text, action: "copy" }
        }
        if (mode === "web") {
            if (modeArg === "") return { glyph: "?", name: "search the web", comment: "type a query", action: "none" }
            return { glyph: "?", name: modeArg, comment: webUrl(modeArg), action: "web" }
        }
        if (modeArg === "") return { glyph: "", name: "type a command", comment: "output is shown in this list", action: "none" }
        return { glyph: "", name: modeArg, comment: shellBusy ? "running…" : "run in " + Config.defaultTerminal, action: "run" }
    }

    // what the list shows: apps, or the one action row of the other modes
    readonly property var results: mode === "apps" ? filteredApps
        : (actionRow ? [actionRow] : [])

    Process {
        id: shellProc
        running: false
        stdout: StdioCollector { onStreamFinished: root.shellOut = this.text }
        stderr: StdioCollector { onStreamFinished: root.shellErr = this.text }
        onExited: (exitCode) => root.shellExit = exitCode
    }

    // atomicWrites renames into the cache dir, so make sure it exists first
    Process {
        id: usageDirProc
        command: ["mkdir", "-p", Quickshell.env("HOME") + "/.cache/chillpill-shell"]
    }

    FileView {
        id: usageFile
        path: root.usagePath
        onLoaded: {
            try {
                const d = JSON.parse(usageFile.text())
                root.usage = (d && typeof d === "object") ? d : {}
            } catch (e) {
                root.usage = {}
            }
        }
    }

    function runShell(cmd) {
        shellCmd = cmd
        shellOut = ""
        shellErr = ""
        shellExit = null
        shellProc.running = false
        shellProc.command = ["sh", "-c", cmd]
        shellProc.running = true
    }

    function runAction(row) {
        if (!row || row.action === "none") return
        if (row.action === "copy") {
            Quickshell.execDetached(["wl-copy", calc.text])
            closeRequested()
        } else if (row.action === "web") {
            Quickshell.execDetached(["xdg-open", webUrl(modeArg)])
            closeRequested()
        } else if (row.action === "run") {
            runShell(modeArg)
        }
    }

    signal closeRequested()

    // ---- layout (shell.qml adds the wallpaper switcher's 10px frame: +20 / +20) ----
    readonly property int contentWidth: 500
    readonly property int contentHeight: 300
    width: contentWidth
    height: contentHeight
    implicitWidth: contentWidth
    implicitHeight: contentHeight
    // content sits `inset` px from the panel edge, `gap` px between the list and the
    // pane. a bit roomier than the switcher's 5 so the panel doesn't feel cramped
    readonly property int inset: 7
    readonly property int gap: 10
    readonly property int topInset: 3
    readonly property int fieldHeight: 36
    readonly property int searchHeight: fieldHeight + inset * 2
    readonly property int footerHeight: 24
    readonly property int bodyHeight: height - searchHeight - 1
    readonly property int previewSize: bodyHeight - topInset - footerHeight - inset
    readonly property int previewWidth: Math.round(previewSize * 1.10 * 1.0681)
    readonly property int listWidth: width - inset * 2 - gap - previewWidth
    readonly property int headerH: 23   // section label above a group
    readonly property int rowH: 36      // plain row
    readonly property int topRowH: 50   // top hit / single action row

    // shared motion duration
    readonly property int openDuration: 200

    // open/close: fade + gentle scale that grows down from the top edge
    visible: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    transformOrigin: Item.Top
    scale: shown ? 1 : 0.94
    Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

    property var filteredApps: {
        if (searchQuery.length === 0) {
            // most used first, then alphabetical
            let list = appsCache.slice()
            list.sort((a, b) => root.usageCount(b.entry.id) - root.usageCount(a.entry.id)
                || a.name.localeCompare(b.name))
            return list
        }
        const q = searchQuery.toLowerCase()
        if (Config.appLauncherFuzzySearch) {
            let scored = []
            for (let i = 0; i < appsCache.length; i++) {
                const m = matchApp(q, appsCache[i])
                if (m) scored.push({ app: appsCache[i], tier: m.tier, score: m.score })
            }
            scored.sort((a, b) => a.tier - b.tier || b.score - a.score
                || root.usageCount(b.app.entry.id) - root.usageCount(a.app.entry.id)
                || a.app.name.localeCompare(b.app.name))
            let out = []
            for (let i = 0; i < scored.length; i++) out.push(scored[i].app)
            return out
        }
        const byUse = (a, b) => root.usageCount(b.entry.id) - root.usageCount(a.entry.id)
            || a.name.localeCompare(b.name)
        let starts = [], contains = [], comment = []
        for (let i = 0; i < appsCache.length; i++) {
            const a = appsCache[i]
            const n = a.name.toLowerCase()
            if (n.startsWith(q)) starts.push(a)
            else if (n.includes(q)) contains.push(a)
            else if (a.comment.toLowerCase().includes(q)) comment.push(a)
        }
        starts.sort(byUse)
        contains.sort(byUse)
        comment.sort(byUse)
        return starts.concat(contains, comment)
    }

    onResultsChanged: selectedIndex = 0

    // keep the selection visible when moved by keyboard / on reset
    onSelectedIndexChanged: {
        descShown = false
        if (keyboardNav) {
            appList.positionViewAtIndex(selectedIndex, ListView.Contain)
            scrollHintTimer.restart()
        }
    }
    // an expansion only belongs to the mode it was opened in
    onModeChanged: descShown = false
    property bool keyboardNav: false

    Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            if (root.appsCache.length === 0 || root.shown) loadApps()
        }
    }

    onShownChanged: {
        if (shown) {
            loadApps()
            searchQuery = ""
            searchInput.text = ""
            selectedIndex = 0
            descShown = false
            // forget the previous ">" run so a fresh open never shows stale output
            shellCmd = ""
            shellOut = ""
            shellErr = ""
            shellExit = null
            appList.positionViewAtBeginning()
            searchInput.forceActiveFocus()
        }
    }

    Component.onCompleted: {
        loadApps()
        usageDirProc.running = true
    }

    function loadApps() {
        let entries = DesktopEntries.applications ? DesktopEntries.applications.values : []
        let list = []
        for (let i = 0; i < entries.length; i++) {
            let e = entries[i]
            list.push({
                name: e.name,
                comment: e.comment || "",
                icon: e.icon,
                entry: e
            })
        }
        list.sort((a, b) => a.name.localeCompare(b.name))
        appsCache = list
    }

    function launchSelected() {
        // finished command on screen: Enter re-runs it
        if (shellShown) {
            if (!shellBusy) runShell(shellCmd)
            return
        }
        if (mode !== "apps") {
            runAction(actionRow)
            return
        }
        if (filteredApps.length === 0) return
        const app = filteredApps[selectedIndex]
        root.recordUsage(app.entry.id)
        const entry = app.entry
        if (entry.runInTerminal) {
            if (!Config.defaultTerminal || Config.defaultTerminal.length === 0) {
                console.log("No defaultTerminal configured, cannot launch this terminal app:", entry.name)
                return
            }
            Quickshell.execDetached([Config.defaultTerminal, "-e", "sh", "-c", entry.command.join(" ")])
        } else {
            entry.execute()
        }
        root.closeRequested()
    }

    // one match per app: name tier first, then description
    function matchApp(q, a) {
        const name = Fuzzy.best(q, a.name.toLowerCase())
        if (name) return { tier: 0, score: name.score, positions: name.positions }
        const c = Fuzzy.ordered(q, a.comment.toLowerCase())
        if (c) return { tier: 1, score: Fuzzy.quality(c, a.comment.length), positions: [] }
        return null
    }

    // which characters to bold in a row's name, from that row's own match
    function matchPositions(app) {
        const q = searchQuery.toLowerCase()
        if (q.length === 0 || mode !== "apps") return []
        if (Config.appLauncherFuzzySearch) {
            const m = matchApp(q, app)
            return m ? m.positions : []
        }
        const i = app.name.toLowerCase().indexOf(q)
        if (i < 0) return []
        let pos = []
        for (let k = 0; k < q.length; k++) pos.push(i + k)
        return pos
    }

    // ---- derived state ----
    // rest of the top hit's name after what is typed, shown dimmed in the search box
    readonly property string ghostFull: {
        if (mode !== "apps" || searchQuery.length === 0 || results.length === 0) return ""
        const n = results[0].name
        return (n.length > searchQuery.length && n.toLowerCase().startsWith(searchQuery.toLowerCase())) ? n : ""
    }

    function acceptGhost() {
        if (ghostFull.length === 0) return
        searchInput.text = ghostFull
        searchInput.cursorPosition = ghostFull.length
    }

    // name with matched letters brighter and underlined
    function hlName(app) {
        const pos = root.matchPositions(app)
        const h = Fuzzy.highlight(app.name, pos)
        if (pos.length === 0) return h
        return h.split("<b>").join('<font color="' + Theme.fg1 + '"><u>').split("</b>").join("</u></font>")
    }

    // results plus the section each one sits under
    readonly property var rows: {
        const src = root.results
        let out = []
        for (let i = 0; i < src.length; i++) {
            const r = src[i]
            let sec = ""
            let top = false
            if (mode === "apps") {
                if (searchQuery.length === 0) {
                    sec = (i < 3 && root.usageCount(r.entry.id) > 0) ? "Frequently used" : "Applications"
                } else {
                    sec = i === 0 ? "Top hit" : "Applications"
                    top = i === 0
                }
            } else {
                sec = mode === "math" ? "Calculator" : mode === "web" ? "Search the web" : "Command"
                top = true
            }
            out.push({ item: r, sec: sec, top: top })
        }
        return out
    }

    // ---- ui ----

    // selected / hovered row fill, a step lighter than the bgD panel
    readonly property color selectedBg: Theme.bg1

    // press-to-run button used by the preview pane
    component PvButton: Rectangle {
        id: btn
        property string label: ""
        property string glyph: ""
        signal clicked
        Layout.fillWidth: true
        implicitHeight: 28
        radius: 9
        color: btnMa.containsMouse ? Theme.bg2 : Theme.bgD
        Behavior on color { ColorAnimation { duration: 120 } }

        Row {
            anchors.centerIn: parent
            spacing: 6
            Text {
                visible: btn.glyph.length > 0
                text: btn.glyph
                color: Theme.fg
                font { family: Theme.nerdFontFamily; pixelSize: 12 }
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                text: btn.label
                color: Theme.fg
                font { family: Theme.fontFamily; pixelSize: 11; weight: 500 }
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        MouseArea {
            id: btnMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: btn.clicked()
        }
    }

    // key cap + label, used by the mode hints
    component KeyHint: Row {
        property string keyText: ""
        property string label: ""
        property bool active: false
        spacing: 5

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: capText.implicitWidth + 9
            height: 15
            radius: 5
            color: Theme.bg1
            border.color: parent.active ? Theme.borderBgFocus : Theme.borderBg3
            border.width: 1
            Text {
                id: capText
                anchors.centerIn: parent
                text: parent.parent.keyText
                color: parent.parent.active ? Theme.fg : Theme.fg3
                font { family: Theme.fontFamily; pixelSize: 9; weight: 500 }
            }
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: parent.label
            color: parent.active ? Theme.fg3 : Theme.fg5
            font { family: Theme.fontFamily; pixelSize: 9; weight: 500 }
        }
    }

    // darker panel inside the lighter pill frame (the wallpaper switcher does the same)
    Rectangle {
        anchors.fill: parent
        radius: 21
        color: Theme.bgD
    }

    // ---- search bar -------------------------------------------------------
    Item {
        id: searchBar
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: root.searchHeight

        // search field
        Rectangle {
            anchors { left: parent.left; right: parent.right; leftMargin: root.inset; rightMargin: root.inset; verticalCenter: parent.verticalCenter }
            height: root.fieldHeight
            radius: 14
            // the field is focused whenever the panel is open, so only the border
            // reacts; a lighter fill would sit there permanently
            color: Theme.bg1
            border.color: searchInput.activeFocus ? Theme.borderBgFocus : Theme.borderBg3
            border.width: 1
            Behavior on border.color { ColorAnimation { duration: 140 } }
        }

        Text {
            id: searchGlyph
            text: "\uf422"
            color: searchInput.activeFocus ? Theme.fg3 : Theme.fg5
            font { family: Theme.nerdFontFamily; pixelSize: 15 }
            anchors.left: parent.left
            anchors.leftMargin: 20
            anchors.verticalCenter: parent.verticalCenter
            Behavior on color { ColorAnimation { duration: 120 } }
        }

        TextInput {
            id: searchInput
            anchors {
                left: searchGlyph.right; leftMargin: 8
                right: rightTools.left; rightMargin: 8
                verticalCenter: parent.verticalCenter
            }
            height: root.fieldHeight
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.fg
            font { family: Theme.fontFamily; pixelSize: 14 }
            selectionColor: Theme.fg4
            selectedTextColor: Theme.bgD
            clip: true
            selectByMouse: true

            onTextChanged: root.searchQuery = text

            Text {
                text: "Spotlight search"
                color: Theme.fg4
                font: searchInput.font
                scale: 0.95
                transformOrigin: Item.Center
                anchors.verticalCenter: parent.verticalCenter
                opacity: searchInput.text.length === 0 ? 1 : 0
                x: searchInput.text.length === 0 ? 0 : 6
                Behavior on opacity { NumberAnimation { duration: 120 } }
                Behavior on x { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            }

            // autocomplete ghost: the rest of the top hit's name, Tab or Right accepts
            Text {
                visible: root.ghostFull.length > 0 && searchInput.cursorPosition === searchInput.text.length
                x: searchInput.contentWidth
                anchors.verticalCenter: parent.verticalCenter
                text: root.ghostFull.slice(searchInput.text.length)
                color: Theme.fg6
                font: searchInput.font
            }

            Keys.onPressed: (event) => {
                if (root.pendingG && event.key !== Qt.Key_G) {
                    root.pendingG = false
                    gSeqTimer.stop()
                }
                if (event.key === Qt.Key_Down) {
                    root.keyboardNav = true
                    if (root.results.length > 0)
                        root.selectedIndex = (root.selectedIndex + 1) % root.results.length
                    event.accepted = true
                } else if (event.key === Qt.Key_Up) {
                    root.keyboardNav = true
                    if (root.results.length > 0)
                        root.selectedIndex = root.selectedIndex <= 0
                            ? root.results.length - 1
                            : root.selectedIndex - 1
                    event.accepted = true
                } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                    // apps: the full description, web: the full search url
                    if (root.mode === "apps" || root.mode === "web") root.descShown = !root.descShown
                    event.accepted = true
                } else if (event.key === Qt.Key_Right && root.ghostFull.length > 0
                           && searchInput.cursorPosition === searchInput.text.length) {
                    root.acceptGhost()
                    event.accepted = true
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    root.launchSelected()
                    event.accepted = true
                } else if (event.key === Qt.Key_Escape) {
                    // first Esc clears the input, second Esc closes the pill
                    if (searchInput.text.length > 0) {
                        searchInput.text = ""
                        root.descShown = false
                        root.pendingG = false
                        gSeqTimer.stop()
                        root.selectedIndex = 0
                    } else {
                        root.closeRequested()
                    }
                    event.accepted = true
                } else if (event.key === Qt.Key_G && root.searchQuery.length === 0) {
                    // gg to top, G to bottom; with search text g/G just types
                    root.keyboardNav = true
                    if (event.modifiers & Qt.ShiftModifier) {
                        if (root.results.length > 0) root.selectedIndex = root.results.length - 1
                        root.pendingG = false
                        gSeqTimer.stop()
                    } else if (root.pendingG) {
                        root.selectedIndex = 0
                        root.pendingG = false
                        gSeqTimer.stop()
                    } else {
                        root.pendingG = true
                        gSeqTimer.restart()
                    }
                    event.accepted = true
                }
            }
        }

        // mode chip + result counter
        RowLayout {
            id: rightTools
            anchors.right: parent.right
            anchors.rightMargin: 20
            anchors.verticalCenter: parent.verticalCenter
            spacing: 15

            Rectangle {
                id: modeChip
                visible: root.mode !== "apps"
                readonly property color tone: root.mode === "math" ? Theme.okShell
                    : root.mode === "web" ? Theme.ccActiveFg : Theme.warning
                Layout.preferredHeight: 16
                Layout.preferredWidth: modeChipText.implicitWidth + 15
                radius: 9
                color: Qt.alpha(tone, 0.16)
                Text {
                    id: modeChipText
                    anchors.centerIn: parent
                    text: root.mode
                    color: modeChip.tone
                    font { family: Theme.fontFamily; pixelSize: 10; weight: 300 }
                }
            }

            // selected / total, back up here next to the mode chip
            Text {
                text: root.results.length === 0
                    ? "0 / 0"
                    : (root.selectedIndex + 1) + " / " + root.results.length
                color: Theme.fg4
                font { family: Theme.fontFamily; pixelSize: 10; weight: 300 }
                anchors.right: parent.right
                anchors.rightMargin: 5
            }

        }
    }

    Rectangle {
        id: searchDivider
        anchors { left: parent.left; right: parent.right; top: searchBar.bottom }
        height: 1
        color: Theme.transparent
    }

    // ---- body: grouped list + preview pane ------------------------------
    Item {
        id: body
        anchors { left: parent.left; right: parent.right; top: searchDivider.bottom }
        height: root.bodyHeight

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: root.inset
            anchors.rightMargin: root.inset
            anchors.topMargin: root.topInset
            spacing: root.gap

            // ---- results list
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ListView {
                    id: appList
                    anchors.fill: parent
                    clip: true
                    model: root.rows
                    currentIndex: root.selectedIndex
                    highlightFollowsCurrentItem: false
                    spacing: 0
                    boundsBehavior: Flickable.StopAtBounds

                    // overlay scrollbar
                    ScrollBar.vertical: ScrollBar {
                        id: appScroll
                        policy: ScrollBar.AsNeeded
                        hoverEnabled: true
                        implicitWidth: 6
                        topPadding: 4
                        bottomPadding: 4
                        background: Item {}
                        contentItem: Rectangle {
                            readonly property bool thick: appScroll.hovered || barHover.hovered
                            readonly property bool showThumb: appScroll.active || thick || appList.moving || scrollHintTimer.running
                            implicitWidth: thick ? 6 : 4
                            radius: width / 2
                            color: Theme.fg4
                            opacity: showThumb ? 0.65 : 0
                            Behavior on opacity { NumberAnimation { duration: 200 } }
                            Behavior on implicitWidth { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        }
                    }

                    // scrollbar hover strip
                    Item {
                        z: 2
                        anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                        width: 12
                        HoverHandler { id: barHover }
                    }

                    // sliding selection pill, sits under the row body only (not the section label)
                    highlight: Rectangle {
                        x: 0
                        y: appList.currentItem ? appList.currentItem.y + appList.currentItem.rowY : -999
                        width: appList.width - 10
                        height: appList.currentItem ? appList.currentItem.bodyH : root.rowH
                        radius: 10
                        color: root.selectedBg
                        Behavior on y {
                            NumberAnimation { duration: 220; easing.type: Easing.OutBack; easing.overshoot: 1.1 }
                        }
                        Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                    }

                    delegate: Item {
                        id: rowDelegate
                        width: appList.width

                        readonly property var d: modelData.item
                        readonly property bool selected: index === root.selectedIndex
                        readonly property bool showHeader: index === 0
                            || root.rows[index - 1].sec !== modelData.sec
                        readonly property int bodyH: modelData.top ? root.topRowH : root.rowH
                        readonly property int rowY: showHeader ? root.headerH : 0
                        readonly property var iconSrc: Quickshell.iconPath(d.icon || "", true)

                        height: rowY + bodyH

                        // staggered reveal: fade + slide up, capped so long lists don't lag
                        property real reveal: 0
                        opacity: reveal
                        transform: Translate { y: (1 - rowDelegate.reveal) * 8 }

                        SequentialAnimation {
                            id: revealAnim
                            PauseAnimation { duration: Math.min(index, 9) * 22 }
                            NumberAnimation {
                                target: rowDelegate; property: "reveal"
                                from: 0; to: 1; duration: 220; easing.type: Easing.OutCubic
                            }
                        }
                        Component.onCompleted: revealAnim.start()

                        Connections {
                            target: root
                            function onShownChanged() {
                                if (root.shown) {
                                    rowDelegate.reveal = 0
                                    revealAnim.restart()
                                }
                            }
                        }

                        // section label
                        Text {
                            visible: rowDelegate.showHeader
                            x: 10
                            y: 5
                            text: modelData.sec
                            color: Theme.fg6
                            font { family: Theme.fontFamily; pixelSize: 9; weight: 500 }
                        }

                        Item {
                            id: rowBody
                            y: rowDelegate.rowY
                            width: parent.width
                            height: rowDelegate.bodyH

                            // press feedback
                            scale: rowHover.pressed ? 0.98 : 1
                            Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutQuad } }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 9

                                IconImage {
                                    visible: !!rowDelegate.iconSrc
                                    Layout.preferredWidth: modelData.top ? 31 : 23
                                    Layout.preferredHeight: modelData.top ? 31 : 23
                                    Layout.alignment: Qt.AlignVCenter
                                    source: rowDelegate.iconSrc
                                    asynchronous: false
                                    scale: rowDelegate.selected ? 1.08 : 1
                                    Behavior on scale { NumberAnimation { duration: 300; easing.type: Easing.OutBack; easing.overshoot: 1.6 } }
                                }

                                // fallback glyph in a soft circle when the icon is missing
                                Rectangle {
                                    visible: !rowDelegate.iconSrc
                                    Layout.preferredWidth: modelData.top ? 31 : 23
                                    Layout.preferredHeight: modelData.top ? 31 : 23
                                    Layout.alignment: Qt.AlignVCenter
                                    radius: width / 2
                                    color: Theme.bg4
                                    Text {
                                        anchors.centerIn: parent
                                        text: rowDelegate.d.glyph
                                            ? rowDelegate.d.glyph
                                            : (rowDelegate.d.name.length > 0 ? rowDelegate.d.name[0].toUpperCase() : "?")
                                        color: Theme.fg
                                        font { family: Theme.fontFamily; pixelSize: modelData.top ? 13 : 11; weight: 500 }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    spacing: 1

                                    Text {
                                        text: root.hlName(rowDelegate.d)
                                        textFormat: Text.StyledText
                                        color: root.mode === "apps" && root.searchQuery.length > 0 ? Theme.fg3 : Theme.fg
                                        font { family: Theme.fontFamily; pixelSize: modelData.top ? 12 : 11; weight: 500 }
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                    // the top hit and single action rows carry a subtitle
                                    Text {
                                        visible: modelData.top && text.length > 0
                                        text: rowDelegate.d.comment || ""
                                        color: Theme.fg4
                                        font { family: Theme.fontFamily; pixelSize: 9; weight: 500 }
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }
                            }

                            MouseArea {
                                id: rowHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: {
                                    root.keyboardNav = false
                                    root.selectedIndex = index
                                }
                                onClicked: {
                                    root.selectedIndex = index
                                    root.launchSelected()
                                }
                            }
                        }
                    }

                    // empty state
                    Text {
                        anchors.centerIn: parent
                        text: "No apps found"
                        color: Theme.fg3
                        font { family: Theme.fontFamily; pixelSize: 10 }
                        opacity: root.mode === "apps" && root.rows.length === 0 ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity { NumberAnimation { duration: 180 } }
                    }
                }

                // bottom fade
                Rectangle {
                    z: 3
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                    height: 42
                    bottomLeftRadius: 12
                    opacity: appList.contentHeight > appList.height && !appList.atYEnd ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.alpha(Theme.bgD, 0) }
                        GradientStop { position: 0.65; color: Qt.alpha(Theme.bgD, 0.78) }
                        GradientStop { position: 1; color: Theme.bgD }
                    }
                }
            }

            // ---- preview pane and mode hints
            Item {
                Layout.preferredWidth: root.previewWidth
                Layout.fillHeight: true

                Rectangle {
                    id: previewPane
                    anchors { left: parent.left; right: parent.right; top: parent.top }
                    height: root.previewSize
                    clip: true
                    radius: 12
                    color: Theme.bg1
                    border.color: Theme.borderBg3
                    border.width: 1

                    StackLayout {
                        anchors.fill: parent
                        anchors.margins: 14
                        currentIndex: root.mode === "apps" ? 0 : root.mode === "math" ? 1 : root.mode === "web" ? 2 : 3

                        // 0 - app
                        Item {
                            ColumnLayout {
                                id: appPv
                                width: parent.width
                                // can overflow the clipped pane when expanded
                                height: Math.max(parent.height, implicitHeight)
                                spacing: 6
                                readonly property var cur: root.mode === "apps" && root.selectedIndex < root.results.length
                                    ? root.results[root.selectedIndex] : null
                                readonly property var src: cur ? Quickshell.iconPath(cur.icon || "", true) : ""
                                readonly property int opened: cur ? root.usageCount(cur.entry.id) : 0

                                IconImage {
                                    visible: !!appPv.src
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.preferredWidth: 48
                                    Layout.preferredHeight: 48
                                    source: appPv.src
                                    asynchronous: false
                                }
                                Rectangle {
                                    visible: !appPv.src && appPv.cur !== null
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.preferredWidth: 48
                                    Layout.preferredHeight: 48
                                    radius: 24
                                    color: Theme.bg4
                                    Text {
                                        anchors.centerIn: parent
                                        text: appPv.cur && appPv.cur.name.length > 0 ? appPv.cur.name[0].toUpperCase() : "?"
                                        color: Theme.fg
                                        font { family: Theme.fontFamily; pixelSize: 20; weight: 500 }
                                    }
                                }
                                MarqueeText {
                                    Layout.alignment: Qt.AlignHCenter
                                    maxWidth: appPv.width
                                    slideMsPerPx: 20
                                    minSlideDuration: 1000
                                    text: appPv.cur ? appPv.cur.name : ""
                                    color: Theme.fg
                                    font { family: Theme.fontFamily; pixelSize: 13; weight: 500 }
                                }
                                MarqueeText {
                                    Layout.alignment: Qt.AlignHCenter
                                    maxWidth: appPv.width
                                    slideMsPerPx: 20
                                    minSlideDuration: 1000
                                    text: appPv.cur && appPv.cur.entry.genericName ? appPv.cur.entry.genericName : "Application"
                                    color: Theme.fg4
                                    font { family: Theme.fontFamily; pixelSize: 10; weight: 500 }
                                }
                                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; Layout.topMargin: 2; color: Theme.borderBg3 }
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: "Opened"; color: Theme.fg5; font { family: Theme.fontFamily; pixelSize: 10 } }
                                    Item { Layout.fillWidth: true }
                                    Text {
                                        text: appPv.opened === 0 ? "never"
                                            : appPv.opened + (appPv.opened === 1 ? " time" : " times")
                                        color: Theme.fg3
                                        font { family: Theme.fontFamily; pixelSize: 10 }
                                    }
                                }

                                // collapsed by default; Tab expands
                                Item {
                                    id: descBox
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.minimumHeight: 0
                                    Layout.preferredHeight: root.descShown ? descMeasure.implicitHeight : 0
                                    Behavior on Layout.preferredHeight {
                                        NumberAnimation { duration: root.openDuration; easing.type: Easing.OutCubic }
                                    }
                                    clip: true

                                    Text {
                                        id: descMeasure
                                        visible: false
                                        width: descBox.width
                                        text: appPv.cur ? appPv.cur.comment : ""
                                        wrapMode: Text.WordWrap
                                        font: descText.font
                                    }
                                    Text {
                                        id: descText
                                        anchors.fill: parent
                                        text: appPv.cur ? appPv.cur.comment : ""
                                        color: root.descShown ? Theme.fg3 : Theme.fg4
                                        font { family: Theme.fontFamily; pixelSize: 10; weight: 500 }
                                        wrapMode: Text.WordWrap
                                        elide: root.descShown ? Text.ElideNone : Text.ElideRight
                                        verticalAlignment: Text.AlignTop
                                        Behavior on color { ColorAnimation { duration: 180 } }
                                    }
                                }
                                PvButton {
                                    visible: appPv.cur !== null
                                    label: "Open"
                                    glyph: "\uf04b"
                                    onClicked: root.launchSelected()
                                }
                            }
                        }

                        // 1 - math
                        ColumnLayout {
                            spacing: 6
                            MarqueeText {
                                Layout.alignment: Qt.AlignHCenter
                                maxWidth: parent.width
                                slideMsPerPx: 20
                                minSlideDuration: 1000
                                text: root.modeArg.length > 0 ? root.modeArg : "Calculator"
                                color: Theme.fg4
                                font { family: Theme.fontFamily; pixelSize: 11 }
                            }
                            Item { Layout.fillHeight: true }
                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                                readonly property bool ok: root.calc !== null && root.calc.ok
                                text: root.modeArg === "" ? "" : (ok ? root.calc.text : (root.calc ? root.calc.error : ""))
                                color: ok ? Theme.fg : Theme.deleting
                                font { family: Theme.fontFamily; pixelSize: !ok ? 14 : (text.length > 8 ? 18 : 26); weight: 500 }
                                wrapMode: Text.WrapAnywhere
                            }
                            Item { Layout.fillHeight: true }
                            PvButton {
                                visible: root.calc !== null && root.calc.ok && root.modeArg !== ""
                                label: "Copy result"
                                glyph: "\uf0c5"
                                onClicked: root.runAction(root.actionRow)
                            }
                        }

                        // 2 - web
                        Item {
                            ColumnLayout {
                                id: webPv
                                width: parent.width
                                height: Math.max(parent.height, implicitHeight)
                                spacing: 6
                                Rectangle {
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.preferredWidth: 40
                                    Layout.preferredHeight: 40
                                    radius: 20
                                    color: Theme.bg3
                                    Text {
                                        anchors.centerIn: parent
                                        text: "\uf0ac"
                                        color: Theme.fg3
                                        font { family: Theme.nerdFontFamily; pixelSize: 20 }
                                    }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    text: "Search the web"
                                    color: Theme.fg
                                    font { family: Theme.fontFamily; pixelSize: 13; weight: 500 }
                                }
                                MarqueeText {
                                    Layout.alignment: Qt.AlignHCenter
                                    maxWidth: webPv.width
                                    slideMsPerPx: 20
                                    minSlideDuration: 1000
                                    text: root.modeArg.length > 0 ? root.modeArg : "type a query"
                                    color: root.modeArg.length > 0 ? Theme.fg2 : Theme.fg5
                                    font { family: Theme.fontFamily; pixelSize: 11 }
                                }
                                // url, expanded on Tab
                                Item {
                                    id: urlBox
                                    visible: root.modeArg.length > 0
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.minimumHeight: 0
                                    Layout.preferredHeight: root.descShown ? urlMeasure.implicitHeight : 0
                                    Behavior on Layout.preferredHeight {
                                        NumberAnimation { duration: root.openDuration; easing.type: Easing.OutCubic }
                                    }
                                    clip: true

                                    Text {
                                        id: urlMeasure
                                        visible: false
                                        width: urlBox.width
                                        text: root.webUrl(root.modeArg)
                                        wrapMode: Text.WrapAnywhere
                                        font: urlText.font
                                    }
                                    Text {
                                        id: urlText
                                        anchors.fill: parent
                                        text: root.webUrl(root.modeArg)
                                        color: root.descShown ? Theme.fg3 : Theme.fg4
                                        font { family: Theme.fontFamily; pixelSize: 10 }
                                        wrapMode: Text.WrapAnywhere
                                        elide: root.descShown ? Text.ElideNone : Text.ElideRight
                                        verticalAlignment: Text.AlignTop
                                        Behavior on color { ColorAnimation { duration: 180 } }
                                    }
                                }
                                Item { visible: root.modeArg.length === 0; Layout.fillHeight: true }
                                PvButton {
                                    visible: root.modeArg.length > 0
                                    label: "Open in browser"
                                    glyph: "\uf08e"
                                    onClicked: root.runAction(root.actionRow)
                                }
                            }
                        }

                        // 3 - shell
                        ColumnLayout {
                            spacing: 6
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Text {
                                    text: "\uf4b5"
                                    color: Theme.fg4
                                    font { family: Theme.nerdFontFamily; pixelSize: 13 }
                                }
                                Text {
                                    text: Config.defaultTerminal || "terminal"
                                    color: Theme.fg4
                                    font { family: Theme.fontFamily; pixelSize: 10; weight: 500 }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 9
                                color: Theme.bgD
                                border.color: Theme.borderBg2
                                border.width: 1

                                Flickable {
                                    id: outputFlick
                                    anchors.fill: parent
                                    anchors.margins: 9
                                    contentWidth: width
                                    contentHeight: outputText.implicitHeight
                                    clip: true
                                    boundsBehavior: Flickable.StopAtBounds
                                    interactive: contentHeight > height

                                    Text {
                                        id: outputText
                                        width: outputFlick.width
                                        text: root.shellShown
                                            ? (root.shellText.length > 0 ? root.shellText
                                                : (root.shellBusy ? "running…" : "(no output)"))
                                            : (root.modeArg.length > 0 ? "press enter to run" : "type a command")
                                        color: root.shellShown ? Theme.fg2 : Theme.fg5
                                        font { family: Theme.nerdFontFamily; pixelSize: 11 }
                                        wrapMode: Text.WrapAnywhere
                                    }

                                    ScrollBar.vertical: ScrollBar {
                                        policy: ScrollBar.AsNeeded
                                        implicitWidth: 3
                                        background: Item {}
                                        contentItem: Rectangle {
                                            implicitWidth: 3
                                            radius: 2
                                            color: Theme.fg4
                                            opacity: parent.active ? 0.7 : 0
                                            Behavior on opacity { NumberAnimation { duration: 200 } }
                                        }
                                    }
                                }
                            }

                            Text {
                                visible: root.shellShown
                                Layout.leftMargin: 2
                                text: root.shellBusy ? "running.."
                                    : (root.shellExit === 0 ? "\uf42e exit 0" : "✕ exit " + root.shellExit)
                                color: root.shellBusy ? Theme.fg4
                                    : (root.shellExit === 0 ? Theme.okShell : Theme.deleting)
                                font { family: Theme.fontFamily; pixelSize: 10; weight: 500 }
                            }

                            PvButton {
                                visible: root.modeArg.length > 0 && !root.shellBusy
                                label: root.shellShown ? "Run again" : "Run"
                                glyph: "\uf04b"
                                onClicked: root.launchSelected()
                            }
                        }
                    }
                }

                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    spacing: 12
                    KeyHint { visible: root.mode === "apps"; keyText: "="; label: "calc"; active: root.mode === "math" }
                    KeyHint { visible: root.mode === "apps"; keyText: "?"; label: "web"; active: root.mode === "web" }
                    KeyHint { visible: root.mode === "apps"; keyText: ">"; label: "cmd"; active: root.mode === "shell" }
                    KeyHint { visible: root.mode !== "apps"; keyText: "up/down"; label: "select" }
                    KeyHint { visible: root.mode !== "apps"; keyText: "enter"; label: root.mode === "shell" ? "run" : root.mode === "math" ? "copy" : "search" }
                    KeyHint { visible: root.mode === "web"; keyText: "tab"; label: "details" }
                }
            }
        }
    }
}
