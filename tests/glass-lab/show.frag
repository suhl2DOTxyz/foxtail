#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf { mat4 qt_Matrix; float qt_Opacity; vec2 itemSize; vec4 screenRect; };
layout(binding = 1) uniform sampler2D src;
vec2 toUv(vec2 px) { return clamp(screenRect.xy + (px / itemSize) * screenRect.zw, vec2(0.001), vec2(0.999)); }
void main() { fragColor = texture(src, toUv(qt_TexCoord0 * itemSize)); }
