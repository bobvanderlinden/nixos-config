#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform Uniforms {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 dimensions;
    vec4 startRect;
    vec4 endRect;
    float progress;
};

float roundedBox(vec2 point, vec4 bounds) {
    vec2 corner = abs(point - bounds.xy) - (bounds.zw * 0.5 - 4.0);
    return length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - 4.0;
}

void main() {
    vec2 point = qt_TexCoord0 * dimensions;
    float stretch = sin(progress * 3.14159);
    vec4 leading = mix(startRect, endRect, 1.0 - pow(1.0 - progress, 1.25));
    vec4 trailing = mix(startRect, endRect, pow(progress, 1.25));
    leading.z *= 1.0 - 0.35 * stretch;
    trailing.zw *= 1.0 - 0.5 * stretch;
    float first = roundedBox(point, leading);
    float second = roundedBox(point, trailing);
    float blend = max(5.0 * stretch - abs(first - second), 0.0);
    float distanceToEdge = min(first, second) - blend * 0.25;
    float alpha = (1.0 - smoothstep(-0.6, 0.6, distanceToEdge)) * qt_Opacity;
    fragColor = vec4(vec3(0.392, 0.447, 0.490) * alpha, alpha);
}
