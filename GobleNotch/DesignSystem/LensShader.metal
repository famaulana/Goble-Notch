#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Lens rim for Shake-to-Act bubbles.
/// - radial displacement that pulls samples inward, strongest in the outer half of the radius
/// - per-channel offsets (R > G > B) for a thin colour fringe
/// size: bubble size in points; strength: max displacement (pt); chroma: extra offset per channel (pt)
[[ stitchable ]] half4 lensRim(float2 position, SwiftUI::Layer layer, float2 size, float strength, float chroma) {
    float2 center = size * 0.5;
    float2 d = position - center;
    float radius = min(size.x, size.y) * 0.5;
    float r = length(d) / max(radius, 1.0);           // 0 centre … 1 rim
    float2 dir = r > 0.0001 ? normalize(d) : float2(0.0);

    // Only the outer half bends; smooth ramp so the centre stays clear.
    float bend = smoothstep(0.5, 1.0, r) * strength;

    half4 base = layer.sample(position - dir * bend);
    half red   = layer.sample(position - dir * (bend + chroma)).r;
    half blue  = layer.sample(position - dir * max(bend - chroma, 0.0)).b;
    return half4(red, base.g, blue, base.a);
}
