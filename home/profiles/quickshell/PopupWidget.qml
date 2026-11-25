import Quickshell
import QtQuick
import QtQuick.Layouts

// Base component for bar widgets that have a hover-activated popup.
//
// Contains an inline pill (same styling as BarPill) and a PopupWindow.
// Manages all popup machinery:
//   - Hover open/close with 200ms grace timer so mouse can travel from pill to popup
//   - Immediate close when another widget opens (via BarState singleton)
//   - Consistent popup chrome: #1e1e2e bg, radius 8, #44475a border, 12px padding
//
// Usage:
//   PopupWidget {
//       barWindow: bar          // required — set by StatusBar
//       popupWidth: 320         // optional
//
//       pillContent: Component {
//           Text { text: "hello" }
//       }
//
//       popupContent: Component {
//           ColumnLayout { ... }
//       }
//   }
//
// NOTE: subclasses must NOT redeclare `barWindow` — that shadows this property
// and leaves it null. Just assign it: `barWindow: bar`.
Rectangle {
    id: root

    // The enclosing PanelWindow. Must be set by the parent (StatusBar).
    // Do NOT redeclare in subclasses — assign it directly.
    required property var barWindow

    // Width of the popup. Override per widget.
    property real popupWidth: 320

    // Tallest the popup may grow before its content scrolls. Defaults to the
    // screen height minus the bar and a small gap.
    property real maxPopupHeight: {
        const screenHeight = root.barWindow?.screen?.height ?? 0;
        if (screenHeight <= 0)
            return Infinity;
        return screenHeight - root.barWindow.implicitHeight - 16;
    }

    // True while the popup is visible.
    readonly property bool popupOpen: popup.visible

    // Content components — set these in subclasses.
    property Component pillContent: null
    property Component popupContent: null

    // Pill appearance — mirrors BarPill.
    color: "#313244"
    radius: 4
    implicitHeight: 22
    implicitWidth: pillLoader.implicitWidth + 12

    // ── Pill content ──────────────────────────────────────────────────────────

    Loader {
        id: pillLoader
        anchors.centerIn: parent
        sourceComponent: root.pillContent
    }

    // ── Hover detection ───────────────────────────────────────────────────────

    HoverHandler {
        id: barHover
        onHoveredChanged: {
            if (barHover.hovered) {
                hideTimer.stop();
                popup.visible = true;
                BarState.activePopupWidget = root;
            } else if (!popupHover.hovered) {
                hideTimer.restart();
            }
        }
    }

    // ── Hide timer — 200ms grace so mouse can travel pill→popup ───────────────

    Timer {
        id: hideTimer
        interval: 200
        onTriggered: {
            popup.visible = false;
            if (BarState.activePopupWidget === root)
                BarState.activePopupWidget = null;
        }
    }

    // ── React to another widget opening its popup ─────────────────────────────

    Connections {
        target: BarState
        function onActivePopupWidgetChanged() {
            if (BarState.activePopupWidget !== root) {
                hideTimer.stop();
                popup.visible = false;
            }
        }
    }

    // ── Popup ─────────────────────────────────────────────────────────────────

    PopupWindow {
        id: popup
        visible: false

        anchor.window: root.barWindow
        anchor.adjustment: PopupAdjustment.Flip
        anchor.rect: {
            // Track both the widget and its immediate layout container. The GitHub
            // widget is nested in its status-bar layout, so its x does not change
            // when that layout moves.
            void(root.x);
            void(root.parent.x);
            const mapped = root.mapToItem(root.barWindow.contentItem, 0, 0);
            return Qt.rect(mapped.x, -4, 1, 1);
        }

        implicitWidth: root.popupWidth
        implicitHeight: Math.min(chrome.implicitHeight, root.maxPopupHeight)
        color: "transparent"

        HoverHandler {
            id: popupHover
            onHoveredChanged: {
                if (popupHover.hovered) {
                    hideTimer.stop();
                } else if (!barHover.hovered) {
                    hideTimer.restart();
                }
            }
        }

        Rectangle {
            id: chrome
            anchors.fill: parent
            color: "#1e1e2e"
            radius: 8
            border.color: "#44475a"
            border.width: 1
            implicitHeight: contentLoader.implicitHeight + 24

            // Scrolls the content when it is taller than maxPopupHeight.
            Flickable {
                id: contentFlickable
                anchors {
                    fill: parent
                    margins: 12
                }
                clip: true
                contentWidth: width
                contentHeight: contentLoader.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height

                Loader {
                    id: contentLoader
                    width: contentFlickable.width
                    height: Math.max(implicitHeight, contentFlickable.height)
                    sourceComponent: root.popupContent
                }
            }

            Rectangle {
                id: scrollIndicator
                visible: contentFlickable.interactive
                anchors.right: parent.right
                anchors.rightMargin: 3
                y: 12 + contentFlickable.visibleArea.yPosition * contentFlickable.height
                width: 3
                height: contentFlickable.visibleArea.heightRatio * contentFlickable.height
                radius: 1.5
                color: "#6272a4"
            }
        }
    }
}
