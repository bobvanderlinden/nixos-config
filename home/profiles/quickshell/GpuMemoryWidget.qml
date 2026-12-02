import QtQuick

BarPill {
    id: root

    required property var barWindow

    readonly property var gpu: SharedGpuMemoryProvider.lowestHeadroomGpu
    readonly property bool critical: gpu !== null && gpu.freeFraction <= 0.05

    visible: gpu !== null && gpu.freeFraction <= 0.10
    color: critical ? "#5b252b" : "#493b1e"

    Text {
        text: root.gpu ? "VRAM " + root.gpu.freeMiB + " MiB free" : ""
        color: root.critical ? "#ff9ba5" : "#f9e2af"
        font.pixelSize: 12
    }

    HoverHandler { id: hover }

    BarTooltip {
        barWindow: root.barWindow
        shown: root.visible && hover.hovered
        text: root.gpu ? "NVIDIA GPU " + root.gpu.index + ": "
              + root.gpu.freeMiB + " of " + root.gpu.totalMiB + " MiB free" : ""
    }
}
