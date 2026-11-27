#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform Uniforms {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 dimensions;
    float cornerRadius;
};

void main() {
    vec2 point = qt_TexCoord0 * dimensions;
    vec2 corner = abs(point - dimensions * 0.5) - (dimensions * 0.5 - cornerRadius - 1.0);
    float edge = length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - cornerRadius;
    float grain = fract(52.9829189 * fract(dot(floor(point), vec2(0.06711056, 0.00583715))));
    float sheen = exp(-point.y / 18.0) * (0.45 + 0.55 * (1.0 - qt_TexCoord0.x));
    float alpha = (0.018 * grain + 0.12 * sheen) * (1.0 - smoothstep(-1.0, 0.0, edge)) * qt_Opacity;
    fragColor = vec4(vec3(0.77, 0.83, 0.99) * alpha, alpha);
}
