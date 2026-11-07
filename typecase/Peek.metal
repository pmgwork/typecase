#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The peek motion: every row of the card rides its own spring between the
// source rect and the card's frame, so the card bends like a genie on the
// way. Modeled on DiaTweaks' Peek. Where each row is depends only on its
// height, so the springs are solved once per screen row on the CPU
// (`PeekView.rowTable`); this only looks the row up and stretches it across.

/// `target` and `source` are x, y, width, height in the view's coordinates;
/// the picture is drawn unwarped at `target`. `rows` holds, for each screen
/// row from `top` down, one point apart, the card row drawn there (0 at the
/// card's top, 1 at its bottom; negative where the card is not) and how far
/// it is from the card's frame toward the source (0 to 1).
[[ stitchable ]] float2 peekWarp(float2 position, float4 target, float4 source, float top,
                                 device const float *rows, int count) {
    const float2 outside = float2(0.5, 0.5);
    int n = count / 2;
    float f = position.y - top;
    if (n < 2 || f < 0.0 || f > float(n - 1)) {
        return outside;
    }
    int i = min(int(f), n - 2);
    float k = f - float(i);
    float v0 = rows[2 * i], v1 = rows[2 * i + 2];
    if (v0 < 0.0 || v1 < 0.0) {
        return outside;
    }
    float v = mix(v0, v1, k);
    float a = mix(rows[2 * i + 1], rows[2 * i + 3], k);
    float left = mix(target.x, source.x, a);
    float right = mix(target.x + target.z, source.x + source.z, a);
    float u = (position.x - left) / max(right - left, 0.0001);
    if (u < 0.0 || u > 1.0) {
        return outside;
    }
    return float2(target.x + u * target.z, target.y + v * target.w);
}
