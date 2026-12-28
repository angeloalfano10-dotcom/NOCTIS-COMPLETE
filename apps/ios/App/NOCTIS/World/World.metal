// One place, never a cut: NOCTIS on a mirror lake, last night's range on the horizon among the Alps, the real sky above.
// Lengths in the world are centimetres. Lengths on the screen are design points: 402 across an iPhone, y down from the top.
#include <metal_stdlib>
using namespace metal;

constant float DISTANCE = 144.0;
constant float LENGTH = 14.75;

// Laid out to match `WorldFrame` in WorldRenderer.swift: only float4s and matrices, so both sides agree.
struct Frame {
    float4x4 eye;        // world to clip
    float4x4 mirror;     // the same, for the world upside down in the lake
    float4x4 lamp;       // world to the lamp's shadow map
    float4 screen;       // pixels per design point, left edge, width, middle (design points)
    float4 sky;          // sun altitude in degrees, star angle, trail angle, seconds
    float4 pole;         // horizon, how bright the pole star is, pole x, pole y (above the horizon)
    float4 sun;          // sun x, y above the horizon; middle of the clock x, y above the horizon
    float4 lake;         // how far stars clear the clock, where the page goes dark, pitch, points per centimetre
    float4 camera;       // where it stands; height of the screen in design points
    float4 key;          // where the lamp stands; cosine of its cone
    float4 keyAim;       // from what it lights to the lamp; brightness
    float4 keyColor;
    float4 rimColor;     // two rims share a colour; w: brightness of the second
    float4 airColor;     // light from above, already multiplied
    float4 groundColor;  // light from below, already multiplied
    float4 mist;         // colour of the far haze; w: how much of a day it is
    float4 plastic;      // NOCTIS's own colour, kept in any light
    float4 drops[12];    // x, z, age, strength
    float4 weather;      // cloud, fog, rain, snow, each 0 to 1
    float4 storm;        // glow of far lightning, how dark the cloud is
};

struct Object {
    float4x4 model;
    float4 grow;         // risen 0 to 1, how hot the edge is, the moment under a finger, how lit that is
    float4 air;          // where the haze begins and ends
};

// The face. Two eyes, each a shape between open, happy, sleepy, sad, cross and shut, with no pictures to swap.
struct Face {
    float4 left;         // openness, smile, slant, squash (width)
    float4 right;
    float4 gaze;         // look x, look y, lean (radians), size
    float4 light;        // brightness, glow, alarm picture 0 to 1, tick 0 to 1
};

struct Pass {
    float4 kind;         // 1 when drawing the lake's mirror
};

// MARK: - The sky

static float hash1(float n) { return fract(sin(n * 127.1) * 43758.5453); }
static float wrap(float a, float b) { return a - b * floor(a / b); }

static float3 byAltitude(float a, float3 night, float3 blue, float3 dawn, float3 rise, float3 day) {
    return a < -8 ? mix(night, blue, smoothstep(-18.0, -8.0, a))
        : a < -2 ? mix(blue, dawn, smoothstep(-8.0, -2.0, a))
        : a < 5 ? mix(dawn, rise, smoothstep(-2.0, 5.0, a)) : mix(rise, day, smoothstep(5.0, 24.0, a));
}

static float3 stars(float2 p, constant Frame &f) {
    float2 d = p - f.pole.zw;
    float r = length(d), a = atan2(d.y, d.x), lo = min(f.sky.y, f.sky.z), len = min(abs(f.sky.y - f.sky.z), 6.2);
    float3 c = 0;
    float i0 = floor(r / 2.7);
    for (int i = -1; i <= 1; i++) {
        float ring = i0 + float(i);
        if (ring < 2) continue;
        for (int j = 0; j < 4; j++) {
            float id = ring * 4 + float(j);
            if (hash1(id + 0.11) > 0.12 + ring * 0.0042) continue;
            float R = (ring + hash1(id + 0.31)) * 2.7, start = hash1(id + 0.71) * 6.28318 - lo - len;
            float da = wrap(a - start, 6.28318), s = da < len ? 0.0 : min(da - len, 6.28318 - da) * R;
            float m = pow(hash1(id + 0.91), 7.0), q = length(float2(r - R, s)), z = 0.46 + 0.62 * m;
            float twinkle = 0.8 + 0.2 * sin(f.sky.w * (1.5 + 3 * hash1(id)) + id);
            c += mix(float3(1, 0.82, 0.66), float3(0.72, 0.83, 1), hash1(id + 0.51)) * exp(-q * q / (z * z)) * (0.13 + 1.1 * m)
                * mix(twinkle, 1.0, min(1.0, len * 8)) / (1 + len * 0.9);
        }
    }
    return c + float3(0.9, 0.95, 1) * f.pole.y * (exp(-r * r / 2.4) * 1.6 + 0.16 * exp(-r / 9));
}

