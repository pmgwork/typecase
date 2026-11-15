#include <metal_stdlib>
using namespace metal;

// Fixed in place so scrolling and redraws do not make the grain shimmer.
[[ stitchable ]] half4 sidebarGrain(float2 position, half4 color) {
    uint2 cell = uint2(floor(position * 2.0));
    uint hash = cell.x * 374761393u + cell.y * 668265263u;
    hash = (hash ^ (hash >> 13)) * 1274126177u;
    hash ^= hash >> 16;
    half grain = half(float(hash & 65535u) / 65535.0);
    return half4(half3(grain), 1.0h) * color.a;
}
