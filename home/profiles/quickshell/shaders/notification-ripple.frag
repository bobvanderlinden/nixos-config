#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform Uniforms {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 dimensions;
    float progress;
};

void main() {
    vec2 point = qt_TexCoord0 * dimensions;
    vec2 corner = abs(point - dimensions * 0.5) - (dimensions * 0.5 - 4.0);
    float edge = length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - 3.0;
    vec2 origin = vec2(6.0, dimensions.y - 2.0);
    float distanceFromOrigin = length(point - origin);
    float wave = 1.0 - smoothstep(2.0, 16.0, abs(distanceFromOrigin - progress * length(dimensions)));
    float alpha = (1.0 - smoothstep(0.5, 2.0, abs(edge))) * wave * (1.0 - progress) * qt_Opacity;
    fragColor = vec4(vec3(0.74, 0.58, 0.98) * alpha, alpha);
}
