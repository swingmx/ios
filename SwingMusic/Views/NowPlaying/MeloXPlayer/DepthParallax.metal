#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The 3D cover on the player screen. Each pixel looks along the tilt through the depth map and
// shows the nearest surface it meets, like looking at a real scene from a slightly moved eye:
// near parts move more than far ones and cover what is behind them, with no doubled edges.
// depth: white = near. offset(d) = tilt * amount * (d - 0.5), in points.
[[ stitchable ]] half4 depthParallax(float2 position, SwiftUI::Layer layer, texture2d<half> depth,
                                     float2 size, float2 tilt, float amount) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 shift = tilt * amount;
    const int steps = 28;
    float prevD = 1.0;
    float2 prevSrc = position - shift * 0.5;
    for (int i = 0; i < steps; i++) {
        float d = 1.0 - float(i) / float(steps - 1);
        float2 src = position - shift * (d - 0.5);
        float sd = float(depth.sample(s, src / size).r);
        if (sd >= d) {
            // Refine between the last miss and this hit, so steps don't show as bands.
            float lo = d, hi = prevD;
            for (int j = 0; j < 5; j++) {
                float mid = 0.5 * (lo + hi);
                float2 m = position - shift * (mid - 0.5);
                if (float(depth.sample(s, m / size).r) >= mid) lo = mid; else hi = mid;
            }
            return layer.sample(position - shift * (lo - 0.5));
        }
        prevD = d;
        prevSrc = src;
    }
    return layer.sample(position + shift * 0.5);
}
