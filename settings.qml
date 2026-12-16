// Settings window: "Wallpaper" (how it rotates) and "Images" (favorite / block many at once).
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
    property bool closeAfterSave: false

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
        dirtySettings = dirtyMarks = false
        rev++
    }
    function set(key, value) { const c = Object.assign({}, s); c[key] = value; s = c; dirtySettings = true }

    function save() {
        const msg = { cmd: "save" }
        if (dirtySettings) msg.settings = s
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
        onTriggered: { const n = win.readView(); if (n && n.rev !== win.savedRev) { stop(); if (win.closeAfterSave) Qt.quit(); else win.init() } }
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

    Component.onCompleted: { init(); if (args[args.indexOf("--") + 2] === "images") tabs.currentIndex = 1 }
    onClosing: close => { if (dirtySettings || dirtyMarks) { close.accepted = false; unsaved.open() } }

    header: TabBar {
        id: tabs
        TabButton { text: "Wallpaper"; icon.name: "preferences-desktop-wallpaper" }
        TabButton { text: "Images (" + win.v.images.length + ")"; icon.name: "view-preview" }
    }

    footer: ToolBar {
        RowLayout {
            anchors.fill: parent
            Label {
                Layout.leftMargin: Kirigami.Units.largeSpacing
                text: win.dirtySettings || win.dirtyMarks ? "Unsaved changes" : ""
                color: Kirigami.Theme.neutralTextColor
            }
            Item { Layout.fillWidth: true }
            Button { text: "Save"; icon.name: "document-save"; enabled: win.dirtySettings || win.dirtyMarks; onClicked: win.save() }
            Button { text: "Close"; icon.name: "window-close"; onClicked: win.close() }
        }
    }

    Dialog {
        id: unsaved
        anchors.centerIn: parent
        title: "Save your changes?"
        standardButtons: Dialog.Save | Dialog.Discard | Dialog.Cancel
        onAccepted: { win.closeAfterSave = true; win.save() }
        onDiscarded: Qt.quit()
        Label { text: "You changed settings or image marks that aren't saved yet." }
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
                Button { text: "Add folder…"; icon.name: "list-add"; onClicked: folderDialog.open() }
                CheckBox {
                    text: "Include subfolders (folders named new and _review are always skipped)"
                    checked: !!win.s.subfolders
                    onToggled: win.set("subfolders", checked)
                }

                Item { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Hotkeys" }
                Repeater {
                    model: win.v.hotkeys
                    delegate: Label {
                        required property var modelData
                        Kirigami.FormData.label: modelData[0] + ":"
                        text: modelData[1]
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
