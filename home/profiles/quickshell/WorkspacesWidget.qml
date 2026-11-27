import Quickshell
import Quickshell.Hyprland
import QtQuick
import QtQuick.Layouts

// Plain workspace switcher. Click to activate, scroll to navigate.
// Wrapped in a subtle pill background matching the other bar widgets.
Item {
    id: root

    property var barWindow: null

    implicitWidth: row.implicitWidth + 8
    implicitHeight: row.implicitHeight

    function normalizedWindowAddress(windowAddress) {
        if (windowAddress === null || windowAddress === undefined || windowAddress === "") return "";
        const address = windowAddress.toString();
        return address.startsWith("0x") ? address.slice(2) : address;
    }

    function agentLabel(session) {
        return session?.label || session?.title || "";
    }

    function workspaceMostRecentAgent(workspaceId) {
        let mostRecentSession = null;
        for (const session of AgentState.sessions) {
            const windowAddress = normalizedWindowAddress(session.windowAddress);
            const toplevel = Hyprland.toplevels.values.find(item => item.address === windowAddress);
            if (toplevel?.workspace?.id !== workspaceId) continue;
            if (!mostRecentSession || session.updatedAt > mostRecentSession.updatedAt) {
                mostRecentSession = session;
            }
        }
        return mostRecentSession;
    }

    function workspaceIdForWindowAddress(windowAddress) {
        const address = normalizedWindowAddress(windowAddress);
        return Hyprland.toplevels.values.find(item => item.address === address)?.workspace?.id ?? null;
    }

    function workspaceHasNotification(workspaceId) {
        return NotificationService.notifications.some(notification =>
            workspaceIdForWindowAddress(notification.windowAddress) === workspaceId,
        );
    }

    function workspaceItemForWindowAddress(windowAddress) {
        const workspaceId = workspaceIdForWindowAddress(windowAddress);
        for (let index = 0; index < workspaceRepeater.count; index += 1) {
            const item = workspaceRepeater.itemAt(index);
            if (item?.workspace?.id === workspaceId) return item;
        }
        return null;
    }

    function notificationStackIndex(notification) {
        const workspaceId = workspaceIdForWindowAddress(notification.windowAddress);
        return NotificationService.notifications
            .slice(0, NotificationService.notifications.indexOf(notification))
            .filter(item => workspaceIdForWindowAddress(item.windowAddress) === workspaceId)
            .length;
    }

    readonly property int focusedWorkspaceId: Hyprland.workspaces.values.find(workspace => workspace.focused)?.id ?? 0
    property int previousWorkspaceId: 0

    function workspaceBounds(workspaceId) {
        for (let index = 0; index < workspaceRepeater.count; index += 1) {
            const item = workspaceRepeater.itemAt(index);
            if (item?.workspace.id !== workspaceId || !item.visible || item.width <= 0) continue;
            const center = item.mapToItem(root, item.width / 2, item.height / 2);
            return Qt.vector4d(center.x, center.y, item.width, item.height);
        }
        return null;
    }

    onFocusedWorkspaceIdChanged: {
        const start = workspaceBounds(previousWorkspaceId);
        const end = workspaceBounds(focusedWorkspaceId);
        previousWorkspaceId = focusedWorkspaceId;
        switchAnimation.stop();
        if (!start || !end) return;
        liquidHighlight.startRect = start;
        liquidHighlight.endRect = end;
        switchAnimation.start();
    }

    Rectangle {
        anchors.fill: parent
        color: "#252535"
        radius: 4
    }

    ShaderEffect {
        id: liquidHighlight
        anchors.fill: parent
        visible: switchAnimation.running
        property vector2d dimensions: Qt.vector2d(width, height)
        property vector4d startRect
        property vector4d endRect
        property real progress: 0
        fragmentShader: "shaders/workspace-liquid.frag.qsb"

        NumberAnimation on progress {
            id: switchAnimation
            running: false
            from: 0; to: 1; duration: 250
            easing.type: Easing.OutCubic
        }
    }

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 2

    Repeater {
        id: workspaceRepeater
        model: Hyprland.workspaces

        delegate: Rectangle {
            required property var modelData
            property var workspace: modelData

            // Hide special workspaces (scratchpad etc. have negative IDs)
            visible: workspace.id > 0
            property var mostRecentAgent: root.workspaceMostRecentAgent(workspace.id)
            readonly property string agentState: mostRecentAgent ? AgentState.colorState(mostRecentAgent) : ""
            readonly property bool agentWorking: agentState === "working" || agentState === "busy" || agentState === "retry"
            onAgentWorkingChanged: {
                if (agentWorking) agentSweepAnimation.restart();
                else agentSweepAnimation.stop();
            }
            property string agentText: root.agentLabel(mostRecentAgent)
            property string repositoryText: mostRecentAgent?.repository ?? ""
            implicitWidth: workspace.id > 0 ? (agentText !== "" ? 160 : 28) : 0
            implicitHeight: repositoryText !== "" ? 26 : 22
            radius: 4

            color: workspace.focused ? (switchAnimation.running ? "transparent" : "#64727D")
                 : workspace.urgent  ? "#eb4d4b"
                                     : "transparent"

            // Active workspace stripe.
            Rectangle {
                visible: workspace.focused
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width - 8
                height: 3
                color: "#ffffff"
                radius: 1.5
            }

            ShaderEffect {
                anchors.fill: parent
                visible: agentState === "waiting" || agentSweepAnimation.running
                property vector2d dimensions: Qt.vector2d(width, height)
                property real progress: 0
                property real waiting: agentState === "waiting" ? 1 : 0
                fragmentShader: "shaders/agent-sweep.frag.qsb"

                NumberAnimation on progress {
                    id: agentSweepAnimation
                    running: false
                    from: 0; to: 1; duration: 500
                    easing.type: Easing.InOutQuad
                }
            }

            // An agent belongs to this workspace via its Hyprland window.
            Rectangle {
                visible: agentState !== ""
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.topMargin: 3
                anchors.rightMargin: 3
                width: 6
                height: 6
                radius: 3
                color: AgentState.stateColor(agentState)
            }

            ShaderEffect {
                id: notificationRipple
                anchors.fill: parent
                visible: rippleAnimation.running
                property vector2d dimensions: Qt.vector2d(width, height)
                property real progress: 0
                fragmentShader: "shaders/notification-ripple.frag.qsb"

                NumberAnimation on progress {
                    id: rippleAnimation
                    running: false
                    from: 0; to: 1; duration: 420
                    easing.type: Easing.OutQuad
                }
            }

            function pulseNotification() {
                rippleAnimation.restart();
            }

            // hypr-notify attaches its source window address as a D-Bus hint.
            Rectangle {
                visible: root.workspaceHasNotification(workspace.id)
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.topMargin: 3
                anchors.leftMargin: 3
                width: 6
                height: 6
                radius: 3
                color: "#bd93f9"
            }

            RowLayout {
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    verticalCenterOffset: repositoryText !== "" ? -1 : 0
                    leftMargin: 8
                    rightMargin: 8
                }
                spacing: 6

                Text {
                    text: workspace.id.toString()
                    color: workspace.focused ? "#ffffff"
                         : workspace.urgent  ? "#ffffff"
                                             : "#aaaaaa"
                    font.pixelSize: 12
                    font.bold: workspace.focused
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    visible: agentText !== ""
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        text: agentText
                        // A focused button owns the text color. The state dot still shows agent state.
                        color: workspace.focused
                            ? "#ffffff"
                            : AgentState.stateColor(mostRecentAgent ? AgentState.colorState(mostRecentAgent) : "idle")
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: repositoryText !== ""
                        text: repositoryText
                        color: workspace.focused ? "#eeeeee" : "#a9a9bd"
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: workspace.activate()
                onWheel: event => {
                    if (event.angleDelta.y > 0)
                        Hyprland.dispatch("workspace e-1")
                    else
                        Hyprland.dispatch("workspace e+1")
                }
            }
        }
    }
  }

    Instantiator {
        model: NotificationService.notifications.filter(notification => notification.windowAddress !== "")

        delegate: WorkspaceNotificationPopup {
            required property var modelData
            barWindow: root.barWindow
            notification: modelData
            workspaceItem: root.workspaceItemForWindowAddress(modelData.windowAddress)
            stackIndex: root.notificationStackIndex(modelData)
            onVisibleChanged: if (visible) workspaceItem?.pulseNotification()
        }
    }
}
