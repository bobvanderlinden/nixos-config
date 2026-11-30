#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform Uniforms {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 dimensions;
    float buttonWidth;
    float buttonGap;
    float progress;
    float urgent;
};

float roundedBox(vec2 point, vec2 center, vec2 halfSize, float radius) {
    vec2 corner = abs(point - center) - halfSize + radius;
    return length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - radius;
}

void main() {
    vec2 point = qt_TexCoord0 * dimensions;
    float growth = 1.0 - pow(1.0 - progress, 2.0);
    float sourceWidth = min(dimensions.x - 2.0, max(buttonWidth - 2.0, 12.0));
    float width = mix(sourceWidth, dimensions.x - 2.0, growth);
    float height = mix(8.0, dimensions.y - buttonGap - 2.0, growth);
    float bottom = dimensions.y - mix(0.5, buttonGap + 1.0, growth);
    float radius = min(mix(4.0, 12.0, growth), height * 0.5);
    float edge = roundedBox(point, vec2(1.0 + width * 0.5, bottom - height * 0.5),
                            vec2(width, height) * 0.5, radius);

    // The neck narrows back into the button as the card pulls away.
    float neck = max(0.0, 1.0 - progress / 0.62);
    if (neck > 0.0) {
        float bead = length(point - vec2(buttonWidth * 0.5, dimensions.y + 1.0)) - 7.0 * neck;
        float overlap = max(4.0 * neck - abs(edge - bead), 0.0);
        edge = min(edge, bead) - overlap * 0.25;
    }

    float coverage = 1.0 - smoothstep(-0.8, 0.55, edge);
    float rim = smoothstep(-2.6, -0.4, edge);
    float upper = exp(-max(0.0, point.y - bottom + height) / 7.0);
    float reflectionDistance = (qt_TexCoord0.x - mix(-0.35, 1.4, progress)) * 6.0;
    float reflection = exp(-reflectionDistance * reflectionDistance);
    float shine = upper * (0.08 + 0.24 * reflection);
    float grain = fract(52.9829189 * fract(dot(floor(point), vec2(0.06711056, 0.00583715))));
    vec3 glass = vec3(0.12, 0.13, 0.20) + (shine + 0.021 * grain) * vec3(0.72, 0.86, 1.0);
    vec3 rimColor = mix(vec3(0.38, 0.49, 0.67), vec3(0.95, 0.37, 0.43), urgent);
    glass = mix(glass, rimColor + reflection * 0.16, rim * (0.36 + 0.44 * upper));
    float alpha = coverage * mix(0.87, 0.99, rim) * smoothstep(0.0, 0.12, progress) * qt_Opacity;
    fragColor = vec4(glass * alpha, alpha);
}
