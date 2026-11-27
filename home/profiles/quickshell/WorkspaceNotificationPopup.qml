import Quickshell
import QtQuick
import QtQuick.Layouts

// A notification with an explicit Hyprland window address, placed above the
// workspace that owns that window.
PopupWindow {
    id: root

    required property var barWindow
    required property var notification
    required property Item workspaceItem
    property int stackIndex: 0

    visible: notification !== null && workspaceItem !== null
    anchor.item: root.workspaceItem
    anchor.adjustment: PopupAdjustment.Flip
    // Reserve the gap below the card for its entrance without moving the popup.
    readonly property int entranceOffset: 4
    anchor.rect: Qt.rect(0, -root.stackIndex * (card.implicitHeight + 8), 1, 1)

    readonly property int maximumWidth: 360
    readonly property int contentPadding: 8
    implicitWidth: Math.max(workspaceItem?.width ?? 0, Math.min(maximumWidth, Math.ceil(
        Math.max(messageText.implicitWidth + dismissButton.implicitWidth + messageRow.spacing,
                 notificationActions.preferredWidth) + 2 * contentPadding
    )))
    implicitHeight: card.implicitHeight + entranceOffset
    color: "transparent"

    property var retainedNotification: null
    Component.onCompleted: {
        retainedNotification = notification;
        retainedNotification.retainView();
    }
    Component.onDestruction: if (retainedNotification) retainedNotification.releaseView()

    ParallelAnimation {
        running: root.visible

        NumberAnimation { target: card; property: "opacity"; from: 0; to: 1; duration: 160; easing.type: Easing.OutCubic }
        NumberAnimation { target: card; property: "scale"; from: 0.96; to: 1; duration: 160; easing.type: Easing.OutCubic }
        NumberAnimation { target: card; property: "y"; from: root.entranceOffset; to: 0; duration: 160; easing.type: Easing.OutCubic }
    }

    Rectangle {
        id: card
        width: parent.width
        height: implicitHeight
        implicitHeight: content.implicitHeight + 2 * root.contentPadding
        opacity: 0
        transformOrigin: Item.BottomLeft
        radius: 12
        color: "#b31e1e2e"
        border.color: root.notification?.urgency === 2 ? "#ff5555" : "#44475a"
        border.width: 1

        FrostedGlass {
            anchors.fill: parent
            cornerRadius: parent.radius
        }

        ColumnLayout {
            id: content
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: root.contentPadding
            }
            spacing: 6

            RowLayout {
                id: messageRow
                Layout.fillWidth: true
                spacing: 6

                Text {
                    id: messageText
                    Layout.fillWidth: true
                    text: (root.notification?.body ?? "").trim() !== ""
                        ? root.notification.body
                        : (root.notification?.summary ?? "")
                    color: "#cdd6f4"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                    textFormat: Text.StyledText
                }

                Rectangle {
                    id: dismissButton
                    Layout.alignment: Qt.AlignTop
                    implicitWidth: 20
                    implicitHeight: 20
                    radius: 10
                    color: dismissArea.containsMouse ? "#ff5555" : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: dismissArea.containsMouse ? "#1e1e2e" : "#a9a9bd"
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: dismissArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.notification?.dismiss()
                    }
                }
            }

            NotificationActions {
                id: notificationActions
                Layout.fillWidth: true
                notification: root.notification
            }
        }

        MouseArea {
            anchors.fill: parent
            z: -1
            cursorShape: Qt.PointingHandCursor
            onClicked: root.notification?.activate()
        }
    }
}
