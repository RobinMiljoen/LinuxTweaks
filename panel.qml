// Quick panel (Ctrl+Alt+Space): Previous / Pause / Next, then one card per screen.
// wallpaper.py starts this, writes what to show into a small JSON file, and carries out
// what we print ("LT {json}"). Esc or a click elsewhere closes it.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

ApplicationWindow {
    id: win
    title: "LinuxTweaks"
    width: 460
    height: body.implicitHeight + 2 * pad
    flags: Qt.Window | Qt.FramelessWindowHint
    color: "transparent"
    visible: true

    readonly property int pad: Kirigami.Units.largeSpacing
    readonly property var args: Qt.application.arguments
    readonly property string viewFile: args[args.indexOf("--") + 1]
    readonly property color pink: "#ff5c8a"
    property var v: ({ screens: [] })
    property int confirmBlock: -1   // a favorite asks once before it is blocked
    property bool wasActive: false

    function send(o) { console.log("LT " + JSON.stringify(o)) }
    function fileUrl(p) { return "file://" + p.split("/").map(encodeURIComponent).join("/") }
    function baseName(p) { return p.split("/").pop().replace(/\.[^.]+$/, "") }
    function reload() {
        const x = new XMLHttpRequest()
        x.open("GET", "file://" + viewFile, false)
        x.send()
        try { const n = JSON.parse(x.responseText); if (n.rev !== v.rev) v = n } catch (e) {}
    }

    Component.onCompleted: reload()
    Timer { interval: 300; running: true; repeat: true; onTriggered: win.reload() }
    Timer { id: confirmReset; interval: 3000; onTriggered: win.confirmBlock = -1 }
    onActiveChanged: if (active) wasActive = true; else if (wasActive) Qt.quit()
    Shortcut { sequence: "Esc"; onActivated: Qt.quit() }

    Rectangle {
        anchors.fill: parent
        radius: 10
        color: Kirigami.Theme.backgroundColor
        border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.15)
    }

    ColumnLayout {
        id: body
        x: win.pad; y: win.pad
        width: win.width - 2 * win.pad
        spacing: Kirigami.Units.largeSpacing

        // Title row: drag it to move the panel
        RowLayout {
            Layout.fillWidth: true
            Label { text: "⠿"; opacity: 0.5; font.pixelSize: 16 }
            Kirigami.Heading { text: "LinuxTweaks · Wallpaper"; level: 3 }
            Label {
                text: win.v.paused ? "Paused" : (win.v.enabled ? "every " + win.v.interval + " min" : "Timer off")
                color: win.v.paused ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.disabledTextColor
            }
            Item { Layout.fillWidth: true }
            ToolButton { icon.name: "window-close"; onClicked: Qt.quit(); ToolTip.text: "Close (Esc)"; ToolTip.visible: hovered }
            DragHandler { target: null; onActiveChanged: if (active) win.startSystemMove() }
        }

        RowLayout {
            Layout.fillWidth: true
            uniformCellSizes: true
            Button { Layout.fillWidth: true; icon.name: "media-skip-backward"; text: "Previous"; onClicked: win.send({ cmd: "prev" }) }
            Button {
                Layout.fillWidth: true
                icon.name: win.v.paused ? "media-playback-start" : "media-playback-pause"
                text: win.v.paused ? "Resume" : "Pause"
                onClicked: win.send({ cmd: "pause" })
            }
            Button { Layout.fillWidth: true; icon.name: "media-skip-forward"; text: "Next"; onClicked: win.send({ cmd: "next" }) }
        }

        // One card per screen, left to right
        Repeater {
            model: win.v.screens
            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: row.implicitHeight + 2 * Kirigami.Units.smallSpacing
                radius: 8
                color: Kirigami.Theme.alternateBackgroundColor

                RowLayout {
                    id: row
                    anchors.fill: parent
                    anchors.margins: Kirigami.Units.smallSpacing
                    spacing: Kirigami.Units.largeSpacing

                    Image {
                        Layout.preferredWidth: 128; Layout.preferredHeight: 72
                        source: modelData.path ? win.fileUrl(modelData.path) : ""
                        sourceSize: Qt.size(256, 144)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.send({ cmd: "open", path: modelData.path })
                            hoverEnabled: true
                            ToolTip.text: "Open image"; ToolTip.visible: containsMouse
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { text: modelData.label + " screen"; color: Kirigami.Theme.disabledTextColor; font: Kirigami.Theme.smallFont }
                        Label {
                            Layout.fillWidth: true
                            text: modelData.path ? win.baseName(modelData.path) : "Not set yet: press Next"
                            wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                        }
                    }
                    ToolButton {
                        contentItem: Label {
                            text: modelData.fav ? "♥" : "♡"
                            font.pixelSize: 22
                            color: modelData.fav ? win.pink : Kirigami.Theme.textColor
                            horizontalAlignment: Text.AlignHCenter
                        }
                        enabled: !!modelData.path
                        onClicked: win.send({ cmd: "fav", screen: modelData.screen })
                        ToolTip.text: modelData.fav ? "Remove from favorites" : "Favorite (shows more often)"
                        ToolTip.visible: hovered
                    }
                    Button {
                        readonly property bool asking: win.confirmBlock === modelData.screen
                        icon.name: asking ? "dialog-warning" : "action-unavailable"
                        text: asking ? "Sure?" : "Block"
                        enabled: !!modelData.path
                        onClicked: {
                            if (modelData.fav && !asking) { win.confirmBlock = modelData.screen; confirmReset.restart(); return }
                            win.confirmBlock = -1
                            win.send({ cmd: "block", screen: modelData.screen })
                        }
                        ToolTip.text: modelData.fav ? "This is a favorite: click twice to block it" : "Never show this image again (the file stays)"
                        ToolTip.visible: hovered
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Button { flat: true; icon.name: "view-preview"; text: "Manage images…"; onClicked: { win.send({ cmd: "window", page: "images" }); Qt.quit() } }
            Item { Layout.fillWidth: true }
            Button { flat: true; icon.name: "configure"; text: "Settings…"; onClicked: { win.send({ cmd: "window", page: "" }); Qt.quit() } }
        }
    }
}