static float cloudNoise(float2 q, float drift, texture3d<float> n) {
    constexpr sampler s(filter::linear, address::repeat);
    return n.sample(s, float3(q.x + drift, q.y, 0.5) / 32).r;
}

/// p: points right of the left edge, and above the horizon. Linear light.
static float3 skyAt(float2 p, constant Frame &f, texture3d<float> n) {
    float alt = f.sky.x, h = max(p.y, 0.0) / 430;
    float3 zenith = byAltitude(alt, float3(0.0018, 0.0026, 0.0065), float3(0.006, 0.013, 0.042), float3(0.026, 0.05, 0.125),
                               float3(0.06, 0.115, 0.23), float3(0.11, 0.23, 0.42));
    float3 middle = byAltitude(alt, float3(0.0035, 0.005, 0.012), float3(0.015, 0.026, 0.075), float3(0.115, 0.085, 0.15),
                               float3(0.27, 0.2, 0.22), float3(0.26, 0.38, 0.52));
    float3 low = byAltitude(alt, float3(0.0075, 0.0105, 0.022), float3(0.075, 0.058, 0.1), float3(0.62, 0.2, 0.085),
                            float3(0.88, 0.43, 0.18), float3(0.52, 0.58, 0.62));
    float3 c = mix(low, middle, 1 - exp(-h * 5.2));
    c = mix(c, zenith, smoothstep(0.12, 1.05, h));
    // Clouds drift slowly. Every drift comes round in the hour the seconds wrap at, so nothing jumps.
    float cover = f.weather.x, fog = f.weather.y, cloud = 0, puff = 0.5;
    if (cover > 0.001) {
        float t = f.sky.w;
        puff = cloudNoise(float2(p.x / 31 + 11, p.y / 17 + 5), t * (32.0 * 9 / 3600), n);
        float v = 0.6 * cloudNoise(float2(p.x / 70, p.y / 34), t * (32.0 * 6 / 3600), n) + 0.28 * puff
            + 0.12 * cloudNoise(float2(p.x / 13 + 3, p.y / 8 + 19), t * (32.0 * 12 / 3600), n);
        float edge = mix(0.72, 0.28, cover);
        cloud = smoothstep(edge - 0.08, edge + 0.22, v);
    }
    float veil = smoothstep(0.45, 1.0, cover);
    float hidden = max(max(cloud * 0.9, veil), fog);
    float2 g = p - f.sun.xy;
    float up = smoothstep(-13.0, -1.0, alt) * (1 - smoothstep(9.0, 30.0, alt) * 0.8);
    up *= 1 - 0.85 * hidden;
    c += up * (float3(1, 0.34, 0.1) * 0.55 * exp(-length(g / float2(190, 62))) + float3(1, 0.5, 0.2) * 0.5 * exp(-length(g / float2(60, 46))));
    float sd = length(g);
    c += (1 - 0.94 * hidden) * smoothstep(-2.4, -0.6, alt) * float3(1, 0.74, 0.42) * ((1 - smoothstep(14.0, 15.5, sd)) * 1.5 + 0.5 * exp(-sd / 15));
    float night = 1 - smoothstep(-13.0, -5.0, alt);
    if (night > 0 && p.y > 26) {
        float room = 1 - f.lake.x * (1 - smoothstep(0.75, 1.15, length((p - f.sun.zw) / float2(185, 82))));
        c += stars(p, f) * night * smoothstep(26.0, 80.0, p.y) * room * (1 - hidden);
    }
    float day = f.mist.w;
    if (cover > 0.001) {
        // Never bright enough to lose the white words over it.
        float3 body = mix(float3(0.013, 0.018, 0.033), float3(0.16, 0.2, 0.28), day) * (1 - 0.55 * f.storm.y);
        body = mix(body, c, 0.2);
        float light = 0.75 + 0.5 * puff;
        c = mix(c, body * 0.9, veil * 0.7);
        c = mix(c, body * light * (1 + (1 - veil) * 0.8 * day), cloud * (0.45 + 0.4 * cover));
    }
    if (fog > 0.001) {
        float wisp = cloudNoise(float2(p.x / 120, p.y / 26), f.sky.w * (32.0 * 8 / 3600), n);
        float3 grey = mix(float3(0.022, 0.028, 0.045), float3(0.2, 0.23, 0.27), day);
        float thick = fog * saturate(0.3 + 0.62 * exp(-max(p.y, 0.0) / (130 + 110 * wisp)));
        c = mix(c, grey * (0.88 + 0.24 * wisp), thick);
    }
    c += float3(0.2, 0.23, 0.42) * f.storm.x * (0.12 + 0.3 * cloud) * smoothstep(0.0, 140.0, p.y);
    return c;
}

