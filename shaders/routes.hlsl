// FarmHub, CN 95039. Resolve pass adapted from D2RNav 2.1.0 (MIT).
// See docs/D2RNav-LICENSE.md. Build with build-routes.py.
#include "receiver.hlsli"
#include "display.hlsli"
Texture2D<float4> opaque : register(t10);
Texture2D<float4> accum : register(t11);
Texture2D<float4> trans : register(t12);
Texture2D<float4> additive : register(t13);
SamplerState nearest : register(s0);
cbuffer Frame : register(b3) { float4 camera[24]; }
#include "target.hlsli"
#include "projection.hlsli"
#include "route_table.hlsli"

// Draw one exact forward target. The previous floor and waypoint are often
// also valid and must never be substituted when the selected slot is empty.
float4 routeArrow(float2 p) {
    Guide g;
    if (!loadGuide(g)) return 0;
    uint2 route = farmRoute(g.area);
    uint slot = route.y;
    uint mask = 1u << slot;
    if (route.x == 0 || (g.valid & mask) == 0 || (g.approx & mask) != 0 ||
        guideLabel(slot) != route.x) return 0;

    float2 offset = targetOffset(g, slot);
    if (dot(offset, offset) <= 36.) return 0;
    float2 dir = normalize(isometric(offset));
    float x = dot(p, dir);
    float y = abs(dot(p, float2(-dir.y, dir.x)));

    // Tapered gold chevron with a dark rim for both sky and lit platforms.
    float edge = min((17. - x) * .52 - y, x + 4.5 + y * .63);
    float ink = saturate(edge + .5);
    float alpha = saturate(edge + 2.4);
    float3 gold = lerp(float3(.95, .46, .06), float3(1., .94, .47),
                       saturate((x + 12.) / 27.));
    return float4(gold * ink, alpha);
}

// Preserve D2RNav's weighted transparency resolve outside the marker.
float4 main(float4 pixel : SV_Position, float2 uv : TEXCOORD0) : SV_Target {
    float4 sum = accum.Sample(nearest, uv);
    float4 reveal = trans.Sample(nearest, uv);
    float3 base = opaque.Sample(nearest, uv).rgb;
    float3 extra = additive.Sample(nearest, uv).rgb;
    float2 inv = camera[1].zw;
    bool hasView = all(inv > 0) && all(inv < .01);
    float2 screen = hasView ? (pixel.xy - camera[2].xy) * inv : uv;
    float aspect = hasView ? inv.y / inv.x : 1920. / 1080.;
    float2 p = (screen - float2(.5, .347)) * float2(aspect, 1.) * 1080.;
    [branch] if (all(abs(p) < 34.)) {
        float4 arrow = routeArrow(p);
        [branch] if (arrow.a > 0) {
            sum = f16tof32(f32tof16(sum + arrow * 7.));
            reveal.a = round(saturate(reveal.a * (1. - arrow.a)) * 255.) / 255.;
        }
    }
    float3 lit = sum.a > 0 ? lerp(sum.rgb / sum.a * reveal.rgb, base, saturate(reveal.a)) : base;
    return float4(lit + extra, 0);
}
