import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

Item {
    id: root
    clip: true

    property bool shown: false
    property int selectedIndex: 0
    property var allEntries: [] // raw source of: { id, label, imagePath }
    property string searchQuery: ""
    property var markedIds: []  // ids picked for multi select, deleted together
    property string markAnchorId: ""  // id the Shift+Up/Down range grows from
    property var deletingIds: []  // ids flashing red before they leave the list
    property var deletingBatch: []  // ids of the delete currently in flight
    property var collapsingIds: []  // ids animating out right before removal
    property bool fullPreview: false
    property int previewSlideDir: 1  // 1 = down/next, -1 = up/prev
    property string previewText: ""  // full decoded content for text preview
    property string previewTargetId: ""  // entry id the in-flight decode is for
    property string urlTargetId: ""  // entry id the in-flight url decode is for
    property bool pendingG: false
    property bool pendingSpace: false  // first Space of a double-space (open URL)
    property bool previewReady: false  // true when previewText matches previewTargetId
    // glitch effect played when a URL is opened with double-space
    property bool urlFxActive: false
    property real urlFxP: 0  // 0..1, driven by a single NumberAnimation
    readonly property var fxTints: ["#00ffff", "#ff00ff", "#ffff00"]
    // only the head of a long entry is matched: rows elide it anyway and a big
    // history has to stay fast on every keystroke
    readonly property int fuzzyLabelChars: 120

    signal closeRequested()
    signal previewToggled(bool active)
    signal imageDroppedAsWallpaper(string path)

    visible: shown
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 180 } }
    scale: shown ? 1 : 0.96
    Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
    transformOrigin: Item.Center

    property bool wlClipboardMissing: false

    ListModel { id: listModel }

    onShownChanged: {
        if (shown) {
            refresh()
            searchQuery = ""
            searchInput.text = ""
            selectedIndex = 0
            clearMarks()
            pendingSpace = false
            spaceSeqTimer.stop()
            stopUrlFx()
            searchInput.forceActiveFocus()
        }
    }

    onSearchQueryChanged: {
        rebuildFilteredModel()
        selectedIndex = 0
        root.pendingSpace = false
        spaceSeqTimer.stop()
    }

    onFullPreviewChanged: {
        syncPreviewContent()
        // when leaving the preview, hand keyboard control back to the search box
        // (matters once the preview text can hold focus for selection)
        if (!fullPreview) searchInput.forceActiveFocus()
    }

    onSelectedIndexChanged: {
        root.pendingSpace = false
        spaceSeqTimer.stop()
        if (fullPreview) syncPreviewContent()
    }

    function syncPreviewContent() {
        if (!root.fullPreview || listModel.count === 0 || root.selectedIndex < 0) {
            decodeProc.running = false
            root.previewText = ""
            root.previewReady = false
            return
        }
        let entry = listModel.get(root.selectedIndex)
        if (entry && !entry.imagePath) {
            root.loadPreviewText(entry.id)
        } else {
            decodeProc.running = false
            root.previewText = ""
            root.previewReady = false
        }
    }

    function loadPreviewText(id) {
        root.previewTargetId = id
        root.previewReady = false
        decodeProc.command = ["cliphist", "decode", id]
        decodeProc.running = false
        decodeProc.running = true
    }

    function rebuildFilteredModel() {
        listModel.clear()
        let list = allEntries
        const q = searchQuery.toLowerCase()
        if (q.length > 0) {
            if (Config.cliphistFuzzySearch) {
                // tightest match first, entries that don't match fall out
                let scored = []
                for (let i = 0; i < allEntries.length; i++) {
                    const m = matchLabel(q, allEntries[i].label)
                    if (m) scored.push({ entry: allEntries[i], score: m.score })
                }
                scored.sort((a, b) => b.score - a.score)
                list = []
                for (let i = 0; i < scored.length; i++) list.push(scored[i].entry)
            } else {
                list = allEntries.filter(e => e.label.toLowerCase().includes(q))
            }
        }
        if (list.length > 0) listModel.append(list)
    }

    function matchLabel(q, label) {
        return Fuzzy.best(q, label.toLowerCase().slice(0, fuzzyLabelChars))
    }

    // bold the matched characters, otherwise an out-of-order hit looks arbitrary
    function highlightLabel(label) {
        if (!Config.cliphistFuzzySearch || searchQuery.length === 0) return label
        const m = matchLabel(searchQuery.toLowerCase(), label)
        return Fuzzy.highlight(label, m ? m.positions : [])
    }

    function refresh() {
        listProc.running = false
        listProc.running = true
        listCountProc.running = false
        listCountProc.running = true
    }

    function isMarked(id) {
        return root.markedIds.indexOf(id) !== -1
    }

    function isDeleting(id) {
        return root.deletingIds.indexOf(id) !== -1
    }

    function isCollapsing(id) {
        return root.collapsingIds.indexOf(id) !== -1
    }

    function clearMarks() {
        root.markedIds = []
        root.markAnchorId = ""
    }

    // Shift+Space (or Ctrl/Shift+click) marks/unmarks a single item
    function toggleMarkAt(index) {
        if (index < 0 || index >= listModel.count) return
        let id = listModel.get(index).id
        root.markAnchorId = id
        root.markedIds = root.isMarked(id) ? root.markedIds.filter(x => x !== id)
                                          : root.markedIds.concat([id])
    }

    // the row the marked range grows from, kept as an id so it survives
    // list rebuilds (search, removals), resolved on demand
    function markAnchorIndex() {
        if (root.markAnchorId !== "") {
            for (let i = 0; i < listModel.count; i++) {
                if (listModel.get(i).id === root.markAnchorId) return i
            }
        }
        return root.selectedIndex
    }

    // Shift+Up/Down: grow/shrink the marked range, editor style.
    // only in the list, in the full preview Up/Down can jump over items of the
    // other type (separatePreviewTabTypes), a range would swallow unrelated rows
    function extendMark(dir) {
        if (listModel.count === 0) return
        // the first Shift+<arrow> turns the highlighted row into the range start
        if (root.markAnchorId === "" && root.selectedIndex >= 0) {
            root.markAnchorId = listModel.get(root.selectedIndex).id
        }
        let anchor = root.markAnchorIndex()
        let to = root.selectedIndex + dir
        if (to < 0 || to >= listModel.count) return

        root.selectedIndex = to
        let ids = []
        let lo = Math.min(anchor, to)
        let hi = Math.max(anchor, to)
        for (let i = lo; i <= hi; i++) ids.push(listModel.get(i).id)
        root.markedIds = ids

        listView.positionViewAtIndex(to, ListView.Contain)
    }

    function copySelected() {
        if (listModel.count === 0) return
        if (root.wlClipboardMissing) return
        let entry = listModel.get(selectedIndex)
        console.log("cliphist entry id:", entry.id)
        copyProc.command = ["sh", "-c", "cliphist decode " + entry.id + " | wl-copy"]
        copyProc.startDetached()
        root.closeRequested()
    }

    // a cliphist preview that is exactly one http(s) URL; www. hosts get a scheme
    function urlFromText(text) {
        let s = String(text === undefined || text === null ? "" : text).trim()
        if (s.length === 0 || s.length > 8192 || /\s/.test(s)) return ""
        if (s.startsWith("<") && s.endsWith(">")) s = s.slice(1, -1).trim()
        if (/^www\.\S+$/i.test(s)) s = "https://" + s
        return /^https?:\/\/\S+$/i.test(s) ? s : ""
    }

    // the list preview is truncated, so this only decides whether an entry can
    // be treated as a link (the full URL is decoded before opening)
    function urlFromLabel(label) {
        return root.urlFromText(label)
    }

    function selectedUrl() {
        let idx = root.selectedIndex
        if (idx < 0 || idx >= listModel.count) return ""
        let entry = listModel.get(idx)
        return entry ? root.urlFromLabel(entry.label) : ""
    }

    // the highlighted item is a URL, with or without search text
    function canOpenUrlHere() {
        return root.selectedUrl().length > 0
    }

    function startUrlFx() {
        root.urlFxP = 0
        root.urlFxActive = true
        urlFxAnim.restart()
    }

    function stopUrlFx() {
        urlFxAnim.stop()
        root.urlFxActive = false
        root.urlFxP = 0
    }

    // decode first: cliphist list elides long URLs with an ellipsis
    function openSelectedUrl() {
        if (root.urlFxActive) return
        let idx = root.selectedIndex
        if (idx < 0 || idx >= listModel.count) return
        let entry = listModel.get(idx)
        if (!entry || entry.imagePath) return
        root.urlTargetId = entry.id
        urlDecodeProc.command = ["cliphist", "decode", entry.id]
        urlDecodeProc.running = false
        urlDecodeProc.running = true
    }

    // cliphist ids are plain numbers, some versions use "b64:<hash>" for binary
    // entries, anything outside this set never reaches a shell
    function safeIds(ids) {
        let out = []
        for (let i = 0; i < ids.length; i++) {
            let id = String(ids[i])
            if (/^[A-Za-z0-9:+=._\/-]+$/.test(id)) out.push(id)
        }
        return out
    }

    // the whole batch goes through a single cliphist pipeline, ids are matched on
    // the "<id>\t" prefix so a short id can't drag a longer one with it
    function deleteCommand(ids) {
        let safe = root.safeIds(ids)
        if (safe.length === 0) return ""
        let patterns = []
        for (let i = 0; i < safe.length; i++) patterns.push("-e '^" + safe[i] + "\t'")
        return "cliphist list | grep -a " + patterns.join(" ") + " | cliphist delete"
    }

    // the image cache files the list previews are made of, cleaned up once the
    // delete actually ran, same opt-in the script had
    function removeImgCache(ids) {
        if (!Config.deleteCliphistImgCache) return
        let safe = root.safeIds(ids)
        if (safe.length === 0) return
        let dir = Quickshell.env("HOME") + "/.cache/chillpill-shell/cliphist-imgs"
        imgCacheProc.command = ["rm", "-f"].concat(safe.map(id => dir + "/" + id + ".png"))
        imgCacheProc.running = false
        imgCacheProc.running = true
    }

    // Del: the marked items go first, the highlighted one only when nothing is marked
    function deleteSelected() {
        if (listModel.count === 0 || root.selectedIndex < 0) return
        let ids = root.markedIds.length > 0
            ? root.markedIds.slice()
            : [listModel.get(root.selectedIndex).id]

        let cmd = root.deleteCommand(ids)
        if (cmd === "") return

        root.deletingIds = ids
        root.deletingBatch = ids

        deleteProc.command = ["sh", "-c", cmd]
        deleteProc.running = false
        deleteProc.running = true

        holdRedTimer.ids = ids
        holdRedTimer.restart()
    }

    function currentIsImage() {
        let idx = root.selectedIndex
        if (idx < 0 || idx >= listModel.count) return false
        return !!listModel.get(idx).imagePath
    }

    function fullPreviewSelected() {
        let entry = listModel.count > 0 ? listModel.get(root.selectedIndex) : null
        if (!entry) return

        fullPreview = !fullPreview
        root.previewToggled(fullPreview)
    }

    // Shift+Up/Down in preview scrolls the text; images can't scroll so fall back to navigation
    function scrollPreview(dir) {
        let p = previewLoad.item
        if (p && p.scrollLines(dir)) return
        root.moveSelection(dir)
    }

    function findAdjacentTypeIndex(direction, wantImage) {
        if (listModel.count === 0) return -1
        let idx = root.selectedIndex
        for (let i = 0; i < listModel.count; i++) {
            idx = (idx + direction + listModel.count) % listModel.count
            let e = listModel.get(idx)
            if (wantImage ? !!e.imagePath : !e.imagePath) return idx
        }
        return -1
    }

    // gg / G: jump to the first / last entry, staying on the preview's type
    function findEdgeTypeIndex(last, wantImage) {
        if (listModel.count === 0) return -1
        let idx = last ? listModel.count - 1 : 0
        let step = last ? -1 : 1
        for (let i = 0; i < listModel.count; i++, idx += step) {
            let e = listModel.get(idx)
            if (wantImage ? !!e.imagePath : !e.imagePath) return idx
        }
        return -1
    }

    function jumpTo(dir) {
        if (listModel.count === 0) return
        if (root.fullPreview && Config.separatePreviewTabTypes) {
            let target = root.findEdgeTypeIndex(dir === 1, root.currentIsImage())
            if (target === -1) return
            root.previewSlideDir = dir
            root.selectedIndex = target
        } else {
            root.previewSlideDir = dir
            root.selectedIndex = dir === 1 ? listModel.count - 1 : 0
        }
        listView.positionViewAtIndex(root.selectedIndex, ListView.Contain)
    }

    function moveSelection(dir) {
        if (root.fullPreview) {
            if (Config.separatePreviewTabTypes) {
                let target = root.findAdjacentTypeIndex(dir, root.currentIsImage())
                if (target !== -1) {
                    root.previewSlideDir = dir
                    root.selectedIndex = target
                }
            } else if (listModel.count > 0) {
                root.previewSlideDir = dir
                if (dir === 1) {
                    root.selectedIndex = (root.selectedIndex + 1) % listModel.count
                } else {
                    root.selectedIndex = root.selectedIndex <= 0 ? listModel.count - 1 : root.selectedIndex - 1
                }
            }
        } else if (listModel.count > 0) {
            if (dir === 1) {
                root.selectedIndex = (root.selectedIndex + 1) % listModel.count
            } else {
                root.selectedIndex = root.selectedIndex <= 0 ? listModel.count - 1 : root.selectedIndex - 1
            }
        }
        listView.positionViewAtIndex(root.selectedIndex, ListView.Contain)
    }

    // Esc: exit the full preview first, then drop the multi select marks,
    // only then request closing the bar.
    function handleCloseKey() {
        if (root.fullPreview) {
            root.fullPreview = false
            root.previewToggled(false)
        } else if (root.markedIds.length > 0) {
            root.clearMarks()
        } else {
            root.closeRequested()
        }
    }

    // Shared keyboard shortcuts so they keep working whether the search box
    // or the (focused) preview text holds the active focus.
    function onShortcutPressed(event) {
        // pending gg expires if another key comes first (vim-style)
        if (root.pendingG && event.key !== Qt.Key_G) {
            root.pendingG = false
            gSeqTimer.stop()
        }
        // a Space only counts while it is part of a quick double press
        if (root.pendingSpace && event.key !== Qt.Key_Space) {
            root.pendingSpace = false
            spaceSeqTimer.stop()
        }
        if (event.key === Qt.Key_Down) {
            if (event.modifiers & Qt.ShiftModifier) {
                if (root.fullPreview) root.scrollPreview(1)
                else root.extendMark(1)
            } else root.moveSelection(1)
            event.accepted = true
        } else if (event.key === Qt.Key_Up) {
            if (event.modifiers & Qt.ShiftModifier) {
                if (root.fullPreview) root.scrollPreview(-1)
                else root.extendMark(-1)
            } else root.moveSelection(-1)
            event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.copySelected()
            event.accepted = true
        } else if (event.key === Qt.Key_Escape) {
            root.handleCloseKey()
            event.accepted = true
        } else if (event.key === Qt.Key_Delete) {
            root.deleteSelected()
            event.accepted = true
        } else if (event.key === Qt.Key_Space) {
            // plain Space still types into the search box, Shift+Space marks
            if (event.modifiers & Qt.ShiftModifier) {
                root.toggleMarkAt(root.selectedIndex)
                event.accepted = true
            } else if (root.fullPreview && root.selectedUrl().length > 0) {
                // double-space opens the selected URL in the browser
                event.accepted = true
                if (root.pendingSpace) {
                    root.pendingSpace = false
                    spaceSeqTimer.stop()
                    root.openSelectedUrl()
                } else {
                    root.pendingSpace = true
                    spaceSeqTimer.restart()
                }
            }
        } else if (event.key === Qt.Key_Tab) {
            console.log("Tab key clicked for clipboard full preview")
            root.fullPreviewSelected()
            event.accepted = true
        } else if (event.key === Qt.Key_G && root.searchQuery.length === 0) {
            // gg jumps to top, G to bottom; with search text, g/G just types
            if (event.modifiers & Qt.ShiftModifier) {
                root.jumpTo(1)
                root.pendingG = false
                gSeqTimer.stop()
            } else if (root.pendingG) {
                root.jumpTo(-1)
                root.pendingG = false
                gSeqTimer.stop()
            } else {
                root.pendingG = true
                gSeqTimer.restart()
            }
            event.accepted = true
        }
    }

    Timer {
        id: gSeqTimer
        interval: 600
        onTriggered: root.pendingG = false
    }

    // one animation on the render thread clock: smooth, no per-frame JS
    NumberAnimation {
        id: urlFxAnim
        target: root
        property: "urlFxP"
        from: 0
        to: 1
        duration: 240
        easing.type: Easing.Linear
        onFinished: {
            root.stopUrlFx()
            root.closeRequested()
        }
    }

    Timer {
        id: spaceSeqTimer
        interval: 400
        onTriggered: root.pendingSpace = false
    }

    Timer {
        id: holdRedTimer
        property var ids: []
        interval: 160
        repeat: false
        onTriggered: {
            root.collapsingIds = ids
            removeTimer.ids = ids
            removeTimer.restart()
        }
    }

    Timer {
        id: removeTimer
        property var ids: []
        interval: 220
        repeat: false
        onTriggered: {
            let batch = ids
            let currentIdx = root.selectedIndex
            let savedContentY = listView.contentY

            let wasPreviewing = root.fullPreview
            let wasImage = root.currentIsImage()

            // collect the rows first, then drop them last index first so the
            // earlier indices stay valid while the model shrinks
            let indices = []
            for (let i = 0; i < listModel.count; i++) {
                if (batch.indexOf(listModel.get(i).id) !== -1) indices.push(i)
            }
            for (let i = indices.length - 1; i >= 0; i--) listModel.remove(indices[i])
            root.allEntries = root.allEntries.filter(e => batch.indexOf(e.id) === -1)

            root.deletingIds = []
            root.collapsingIds = []
            root.markedIds = root.markedIds.filter(id => batch.indexOf(id) === -1)

            // land on the row the removed block started at when the cursor itself
            // was deleted, otherwise keep the cursor on the same item it was on
            let landed = indices.length > 0 && indices.indexOf(currentIdx) !== -1
                ? indices[0]
                : currentIdx - indices.filter(i => i < currentIdx).length

            let newLength = listModel.count
            if (newLength === 0) root.selectedIndex = -1
            else root.selectedIndex = Math.max(0, Math.min(landed, newLength - 1))

            // if in full preview with separated types, make sure landed index matches the preview type
            if (wasPreviewing && Config.separatePreviewTabTypes && root.selectedIndex !== -1) {
                let entry = listModel.get(root.selectedIndex)
                if (!entry || (wasImage ? !entry.imagePath : !!entry.imagePath)) {
                    let sameTypeIdx = root.findAdjacentTypeIndex(root.previewSlideDir, wasImage)
                    if (sameTypeIdx !== -1) {
                        root.selectedIndex = sameTypeIdx
                    } else {
                        root.fullPreview = false
                        root.previewToggled(false)
                    }
                }
            }

            // refresh decoded text even if selectedIndex value didn't change,
            // otherwise the preview keeps showing the deleted entry's text
            if (root.fullPreview) {
                if (!wasImage) {
                    root.previewText = ""
                    root.previewReady = false
                }
                root.syncPreviewContent()
            }

            Qt.callLater(() => {
                let maxY = Math.max(0, listView.contentHeight - listView.height)
                listView.contentY = Math.min(savedContentY, maxY)
                listView.positionViewAtIndex(root.selectedIndex, ListView.Contain)
            })
        }
    }

    Process {
        id: listProc
        command: ["bash", "-c", "/usr/share/chillpill-shell/scripts/cliphist-img.sh"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                let lines = this.text.split("\n").filter(l => l.length > 0)
                root.allEntries = lines.map(line => {
                    let tabIdx = line.indexOf("\t")
                    let id = line.substring(0, tabIdx)
                    let rest = line.substring(tabIdx + 1)
                    let nullIdx = rest.indexOf("\x00")
                    if (nullIdx !== -1) {
                        let label = rest.substring(0, nullIdx)
                        let iconPart = rest.substring(nullIdx + 1)
                        let imgPath = iconPart.split("\x1f")[1] || ""
                        return { id, label, imagePath: imgPath }
                    }
                    return { id, label: rest, imagePath: "" }
                })
                rebuildFilteredModel()
            }
        }
    }

    Process {
      id: listCountProc
      command: ["sh", "-c", "cliphist list | wc -l"]
      running: false
      stdout: StdioCollector {
        onStreamFinished: {
          listCountText.total = this.text.trim();
        }
      }
    }

    Process {
        id: deleteProc
        running: false
        onRunningChanged: if (!running) {
            listCountProc.running = false
            listCountProc.running = true
        }
        onExited: (code) => {
            if (code === 0) root.removeImgCache(root.deletingBatch)
        }
    }

    // drops the cached preview images of the deleted binary entries
    Process {
        id: imgCacheProc
        running: false
    }

    Process {
        id: copyProc
        running: false
    }

    Process {
        id: openUrlProc
        running: false
    }

    Process {
        id: urlDecodeProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                if (urlDecodeProc.command[2] !== root.urlTargetId) return
                let url = root.urlFromText(this.text)
                if (url === "") return
                openUrlProc.command = ["xdg-open", url]
                openUrlProc.startDetached()
                root.startUrlFx()
            }
        }
    }

    // detect whether wl-clipboard (wl-copy) is available; copy/paste breaks without it
    Process {
        id: wlClipboardCheck
        command: ["sh", "-c", "command -v wl-copy >/dev/null 2>&1"]
        running: true
        onExited: (code) => { root.wlClipboardMissing = (code !== 0) }
    }

    Process {
        id: decodeProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                // ignore stale output if the process was restarted for another entry
                if (root.previewTargetId === decodeProc.command[2]) {
                    root.previewText = this.text
                    root.previewReady = true
                }
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: fullPreview ? 25 : 20
        color: Theme.bgD1
        border.color: Theme.borderBg2
        border.width: 1
        clip: true
    }

    Column {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8
        clip: true

        RowLayout {
          width: parent.width
          visible: !fullPreview

          Text {
              text: "Clipboard Manager"
              color: Theme.fg2
              font { family: Theme.fontFamily; pixelSize: 11; weight: 700 }
              Layout.alignment: Qt.AlignLeft
              Layout.leftMargin: 4
          }

          Text {
            id: listCountText
            property int total: 0
            text: (listModel.count === 0 ? 0 : root.selectedIndex + 1)
                   + " / " + listModel.count + " (" + total + ")"
            color: Theme.fg4
            font { family: Theme.fontFamily; pixelSize: 9; weight: 300 }
            Layout.alignment: Qt.AlignRight
            Layout.rightMargin: 6
          }
        }

        // warning: wl-clipboard not available -> copy/paste broken
        Text {
            visible: root.wlClipboardMissing && !fullPreview
            anchors.horizontalCenter: parent.horizontalCenter
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            color: Theme.warning
            text: "wl-clipboard not found on $PATH\ninstall wl-clipboard to copy/paste cliphist items"
            font { family: Theme.fontFamily; pixelSize: 11 }
        }

        // search box
        Rectangle {
            width: parent.width
            height: 27
            radius: 7
            color: Theme.bg3
            border.color: searchInput.activeFocus ? Theme.borderBgFocus : Theme.borderBg
            border.width: 1
            visible: !fullPreview

            TextInput {
                id: searchInput
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.fg
                font { family: Theme.fontFamily; pixelSize: 10 }
                clip: true
                readOnly: fullPreview

                // last text seen, and a guard for edits made by the code itself
                property string prevText: ""
                property bool selfEdit: false
                function setTextQuiet(t) {
                    selfEdit = true
                    text = t
                    selfEdit = false
                    prevText = t
                }

                onTextChanged: {
                    if (selfEdit) return
                    const hasUrl = root.canOpenUrlHere()
                    const typedSpace = text === prevText + " "

                    // Space is a text key for TextInput. While a URL is selected,
                    // a leading double-space on an empty search is the open gesture.
                    if (text.length > 0 && text.trim().length === 0 && hasUrl) {
                        setTextQuiet("")
                        root.searchQuery = ""
                        if (root.pendingSpace) {
                            root.pendingSpace = false
                            spaceSeqTimer.stop()
                            root.openSelectedUrl()
                        } else {
                            root.pendingSpace = true
                            spaceSeqTimer.restart()
                        }
                        return
                    }

                    // With search text a single space still types normally (multi-word
                    // search), a quick second space opens the highlighted URL instead.
                    if (typedSpace && hasUrl && text.trim().length > 0) {
                        if (root.pendingSpace) {
                            root.pendingSpace = false
                            spaceSeqTimer.stop()
                            setTextQuiet(prevText.replace(/\s+$/, ""))
                            root.openSelectedUrl()
                            return
                        }
                        root.pendingSpace = true
                        spaceSeqTimer.restart()
                    } else if (root.pendingSpace) {
                        root.pendingSpace = false
                        spaceSeqTimer.stop()
                    }

                    prevText = text
                    // trailing spaces never reach the filter: the query stays the same,
                    // so the results and the selection don't move under the gesture
                    root.searchQuery = text.replace(/\s+$/, "")
                }

                Text {
                    text: "search items..."
                    color: Theme.fg2
                    font: searchInput.font
                    visible: searchInput.text.length === 0
                    anchors.verticalCenter: parent.verticalCenter
                }

                Keys.onPressed: (event) => root.onShortcutPressed(event)
            }

            Text {
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                visible: !fullPreview && root.markedIds.length > 0
                text: root.markedIds.length + " marked • Del removes"
                color: Theme.fg3
                font { family: Theme.fontFamily; pixelSize: 8; weight: 600 }
            }
        }

        // full preview (image or text), wrapped in item to align in center
        Item {
            width: parent.width
            height: parent.height
            visible: fullPreview

            Loader {
                id: previewLoad
                anchors.fill: parent
                active: fullPreview
                asynchronous: true

                sourceComponent: Component {
                    Item {
                        id: previewRoot
                        anchors.fill: parent

                        // item info chrome: stats strip on top, prev / next type badges
                        // with the list position at the bottom
                        readonly property int headerHeight: 21
                        readonly property int footerHeight: 22
                        readonly property real gutter: 12

                        readonly property var entry: {
                            let idx = root.selectedIndex
                            if (idx < 0 || idx >= listModel.count) return null
                            return listModel.get(idx)
                        }
                        readonly property string currentEntryId: entry ? entry.id : ""
                        readonly property bool currentIsImage: entry ? !!entry.imagePath : false
                        readonly property bool currentIsUrl: entry ? root.urlFromLabel(entry.label) !== "" : false
                        // raw neighbours in the list, the side badges tell what type
                        // the previous / next row holds before you move to it
                        readonly property var prevEntry: root.selectedIndex > 0 ? listModel.get(root.selectedIndex - 1) : null
                        readonly property var nextEntry: root.selectedIndex + 1 < listModel.count ? listModel.get(root.selectedIndex + 1) : null
                        readonly property bool prevIsImage: prevEntry ? !!prevEntry.imagePath : false
                        readonly property bool nextIsImage: nextEntry ? !!nextEntry.imagePath : false
                        // the badge lights up when the neighbour holds another type than
                        // the row you are looking at, so "the next one differs" reads at a glance
                        readonly property bool prevDiffers: prevEntry ? prevIsImage !== currentIsImage : false
                        readonly property bool nextDiffers: nextEntry ? nextIsImage !== currentIsImage : false
                        // with separated preview tabs Up/Down only ever lands on the same
                        // type, so a raw list neighbour would promise a move that does not exist
                        readonly property bool typeBadgesMakeSense: !Config.separatePreviewTabTypes

                        // cliphist already reports the interesting bits of a binary item in the
                        // list label, e.g. "[[ binary data 1 MiB png 720x960 ]]"
                        function parseImageInfo(label) {
                            let head = /^\[\[\s*binary data\b([\s\S]*?)\]\]$/i.exec(label || "")
                            if (!head) return null
                            let body = head[1]
                            let dim = /(\d+)\s*x\s*(\d+)/.exec(body)
                            let size = /([\d.]+\s*[KMGT]?i?B)\b/i.exec(body)
                            let fmt = /\b(png|jpe?g|gif|webp|bmp|tiff?|svg)\b/i.exec(body)
                            return {
                                w: dim ? parseInt(dim[1]) : 0,
                                h: dim ? parseInt(dim[2]) : 0,
                                size: size ? size[1].replace(/\s+/g, " ") : "",
                                format: fmt ? fmt[1].toUpperCase() : ""
                            }
                        }

                        // cliphist stores raw bytes while JS strings are utf-16
                        function utf8Length(s) {
                            let n = 0
                            for (let i = 0; i < s.length; i++) {
                                let c = s.charCodeAt(i)
                                if (c < 0x80) n += 1
                                else if (c < 0x800) n += 2
                                else if (c >= 0xd800 && c <= 0xdbff) { n += 4; i += 1 }
                                else n += 3
                            }
                            return n
                        }

                        function formatBytes(n) {
                            if (n < 1024) return n + " B"
                            if (n < 1048576) return (n / 1024).toFixed(n < 10240 ? 1 : 0) + " KiB"
                            if (n < 1073741824) return (n / 1048576).toFixed(n < 10485760 ? 1 : 0) + " MiB"
                            return (n / 1073741824).toFixed(1) + " GiB"
                        }

                        function formatCount(n) {
                            return String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ",")
                        }

                        function plural(n, word) {
                            return formatCount(n) + " " + word + (n === 1 ? "" : "s")
                        }

                        readonly property var imageInfo: currentIsImage ? parseImageInfo(entry ? entry.label : "") : null

                        readonly property var textInfo: {
                            let content = root.previewText
                            let body = content.endsWith("\n") ? content.slice(0, -1) : content
                            let lines = body.split("\n")
                            let words = body.trim()
                            return {
                                chars: content.length,
                                words: words.length === 0 ? 0 : words.split(/\s+/).length,
                                lines: lines.length,
                                bytes: utf8Length(content)
                            }
                        }

                        // header middle: dimensions + size for images, content stats for text
                        readonly property string statsLine: {
                            if (currentIsImage) {
                                if (!imageInfo) return ""
                                let bits = []
                                if (imageInfo.w > 0 && imageInfo.h > 0)
                                    bits.push(imageInfo.w + " × " + imageInfo.h)
                                if (imageInfo.size !== "") bits.push(imageInfo.size)
                                if (bits.length === 0 && imageInfo.format !== "") bits.push(imageInfo.format)
                                return bits.join(" • ")
                            }
                            if (!textReady) return ""
                            if (textInfo.chars === 0) return "empty clip"
                            return [formatBytes(textInfo.bytes), plural(textInfo.chars, "char"),
                                    plural(textInfo.words, "word"), plural(textInfo.lines, "line")].join(" • ")
                        }

                        readonly property int lineNumWidth: Math.max(1, String(textInfo.lines).length) * 7 + 12
                        readonly property bool textReady: root.previewReady && root.previewTargetId === currentEntryId
                        readonly property string lineGutter: {
                            // touch the inputs so the binding re-evaluates when they change
                            let dep = [root.previewText, textReady, textPreview.lineCount, textPreview.width]
                            return buildGutter()
                        }
                        // number each VISUAL row: a wrapped logical line shows its number on the
                        // first row and its continuations stay blank, so the gutter stays aligned
                        function buildGutter() {
                            if (!textReady) return ""
                            let body = root.previewText.endsWith("\n") ? root.previewText.slice(0, -1) : root.previewText
                            if (body === "") return ""
                            let lines = body.split("\n")
                            let out = "", rowNext = 0, pos = 0
                            for (let i = 0; i < lines.length; i++) {
                                let r = textPreview.positionToRectangle(pos)
                                let s = r.height > 0 ? Math.round(r.y / r.height) : 0
                                if (rowNext === 0) out = String(i + 1)
                                else out += "\n".repeat(Math.max(1, s - rowNext + 1)) + String(i + 1)
                                rowNext = s + 1
                                pos += lines[i].length + 1
                            }
                            return out
                        }
                        readonly property bool currentDeleting: root.isDeleting(currentEntryId)
                        readonly property bool currentCollapsing: root.isCollapsing(currentEntryId)
                        // brief "Copied" toast shown when text is copied from the preview
                        property bool copiedFlash: false

                        function flashCopied() {
                            copiedFlash = true
                            copiedFlashTimer.restart()
                        }

                        // Shift+Up/Down: step the text preview by a few lines, false when it can't scroll (image)
                        function scrollLines(dir) {
                            if (!textFlick.visible) return false
                            let max = Math.max(0, textFlick.contentHeight - textFlick.height)
                            let step = textPreview.font.pixelSize * 5 + 4
                            let target = Math.max(0, Math.min(textFlick.contentY + dir * step, max))
                            if (target === textFlick.contentY) return true
                            textScrollAnim.to = target
                            textScrollAnim.restart()
                            return true
                        }

                        Component.onCompleted: {
                            previewContent.slideY = root.previewSlideDir * 26
                            contentSlideAnim.restart()
                        }

                        Timer {
                            id: copiedFlashTimer
                            interval: 900
                            repeat: false
                            onTriggered: copiedFlash = false
                        }

                        // quick copy: copy once a mouse selection has settled (release)
                        Timer {
                            id: quickCopyTimer
                            interval: 300
                            repeat: false
                            onTriggered: {
                                if (textPreview.selectedText.length > 0) {
                                    textPreview.copy()
                                    flashCopied()
                                }
                            }
                        }

                        // ---- item info chrome ----

                        // header: the current item's stats
                        Item {
                            id: headerRow
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: previewRoot.gutter
                            anchors.rightMargin: previewRoot.gutter
                            height: previewRoot.headerHeight - 1

                            opacity: currentCollapsing ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                horizontalAlignment: Text.AlignHCenter
                                text: statsLine
                                color: Theme.fg3
                                elide: Text.ElideRight
                                font { family: Theme.fontFamily; pixelSize: 9 }
                            }
                        }

                        // hairline under the header
                        Rectangle {
                            anchors.top: parent.top
                            anchors.topMargin: previewRoot.headerHeight + 3
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: previewRoot.gutter
                            anchors.rightMargin: previewRoot.gutter
                            height: 1
                            color: Theme.borderBg3
                            opacity: currentCollapsing ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        }

                        // footer: type of the previous row on the left, the list
                        // position in the middle, type of the next row on the right
                        Item {
                            id: footerRow
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: previewRoot.gutter
                            anchors.rightMargin: previewRoot.gutter
                            height: previewRoot.footerHeight + 5

                            opacity: currentCollapsing ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

                            // [< IMAGE] / [< TEXT]: what the row above holds
                            Rectangle {
                                id: prevBadge
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !!prevEntry && typeBadgesMakeSense
                                // a hidden badge must not take space, or the position drifts off centre
                                width: visible ? prevBadgeRow.implicitWidth + 16 : 0
                                height: 16
                                radius: 8
                                // grows/shrinks when IMAGE <-> TEXT swaps, so the badge and the
                                // centred index slide instead of jumping
                                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                // dark chip with a quiet outline; the outline and the
                                // label step up a little when the row above holds another type
                                color: Theme.bg1
                                border.width: 1
                                border.color: prevDiffers ? Theme.borderBg : Theme.borderBg2
                                Behavior on border.color { ColorAnimation { duration: 160 } }

                                Row {
                                    id: prevBadgeRow
                                    anchors.centerIn: parent
                                    spacing: 4

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "\uf053" // angle-left
                                        color: prevDiffers ? Theme.fg4 : Theme.fg5
                                        Behavior on color { ColorAnimation { duration: 160 } }
                                        font { family: Theme.nerdFontFamily; pixelSize: 9 }
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: prevIsImage ? "\uf03e" : "\uf15c" // image / file-text glyph
                                        color: prevDiffers ? Theme.fg4 : Theme.fg5
                                        Behavior on color { ColorAnimation { duration: 160 } }
                                        font { family: Theme.nerdFontFamily; pixelSize: 9 }
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: prevIsImage ? "IMAGE" : "TEXT"
                                        color: prevDiffers ? Theme.fg3 : Theme.fg4
                                        Behavior on color { ColorAnimation { duration: 160 } }
                                        font { family: Theme.fontFamily; pixelSize: 8; weight: 700; letterSpacing: 0.8 }
                                    }
                                }
                            }

                            // [TEXT >] / [IMAGE >]: what the row below holds
                            Rectangle {
                                id: nextBadge
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !!nextEntry && typeBadgesMakeSense
                                width: visible ? nextBadgeRow.implicitWidth + 16 : 0
                                height: 16
                                radius: 8
                                // grows/shrinks when IMAGE <-> TEXT swaps, so the badge and the
                                // centred index slide instead of jumping
                                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                // dark chip with a quiet outline; the outline and the
                                // label step up a little when the row below holds another type
                                color: Theme.bg1
                                border.width: 1
                                border.color: nextDiffers ? Theme.borderBg : Theme.borderBg2
                                Behavior on border.color { ColorAnimation { duration: 160 } }

                                Row {
                                    id: nextBadgeRow
                                    anchors.centerIn: parent
                                    spacing: 4

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: nextIsImage ? "\uf03e" : "\uf15c" // image / file-text glyph
                                        color: nextDiffers ? Theme.fg4 : Theme.fg5
                                        Behavior on color { ColorAnimation { duration: 160 } }
                                        font { family: Theme.nerdFontFamily; pixelSize: 9 }
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: nextIsImage ? "IMAGE" : "TEXT"
                                        color: nextDiffers ? Theme.fg3 : Theme.fg4
                                        Behavior on color { ColorAnimation { duration: 160 } }
                                        font { family: Theme.fontFamily; pixelSize: 8; weight: 700; letterSpacing: 0.8 }
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "\uf054" // angle-right
                                        color: nextDiffers ? Theme.fg4 : Theme.fg5
                                        Behavior on color { ColorAnimation { duration: 160 } }
                                        font { family: Theme.nerdFontFamily; pixelSize: 9 }
                                    }
                                }
                            }

                            Text {
                                anchors.left: prevBadge.right
                                anchors.right: nextBadge.left
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                horizontalAlignment: Text.AlignHCenter
                                text: (root.selectedIndex + 1) + " / " + listModel.count
                                      + (currentIsUrl ? " • double-space to open" : "")
                                      + (currentIsImage ? " • drag to drop" : root.previewText.split("\n").length >= 8 ? " • Shift + Up/Down to scroll" : "")
                                color: Theme.fg3
                                font { family: Theme.fontFamily; pixelSize: 10; weight: 300 }
                            }
                        }

                        // sliding container for both preview types
                        Item {
                            id: previewContent
                            anchors.fill: parent
                            anchors.topMargin: previewRoot.headerHeight + 8
                            anchors.bottomMargin: previewRoot.footerHeight + 3

                            property real slideY: 0
                            transform: Translate { y: previewContent.slideY }

                            // launch progress, content fades while the link leaves (no scaling, big text is costly)
                            readonly property real fxP: root.urlFxActive ? root.urlFxP : 0
                            opacity: 1 - fxP * 0.5

                            // overlays only over this item's content
                            Rectangle {
                                z: 50
                                anchors.fill: parent
                                visible: root.urlFxActive
                                color: Theme.accent
                                opacity: 0.12 * (1 - previewContent.fxP)
                            }
                            Rectangle {
                                z: 50
                                visible: root.urlFxActive
                                x: parent.width - 30 - previewContent.fxP * previewContent.fxP * 80 - width
                                y: 14 - previewContent.fxP * previewContent.fxP * 50
                                width: 8 + previewContent.fxP * 50
                                height: 1
                                color: Theme.accent
                                opacity: 1 - previewContent.fxP
                            }
                            Text {
                                z: 50
                                visible: root.urlFxActive
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: 8
                                anchors.rightMargin: 8
                                text: "\uf08e"
                                color: Theme.accent
                                scale: 1 + previewContent.fxP * 1.2
                                opacity: 1 - Math.max(0, previewContent.fxP - 0.6) * 2.5
                                transform: Translate {
                                    x: previewContent.fxP * previewContent.fxP * 80
                                    y: -previewContent.fxP * previewContent.fxP * 50
                                }
                                font { family: Theme.nerdFontFamily; pixelSize: 12 }
                            }
                            Rectangle {
                                z: 50
                                visible: root.urlFxActive
                                anchors.bottom: parent.bottom
                                height: 2
                                width: parent.width * previewContent.fxP
                                color: Theme.accent
                            }

                            // image preview
                            Image {
                                id: previewImage
                                anchors.fill: parent
                                anchors.margins: 2
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                sourceSize: Qt.size(500, 500)
                                cache: false
                                visible: currentIsImage

                                opacity: currentCollapsing ? 0 : (status === Image.Ready ? 1 : 0)
                                scale: currentCollapsing ? 0.8 : 1
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

                                source: currentIsImage && entry ? ("file://" + entry.imagePath) : ""
                            }

                            // text preview
                            Flickable {
                                id: textFlick
                                visible: !currentIsImage
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 12
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                flickableDirection: Flickable.VerticalFlick
                                contentWidth: width
                                contentHeight: codeArea.implicitHeight

                                // smooth Shift+Up/Down scrolling, stops when the user grabs it manually
                                NumberAnimation {
                                    id: textScrollAnim
                                    target: textFlick
                                    property: "contentY"
                                    duration: 170
                                    easing.type: Easing.OutCubic
                                }
                                onMovementStarted: textScrollAnim.stop()

                                Item {
                                    id: codeArea
                                    width: textFlick.width
                                    implicitHeight: Math.max(lineNumText.height, textPreview.height)
                                    height: implicitHeight

                                    Text {
                                        id: lineNumText
                                        width: lineNumWidth
                                        text: lineGutter
                                        anchors.left: parent.left
                                        color: Theme.fg6
                                        font { family: Theme.fontFamily; pixelSize: 12 }
                                        horizontalAlignment: Text.AlignRight

                                        opacity: currentCollapsing ? 0 : (textReady ? 0.8 : 0)
                                        scale: currentCollapsing ? 0.8 : 1
                                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                                    }

                                    // TextEdit is used instead of Text so the preview text
                                    // can be mouse-selected (and copied) in the full preview.
                                    TextEdit {
                                        id: textPreview
                                        anchors.left: lineNumText.right
                                        anchors.leftMargin: 8
                                        anchors.right: parent.right
                                        text: root.previewText
                                        color: Theme.fg
                                        font { family: Theme.fontFamily; pixelSize: 12 }
                                        wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                                        textFormat: TextEdit.PlainText
                                        readOnly: true
                                        selectByMouse: true
                                        activeFocusOnTab: false
                                        // keep Esc/Tab/arrows/etc. working while the preview text holds focus,
                                        // and intercept copy (Ctrl+C / Ctrl+Insert) to show the "Copied" toast
                                        Keys.onShortcutOverride: (event) => {
                                            if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_C || event.key === Qt.Key_Insert)) {
                                                event.accepted = true
                                            }
                                        }
                                        Keys.onPressed: (event) => {
                                            if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_C || event.key === Qt.Key_Insert)) {
                                                if (textPreview.selectedText.length > 0) {
                                                    textPreview.copy()
                                                    flashCopied()
                                                }
                                                event.accepted = true
                                            } else {
                                                root.onShortcutPressed(event)
                                            }
                                        }
                                        // quick copy: schedule an auto-copy once the selection stops changing
                                        onSelectedTextChanged: {
                                            if (textPreview.selectedText.length > 0) {
                                                quickCopyTimer.restart()
                                            }
                                        }
                                        // TextEdit doesn't auto-size like Text does,
                                        // so track its content size explicitly.
                                        height: implicitHeight

                                        opacity: currentCollapsing ? 0 : (textReady ? 1 : 0)
                                        scale: currentCollapsing ? 0.8 : 1
                                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                                    }
                                }
                            }
                        }

                        // image drag, following the manual MouseArea drag pattern:
                        // press lifts the image once it moves, a ghost follows the cursor
                        // (rendered by the shell above the pill), release outside the pill
                        // drops it as wallpaper, inside cancels back to the preview
                        property point dragPressPos: Qt.point(0, 0)
                        property bool imageDragging: false

                        function finishImageDrag(releaseGlobal) {
                            if (!imageDragging) return
                            imageDragging = false
                            shellRoot.clipDragLive = false
                            let outside = false
                            if (releaseGlobal) {
                                let p = root.mapFromItem(null, releaseGlobal.x, releaseGlobal.y)
                                outside = p.x < 0 || p.y < 0 || p.x > root.width || p.y > root.height
                            }
                            if (shellRoot.clipDragNative) return
                            shellRoot.clipDragImage = null
                            if (outside && entry) root.imageDroppedAsWallpaper(entry.imagePath)
                        }

                        MouseArea {
                            id: imageDragArea
                            anchors.fill: parent
                            enabled: currentIsImage && entry
                            acceptedButtons: Qt.LeftButton
                            cursorShape: currentIsImage ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.IBeamCursor
                            onPressed: (mouse) => {
                                previewRoot.dragPressPos = Qt.point(mouse.x, mouse.y)
                                previewRoot.imageDragging = false
                            }
                            onPositionChanged: (mouse) => {
                                let dx = mouse.x - previewRoot.dragPressPos.x
                                let dy = mouse.y - previewRoot.dragPressPos.y
                                if (!previewRoot.imageDragging && dx * dx + dy * dy > 64)
                                    previewRoot.imageDragging = true
                                if (previewRoot.imageDragging) {
                                    shellRoot.clipDragLive = true
                                    let g = imageDragArea.mapToItem(null, mouse.x, mouse.y)
                                    shellRoot.clipDragImage = { path: entry.imagePath, x: g.x, y: g.y }
                                    // leaving the pill hands the drag to the system, so it
                                    // can be dropped into browsers / file managers
                                    let p = root.mapFromItem(null, g.x, g.y)
                                    if (p.x < -16 || p.y < -16 || p.x > root.width + 16 || p.y > root.height + 16)
                                        shellRoot.beginNativeImageDrag()
                                }
                            }
                            onReleased: (mouse) => previewRoot.finishImageDrag(
                                previewRoot.imageDragging ? imageDragArea.mapToItem(null, mouse.x, mouse.y) : null)
                            onCanceled: previewRoot.finishImageDrag(null)
                        }

                        onCurrentEntryIdChanged: {
                            textFlick.contentX = 0
                            textFlick.contentY = 0
                            previewContent.slideY = root.previewSlideDir * 26
                            contentSlideAnim.restart()
                            // dismiss a lingering "Copied" toast when navigating away
                            copiedFlash = false
                            copiedFlashTimer.stop()
                            quickCopyTimer.stop()
                        }

                        NumberAnimation {
                            id: contentSlideAnim
                            target: previewContent
                            property: "slideY"
                            to: 0
                            duration: 200
                            easing.type: Easing.OutCubic
                        }

                        // red tint flash on delete confirm
                        Rectangle {
                            anchors.fill: parent
                            radius: 22
                            color: Theme.deleting
                            opacity: currentDeleting ? 0.70 : 0
                            Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        }

                        // "Deleted" pop text
                        Text {
                            anchors.centerIn: parent
                            text: "Deleted"
                            color: Theme.white
                            font { family: Theme.fontFamily; pixelSize: 14; weight: 600 }
                            opacity: currentDeleting ? 1 : 0
                            scale: currentDeleting ? 1 : 0.80
                            Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                            Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }
                        }

                        // "Copied" badge, shown briefly when text is copied from the preview.
                        // Padded pill background keeps it readable over multi-line text.
                        Item {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: previewRoot.footerHeight + 16
                            width: copiedLabel.implicitWidth + 18
                            height: copiedLabel.implicitHeight + 10
                            opacity: copiedFlash ? 1 : 0
                            scale: copiedFlash ? 1 : 0.85
                            Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                            Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }

                            Rectangle {
                                anchors.fill: parent
                                radius: height / 2
                                color: Theme.bg1
                            }

                            Text {
                                id: copiedLabel
                                anchors.centerIn: parent
                                text: "Copied"
                                color: Theme.fg
                                font { family: Theme.fontFamily; pixelSize: 12; weight: 600 }
                            }
                        }

                        // multi select chip, the list itself is hidden in the full preview
                        // so this is the only hint of how many items are marked
                        Item {
                            anchors.top: parent.top
                            anchors.right: parent.right
                            anchors.margins: 8
                            visible: root.markedIds.length > 0
                            width: markedLabel.implicitWidth + 18
                            height: markedLabel.implicitHeight + 10
                            opacity: currentCollapsing ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

                            Rectangle {
                                anchors.fill: parent
                                radius: height / 2
                                color: Theme.bg1
                            }

                            Text {
                                id: markedLabel
                                anchors.centerIn: parent
                                text: root.markedIds.length + " marked • Del removes"
                                color: Theme.fg3
                                font { family: Theme.fontFamily; pixelSize: 9 }
                            }
                        }
                    }
                }
            }
        }

        ListView {
            id: listView
            width: parent.width
            height: parent.height - 67
            clip: true
            model: listModel
            currentIndex: root.selectedIndex
            highlightFollowsCurrentItem: false
            highlightMoveDuration: 80
            visible: !fullPreview
            cacheBuffer: 0

            removeDisplaced: Transition { NumberAnimation { properties: "y"; duration: 150; easing.type: Easing.OutCubic } }

            delegate: Rectangle {
                id: rowItem
                width: listView.width
                height: root.isCollapsing(model.id) ? 5 : (model.imagePath ? 55 : 30)
                radius: 7
                color: root.isDeleting(model.id) ? Theme.deleting : (index === root.selectedIndex ? Theme.focusBg : (root.isMarked(model.id) ? Theme.bg4 : Theme.transparent))
                clip: true
                opacity: root.isCollapsing(model.id) ? 0 : 1
                scale: root.isCollapsing(model.id) ? 0.75 : 1
                readonly property bool isUrl: !model.imagePath && root.urlFromLabel(model.label) !== ""
                // the effect lives on this one row only
                readonly property bool fxHere: root.urlFxActive && index === root.selectedIndex
                // 0..1 launch progress, only for the row being opened
                readonly property real fxP: fxHere ? root.urlFxP : 0

                Behavior on height { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

                // image preview
                Image {
                    anchors.fill: parent
                    anchors.margins: 4
                    source: model.imagePath ? ("file://" + model.imagePath) : ""
                    visible: model.imagePath !== ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    sourceSize: Qt.size(80, 50)
                    cache: false
                }

                // mark tick for multi selected items, sits in the padding ring
                Rectangle {
                    anchors.left: parent.left
                    anchors.leftMargin: 3
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.isMarked(model.id) && !root.isDeleting(model.id)
                    width: 2
                    height: model.imagePath ? 24 : 12
                    radius: 1
                    color: Theme.accent
                }

                // text label
                Text {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 12
                    opacity: 1 - parent.fxP * 0.7
                    transform: Translate { x: rowItem.fxP * rowItem.fxP * 28 }
                    anchors.rightMargin: parent.isUrl ? 26 : 8
                    // StyledText only while fuzzy, plain text needs no escaping
                    textFormat: Config.cliphistFuzzySearch && searchQuery.length > 0
                        ? Text.StyledText : Text.PlainText
                    text: root.highlightLabel(model.label)
                    visible: !model.imagePath && !fullPreview
                    color: Theme.fg
                    font { family: Theme.fontFamily; pixelSize: 10 }
                    elide: Text.ElideRight
                }

                // launch flash
                Rectangle {
                    anchors.fill: parent
                    radius: parent.radius
                    visible: parent.fxHere
                    color: Theme.accent
                    opacity: 0.25 * (1 - parent.fxP)
                }
                // speed line behind the icon, a plain rect that only grows
                Rectangle {
                    visible: parent.fxHere
                    x: parent.width - 18 - parent.fxP * parent.fxP * 66 - width
                    y: parent.height / 2 - parent.fxP * parent.fxP * 14
                    width: 6 + parent.fxP * 34
                    height: 1
                    color: Theme.accent
                    opacity: 1 - parent.fxP
                }
                // icon shoots out up-right, moved by a transform so no relayout
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    visible: parent.fxHere
                    text: "\uf08e"
                    color: Theme.accent
                    scale: 1 + parent.fxP * 0.8
                    opacity: 1 - Math.max(0, parent.fxP - 0.6) * 2.5
                    transform: Translate {
                        x: rowItem.fxP * rowItem.fxP * 66
                        y: -rowItem.fxP * rowItem.fxP * 14
                    }
                    font { family: Theme.nerdFontFamily; pixelSize: 9 }
                }
                // load line under the row
                Rectangle {
                    visible: parent.fxHere
                    anchors.bottom: parent.bottom
                    height: 2
                    width: parent.width * parent.fxP
                    color: Theme.accent
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    visible: parent.isUrl && !parent.fxHere
                    text: "\uf08e" // nf-fa-external-link
                    color: index === root.selectedIndex ? Theme.fg3 : Theme.fg5
                    font { family: Theme.nerdFontFamily; pixelSize: 9 }
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: (mouse) => {
                        root.selectedIndex = index
                        // Ctrl/Shift+click marks instead of copying
                        if (mouse.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)) root.toggleMarkAt(index)
                        else root.copySelected()
                    }
                }
            }
        }
    }
}