static float3 show(float3 c) {
    return select(1.055 * pow(max(c, 0.0), 1 / 2.4) - 0.055, c * 12.92, c < 0.0031308);
}
static float grain(float2 p) { return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))) - 0.5; }

/// Khronos neutral: colours stay themselves, only the very bright bend.
static float3 tone(float3 c) {
    const float start = 0.76, desaturate = 0.15;
    float x = min(c.r, min(c.g, c.b)), offset = x < 0.08 ? x - 6.25 * x * x : 0.04;
    c -= offset;
    float peak = max(c.r, max(c.g, c.b));
    if (peak < start) return c;
    float d = 1 - start, top = 1 - d * d / (peak + d - start);
    c *= top / peak;
    return mix(c, float3(top), 1 - 1 / (desaturate * (peak - top) + 1));
}

struct FlatOut { float4 position [[position]]; };

vertex FlatOut flatVertex(uint id [[vertex_id]]) {
    FlatOut o;
    o.position = float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 1, 1);
    return o;
}

/// A place on the screen in design points.
static float2 designPoint(float2 pixel, constant Frame &f) { return float2(pixel.x / f.screen.x + f.screen.y, pixel.y / f.screen.x); }

static float hash2(float2 p) {
    float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

/// Thin slanting streaks, two depths of them. s: design points, y down. With the seconds held they stand still.
static float rainAt(float2 s, float t) {
    float sum = 0;
    for (int i = 0; i < 2; i++) {
        float width = i == 0 ? 12.0 : 19.0, period = i == 0 ? 150.0 : 210.0, speed = i == 0 ? 2.5 : 2.8;
        float x = (s.x + s.y * 0.14) / width, column = floor(x);
        float y = s.y / period - t * speed + hash2(float2(column, float(i) + 3.0));
        float along = fract(y);
        if (hash2(float2(column + float(i) * 101.0, wrap(floor(y), 64.0))) > 0.5) continue;
        float streak = smoothstep(0.0, 0.3, along) * (1 - smoothstep(0.3, 0.34, along));
        float side = saturate(1 - abs(fract(x) - 0.5) * width / 0.9);
        sum += streak * side * (i == 0 ? 0.6 : 1.0);
    }
    return sum;
}

/// Soft flakes that sway as they fall, two sizes of them.
static float snowAt(float2 s, float t) {
    float sum = 0;
    for (int i = 0; i < 2; i++) {
        float cell = i == 0 ? 26.0 : 38.0, radius = i == 0 ? 1.5 : 2.4;
        // Both speeds bring the pattern back to itself in an hour.
        float speed = cell * 64.0 * (i == 0 ? 40.0 : 50.0) / 3600.0;
        float2 q = float2(s.x + 6 * sin(t * 0.698132 + s.y / 70 + float(i) * 2.0), s.y - t * speed);
        float2 id = floor(q / cell);
        id.y = wrap(id.y, 64.0);
        id.x += float(i) * 57.0;
        if (hash2(id) > 0.5) continue;
        float2 middle = 0.2 + 0.6 * float2(hash2(id + 7.3), hash2(id + 19.1));
        float d = length((fract(q / cell) - middle) * cell);
        sum += (1 - smoothstep(radius * 0.3, radius, d)) * (i == 0 ? 0.6 : 1.0);
    }
    return sum;
}

fragment float4 skyFragment(FlatOut in [[stage_in]], constant Frame &f [[buffer(0)]], texture3d<float> n [[texture(0)]]) {
    float2 s = designPoint(in.position.xy, f);
    float3 c = skyAt(float2(s.x, f.pole.x - s.y), f, n);
    float day = f.mist.w;
    if (f.weather.z > 0.001) {
        c = mix(c, mix(float3(0.2, 0.26, 0.4), float3(0.55, 0.64, 0.8), day), saturate(rainAt(s, f.sky.w) * f.weather.z * 0.4));
    }
    if (f.weather.w > 0.001) {
        c = mix(c, mix(float3(0.4, 0.46, 0.6), float3(0.85, 0.89, 0.95), day), saturate(snowAt(s, f.sky.w) * f.weather.w * 0.8));
    }
    return float4(show(c) + grain(in.position.xy) / 200, 1);
}

// MARK: - The lake

fragment float4 lakeFragment(FlatOut in [[stage_in]], constant Frame &f [[buffer(0)]], texture2d<float> mirror [[texture(0)]],
                             texture3d<float> n3 [[texture(1)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 s = designPoint(in.position.xy, f);
    float hor = f.pole.x, below = s.y - hor, t = f.sky.w;
    if (below < -0.6) discard_fragment();
    // Where on the water this is.
    float3 d = float3((s.x - 201) / f.lake.w / DISTANCE, (f.screen.w - s.y) / f.lake.w / DISTANCE, -1);
    float c = cos(f.lake.z), n = sin(f.lake.z);
    d = float3(d.x, d.y * c + d.z * n, -d.y * n + d.z * c);
    float away = f.camera.y / max(-d.y, 1e-4);
    float2 w = f.camera.xz + d.xz * away;
    float near = DISTANCE / max(away, 40.0);
    // Still, until something touches it.
    float2 slope = 0;
    float crest = 0;
    for (int i = 0; i < 12; i++) {
        float4 q = f.drops[i];
        if (q.z > 6 || q.w == 0) continue;
        float2 v = w - q.xy;
        float r = length(v) + 0.001, front = r - 10 * q.z;
        float e = exp(-front * front * 0.09) * exp(-q.z * 0.85) * q.w / (1 + r * 0.05) * smoothstep(0.0, 0.12, q.z);
        slope += v / r * sin(front * 1.9) * e;
        crest += cos(front * 1.9) * e;
    }
    slope += 0.02 * near * float2(sin(w.x * 0.5 + w.y * 0.22 + t * 0.6) + 0.6 * sin(-w.x * 0.3 + w.y * 0.5 - t * 0.8),
                                  sin(w.y * 0.6 + w.x * 0.3 + t * 0.7));
    float2 off = slope * float2(7, 13) * near * smoothstep(0.0, 40.0, below + 2);
    float2 at = float2(s.x + off.x, max(below + off.y, 0.0));
    float4 o = mirror.sample(smooth, float2((at.x - f.screen.y) / f.screen.z, (hor + at.y) / f.camera.w));
    float3 seen = o.a > 0.003 ? show(tone(o.rgb / o.a)) : float3(0);
    float3 col = mix(show(skyAt(at, f, n3)), seen, saturate(o.a));
    float dip = 1 - smoothstep(0.0, 1.0, (s.y - f.lake.y + 150) / 190);
    col *= mix(0.9, 0.62, smoothstep(0.0, 170.0, below));
    col += show(skyAt(float2(s.x, 8), f, n3)) * clamp(crest, 0.0, 1.0) * 0.22 * near;
    col = col * dip + grain(in.position.xy) / 220;
    return float4(col, 1) * smoothstep(-0.6, 0.6, below);
}

// MARK: - Light

static float shade(float3 world, constant Frame &f, depth2d<float> map) {
    constexpr sampler s(filter::linear, address::clamp_to_edge, compare_func::less_equal);
    float4 p = f.lamp * float4(world, 1);
    float3 q = p.xyz / p.w;
    float2 uv = q.xy * float2(0.5, -0.5) + 0.5;
    if (any(uv < 0.0) || any(uv > 1.0) || q.z > 1) return 1;
    float sum = 0, texel = 1.6 / float(map.get_width());
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) sum += map.sample_compare(s, uv + float2(x, y) * texel, q.z - 0.0012);
    return sum / 25;
}

/// One lamp on one surface: Lambert under GGX.
static float3 lamp(float3 albedo, float rough, float3 N, float3 V, float3 L, float3 color) {
    float nl = saturate(dot(N, L));
    if (nl <= 0) return 0;
    float3 H = normalize(L + V);
    float nv = max(dot(N, V), 1e-3), nh = saturate(dot(N, H)), vh = saturate(dot(V, H));
    float a = rough * rough, a2 = a * a, q = nh * nh * (a2 - 1) + 1;
    float D = a2 / (M_PI_F * q * q), G = 0.5 / max(nl * sqrt(a2 + (1 - a2) * nv * nv) + nv * sqrt(a2 + (1 - a2) * nl * nl), 1e-4);
    float F = 0.04 + 0.96 * pow(1 - vh, 5.0);
    return color * nl * (albedo / M_PI_F + D * G * F);
}

static float3 lit(float3 albedo, float rough, float3 N, float3 world, constant Frame &f, depth2d<float> map) {
    float3 V = normalize(f.camera.xyz - world), L = normalize(f.key.xyz - world);
    float cone = smoothstep(f.key.w, 1.0, dot(L, normalize(f.keyAim.xyz)));
    float3 c = 0;
    if (cone > 0) c += lamp(albedo, rough, N, V, L, f.keyColor.rgb * f.keyAim.w * cone * shade(world, f, map));
    c += lamp(albedo, rough, N, V, normalize(float3(18, 11, -13)), f.rimColor.rgb * f.keyColor.w);
    c += lamp(albedo, rough, N, V, normalize(float3(-16, 9, -16)), f.rimColor.rgb * f.rimColor.w);
    return c + albedo / M_PI_F * mix(f.groundColor.rgb, f.airColor.rgb, 0.5 * N.y + 0.5);
}

static float4 finish(float3 c, constant Pass &pass, float2 pixel) {
    return pass.kind.x > 0.5 ? float4(c, 1) : float4(show(tone(c)) + grain(pixel) / 220, 1);
}

// MARK: - The mountains

struct RockIn { packed_float3 position; packed_float3 normal; packed_float3 data; };
struct RockOut {
    float4 position [[position]];
    float3 world;
    float3 place;        // on the range itself
    float3 normal;
    float3 data;         // snow, dawn, sky seen
    float height, edge;
};

/// Up out of the lake, from bed to morning.
static float3 risen(float3 p, float grow, thread float &edge) {
    float q = clamp((grow * 1.35 - (p.x / LENGTH + 0.5)) / 0.35, 0.0, 1.0), e = q * q * (3 - 2 * q);
    e *= 1 + 0.1 * sin(q * 3.14159);
    edge = q * (1 - q) * 4;
    p.y = (p.y + 0.1) * e - 0.1;
    return p;
}

vertex RockOut rockVertex(uint id [[vertex_id]], const device RockIn *v [[buffer(1)]], constant Frame &f [[buffer(0)]],
                          constant Object &o [[buffer(2)]], constant Pass &pass [[buffer(3)]]) {
    RockOut out;
    float3 p = v[id].position;
    float edge;
    float3 q = risen(p, o.grow.x, edge);
    float4 world = o.model * float4(q, 1);
    out.world = world.xyz;
    out.position = (pass.kind.x > 0.5 ? f.mirror : f.eye) * world;
    out.place = p;
    out.normal = float3(v[id].normal);
    out.data = float3(v[id].data);
    out.height = q.y;
    out.edge = edge;
    return out;
}

static float value(float3 x, texture3d<float> n) {
    constexpr sampler s(filter::linear, address::repeat);
    float3 i = floor(x), t = fract(x);
    t = t * t * (3 - 2 * t);
    return n.sample(s, (i + t + 0.5) / 32).r;
}
static float ridge(float3 p, texture3d<float> n) { float v = 1 - abs(2 * value(p, n) - 1); return v * v; }
static float crack(float3 p, texture3d<float> n) {
    float3 q = p * float3(1, 0.5, 1) + 0.35 * value(p * 1.3, n);
    return 0.5 * ridge(q * 2.3, n) + 0.27 * ridge(q * 5.1 + 3, n) + 0.15 * ridge(q * 11.3 + 7, n);
}

/// Rock, scree, snow and forest, decided for every pixel, not every corner of the mesh.
fragment float4 rockFragment(RockOut in [[stage_in]], constant Frame &f [[buffer(0)]], constant Object &o [[buffer(2)]],
                             constant Pass &pass [[buffer(3)]], texture3d<float> n [[texture(0)]], depth2d<float> map [[texture(1)]]) {
    if (in.height < 0) discard_fragment();
    float3 p = in.place, bn = normalize(in.normal);
    const float e = 0.018;
    float c0 = crack(p, n);
    float3 g = float3(crack(p + float3(e, 0, 0), n), crack(p + float3(0, e, 0), n), crack(p + float3(0, 0, e), n)) - c0;
    g /= e;
    g -= bn * dot(g, bn);
    float3 rn = normalize(bn + g * 0.085);
    float lie = value(p * 1.7, n) * 0.6 + value(p * 6, n) * 0.4, line = mix(1.75, 0.95, in.data.x) - 0.5 * f.weather.w;
    float snow = smoothstep(line - 0.3, line + 0.5, p.y + (lie - 0.5) * 1.1)
        * smoothstep(0.4, 0.56, bn.y * 0.75 + rn.y * 0.25 + (lie - 0.5) * 0.16 + in.data.x * 0.05 + max(0.0, p.y - 2) * 0.085);
    float wood = (1 - smoothstep(0.75, 1.25, p.y + (lie - 0.5) * 0.9)) * smoothstep(0.45, 0.7, bn.y);
    float tree = value(p * float3(26, 9, 26), n);
    float3 N = normalize(mix(rn, normalize(bn + g * 0.016), snow));
    N = normalize(mix(N, normalize(bn + float3(tree - 0.5, 0, value(p * 27 + 9, n) - 0.5) * 1.1), wood));
    float bed = 0.5 + 0.5 * sin(p.y * 15 + value(p * 1.7, n) * 5);
    float3 rock = mix(float3(0.045, 0.05, 0.062), float3(0.19, 0.187, 0.19), c0 * 0.75 + bed * 0.2);
    float3 white = mix(float3(0.66, 0.76, 0.93), float3(0.96, 0.97, 0.99), in.data.z);
    float3 albedo = mix(rock, white, snow);
    albedo = mix(albedo, mix(float3(0.006, 0.012, 0.012), float3(0.03, 0.05, 0.036), tree), wood);
    albedo *= mix(0.35, 1.0, smoothstep(0.25, 0.9, in.data.z));

    float day = f.mist.w;
    float3 c = lit(albedo, mix(0.95, 0.58, snow), N, in.world, f, map);
    float mark = exp(-pow((p.x - o.grow.z) * 13, 2.0)), wide = exp(-pow((p.x - o.grow.z) * 1.3, 2.0));
    c += float3(1, 0.33, 0.12) * in.data.y * smoothstep(0.7, 3.4, p.y) * (0.1 + 0.9 * max(0.0, N.x * -0.6 + N.y * 0.4))
        * mix(0.05, 0.3, snow) * day;
    c += float3(1, 0.5, 0.2) * in.edge * o.grow.y * 0.22 * (1 - smoothstep(0.0, 0.4, in.height));
    c += (float3(1, 0.82, 0.58) * mark * 0.75 + albedo * float3(1, 0.8, 0.55) * wide * 0.8) * o.grow.w;

    // Mist on the water, haze in the distance.
    float depth = dot(in.world - f.camera.xyz, float3(0, -sin(f.lake.z), -cos(f.lake.z)));
    float far = smoothstep(o.air.x, o.air.y, depth);
    float low = exp(-max(in.height, 0.0) * 1.5) * (0.45 + 0.55 * value(p * float3(0.55, 1.6, 0.55), n));
    float3 cool = mix(float3(0.012, 0.017, 0.034), float3(0.2, 0.215, 0.3), day);
    c = mix(c, cool, clamp(0.03 + 0.3 * low, 0.0, 0.9));
    c = mix(c, mix(cool, f.mist.rgb, 0.45), far * 0.75);
    // Fog swallows the far ranges first.
    c = mix(c, mix(float3(0.022, 0.028, 0.045), float3(0.2, 0.23, 0.27), day), f.weather.y * saturate(0.15 + 0.6 * far + 0.2 * low));
    return finish(c, pass, in.position.xy);
}

vertex float4 rockShadow(uint id [[vertex_id]], const device RockIn *v [[buffer(1)]], constant Frame &f [[buffer(0)]],
                         constant Object &o [[buffer(2)]]) {
    float edge;
    return f.lamp * o.model * float4(risen(float3(v[id].position), o.grow.x, edge), 1);
}

// MARK: - NOCTIS

struct CaseIn { packed_float3 position; packed_float3 normal; packed_float2 uv; float open; };
struct CaseOut {
    float4 position [[position]];
    float3 world, normal;
    float2 uv;
    float open;
};

vertex CaseOut caseVertex(uint id [[vertex_id]], const device CaseIn *v [[buffer(1)]], constant Frame &f [[buffer(0)]],
                          constant Object &o [[buffer(2)]], constant Pass &pass [[buffer(3)]]) {
    CaseOut out;
    float4 world = o.model * float4(float3(v[id].position), 1);
    out.world = world.xyz;
    out.position = (pass.kind.x > 0.5 ? f.mirror : f.eye) * world;
    out.normal = (o.model * float4(float3(v[id].normal), 0)).xyz;
    out.uv = float2(v[id].uv);
    out.open = v[id].open;
    return out;
}

fragment float4 caseFragment(CaseOut in [[stage_in]], constant Frame &f [[buffer(0)]], constant Pass &pass [[buffer(3)]],
                             texture2d<float> speck [[texture(0)]], depth2d<float> map [[texture(1)]]) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));
    float3 albedo = speck.sample(s, in.uv).rgb * in.open * f.plastic.rgb;
    return finish(lit(albedo, 0.72, normalize(in.normal), in.world, f, map), pass, in.position.xy);
}

