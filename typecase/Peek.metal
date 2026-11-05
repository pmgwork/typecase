#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The peek motion: every row of the card rides its own critically damped
// spring between the source rect and the card's frame. Rows far from the
// source settle sooner than the ones beside it, so the card bends like a
// genie on the way. Modeled on DiaTweaks' Peek, which follows iOS's app-open
// springs; this warps per pixel row instead of a 3×3 mesh.

namespace peek {
    /// How far a spring with this response and damping ratio has left to go,
    /// starting at rest. Below 1 it overshoots a little before settling.
    inline float remaining(float t, float response, float damping) {
        if (t <= 0.0) return 1.0;
        float w = 2.0 * M_PI_F / response;
        if (damping >= 1.0) return (1.0 + w * t) * exp(-w * t);
        float wd = w * sqrt(1.0 - damping * damping);
        return exp(-damping * w * t) * (cos(wd * t) + damping * w / wd * sin(wd * t));
    }

    /// How much slower the row beside the source is than the base response,
    /// and the far row faster: 0.6 spreads them from 0.4× to 1.6×. Much
    /// narrower spreads settle the bend before the eye can catch it.
    constant float spread = 0.6;

    /// A row's spring response. `bend` is signed: positive when the source
    /// sits toward the bottom of the card, negative toward the top.
    inline float rowResponse(float v, float response, float bend) {
        float n = bend < 0.0 ? 1.0 - sqrt(1.0 - v) : sqrt(v);
        return response * (1.0 - spread * bend + 2.0 * spread * bend * n);
    }

    /// 1 while a row is at the source, 0 once it reaches the card's frame.
    inline float away(float v, float t, float response, float damping, float bend, float opening) {
        float r = remaining(t, rowResponse(v, response, bend), damping);
        return opening > 0.5 ? r : 1.0 - r;
    }

    inline float rowY(float v, float t, float4 target, float4 source, float response, float damping,
                      float bend, float opening) {
        float a = away(v, t, response, damping, bend, opening);
        return mix(target.y + v * target.w, source.y + v * source.w, a);
    }
}

/// Rects are x, y, width, height in the view's coordinates; the picture is
/// drawn unwarped at `target`. `t` is the time since the motion began.
[[ stitchable ]] float2 peekWarp(float2 position, float t, float4 target, float4 source,
                                 float response, float damping, float bend, float opening) {
    const float2 outside = float2(0.5, 0.5);
    // Rows keep their order, so a row's height on screen grows with v and a
    // bisection finds the row drawn at this pixel.
    float lo = 0.0, hi = 1.0;
    for (int i = 0; i < 18; i++) {
        float mid = 0.5 * (lo + hi);
        if (peek::rowY(mid, t, target, source, response, damping, bend, opening) < position.y) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    float v = 0.5 * (lo + hi);
    if (abs(peek::rowY(v, t, target, source, response, damping, bend, opening) - position.y) > 1.0) {
        return outside;
    }
    float a = peek::away(v, t, response, damping, bend, opening);
    float left = mix(target.x, source.x, a);
    float right = mix(target.x + target.z, source.x + source.z, a);
    float u = (position.x - left) / max(right - left, 0.0001);
    if (u < 0.0 || u > 1.0) {
        return outside;
    }
    return float2(target.x + u * target.z, target.y + v * target.w);
}
