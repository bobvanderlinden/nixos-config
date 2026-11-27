#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform Uniforms {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 dimensions;
    float progress;
};
layout(binding = 1) uniform sampler2D source;

void main() {
    vec2 tile = floor(qt_TexCoord0 * dimensions / 8.0);
    float noise = fract(52.9829189 * fract(dot(tile, vec2(0.06711056, 0.00583715))));
    float threshold = 0.55 * noise + 0.38 * qt_TexCoord0.y;
    float reveal = smoothstep(threshold, threshold + 0.07, progress);
    fragColor = texture(source, qt_TexCoord0) * (reveal * qt_Opacity);
}
