import QtQuick

// Texture and edge light only; any blur behind the window is compositor-owned.
ShaderEffect {
    property vector2d dimensions: Qt.vector2d(width, height)
    required property real cornerRadius
    fragmentShader: "shaders/frosted-glass.frag.qsb"
}
