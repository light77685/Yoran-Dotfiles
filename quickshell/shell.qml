pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: root

    property bool launcherOpen: false
    property string searchText: ""
    property bool showAllEntries: false

    // Re-evaluated only when the installed application list changes
    readonly property var allSortedApps: DesktopEntries.applications.values
        .filter(app => !app.noDisplay)
        .sort((a, b) => a.name.localeCompare(b.name))

    // Filtering keeps the sorted order, so typing never re-sorts
    readonly property var filteredApps: {
        const query = searchText.toLowerCase().trim();
        if (query === "") return allSortedApps;
        return allSortedApps.filter(app =>
            app.name.toLowerCase().includes(query) ||
            (app.genericName || "").toLowerCase().includes(query));
    }

    // Apps with no icon name get the generic one
    function iconSource(name) {
        const fallback = "application-x-executable";
        return Quickshell.iconPath(name || fallback, fallback);
    }

    function openLauncher() {
        searchText = "";
        showAllEntries = false;
        launcherOpen = true;
    }

    function closeLauncher() {
        launcherOpen = false;
        searchText = "";
        showAllEntries = false;
    }

    function toggleLauncher() {
        if (launcherOpen) closeLauncher();
        else openLauncher();
    }

    function launchApp(app) {
        if (!app) return;
        if (app.runInTerminal) {
            const options = { command: ["kitty", "-e"].concat(Array.from(app.command)) };
            if (app.workingDirectory) options.workingDirectory = app.workingDirectory;
            Quickshell.execDetached(options);
        } else {
            app.execute();
        }
        closeLauncher();
    }

    // qs ipc call launcher toggle
    IpcHandler {
        target: "launcher"
        function toggle(): void { root.toggleLauncher(); }
        function open(): void { root.openLauncher(); }
        function close(): void { root.closeLauncher(); }
    }

    PanelWindow {
        id: win
        visible: root.launcherOpen

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        color: "#03000000"
        focusable: true

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-launcher"
        WlrLayershell.keyboardFocus: root.launcherOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        readonly property real cardHeight: win.height * 0.56
        readonly property real cardWidth: cardHeight * 0.62

        onVisibleChanged: {
            if (visible) {
                searchInput.text = "";
                searchInput.forceActiveFocus();
                carousel.currentIndex = 0;
            }
        }

        function launchSelected() {
            const idx = root.showAllEntries && rowLoader.item
                ? rowLoader.item.currentIndex
                : carousel.currentIndex;
            if (idx >= 0 && idx < root.filteredApps.length)
                root.launchApp(root.filteredApps[idx]);
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.closeLauncher()
        }

        Column {
            anchors.centerIn: parent
            spacing: 28

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                height: 44
                width: Math.max(130, searchInput.implicitWidth + 36)
                radius: 14
                color: "#24ffffff"
                border.width: 1
                border.color: "#4dffffff"

                TextInput {
                    id: searchInput
                    anchors.centerIn: parent
                    color: "#ffffff"
                    font.pixelSize: 15
                    font.bold: true
                    focus: true
                    horizontalAlignment: TextInput.AlignHCenter
                    verticalAlignment: TextInput.AlignVCenter
                    selectByMouse: true

                    onTextChanged: {
                        root.searchText = text;
                        carousel.currentIndex = 0;
                        if (rowLoader.item) rowLoader.item.currentIndex = 0;
                    }

                    Text {
                        anchors.centerIn: parent
                        text: "Search..."
                        color: "#99ffffff"
                        font: searchInput.font
                        visible: searchInput.text.length === 0
                    }

                    Keys.onPressed: event => {
                        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_E) {
                            const syncIdx = root.showAllEntries && rowLoader.item
                                ? rowLoader.item.currentIndex
                                : carousel.currentIndex;
                            carousel.currentIndex = syncIdx;
                            root.showAllEntries = !root.showAllEntries;
                            event.accepted = true;
                        }
                    }

                    Keys.onLeftPressed: {
                        if (root.showAllEntries && rowLoader.item)
                            rowLoader.item.decrementCurrentIndex();
                        else
                            carousel.decrementCurrentIndex();
                    }
                    Keys.onRightPressed: {
                        if (root.showAllEntries && rowLoader.item)
                            rowLoader.item.incrementCurrentIndex();
                        else
                            carousel.incrementCurrentIndex();
                    }
                    Keys.onReturnPressed: win.launchSelected()
                    Keys.onEnterPressed: win.launchSelected()
                    Keys.onEscapePressed: root.closeLauncher()
                }
            }

            // Default center-locked carousel view (at most 5 delegates on the path)
            PathView {
                id: carousel
                visible: !root.showAllEntries
                width: win.width * 0.88
                height: win.height * 0.70
                anchors.horizontalCenter: parent.horizontalCenter
                model: root.filteredApps
                pathItemCount: 5
                preferredHighlightBegin: 0.5
                preferredHighlightEnd: 0.5
                highlightRangeMode: PathView.StrictlyEnforceRange
                highlightMoveDuration: 180

                path: Path {
                    startX: 0
                    startY: carousel.height / 2 - 15
                    PathAttribute { name: "iconScale"; value: 0.42 }
                    PathAttribute { name: "iconOpacity"; value: 0.45 }
                    PathLine { x: carousel.width / 2; y: carousel.height / 2 - 15 }
                    PathAttribute { name: "iconScale"; value: 1.0 }
                    PathAttribute { name: "iconOpacity"; value: 1.0 }
                    PathLine { x: carousel.width; y: carousel.height / 2 - 15 }
                    PathAttribute { name: "iconScale"; value: 0.42 }
                    PathAttribute { name: "iconOpacity"; value: 0.45 }
                }

                WheelHandler {
                    onWheel: event => {
                        if (event.angleDelta.y > 0 || event.angleDelta.x > 0)
                            carousel.decrementCurrentIndex();
                        else
                            carousel.incrementCurrentIndex();
                    }
                }

                delegate: Item {
                    id: delegateItem
                    required property var modelData
                    required property int index

                    width: win.cardWidth + 30
                    height: carousel.height
                    scale: PathView.iconScale ?? 1.0
                    opacity: PathView.iconOpacity ?? 1.0
                    z: PathView.isCurrentItem ? 10 : 1

                    Column {
                        anchors.centerIn: parent
                        spacing: 18

                        Item {
                            width: win.cardWidth
                            height: win.cardHeight
                            anchors.horizontalCenter: parent.horizontalCenter

                            Image {
                                anchors.fill: parent
                                source: root.iconSource(delegateItem.modelData.icon)
                                fillMode: Image.PreserveAspectCrop
                                clip: true
                                sourceSize.width: 256
                                sourceSize.height: 256
                                asynchronous: true
                            }
                        }

                        Text {
                            text: delegateItem.modelData.name
                            color: "#ffffff"
                            font.pixelSize: 20
                            font.bold: true
                            anchors.horizontalCenter: parent.horizontalCenter
                            visible: delegateItem.PathView.isCurrentItem
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            width: win.cardWidth + 40
                            horizontalAlignment: Text.AlignHCenter
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (delegateItem.PathView.isCurrentItem)
                                win.launchSelected();
                            else
                                carousel.currentIndex = delegateItem.index;
                        }
                    }
                }
            }

            // Ctrl+E single horizontal row (no grid columns), only created while shown
            Loader {
                id: rowLoader
                active: root.showAllEntries
                visible: active
                anchors.horizontalCenter: parent.horizontalCenter
                sourceComponent: ListView {
                    id: allRow
                    orientation: ListView.Horizontal
                    width: win.width * 0.90
                    height: 320
                    spacing: 20
                    clip: true
                    cacheBuffer: 400
                    model: root.filteredApps

                    Component.onCompleted: {
                        currentIndex = carousel.currentIndex;
                        positionViewAtIndex(currentIndex, ListView.Center);
                    }

                    WheelHandler {
                        onWheel: event => {
                            if (event.angleDelta.y > 0 || event.angleDelta.x > 0)
                                allRow.decrementCurrentIndex();
                            else
                                allRow.incrementCurrentIndex();
                        }
                    }

                    delegate: Item {
                        id: rowDelegate
                        required property var modelData
                        required property int index
                        readonly property bool isSelected: ListView.isCurrentItem

                        width: 175
                        height: 310

                        Column {
                            anchors.centerIn: parent
                            spacing: 12
                            scale: rowDelegate.isSelected ? 1.06 : 0.90
                            opacity: rowDelegate.isSelected ? 1.0 : 0.65

                            Behavior on scale { NumberAnimation { duration: 100 } }
                            Behavior on opacity { NumberAnimation { duration: 100 } }

                            Item {
                                width: 155
                                height: 245
                                anchors.horizontalCenter: parent.horizontalCenter

                                Image {
                                    anchors.fill: parent
                                    source: root.iconSource(rowDelegate.modelData.icon)
                                    fillMode: Image.PreserveAspectCrop
                                    clip: true
                                    sourceSize.width: 220
                                    sourceSize.height: 220
                                    asynchronous: true
                                }
                            }

                            Text {
                                text: rowDelegate.modelData.name
                                color: "#ffffff"
                                font.pixelSize: 15
                                font.bold: rowDelegate.isSelected
                                anchors.horizontalCenter: parent.horizontalCenter
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                width: 165
                                horizontalAlignment: Text.AlignHCenter
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            onClicked: root.launchApp(rowDelegate.modelData)
                        }
                    }
                }
            }
        }
    }
}
