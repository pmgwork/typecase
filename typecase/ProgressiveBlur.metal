#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Blurs a layer more strongly the closer it is to the top edge of its
/// scroll view, with no visible step between strengths.
///
/// - top: the layer's top edge in the scroll view, negative once scrolled.
/// - height: how far down from the scroll view's top the blur reaches.
/// - maxRadius: the blur radius at the very top, in points.
[[ stitchable ]] half4 progressiveBlur(float2 position, SwiftUI::Layer layer,
                                       float top, float height, float maxRadius) {
    float distance = position.y + top;
    float strength = saturate(1.0 - distance / height);
    // Eased, so the blur builds up gently below and strongly near the edge.
    float radius = maxRadius * strength * strength;
    if (radius < 0.5) {
        return layer.sample(position);
    }

    // Taps spread evenly over a disk along a golden-angle spiral; enough for
    // a smooth result at these radii without a separate pass per axis.
    const int taps = 32;
    half4 sum = half4(0);
    for (int i = 0; i < taps; i++) {
        float r = sqrt((float(i) + 0.5) / float(taps)) * radius;
        float angle = float(i) * 2.39996323;
        sum += layer.sample(position + float2(cos(angle), sin(angle)) * r);
    }
    return sum / half(taps);
}
