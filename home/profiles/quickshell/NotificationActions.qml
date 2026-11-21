import QtQuick

Flow {
    id: root

    required property var notification
    readonly property var labeledActions: (notification?.actions ?? [])
        .filter(action => (action.text ?? "").trim() !== "")

    spacing: 6
    visible: labeledActions.length > 0

    Repeater {
        model: root.labeledActions

        Rectangle {
            required property var modelData
            readonly property var action: modelData
            objectName: "notification-action-" + action.identifier

            implicitWidth: Math.min(actionLabel.implicitWidth + 20, root.width)
            implicitHeight: 26
            radius: 6
            color: actionArea.containsMouse ? "#44475a" : "#313244"
            border.color: "#6272a4"
            border.width: 1

            Text {
                id: actionLabel
                anchors.centerIn: parent
                width: Math.min(implicitWidth, Math.max(0, parent.width - 20))
                text: action.text ?? ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: "#f8f8f2"
                font.pixelSize: 11
                font.bold: true
            }

            MouseArea {
                id: actionArea
                objectName: "notification-action-click-" + action.identifier
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (root.notification)
                        root.notification.invokeAction(action.identifier);
                }
            }

            Behavior on color { ColorAnimation { duration: 120 } }
        }
    }
}
