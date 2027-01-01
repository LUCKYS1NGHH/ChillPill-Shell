import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell.Widgets
import PillBackend

Item {
    id: root
    clip: true

    property bool shown: false
    // preview description expanded (Tab)
    property bool descShown: false
    property bool descAnim: false   // true only for a Tab press, so opening never animates
    property int selectedIndex: 0
    property string searchQuery: ""
    property bool pendingG: false
    property var appsCache: []

    // usage cache, shell history counts and user apps live in C++ (backend/AppStats)
    AppStats { id: stats }
    readonly property var usage: stats.usage // desktop entry id -> launch count

    // launches from here + times typed in a shell. History is re-read, never added
    // into the cache file, so nothing gets counted twice
    function usageCount(id) {
        return (root.usage[id] || 0) + (root.shellById[id] || 0)
    }

    readonly property var shellUsage: stats.shellUsage // program name -> times in history
    readonly property var shellById: {
        let out = {}
        for (let i = 0; i < appsCache.length; i++) {
            const e = appsCache[i].entry
            const key = execKey(e.command)
            if (key && shellUsage[key]) out[e.id] = shellUsage[key]
        }
        return out
    }

    // program a desktop entry runs; "" if it is only a wrapper around something else
    function execKey(cmd) {
        if (!cmd) return ""
        let i = 0
        while (i < cmd.length && (/(^|[/])env$/.test(cmd[i]) || /^[A-Za-z_][A-Za-z0-9_]*=/.test(cmd[i]))) i++
        if (i >= cmd.length) return ""
        const prog = cmd[i].split("/").pop()
        let rest = []
        for (let k = i + 1; k < cmd.length; k++)
            if (!cmd[k].startsWith("-") && !cmd[k].startsWith("@@")) rest.push(cmd[k])
        if (prog === "flatpak") return rest.length > 1 && rest[0] === "run" ? "flatpak:" + rest[1] : ""
        if (prog === "sh" || prog === "bash" || prog === "zsh" || prog === "fish" || rest.length > 0) return ""
        return prog
    }

    // ---- extra app info shown in the preview pane ----
    readonly property var userApps: stats.userApps // ids of .desktop files in ~/.local/share/applications
    // nerd font icon: flatpak box, user, or system monitor
    function sourceGlyph(entry) {
        const cmd = entry.command
        if (cmd && cmd.length && String(cmd[0]).split("/").pop() === "flatpak") return "\uf1b2"
        return root.userApps[entry.id] ? "\uf007" : "\uf108"
    }

    // [label, value] rows; details adds the extra ones
    function appInfo(entry, details) {
        if (!entry) return []
        const n = root.usageCount(entry.id)
        let rows = [["Opened", n === 0 ? "never" : n + (n === 1 ? " time" : " times")]]
        if (!details) return rows

        const t = root.usage["last:" + entry.id]
        const m = t ? Math.floor((Date.now() - t) / 60000) : -1
        rows.push(["Last used", m < 0 ? "never" : m < 1 ? "just now" : m < 60 ? m + "m ago"
            : m < 1440 ? Math.floor(m / 60) + "h ago" : Math.floor(m / 1440) + "d ago"])

        const main = ["System", "Utility", "Development", "Network", "AudioVideo",
                      "Graphics", "Office", "Game", "Education", "Science", "Settings"]
        const found = Array.from(entry.categories || []).find(c => main.indexOf(c) >= 0)
        if (found) rows.push(["Category", found])
        return rows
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
        stats.recordLaunch(id, currentDayPart())
    }

    // ---- mode prefixes: = math, ? web, > shell ----
    readonly property string mode: {
        const c = searchQuery.charAt(0)
        if (c === "=") return "math"
        if (c === "?") return "web"
        if (c === ">") return "shell"
        if (c === "/") return "files"
        return "apps"
    }
    readonly property string modeArg: searchQuery.slice(1).trim()
    readonly property var calc: mode === "math" ? (convertUnits(modeArg) || Calc.evaluate(modeArg)) : null

    // ---- unit conversion: "= 5 km to mi" ----
    // each group: unit -> size in the group's base unit
    readonly property var unitGroups: [
        { mm: 0.001, cm: 0.01, m: 1, km: 1000, in: 0.0254, ft: 0.3048, yd: 0.9144, mi: 1609.344, nmi: 1852 },
        { mg: 0.000001, g: 0.001, kg: 1, t: 1000, oz: 0.028349523125, lb: 0.45359237, st: 6.35029318 },
        { ml: 0.001, l: 1, tsp: 0.00492892159375, tbsp: 0.01478676478125, floz: 0.0295735295625,
          cup: 0.2365882365, pt: 0.473176473, qt: 0.946352946, gal: 3.785411784 },
        { ms: 0.001, s: 1, min: 60, h: 3600, d: 86400, wk: 604800, yr: 31557600 },
        { b: 1, kb: 1e3, mb: 1e6, gb: 1e9, tb: 1e12, kib: 1024, mib: 1048576, gib: 1073741824, tib: 1099511627776 },
        { "m/s": 1, "km/h": 1 / 3.6, mph: 0.44704, kn: 1852 / 3600 },
        { cm2: 0.0001, m2: 1, km2: 1e6, ft2: 0.09290304, acre: 4046.8564224, ha: 10000 }
    ]
    readonly property var unitAliases: ({
        meter: "m", meters: "m", mile: "mi", miles: "mi", inch: "in", inches: "in", foot: "ft", feet: "ft",
        lbs: "lb", pound: "lb", pounds: "lb", gram: "g", grams: "g", litre: "l", liter: "l", liters: "l",
        sec: "s", secs: "s", mins: "min", hr: "h", hrs: "h", hour: "h", hours: "h", day: "d", days: "d",
        week: "wk", weeks: "wk", year: "yr", years: "yr", kmh: "km/h", kph: "km/h",
        celsius: "c", fahrenheit: "f", kelvin: "k"
    })

    // null = not a conversion, so the calculator handles it
    function convertUnits(text) {
        const m = text.trim().toLowerCase().match(/^(-?(?:[0-9]+[.]?[0-9]*|[.][0-9]+)) *([a-z/°]+2?) +(?:to|in|as) +([a-z/°]+2?)$/)
        if (!m) return null
        const norm = u => { u = u.replace("°", ""); return unitAliases[u] || u }
        const value = Number(m[1]), from = norm(m[2]), to = norm(m[3])
        const done = n => ({ ok: true, text: String(Number(n.toPrecision(7))) + " " + to })

        const temps = ["c", "f", "k"]
        if (temps.indexOf(from) >= 0 && temps.indexOf(to) >= 0) {
            const c = from === "c" ? value : from === "f" ? (value - 32) * 5 / 9 : value - 273.15
            return done(to === "c" ? c : to === "f" ? c * 9 / 5 + 32 : c + 273.15)
        }
        for (let i = 0; i < unitGroups.length; i++) {
            const g = unitGroups[i]
            if (g.hasOwnProperty(from) && g.hasOwnProperty(to)) return done(value * g[from] / g[to])
        }
        return { ok: false, error: "can't convert " + from + " to " + to }
    }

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
        if (mode === "files") {
            const name = modeArg.length < 2 ? "search files" : fileRan === modeArg && !fileProc.running ? "no files found" : "searching..."
            return { glyph: "\uf002", name: name, comment: "type at least 2 characters", action: "none" }
        }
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
        : mode === "files" && fileResults.length > 0 ? fileResults
        : (actionRow ? [actionRow] : [])

    // ---- file search ( / ): fd in $HOME, find as the fallback ----
    property var fileResults: []
    property string fileRan: ""   // query the current results belong to
    readonly property string fileQuery: mode === "files" ? modeArg : ""
    onFileQueryChanged: {
        if (fileQuery.length < 2) { fileResults = []; fileRan = "" }
        else fileDebounce.restart()
    }

    function startFileSearch() {
        if (fileProc.running || fileQuery.length < 2) return
        fileRan = fileQuery
        // the query is passed as $1, so the shell never interprets it
        fileProc.command = ["sh", "-c",
            'q=$1; shift; fd=$(command -v fd || command -v fdfind); '
            + 'if [ -n "$fd" ]; then '
            + '  for x do set -- "$@" --exclude "$x"; shift; done; '
            + '  "$fd" --max-results 30 --fixed-strings --ignore-case "$@" -- "$q" "$HOME"; '
            + 'else '
            + '  for x do set -- "$@" -o -name "$x"; shift; done; '
            + '  find "$HOME" \\( -name ".*" "$@" \\) -prune -o -iname "*$q*" -print 2>/dev/null | head -n 30; '
            + 'fi',
            "sh", fileRan].concat(fileExcludes)
        fileProc.running = true
    } 

    function fileRow(path) {
        const clean = path.replace(/[/]+$/, "")
        const cut = clean.lastIndexOf("/")
        const name = clean.slice(cut + 1)
        const image = /[.](png|jpe?g|webp|gif|bmp|svg)$/i.test(name)
        const video = /[.](mp4|mkv|webm|mov|avi|m4v|flv|wmv)$/i.test(name)
        const glyph = path.endsWith("/") ? "\uf07b"
            : /[.](deb|rpm|flatpak|flatpakref|snap|xbps|apk)$|[.]pkg[.]tar[.](zst|xz)$/i.test(name) ? "\uf487"
            : /[.](exe|msi)$/i.test(name) ? "\ue62a"
            : /[.]dmg$/i.test(name) ? "\uf302"
            : video ? "\uf03d"
            : image ? "\uf03e" : "\uf15b"
        return { video: video, image: image, glyph: glyph, name: name,
                 comment: clean.slice(0, cut), path: clean, action: "file" }
    }

    Timer { id: fileDebounce; interval: 200; onTriggered: root.startFileSearch() }
    Process {
        id: fileProc
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.fileRan === root.fileQuery)
                    root.fileResults = this.text.split("\n").filter(l => l.length > 0).map(root.fileRow)
            }
        }
        // the query moved on while this search ran: search again
        onExited: if (root.fileRan !== root.fileQuery) fileDebounce.restart()
    }

    Process {
        id: shellProc
        running: false
        stdout: StdioCollector { onStreamFinished: root.shellOut = this.text }
        stderr: StdioCollector { onStreamFinished: root.shellErr = this.text }
        onExited: (exitCode) => root.shellExit = exitCode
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
        if (row.action === "file") {
            Quickshell.execDetached(["xdg-open", row.path])
            closeRequested()
        } else if (row.action === "copy") {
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
    readonly property int contentWidth: 481
    readonly property int contentHeight: 278
    width: contentWidth
    height: contentHeight
    implicitWidth: contentWidth
    implicitHeight: contentHeight
    // content sits `inset` px from the panel edge, `gap` px between the list and the
    // pane. a bit roomier than the switcher's 5 so the panel doesn't feel cramped
    readonly property int inset: 10
    readonly property int gap: 10
    readonly property int topInset: 3
    readonly property int fieldHeight: 28
    // top margin + header column + 8px gap (1px divider and topInset make up the rest)
    readonly property int searchHeight: inset + headerColumn.height + 8 - 1 - topInset
    readonly property int footerHeight: 31   // 8 + 15px key cap + 8
    readonly property int bodyHeight: height - searchHeight - 1
    readonly property int previewSize: bodyHeight - topInset - footerHeight
    readonly property int previewWidth: Math.round(width * 190 / 380)   // ThemePicker's ratio
    readonly property int listWidth: width - inset * 2 - gap - previewWidth
    readonly property int headerH: 20   // section label above a group
    readonly property int rowH: 30      // plain row: even, so a 20px icon centres on whole pixels
    readonly property int topRowH: 38   // top hit / single action row

    // shared motion duration
    readonly property int openDuration: 200

    // folder names or globs to skip
    readonly property var fileExcludes: Config.spotlightExcludeThemInSearch

    // open/close: fade + gentle scale that grows down from the top edge
    visible: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    transformOrigin: Item.Top
    scale: shown ? 1 : 0.94
    Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

    property var filteredApps: {
        if (mode !== "apps") return []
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
            const n = a.lname
            if (n.startsWith(q)) starts.push(a)
            else if (n.includes(q)) contains.push(a)
            else if (a.lcomment.includes(q)) comment.push(a)
        }
        starts.sort(byUse)
        contains.sort(byUse)
        comment.sort(byUse)
        return starts.concat(contains, comment)
    }

    onResultsChanged: selectedIndex = 0

    // keep the selection visible when moved by keyboard / on reset
    onSelectedIndexChanged: {
        descAnim = false
        descShown = false
        if (keyboardNav) {
            appList.positionViewAtIndex(selectedIndex, ListView.Contain)
            scrollHintTimer.restart()
        }
    }
    // an expansion only belongs to the mode it was opened in
    onModeChanged: { descAnim = false; descShown = false }
    property bool keyboardNav: false

    Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            if (root.appsCache.length === 0 || root.shown) loadApps()
            else root.appsDirty = true
        }
    }

    onShownChanged: {
        if (shown) {
            if (appsDirty) loadApps()
            stats.refresh()
            searchQuery = ""
            searchInput.text = ""
            hintIndex = 0
            dayPart = currentDayPart()
            hintSeed = Math.random()
            selectedIndex = 0
            descAnim = false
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
        dayPart = currentDayPart()
        stats.refresh()
    }

    property bool appsDirty: true
    function loadApps() {
        let entries = DesktopEntries.applications ? DesktopEntries.applications.values : []
        let list = []
        for (let i = 0; i < entries.length; i++) {
            let e = entries[i]
            list.push({
                name: e.name,
                comment: e.comment || "",
                icon: e.icon,
                // computed once here, not on every keystroke or row
                lname: (e.name || "").toLowerCase(),
                lcomment: (e.comment || "").toLowerCase(),
                iconSrc: Quickshell.iconPath(e.icon || "", true),
                entry: e
            })
        }
        list.sort((a, b) => a.name.localeCompare(b.name))
        appsCache = list
        appsDirty = false
    }

    function launchSelected() {
        // finished command on screen: Enter re-runs it
        if (shellShown) {
            if (!shellBusy) runShell(shellCmd)
            return
        }
        if (mode !== "apps") {
            runAction(results[selectedIndex])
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
        const name = Fuzzy.best(q, a.lname)
        if (name) return { tier: 0, score: name.score, positions: name.positions }
        const c = Fuzzy.ordered(q, a.lcomment)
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
                sec = mode === "files" ? "Files" : mode === "math" ? "Calculator" : mode === "web" ? "Search the web" : "Command"
                top = r.action !== "file"
            }
            out.push({ item: r, sec: sec, top: top })
        }
        return out
    }

    // ---- rotating search box suggestions ----
    property int hintIndex: 0
    property string dayPart: ""   // set on every open
    property real hintSeed: 0     // picks a different unused app each open

    function currentDayPart() {
        const h = new Date().getHours()
        return h < 5 ? "night" : h < 12 ? "morning" : h < 17 ? "afternoon" : h < 22 ? "evening" : "night"
    }

    // each hint: text shown, plus what Right arrow types in (if anything)
    readonly property var hints: {
        const app = (label, name) => ({ text: label + ' "' + name + '"', fill: name })
        const slot = a => root.usage[dayPart + ":" + a.entry.id] || 0
        let out = []

        // your habit at this time of day
        const now = appsCache.filter(a => slot(a) > 1).sort((a, b) => slot(b) - slot(a))[0]
        if (now) out.push(app(dayPart === "night" ? "late night?" : "this " + dayPart + "?", now.name))

        // favourites
        const top = appsCache.filter(a => usageCount(a.entry.id) > 0 && a !== now)
            .sort((a, b) => usageCount(b.entry.id) - usageCount(a.entry.id)).slice(0, 2)
        for (let i = 0; i < top.length; i++) out.push(app("try", top[i].name))

        // something you never opened
        const unused = appsCache.filter(a => usageCount(a.entry.id) === 0)
        if (unused.length > 0) out.push(app("never opened", unused[Math.floor(hintSeed * unused.length)].name))

        out.push({ text: "= to calculate", fill: "=" })
        out.push({ text: "= 5 km to mi", fill: "=5 km to mi" })
        out.push({ text: "? to search the web", fill: "?" })
        out.push({ text: "> to run a command", fill: ">" })
        out.push({ text: "/ to find files", fill: "/" })
        return out
    }
    readonly property var hint: hints[hintIndex % hints.length]

    Timer {
        interval: 2500
        repeat: true
        running: root.shown && root.searchQuery.length === 0
        onTriggered: root.hintIndex = (root.hintIndex + 1) % root.hints.length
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
        radius: 24
        color: Theme.bgD
    }

    // ---- header + search box ----------------------------------------------
    Item {
        id: searchBar
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: root.searchHeight

        // same structure as Cliphist: margins 10 (top/sides), spacing 8 (below header)
        Column {
            id: headerColumn
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.inset }
            spacing: 8

            RowLayout {
                width: parent.width
                height: titleText.implicitHeight
                spacing: 10

                Text {
                    id: titleText
                    text: "Spotlight"
                    color: Theme.fg2
                    font { family: Theme.fontFamily; pixelSize: 12; weight: 600 }
                    Layout.leftMargin: 4
                    Layout.fillWidth: true
                }

                Rectangle {
                    id: modeChip
                    visible: root.mode !== "apps"
                    readonly property color tone: root.mode === "math" ? Theme.okShell
                        : root.mode === "web" ? Theme.ccActiveFg : Theme.warning
                    Layout.preferredHeight: titleText.implicitHeight
                    Layout.preferredWidth: modeChipText.implicitWidth + 15
                    radius: height / 2
                    color: Qt.alpha(tone, 0.16)
                    Text {
                        id: modeChipText
                        anchors.centerIn: parent
                        text: root.mode
                        color: modeChip.tone
                        font { family: Theme.fontFamily; pixelSize: 9; weight: 300 }
                    }
                }

                Text {
                    text: root.results.length === 0
                        ? "0 / 0"
                        : (root.selectedIndex + 1) + " / " + root.results.length
                    color: Theme.fg4
                    font { family: Theme.fontFamily; pixelSize: 10; weight: 300 }
                    Layout.rightMargin: 6
                }
            }

            // search box
            Rectangle {
                width: parent.width
                height: root.fieldHeight
                radius: 8
                color: Theme.bg3
                border.color: searchInput.activeFocus ? Theme.borderBgFocus : Theme.borderBg
                border.width: 1

                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.fg
                    font { family: Theme.fontFamily; pixelSize: 10 }
                    selectionColor: Theme.fg4
                    selectedTextColor: Theme.bgD
                    selectByMouse: true
                    clip: true

                    onTextChanged: root.searchQuery = text

                    // suggestion placeholder, cross-fades between hints
                    Text {
                        id: hintText
                        text: root.hint.text
                        color: Theme.accent
                        font: searchInput.font
                        visible: searchInput.text.length === 0
                        anchors.verticalCenter: parent.verticalCenter
                        Behavior on text {
                            SequentialAnimation {
                                NumberAnimation { target: hintText; property: "opacity"; to: 0; duration: 120 }
                                PropertyAction {}
                                NumberAnimation { target: hintText; property: "opacity"; to: 1; duration: 120 }
                            }
                        }
                    }

                    // example shown right after a mode prefix
                    Text {
                        visible: text.length > 0
                        x: searchInput.contentWidth
                        anchors.verticalCenter: parent.verticalCenter
                        text: searchInput.text === "=" ? " 12 * (3 + 4)"
                            : searchInput.text === "?" ? " how to exit vim"
                            : searchInput.text === ">" ? " uname -r"
                            : searchInput.text === "/" ? " resume" : ""
                        color: Theme.fg6
                        font: searchInput.font
                    }

                    // autocomplete ghost: the rest of the top hit's name, Right arrow accepts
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
                            if (root.mode === "apps" || root.mode === "web") { root.descAnim = true; root.descShown = !root.descShown }
                            event.accepted = true
                        } else if (event.key === Qt.Key_Right && searchInput.text.length === 0) {
                            searchInput.text = root.hint.fill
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
                                root.descAnim = false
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
                    anchors.bottomMargin: 8   // lines up with the key hints
                    clip: true
                    model: root.rows
                    currentIndex: root.selectedIndex
                    highlightFollowsCurrentItem: false
                    spacing: 3
                    boundsBehavior: Flickable.StopAtBounds

                    // sliding selection pill, sits under the row body only (not the section label)
                    highlight: Rectangle {
                        x: 0
                        y: appList.currentItem ? appList.currentItem.y + appList.currentItem.rowY : -999
                        width: appList.width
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
                        readonly property real bodyH: modelData.top ? root.topRowH : root.rowH
                        readonly property int rowY: showHeader ? root.headerH : 0
                        readonly property var iconSrc: d.iconSrc || ""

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
                            y: Math.round((root.headerH - implicitHeight - appList.spacing) / 2)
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
                                    Layout.preferredWidth: modelData.top ? 26 : 20
                                    Layout.preferredHeight: modelData.top ? 26 : 20
                                    Layout.alignment: Qt.AlignVCenter
                                    source: rowDelegate.iconSrc
                                    asynchronous: true
                                    scale: rowDelegate.selected ? 1.08 : 1
                                    Behavior on scale { NumberAnimation { duration: 300; easing.type: Easing.OutBack; easing.overshoot: 1.6 } }
                                }

                                // fallback glyph in a soft circle when the icon is missing
                                Rectangle {
                                    visible: !rowDelegate.iconSrc
                                    Layout.preferredWidth: modelData.top ? 26 : 20
                                    Layout.preferredHeight: modelData.top ? 26 : 20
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
                                        font { family: Theme.fontFamily; pixelSize: 12; weight: modelData.top ? 500 : 400 }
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

                                Text {
                                  id: termMark
                                  Layout.alignment: Qt.AlignVCenter
                                  // calc / web / shell rows have no entry
                                  visible: !!(rowDelegate.d.entry && rowDelegate.d.entry.runInTerminal)
                                  text: "\uf4b5"
                                  color: Theme.warning
                                  font { family: Theme.nerdFontFamily; pixelSize: 10 }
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
                        anchors.margins: 8
                        currentIndex: root.mode === "apps" ? 0 : root.mode === "math" ? 1 : root.mode === "web" ? 2 : root.mode === "shell" ? 3 : 4

                        // 0 - app
                        Item {
                            ColumnLayout {
                                id: appPv
                                width: parent.width
                                // can overflow the clipped pane when expanded
                                height: Math.max(parent.height, implicitHeight)
                                spacing: 2
                                readonly property var cur: root.mode === "apps" && root.selectedIndex < root.results.length
                                    ? root.results[root.selectedIndex] : null
                                readonly property var src: cur ? cur.iconSrc || "" : ""
                                readonly property int opened: cur ? root.usageCount(cur.entry.id) : 0

                                // icon on the left, names beside it
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    IconImage {
                                        visible: !!appPv.src
                                        Layout.preferredWidth: 30
                                        Layout.preferredHeight: 30
                                        source: appPv.src
                                        asynchronous: true
                                    }
                                    Rectangle {
                                        visible: !appPv.src && appPv.cur !== null
                                        Layout.preferredWidth: 30
                                        Layout.preferredHeight: 30
                                        radius: 15
                                        color: Theme.bg4
                                        Text {
                                            anchors.centerIn: parent
                                            text: appPv.cur && appPv.cur.name.length > 0 ? appPv.cur.name[0].toUpperCase() : "?"
                                            color: Theme.fg
                                            font { family: Theme.fontFamily; pixelSize: 16; weight: 500 }
                                        }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1
                                        MarqueeText {
                                            maxWidth: appPv.width - 38
                                            slideMsPerPx: 20
                                            minSlideDuration: 1000
                                            text: appPv.cur ? appPv.cur.name : ""
                                            color: Theme.fg
                                            font { family: Theme.fontFamily; pixelSize: 13; weight: 500 }
                                        }
                                        RowLayout {
                                            spacing: 6
                                            MarqueeText {
                                                maxWidth: appPv.width - 56
                                                slideMsPerPx: 20
                                                minSlideDuration: 1000
                                                text: appPv.cur && appPv.cur.entry.genericName ? appPv.cur.entry.genericName : "Application"
                                                color: Theme.fg4
                                                font { family: Theme.fontFamily; pixelSize: 10; weight: 500 }
                                            }
                                            Text {
                                                text: appPv.cur ? root.sourceGlyph(appPv.cur.entry) : ""
                                                color: Theme.fg4
                                                font { family: Theme.nerdFontFamily; pixelSize: 9 }
                                            }
                                        }
                                    }
                                }
                                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.borderBg3 }

                                // description on top, info rows centred between it and the Open button
                                Item {
                                    id: middle
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.preferredHeight: 0
                                    Layout.topMargin: 1
                                    Layout.leftMargin: 2
                                    Layout.rightMargin: 2

                                    // room left for text with at least 6px on both sides of the rows
                                    readonly property real descRoom: Math.max(0, height + appPv.spacing - infoBox.height - 12)
                                    // full description already fits at rest: nothing to reveal with Tab
                                    readonly property bool shortDesc: descText.implicitHeight
                                        <= height + appPv.spacing - infoCol.implicitHeight - 12

                                    Item {
                                        id: descArea
                                        width: parent.width
                                        height: Math.min(descText.implicitHeight, middle.descRoom)
                                        clip: true

                                        FontMetrics { id: descMetrics; font: descText.font }
                                        Text {
                                            id: descText
                                            width: parent.width
                                            text: appPv.cur && appPv.cur.comment ? appPv.cur.comment : "No description."
                                            color: appPv.cur && appPv.cur.comment ? Theme.fg3 : Theme.fg5
                                            font { family: Theme.fontFamily; pixelSize: 10; weight: 500 }
                                            wrapMode: Text.Wrap
                                            elide: Text.ElideRight
                                            // whole lines with "..." at rest; no re-layout while sliding
                                            maximumLineCount: infoSlide.running ? 100
                                                : Math.max(1, Math.floor(middle.descRoom / Math.ceil(descMetrics.height)))
                                        }
                                    }
                                    // info rows: "Opened" stays, Tab slides the rest away for the description
                                    Item {
                                        id: infoBox
                                        readonly property var rows: appPv.cur ? root.appInfo(appPv.cur.entry, true) : []
                                        // 0 = rows showing, 1 = description expanded
                                        property real expand: root.descShown ? 1 : 0
                                        Behavior on expand {
                                            enabled: root.descAnim
                                            NumberAnimation { id: infoSlide; duration: 300; easing.type: Easing.OutCubic }
                                        }
                                        width: parent.width
                                        height: infoCol.implicitHeight - expand * infoExtra.implicitHeight
                                        y: Math.round((middle.shortDesc || root.descShown)
                                            ? middle.height - height - 6
                                            : descArea.height + (middle.height + appPv.spacing - descArea.height - height) / 2)
                                        clip: true
                                        Component {
                                            id: infoLine
                                            RowLayout {
                                                required property var modelData
                                                width: infoCol.width
                                                spacing: 5
                                                Text { text: modelData[0]; color: Theme.fg5; font { family: Theme.fontFamily; pixelSize: 10 } }
                                                Item { Layout.fillWidth: true }
                                                Text { text: modelData[1]; color: Theme.fg3; font { family: Theme.fontFamily; pixelSize: 10 } }
                                            }
                                        }

                                        Column {
                                            id: infoCol
                                            width: parent.width
                                            Repeater { model: infoBox.rows.slice(0, 1); delegate: infoLine }
                                            Column {
                                                id: infoExtra
                                                width: parent.width
                                                opacity: 1 - infoBox.expand
                                                transform: Translate { y: 8 * infoBox.expand }
                                                Repeater { model: infoBox.rows.slice(1); delegate: infoLine }
                                            }
                                        }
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

                        // 4 - files
                        ColumnLayout {
                            id: filePv
                            spacing: 6
                            readonly property var cur: root.mode === "files" && root.selectedIndex < root.results.length
                                && root.results[root.selectedIndex].action === "file" ? root.results[root.selectedIndex] : null

                            // ---- video thumbnail: one ffmpeg frame, cached ----
                            readonly property string videoPath: root.shown && cur && cur.video ? cur.path : ""
                            property string thumbRan: ""    // video the running / finished job belongs to
                            property string thumbFile: ""
                            onVideoPathChanged: if (videoPath !== "") thumbDebounce.restart()

                            Timer {
                                id: thumbDebounce
                                interval: 150   // arrowing past a video costs nothing
                                onTriggered: {
                                    if (thumbProc.running || filePv.videoPath === "") return
                                    filePv.thumbRan = filePv.videoPath
                                    filePv.thumbFile = ""
                                    thumbProc.command = ["sh", "-c", filePv.thumbScript, "sh", filePv.thumbRan]
                                    thumbProc.running = true
                                }
                            }

                            // cache name covers path, modified time and size, so a replaced video is redone.
                            // -ss before -i seeks instead of decoding; very short clips retry from the start
                            readonly property string thumbScript: `
                            dir="$HOME/.cache/chillpill-shell/spotlight-imgs"
                            key=$(printf "%s:%s" "$1" "$(stat -c %Y:%s -- "$1")" | md5sum | cut -c1-32)
                            out="$dir/$key.jpg"
                            if [ ! -s "$out" ]; then
                              mkdir -p "$dir"
                              tmp="$dir/$key.$$.jpg"
                              for at in 5 0; do
                                ffmpeg -nostdin -v error -y -ss $at -i "$1" -frames:v 1 -vf scale=440:-2 "$tmp"
                                [ -s "$tmp" ] && break
                              done
                              [ -s "$tmp" ] && mv "$tmp" "$out" || { rm -f "$tmp"; exit 1; }
                            fi
                            printf "%s" "$out"
                            `

                            Process {
                                id: thumbProc
                                stdout: StdioCollector { onStreamFinished: filePv.thumbFile = this.text }
                                // selection moved on while ffmpeg ran: do the new one
                                onExited: if (filePv.videoPath !== "" && filePv.videoPath !== filePv.thumbRan) thumbDebounce.restart()
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Image {
                                    id: thumb
                                    anchors.fill: parent
                                    readonly property string file: !filePv.cur ? ""
                                    : filePv.cur.image ? filePv.cur.path
                                    : filePv.cur.video && filePv.thumbRan === filePv.cur.path ? filePv.thumbFile : ""
                                visible: file !== "" && status === Image.Ready
                                    source: file !== "" ? "file://" + file.split("/").map(encodeURIComponent).join("/") : ""
                                    sourceSize.width: 440   // decode small, not at full size
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true
                                }
                                Text {
                                    anchors.centerIn: parent
                                    visible: !thumb.visible
                                    text: filePv.cur ? filePv.cur.glyph : "\uf002"
                                    color: Theme.fg4
                                    font { family: Theme.nerdFontFamily; pixelSize: 34 }
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: filePv.cur ? filePv.cur.name : "Find files"
                                textFormat: Text.PlainText
                                elide: Text.ElideMiddle
                                horizontalAlignment: Text.AlignHCenter
                                color: Theme.fg
                                font { family: Theme.fontFamily; pixelSize: 12 }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: filePv.cur ? filePv.cur.comment : ""
                                textFormat: Text.PlainText
                                elide: Text.ElideMiddle
                                horizontalAlignment: Text.AlignHCenter
                                color: Theme.fg5
                                font { family: Theme.fontFamily; pixelSize: 9 }
                            }
                            RowLayout {
                                visible: filePv.cur !== null
                                spacing: 6
                                PvButton {
                                    label: "Open"
                                    glyph: "\uf04b"
                                    onClicked: root.runAction(filePv.cur)
                                }
                                PvButton {
                                    label: "Folder"
                                    glyph: "\uf07c"
                                    onClicked: {
                                        Quickshell.execDetached(["xdg-open", filePv.cur.comment])
                                        root.closeRequested()
                                    }
                                }
                            }
                        }
                    }
                }

                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    spacing: 10
                    KeyHint { visible: root.mode === "apps"; keyText: "="; label: "calc"; active: root.mode === "math" }
                    KeyHint { visible: root.mode === "apps"; keyText: "?"; label: "web"; active: root.mode === "web" }
                    KeyHint { visible: root.mode === "apps"; keyText: ">"; label: "cmd"; active: root.mode === "shell" }
                    KeyHint { visible: root.mode === "apps"; keyText: "/"; label: "file"; active: root.mode === "files" }
                    KeyHint { visible: root.mode !== "apps"; keyText: "enter"; label: root.mode === "shell" ? "run" : root.mode === "math" ? "copy" : root.mode === "files" ? "open" : "search" }
                    KeyHint { visible: root.mode === "web"; keyText: "tab"; label: "details" }
                }
            }
        }
    }
}