vertex float4 caseShadow(uint id [[vertex_id]], const device CaseIn *v [[buffer(1)]], constant Frame &f [[buffer(0)]],
                         constant Object &o [[buffer(2)]]) {
    return f.lamp * o.model * float4(float3(v[id].position), 1);
}

// MARK: - The face

struct FaceOut {
    float4 position [[position]];
    float3 world, normal;
    float2 place;        // centimetres from the middle of the glass
};

vertex FaceOut faceVertex(uint id [[vertex_id]], constant Frame &f [[buffer(0)]], constant Object &o [[buffer(2)]],
                          constant Pass &pass [[buffer(3)]]) {
    const float2 corner[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    FaceOut out;
    out.place = corner[id] * float2(4.2, 4.135);
    float4 world = o.model * float4(out.place, 0, 1);
    out.world = world.xyz;
    out.normal = (o.model * float4(0, 0, 1, 0)).xyz;
    out.position = (pass.kind.x > 0.5 ? f.mirror : f.eye) * world;
    return out;
}

static float roundBox(float2 p, float2 half_, float r) {
    float2 q = abs(p) - half_ + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}
static float smoothMax(float a, float b, float k) {
    float h = saturate(0.5 + 0.5 * (a - b) / k);
    return mix(b, a, h) + k * h * (1 - h);
}

/// How far a point is from one eye, in centimetres. `inner` is +1 when the middle of the face is on the right of this eye.
static float eyeShape(float2 p, float4 e, float inner) {
    float open = max(e.x, 0.0), smile = saturate(e.y), slant = e.z;
    float w = 0.54 * e.w * mix(1.17, 1.0, saturate(open)), h = max(0.674 * open, 0.082);
    float d = roundBox(p, float2(w, h), min(w, h));
    // A smile lifts the cheeks: the bottom of the eye is pushed up into an arc.
    if (smile > 0.001) {
        float R = w * 1.12;
        float2 cheek = p - float2(0, mix(-h - R * 1.15, -h * 0.62, smile));
        d = smoothMax(d, R * mix(0.86, 0.66, smile) - length(cheek * float2(1, 0.86)), 0.07);
    }
    // Cross pulls the lid down towards the middle; sad, towards the outside.
    if (abs(slant) > 0.001) {
        float lid = p.y - h * (1 - 0.95 * abs(slant)) + slant * inner * p.x * 0.85;
        d = smoothMax(d, lid, 0.07);
    }
    return d;
}

static float stroke(float2 p, float2 a, float2 b, float upTo) {
    float2 v = b - a;
    return length(p - a - v * clamp(dot(p - a, v) / dot(v, v), 0.0, upTo));
}

fragment float4 faceFragment(FaceOut in [[stage_in]], constant Frame &f [[buffer(0)]], constant Face &a [[buffer(1)]],
                             constant Pass &pass [[buffer(3)]], texture2d<float> art [[texture(0)]], depth2d<float> map [[texture(1)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 p = in.place;
    float3 glass = lit(float3(0.0035), 0.24, normalize(in.normal), in.world, f, map) * 0.35;

    // The eyes, leaning and looking together.
    float lean = a.gaze.z, c = cos(lean), n = sin(lean);
    float2 q = p - float2(a.gaze.x, 0.12 + a.gaze.y);
    q = float2(q.x * c + q.y * n, -q.x * n + q.y * c) / max(a.gaze.w, 0.1);
    float d = min(eyeShape(q - float2(-0.8715, 0), a.left, 1), eyeShape(q - float2(0.8715, 0), a.right, -1));
    float soft = max(fwidth(d), 0.004), picture = saturate(a.light.z), eyes = a.light.x * (1 - picture);
    float inside = saturate(0.5 - d / soft) * eyes;
    float halo = exp(-max(d, 0.0) * 2.6) * a.light.y * eyes;
    float3 white = float3(0.93, 0.93, 0.91);

    // The alarm that was just set, and the tick drawn under it.
    float drawn = 0;
    float3 amber = float3(1, 0.451, 0.147);
    float time = 0;
    if (picture > 0) {
        time = art.sample(s, p * float2(1, -1) / float2(8.2, 8.07) + 0.5).r * picture;
        float t = a.light.w;
        float2 A = float2(-0.673, -1.702), B = float2(-0.192, -2.175), C = float2(0.705, -1.23);
        float line = 9;
        if (t > 0) line = stroke(p, A, B, saturate(t / 0.34));
        if (t > 0.34) line = min(line, stroke(p, B, C, saturate((t - 0.34) / 0.66)));
        drawn = saturate(0.5 - (line - 0.12) / max(fwidth(line), 0.004)) * picture;
    }

    if (pass.kind.x > 0.5) {
        float3 seen = glass + white * (halo * 0.1);
        seen = mix(seen, white, max(inside, time));
        return float4(mix(seen, amber, drawn), 1);
    }
    float3 col = show(tone(glass + white * halo * 0.055));
    col = mix(col, float3(0.969, 0.969, 0.961), max(inside, time));
    return float4(mix(col, float3(1, 0.702, 0.42), drawn) + grain(in.position.xy) / 220, 1);
}
