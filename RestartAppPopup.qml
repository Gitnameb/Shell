import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts

// Confirmación breve del botón de reinicio de la barra de título nativa.
// La tarjeta aparece junto al puntero; «Reiniciar» lanza el ayudante que
// termina la instancia actual y relanza la aplicación por Steam, su entrada
// de escritorio o su línea de comandos guardada.
PanelWindow {
    id: root

    property bool open: false
    property string windowId: ""
    property string appId: ""
    property int pid: 0
    property string title: ""
    property real anchorX: 0
    property real anchorY: 0

    readonly property var win: root.open
        ? CompositorState.windowById(root.windowId) : null
    readonly property string appKey: root.appId.length > 0
        ? root.appId : (root.win ? String(root.win.appId || root.win.class || "") : "")
    readonly property string appName: root.win
        ? WindowLook.nameFor(root.appKey) : (root.appKey || "Aplicación")
    readonly property string windowTitle: root.title.length > 0
        ? root.title : (root.win ? String(root.win.title || "") : "")
    readonly property var targetScreen: {
        const x = root.anchorX;
        const y = root.anchorY;
        const list = Quickshell.screens || [];
        for (let i = 0; i < list.length; i++) {
            const screen = list[i];
            if (x >= screen.x && x < screen.x + screen.width
                    && y >= screen.y && y < screen.y + screen.height)
                return screen;
        }
        return list.length > 0 ? list[0] : null;
    }
    readonly property int cardWidth: 300
    readonly property int cardHeight: 142
    readonly property real cardX: {
        const screen = root.targetScreen;
        const left = screen ? screen.x : 0;
        const width = screen ? screen.width : 1920;
        const desired = root.anchorX - root.cardWidth / 2;
        return Math.max(left + 8,
            Math.min(left + width - root.cardWidth - 8, desired));
    }
    readonly property real cardY: {
        const screen = root.targetScreen;
        const top = screen ? screen.y : 0;
        const height = screen ? screen.height : 1080;
        const desired = root.anchorY + 14;
        return Math.max(top + 8,
            Math.min(top + height - root.cardHeight - 8, desired));
    }

    visible: root.open
    screen: root.targetScreen
    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    focusable: false

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "shell-restart-app"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    function show(id, app, pidValue, windowTitle, x, y): void {
        const value = String(id || "");
        if (value.length === 0)
            return;
        LauncherState.hide();
        NotificationState.hidePanel();
        QuickPanelState.hide();
        CalendarState.hide();
        PowerState.hide();
        BatteryState.hide();
        TrayState.hide();
        root.windowId = value;
        root.appId = String(app || "");
        root.pid = Number(pidValue) || 0;
        root.title = String(windowTitle || "");
        root.anchorX = Number(x) || 0;
        root.anchorY = Number(y) || 0;
        root.open = true;
    }

    function hide(): void {
        root.open = false;
    }

    function confirmRestart(): void {
        if (root.windowId.length === 0)
            return;
        root.hide();
        const script = (Quickshell.shellDir || "")
            + "/scripts/shell-restart-app";
        Quickshell.execDetached([script,
            "--window", root.windowId,
            "--app", root.appId,
            "--pid", String(root.pid)]);
    }

    onOpenChanged: {
        if (!root.open)
            return;
    }

    onWinChanged: {
        if (root.open && root.win === null)
            root.hide();
    }

    Connections {
        target: LauncherState

        function onOpenChanged(): void {
            if (LauncherState.open && root.open)
                root.hide();
        }
    }

    Connections {
        target: QuickPanelState

        function onOpened(): void {
            if (root.open)
                root.hide();
        }
    }

    Connections {
        target: NotificationState

        function onPanelOpenChanged(): void {
            if (NotificationState.panelOpen && root.open)
                root.hide();
        }
    }

    Connections {
        target: CalendarState

        function onOpenChanged(): void {
            if (CalendarState.open && root.open)
                root.hide();
        }
    }

    Connections {
        target: PowerState

        function onOpenChanged(): void {
            if (PowerState.open && root.open)
                root.hide();
        }
    }

    Connections {
        target: BatteryState

        function onOpenChanged(): void {
            if (BatteryState.open && root.open)
                root.hide();
        }
    }

    Connections {
        target: TrayState

        function onOpened(): void {
            if (root.open)
                root.hide();
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: root.hide()
    }

    Rectangle {
        id: card

        x: root.cardX - (root.targetScreen ? root.targetScreen.x : 0)
        y: root.cardY - (root.targetScreen ? root.targetScreen.y : 0)
        width: root.cardWidth
        height: root.cardHeight
        radius: 13
        color: Theme.glassMenu
        border.width: 1
        border.color: Theme.borderStrong

        MouseArea {
            anchors.fill: parent
            z: -1
            acceptedButtons: Qt.AllButtons
        }

        ColumnLayout {
            anchors {
                fill: parent
                margins: 12
            }
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 9

                Rectangle {
                    Layout.preferredWidth: 32
                    Layout.preferredHeight: 32
                    radius: 9
                    color: WindowLook.tintFor(WindowLook.colorFor(root.appKey))

                    Image {
                        id: appIcon

                        anchors.centerIn: parent
                        width: 19
                        height: 19
                        source: WindowLook.iconFor(root.appKey)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        visible: status === Image.Ready
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: !appIcon.visible
                        text: WindowLook.letterFor(root.appKey)
                        color: WindowLook.colorFor(root.appKey)
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Bold
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Text {
                        Layout.fillWidth: true
                        text: root.appName
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.windowTitle
                        visible: text.length > 0
                        color: Theme.faint
                        font.family: Theme.fontFamily
                        font.pixelSize: 8
                        elide: Text.ElideRight
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                text: "¿Reiniciar la aplicación? Se cerrará esta ventana y se abrirá de nuevo."
                color: Theme.muted
                font.family: Theme.fontFamily
                font.pixelSize: 9
                wrapMode: Text.WordWrap
                lineHeight: 1.15
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                Rectangle {
                    id: cancelButton

                    Layout.preferredWidth: 88
                    Layout.preferredHeight: 28
                    radius: 8
                    color: cancelMouse.containsMouse
                        ? Theme.hover : Theme.glassInset
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: "Cancelar"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: cancelMouse

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.hide()
                    }
                }

                Rectangle {
                    id: restartButton

                    Layout.preferredWidth: 96
                    Layout.preferredHeight: 28
                    radius: 8
                    color: Theme.accent
                    opacity: restartMouse.pressed ? 0.8 : 1.0
                    border.width: 1
                    border.color: Theme.accentLine

                    Text {
                        anchors.centerIn: parent
                        text: "Reiniciar"
                        color: Theme.accentInk
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }

                    MouseArea {
                        id: restartMouse

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.confirmRestart()
                    }
                }
            }
        }
    }
}
