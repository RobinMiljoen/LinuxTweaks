// Settings window: "Wallpaper" (how it rotates), "Images" (favorite / block many at once) and
// "Key mirror" (keymirror.py: a key also presses a virtual F13-F24 key).
// Like panel.qml it reads a JSON file from wallpaper.py and prints commands ("LT {json}").
// Nothing applies until Save; closing with unsaved changes asks first.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import org.kde.kirigami as Kirigami

ApplicationWindow {
    id: win
    title: "LinuxTweaks"
    width: 860; height: 700
    minimumWidth: 640; minimumHeight: 480
    visible: true

    readonly property var args: Qt.application.arguments
    readonly property string viewFile: args[args.indexOf("--") + 1]
    readonly property color pink: "#ff5c8a"
    property var v: ({ images: [], hotkeys: [], favorites: [], blocked: [] })
    property var s: ({})            // settings being edited
    property var marks: ({})        // path -> "fav" | "normal" | "blocked", being edited
    property var sel: ({})          // selected paths in the Images page
    property int rev: 0             // bumped when marks or sel change, so bindings re-evaluate
    property string anchorPath: ""  // where a Shift-click range starts
    property bool dirtySettings: false
    property bool dirtyMarks: false
    property var km: ({ maps: [] })  // Key mirror settings being edited
    property bool dirtyKm: false
    property var kmLive: ({ events: [], keyboards: [], connected: false })
    property bool closeAfterSave: false
    property bool leaving: false    // Qt 6's Qt.quit() closes the window first, which would ask again
    function leave() { leaving = true; Qt.quit() }

    function send(o) { console.log("LT " + JSON.stringify(o)) }
    function fileUrl(p) { return "file://" + p.split("/").map(encodeURIComponent).join("/") }
    function readView() {
        const x = new XMLHttpRequest()
        x.open("GET", "file://" + viewFile, false)
        x.send()
        try { return JSON.parse(x.responseText) } catch (e) { return null }
    }
    function init() {
        const n = readView()
        if (!n) return
        v = n
        s = Object.assign({}, n.settings)
        const m = {}
        n.images.forEach(i => m[i.path] = i.mark)
        marks = m
        sel = {}
        km = n.keymirror ? JSON.parse(JSON.stringify(n.keymirror.config)) : { maps: [] }
        if (n.keymirror) km.fkeys = n.keymirror.fkeys
        dirtySettings = dirtyMarks = dirtyKm = false
        rev++
    }
    function set(key, value) { const c = Object.assign({}, s); c[key] = value; s = c; dirtySettings = true }
    function setKm(key, value) { const c = Object.assign({}, km); c[key] = value; km = c; dirtyKm = true }
    function setMap(i, key, value) {
        const maps = km.maps.map(m => Object.assign({}, m))
        if (key === null) maps.splice(i, 1)
        else if (i < 0) {  // a new row: the captured key, on the first virtual key nobody uses yet
            const used = maps.map(m => m.to)
            let to = 183
            while (used.indexOf(to) >= 0 && to < 194) to++
            maps.push({ from: value, to: to })
        } else maps[i][key] = value
        setKm("maps", maps)
    }
    function captureKey(row) { capture.row = row; capture.note = ""; capture.open() }
    function keyName(code) { const k = (v.keymirror ? v.keymirror.names.concat(v.keymirror.vkeys) : []).find(n => n[0] === code); return k ? k[1] : "Key " + code }
    function readLive() {
        if (!v.keymirror) return
        const x = new XMLHttpRequest()
        x.open("GET", "file://" + v.keymirror.live_file, false)
        x.send()
        try { kmLive = JSON.parse(x.responseText) } catch (e) {}
    }
    Timer { interval: 250; repeat: true; running: tabs.currentIndex === 2 && win.visible; onTriggered: win.readLive() }

    function save() {
        const msg = { cmd: "save" }
        if (dirtySettings) msg.settings = s
        if (dirtyKm) msg.keymirror = km
        if (dirtyMarks) {
            // Keep marks for names that aren't in any folder right now; the images shown here decide the rest.
            const here = {}
            v.images.forEach(i => here[i.name.toLowerCase()] = true)
            const favs = v.favorites.filter(n => !here[n.toLowerCase()])
            const blocked = v.blocked.filter(n => !here[n.toLowerCase()])
            v.images.forEach(i => { if (marks[i.path] === "fav") favs.push(i.name); else if (marks[i.path] === "blocked") blocked.push(i.name) })
            msg.marks = { favorites: favs, blocked: blocked }
        }
        send(msg)
        savedRev = v.rev
        waitForSave.start()
    }
    property var savedRev: 0
    Timer {  // wallpaper.py rewrites the view file once it's done; then we show the saved state
        id: waitForSave; interval: 200; repeat: true
        onTriggered: { const n = win.readView(); if (n && n.rev !== win.savedRev) { stop(); if (win.closeAfterSave) win.leave(); else win.init() } }
    }

    // ----- Images page helpers -----
    function isSel(p) { return rev >= 0 && sel[p] === true }
    function shown(img, group) {
        return rev >= 0 && marks[img.path] === group
            && (showFilter.currentIndex === 0 || ["", "fav", "normal", "blocked"][showFilter.currentIndex] === group)
            && img.name.toLowerCase().indexOf(search.text.toLowerCase()) >= 0
    }
    function visibleOrder() {
        let out = []
        for (const g of ["fav", "normal", "blocked"]) out = out.concat(v.images.filter(i => shown(i, g)).map(i => i.path))
        return out
    }
    function selected() { return rev >= 0 ? Object.keys(sel).filter(p => sel[p]) : [] }
    function allMarked(m) { const l = selected(); return l.length > 0 && l.every(p => marks[p] === m) }
    function setMark(m) { selected().forEach(p => marks[p] = m); dirtyMarks = true; rev++ }
    function clickTile(path, mods) {
        const c = Object.assign({}, sel)
        if (mods & Qt.ControlModifier) c[path] = !c[path]
        else if ((mods & Qt.ShiftModifier) && anchorPath) {
            const order = visibleOrder(), a = order.indexOf(anchorPath), b = order.indexOf(path)
            for (let k = Math.min(a, b); k <= Math.max(a, b); k++) c[order[k]] = true
        } else { for (const k in c) c[k] = false; c[path] = true }
        if (!(mods & Qt.ShiftModifier)) anchorPath = path
        sel = c; rev++
    }

    Component.onCompleted: {
        init()
        const page = args[args.indexOf("--") + 2]
        if (page === "images") tabs.currentIndex = 1
        else if (page === "keys") tabs.currentIndex = 2
    }
    onClosing: close => { if (!leaving && (dirtySettings || dirtyMarks || dirtyKm)) { close.accepted = false; unsaved.open() } }

    header: TabBar {
        id: tabs
        TabButton { text: "Wallpaper"; icon.name: "preferences-desktop-wallpaper" }
        TabButton { text: "Images (" + win.v.images.length + ")"; icon.name: "view-preview" }
        TabButton { text: "Key mirror"; icon.name: "input-keyboard" }
    }

    footer: ToolBar {
        RowLayout {
            anchors.fill: parent
            Label {
                Layout.leftMargin: Kirigami.Units.largeSpacing
                text: win.dirtySettings || win.dirtyMarks || win.dirtyKm ? "Unsaved changes" : ""
                color: Kirigami.Theme.neutralTextColor
            }
            Item { Layout.fillWidth: true }
            Button { text: "Save"; icon.name: "document-save"; enabled: win.dirtySettings || win.dirtyMarks || win.dirtyKm; onClicked: win.save() }
            Button { text: "Close"; icon.name: "window-close"; onClicked: win.close() }
        }
    }

    Dialog {
        id: unsaved
        anchors.centerIn: parent
        title: "Save your changes?"
        standardButtons: Dialog.Save | Dialog.Discard | Dialog.Cancel
        onAccepted: { win.closeAfterSave = true; win.save() }
        onDiscarded: win.leave()
        Label { text: "You changed settings, image marks or key mirror keys that aren't saved yet." }
    }

    FolderDialog {
        id: folderDialog
        title: "Add a folder with wallpapers"
        onAccepted: {
            const p = decodeURIComponent(selectedFolder.toString().replace(/^file:\/\//, ""))
            if (win.s.folders.indexOf(p) < 0) win.set("folders", win.s.folders.concat([p]))
        }
    }

    StackLayout {
        anchors.fill: parent
        currentIndex: tabs.currentIndex

        // ===================== Wallpaper =====================
        ScrollView {
            contentWidth: availableWidth
            Kirigami.FormLayout {
                width: parent.width

                Item { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Rotation" }
                Switch {
                    Kirigami.FormData.label: "Change automatically:"
                    checked: !!win.s.enabled
                    onToggled: win.set("enabled", checked)
                }
                RowLayout {
                    Kirigami.FormData.label: "Every:"
                    enabled: !!win.s.enabled
                    SpinBox { from: 1; to: 240; value: win.s.interval || 5; editable: true; onValueModified: win.set("interval", value) }
                    Label { text: "minutes" }
                }
                ComboBox {
                    Kirigami.FormData.label: "Show:"
                    model: ["All images", "Favorites only"]
                    currentIndex: win.s.favorites_only ? 1 : 0
                    onActivated: win.set("favorites_only", currentIndex === 1)
                }
                ComboBox {
                    Kirigami.FormData.label: "Favorites come up:"
                    readonly property var weights: [1, 2, 3, 5]
                    model: ["As often as others", "2× as often", "3× as often", "5× as often"]
                    currentIndex: Math.max(0, weights.indexOf(win.s.fav_weight))
                    enabled: !win.s.favorites_only
                    onActivated: win.set("fav_weight", weights[currentIndex])
                }
                ComboBox {
                    Kirigami.FormData.label: "Fit:"
                    readonly property var keys: ["crop", "fit", "stretch", "center", "tile"]
                    model: ["Scaled and cropped (fill)", "Scaled (whole image)", "Stretched", "Centered", "Tiled"]
                    currentIndex: Math.max(0, keys.indexOf(win.s.fill))
                    onActivated: win.set("fill", keys[currentIndex])
                }

                Item { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Pause while you're busy" }
                CheckBox {
                    Kirigami.FormData.label: "Wait while:"
                    text: "a game is in front (Steam, Proton, Heroic, Lutris, gamemode)"
                    checked: !!win.s.pause_games
                    onToggled: win.set("pause_games", checked)
                }
                CheckBox {
                    text: "any other app is fullscreen (a video, a presentation)"
                    checked: !!win.s.pause_fullscreen
                    onToggled: win.set("pause_fullscreen", checked)
                }

                Item { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Folders" }
                ColumnLayout {  // a Repeater straight in a FormLayout breaks it when the list changes (rows get lost)
                    Layout.fillWidth: true
                    Repeater {
                    model: win.s.folders || []
                    delegate: RowLayout {
                        required property string modelData
                        Layout.fillWidth: true
                        CheckBox {
                            checked: (win.s.folders_off || []).indexOf(modelData) < 0
                            onToggled: win.set("folders_off", checked ? win.s.folders_off.filter(f => f !== modelData)
                                                                      : win.s.folders_off.concat([modelData]))
                            ToolTip.text: "Untick to skip this folder for now"; ToolTip.visible: hovered
                        }
                        Label { text: modelData.replace(/^\/home\/[^/]+/, "~"); Layout.fillWidth: true; elide: Text.ElideMiddle }
                        ToolButton { icon.name: "folder-open"; onClicked: win.send({ cmd: "open", path: modelData }); ToolTip.text: "Open folder"; ToolTip.visible: hovered }
                        ToolButton {
                            icon.name: "list-remove"
                            onClicked: win.set("folders", win.s.folders.filter(f => f !== modelData))
                            ToolTip.text: "Remove from the list (the folder itself stays)"; ToolTip.visible: hovered
                        }
                    }
                    }
                }
                Button { text: "Add folder…"; icon.name: "list-add"; onClicked: folderDialog.open() }
                CheckBox {
                    text: "Include subfolders (folders named new and _review are always skipped)"
                    checked: !!win.s.subfolders
                    onToggled: win.set("subfolders", checked)
                }

                Item { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Hotkeys" }
                Repeater {
                    model: 6  // fixed: a changing model here would make the FormLayout lose rows after Save
                    delegate: Label {
                        required property int index
                        readonly property var hk: win.v.hotkeys[index] || ["", ""]
                        Kirigami.FormData.label: hk[0] + ":"
                        text: hk[1]
                    }
                }
                Button {
                    text: "Change in System Settings…"; icon.name: "preferences-desktop-keyboard-shortcut"
                    onClicked: win.send({ cmd: "shortcuts" })
                    ToolTip.text: "Search for \"Wallpaper\" there. Changes show here next time you open this window."
                    ToolTip.visible: hovered
                }
            }
        }

        // ===================== Images =====================
        ColumnLayout {
            spacing: 0
            ToolBar {
                Layout.fillWidth: true
                RowLayout {
                    anchors.fill: parent
                    TextField { id: search; placeholderText: "Search by name…"; Layout.preferredWidth: 220 }
                    ComboBox { id: showFilter; model: ["All", "Favorites", "Normal", "Blocked"] }
                    Item { Layout.fillWidth: true }
                    Label { text: win.selected().length ? win.selected().length + " selected" : "Click, Ctrl+click or Shift+click to select"; opacity: 0.7 }
                    Button {
                        readonly property bool undo: win.allMarked("fav")
                        text: undo ? "Unfavorite" : "♥ Favorite"
                        enabled: win.selected().length > 0
                        onClicked: win.setMark(undo ? "normal" : "fav")
                    }
                    Button {
                        readonly property bool undo: win.allMarked("blocked")
                        text: undo ? "Unblock" : "Block"
                        icon.name: undo ? "" : "action-unavailable"
                        enabled: win.selected().length > 0
                        onClicked: win.setMark(undo ? "normal" : "blocked")
                    }
                }
            }
            Shortcut { sequence: StandardKey.SelectAll; enabled: tabs.currentIndex === 1
                onActivated: { const c = {}; win.visibleOrder().forEach(p => c[p] = true); win.sel = c; win.rev++ } }

            ScrollView {
                id: scroller
                Layout.fillWidth: true; Layout.fillHeight: true
                contentWidth: availableWidth
                Column {
                    width: scroller.availableWidth
                    padding: Kirigami.Units.largeSpacing
                    spacing: Kirigami.Units.largeSpacing
                    Repeater {
                        model: [{ key: "fav", title: "♥ Favorites" }, { key: "normal", title: "Normal" }, { key: "blocked", title: "Blocked" }]
                        delegate: Column {
                            id: group
                            required property var modelData
                            readonly property var items: win.v.images.filter(i => win.shown(i, modelData.key))
                            width: parent.width - 2 * Kirigami.Units.largeSpacing
                            spacing: Kirigami.Units.smallSpacing
                            visible: items.length > 0
                            Kirigami.Heading { level: 4; text: group.modelData.title + " (" + group.items.length + ")" }
                            Flow {
                                width: parent.width
                                spacing: Kirigami.Units.smallSpacing
                                Repeater {
                                    model: group.items
                                    delegate: Rectangle {
                                        id: tile
                                        required property var modelData
                                        required property int index
                                        readonly property bool picked: win.isSel(modelData.path)
                                        // Decode a thumbnail only once its tile comes near the view (one screen ahead):
                                        // the originals are 4K-8K, and PNGs are decoded at full size first.
                                        // Flow and Column place items after creating them (all at 0,0 until then), so
                                        // a tile only counts once it has been placed.
                                        readonly property bool placed: group.y > 0 && (index === 0 || x > 0 || y > 0)
                                        readonly property real tileTop: group.y + parent.y + y
                                        readonly property bool near: placed
                                                                     && tileTop + height > scroller.contentItem.contentY - scroller.height
                                                                     && tileTop < scroller.contentItem.contentY + 2 * scroller.height
                                        property bool wanted: false
                                        onNearChanged: if (near) wanted = true
                                        width: 176; height: 132
                                        radius: 6
                                        color: picked ? Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.3)
                                                      : Kirigami.Theme.alternateBackgroundColor
                                        border.width: picked ? 2 : 0
                                        border.color: Kirigami.Theme.highlightColor
                                        Image {
                                            id: thumb
                                            x: 4; y: 4; width: 168; height: 94
                                            source: tile.wanted ? win.fileUrl(modelData.path) : ""
                                            sourceSize: Qt.size(336, 189)
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            opacity: win.marks[modelData.path] === "blocked" ? 0.4 : 1
                                        }
                                        Label {
                                            visible: win.rev >= 0 && win.marks[modelData.path] === "fav"
                                            text: "♥"; color: win.pink; font.pixelSize: 18
                                            anchors { right: thumb.right; top: thumb.top; margins: 4 }
                                        }
                                        Label {
                                            anchors { left: parent.left; right: parent.right; top: thumb.bottom; margins: 4 }
                                            text: modelData.name.replace(/\.[^.]+$/, "")
                                            elide: Text.ElideRight
                                            font: Kirigami.Theme.smallFont
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                            hoverEnabled: true
                                            ToolTip.text: modelData.name + "\n" + modelData.folder
                                            ToolTip.visible: containsMouse
                                            ToolTip.delay: 600
                                            onClicked: mouse => {
                                                if (mouse.button === Qt.RightButton) {
                                                    if (!parent.picked) win.clickTile(modelData.path, 0)
                                                    menu.path = modelData.path
                                                    menu.popup()
                                                } else win.clickTile(modelData.path, mouse.modifiers)
                                            }
                                            onDoubleClicked: win.send({ cmd: "open", path: modelData.path })
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Label {
                        visible: win.visibleOrder().length === 0
                        text: "No images match."
                        opacity: 0.6
                    }
                }
            }
        }

        // ===================== Key mirror =====================
        ScrollView {
            contentWidth: availableWidth
            Kirigami.FormLayout {
                id: kmForm
                width: parent.width
                readonly property var kv: win.v.keymirror || ({ status: "", ok: false, bound: [], plain: [], names: [], vkeys: [] })

                Item { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Key mirror" }
                Label {
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 30
                    wrapMode: Text.WordWrap
                    text: "A key you press (B) also presses a virtual key (F13) that nobody types. Bind the virtual key in an app, "
                        + "e.g. Discord > Settings > Keybinds, and B keeps typing a b everywhere, games included."
                }
                Switch {
                    Kirigami.FormData.label: "Mirror keys:"
                    checked: !!win.km.enabled
                    onToggled: win.setKm("enabled", checked)
                }
                Label {
                    Kirigami.FormData.label: "Service:"
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 30
                    wrapMode: Text.WordWrap
                    text: kmForm.kv.status + (kmForm.kv.ok && win.kmLive.connected
                        ? (win.kmLive.on ? ", listening to: " + (win.kmLive.keyboards.join(", ") || "no keyboard") : ", switched off") : "")
                    color: kmForm.kv.ok ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.negativeTextColor
                }

                Item { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Keys" }
                ColumnLayout {  // rows in one column: a Repeater straight in a FormLayout breaks it when rows change
                    Kirigami.FormData.label: "Real key → virtual key:"
                    Repeater {
                    model: win.km.maps
                    delegate: RowLayout {
                        id: row
                        required property var modelData
                        required property int index
                        Button {
                            text: win.keyName(row.modelData.from)
                            icon.name: "input-keyboard"
                            Layout.preferredWidth: Kirigami.Units.gridUnit * 8
                            onClicked: win.captureKey(row.index)
                            ToolTip.text: "Click, then press the key"; ToolTip.visible: hovered
                        }
                        Label { text: "→" }
                        ComboBox {
                            model: (win.v.keymirror ? win.v.keymirror.vkeys : []).map(k => k[1])
                            currentIndex: row.modelData.to - 183
                            onActivated: win.setMap(row.index, "to", 183 + currentIndex)
                        }
                        Button {
                            text: "Test"
                            icon.name: "media-playback-start"
                            onClicked: win.send({ cmd: "km_test", key: row.modelData.to })
                            ToolTip.text: "Presses " + win.keyName(row.modelData.to) + " in 3 seconds. Click into an app's keybind box meanwhile, "
                                + "so it records " + win.keyName(row.modelData.to) + " (pressing the real key would record both keys)."
                            ToolTip.visible: hovered
                        }
                        ToolButton {
                            icon.name: "list-remove"
                            onClicked: win.setMap(row.index, null)
                            ToolTip.text: "Remove"; ToolTip.visible: hovered
                        }
                    }
                    }
                    Button { text: "Add key…"; icon.name: "list-add"; onClicked: win.captureKey(-1) }
                }
                Label {
                    Kirigami.FormData.label: "Live:"
                    text: win.kmLive.events.length ? win.kmLive.events.slice().reverse().join("\n")
                                                   : "Press a mapped key (B) to see it here."
                    opacity: win.kmLive.events.length ? 1 : 0.6
                    font.family: "monospace"
                }

                Item { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Apps" }
                CheckBox {
                    Kirigami.FormData.label: "Function keys:"
                    text: "Let apps see F13–F24 as F13–F24 (needed)"
                    checked: !!win.km.fkeys
                    onToggled: win.setKm("fkeys", checked)
                }
                Label {
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 30
                    wrapMode: Text.WordWrap
                    opacity: 0.7
                    font: Kirigami.Theme.smallFont
                    text: "Without it, KDE turns F13 into \"Tools\", F20 into Microphone mute and so on, so an app waiting for F13 "
                        + "never gets it. Same switch as System Settings > Keyboard > Key Bindings > Function keys."
                }
                Label {
                    visible: !!win.km.fkeys && kmForm.kv.fkeys_live === false
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 30
                    wrapMode: Text.WordWrap
                    color: Kirigami.Theme.negativeTextColor
                    text: "Saved, but KDE still turns F13 into \"Tools\" (which opens System Settings). Log out and back in once."
                }
                CheckBox {
                    text: "Shortcuts on these keys also work while Shift, Ctrl or Alt is held (games: sprint, crouch)"
                    checked: !!win.km.mod_variants
                    onToggled: win.setKm("mod_variants", checked)
                }
                ColumnLayout {
                    visible: kmForm.kv.bound.length > 0
                    Kirigami.FormData.label: "Bound now:"
                    Repeater {
                        model: kmForm.kv.bound
                        delegate: Label {
                            required property var modelData
                            text: modelData.app + ": " + modelData.action + "  (" + modelData.keys + ")"
                        }
                    }
                }
                Label {
                    visible: kmForm.kv.bound.length === 0
                    Kirigami.FormData.label: "Bound now:"
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 30
                    wrapMode: Text.WordWrap
                    opacity: 0.7
                    text: "No app has a shortcut on F13–F24 yet. Bind the virtual key (e.g. F13) in Discord > Settings > Keybinds "
                        + "(use Test to press it), then reopen this window."
                }
                ColumnLayout {
                    visible: kmForm.kv.plain.length > 0
                    Kirigami.FormData.label: "Watch out:"
                    Repeater {
                        model: kmForm.kv.plain
                        delegate: Label {
                            required property var modelData
                            Layout.maximumWidth: Kirigami.Units.gridUnit * 30
                            wrapMode: Text.WordWrap
                            color: Kirigami.Theme.negativeTextColor
                            text: modelData.app + ": " + modelData.action + " is on " + modelData.key
                                + ". KDE takes that key away from every app; set it to a virtual key instead."
                        }
                    }
                }
                Button {
                    visible: kmForm.kv.plain.length > 0
                    text: "Change in System Settings…"; icon.name: "preferences-desktop-keyboard-shortcut"
                    onClicked: win.send({ cmd: "shortcuts" })
                }
            }
        }
    }

    Dialog {  // "press a key" for the Key mirror tab: reads the physical key (like the service sees it)
        id: capture
        property int row: -1
        property string note: ""
        anchors.centerIn: parent
        title: "Press the key to mirror"
        standardButtons: Dialog.Cancel
        onOpened: catcher.forceActiveFocus()
        Item {
            id: catcher
            implicitWidth: Kirigami.Units.gridUnit * 18; implicitHeight: hint.implicitHeight
            focus: true
            Keys.onPressed: event => {
                event.accepted = true
                const code = event.nativeScanCode - 8  // XKB code = Linux code + 8
                if (code <= 0) return
                const other = win.km.maps.findIndex((m, k) => m.from === code && k !== capture.row)
                if (code >= 183 && code <= 194) { capture.note = win.keyName(code) + " is one of the virtual keys."; return }
                if (other >= 0) { capture.note = win.keyName(code) + " is already in the list."; return }
                win.setMap(capture.row, "from", code)
                capture.close()
            }
            Label { id: hint; anchors.fill: parent; wrapMode: Text.WordWrap
                text: (capture.note ? capture.note + " Press another key.\n\n" : "")
                    + "Press any key (Esc cancels). Keys KDE already uses as a shortcut may not arrive here." }
        }
    }

    Menu {
        id: menu
        property string path: ""
        MenuItem { text: win.allMarked("fav") ? "Unfavorite" : "♥ Favorite"; onTriggered: win.setMark(win.allMarked("fav") ? "normal" : "fav") }
        MenuItem { text: win.allMarked("blocked") ? "Unblock" : "Block"; onTriggered: win.setMark(win.allMarked("blocked") ? "normal" : "blocked") }
        MenuItem { text: "Make normal"; onTriggered: win.setMark("normal") }
        MenuSeparator {}
        MenuItem { text: "Open image"; icon.name: "document-open"; onTriggered: win.send({ cmd: "open", path: menu.path }) }
        MenuItem { text: "Show in folder"; icon.name: "folder-open"; onTriggered: win.send({ cmd: "folder", path: menu.path }) }
    }
}
