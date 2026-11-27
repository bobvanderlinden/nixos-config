#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform Uniforms {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 dimensions;
    float progress;
    float waiting;
};

void main() {
    vec2 point = qt_TexCoord0 * dimensions;
    vec2 corner = abs(point - dimensions * 0.5) - (dimensions * 0.5 - 4.0);
    float edge = length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - 3.0;
    float outline = 1.0 - smoothstep(0.25, 1.25, abs(edge));
    float beam = 1.0 - smoothstep(0.0, 0.18, abs(qt_TexCoord0.x + 0.12 * qt_TexCoord0.y - mix(-0.2, 1.35, progress)));
    float alpha = mix(beam * (0.13 + 0.5 * outline), 0.55 * outline, waiting) * qt_Opacity;
    vec3 color = mix(vec3(0.98, 0.70, 0.51), vec3(0.55, 0.91, 0.99), waiting);
    fragColor = vec4(color * alpha, alpha);
}
