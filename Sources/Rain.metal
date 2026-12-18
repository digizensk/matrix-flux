#include <metal_stdlib>
using namespace metal;

struct Frame {
    float2 size;
    float pitch;
    float seconds;
    uint seed;
    uint glyphCount;
};

struct Vertex {
    float4 position [[position]];
    float2 uv;
    half3 tint [[flat]];
};

// Integer mixing keeps column tracks deterministic across frames and displays.
static uint mixBits(uint n) {
    n ^= n >> 16;
    n *= 0x7feb352du;
    n ^= n >> 15;
    n *= 0x846ca68bu;
    return n ^ (n >> 16);
}

static float unit(uint n) {
    return float(mixBits(n) >> 8) * (1.0f / 16777216.0f);
}

vertex Vertex rainVertex(uint corner [[vertex_id]], uint instance [[instance_id]],
                         constant Frame &f [[buffer(0)]]) {
    uint columns = uint(ceil(f.size.x / f.pitch));
    uint row = instance / columns;
    uint col = instance - row * columns;
    uint track = mixBits(col + f.seed);
    uint cell = mixBits(track ^ (row * 3571u));
    float cycle = 24.0f + floor(unit(track) * 35.0f);
    float speed = 5.0f + 10.0f * unit(track + 1u);
    float phase = f.seconds * speed + unit(track + 2u) * cycle;
    float age = fract((phase - float(row)) / cycle) * cycle;
    uint wave = as_type<uint>(int(floor((phase - float(row)) / cycle)));
    float length = cycle * (0.52f + 0.37f * unit(track + 3u + wave));
    // Invisible cells collapse before rasterization.
    if (age >= length) return {float4(2, 2, 0, 1), float2(0), half3(0)};

    float fade = 1.0f - smoothstep(0.38f * length, length, age);
    float level = (0.74f + 0.26f * unit(cell + 1u)) * fade;
    float head = (1.0f - smoothstep(0.25f, 1.6f, age)) * smoothstep(0.0f, 0.35f, age);
    half3 color = half3(0.045h, 1.0h, 0.095h) * half(level * smoothstep(0.0f, 0.3f, age));
    color = mix(color, half3(0.93h, 1.0h, 0.93h), half(head));

    uint change = uint(floor(f.seconds * (0.22f + 1.2f * unit(cell)) + 7.0f * unit(cell + 2u)));
    uint glyph = mixBits(cell + change) % f.glyphCount;
    float2 local = float2(corner & 1u, corner >> 1u);
    float2 pixel = (float2(col, row) + local) * f.pitch;
    float2 ndc = pixel / f.size * float2(2, -2) + float2(-1, 1);
    if ((cell & 3u) == 0u) local.x = 1.0f - local.x;
    float2 uv = (float2(glyph % 16u, glyph / 16u) + local) / 16.0f;
    return {float4(ndc, 0, 1), uv, color};
}

fragment half4 rainFragment(Vertex v [[stage_in]], texture2d<half> atlas [[texture(0)]]) {
    constexpr sampler filterGlyph(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    return half4(v.tint * atlas.sample(filterGlyph, v.uv).r, 1.0h);
}
