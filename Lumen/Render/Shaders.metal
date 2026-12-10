#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4 uvRect;
    float2 sourceSize;
    float2 destSize;
    float brightness;
    float contrast;
    float saturation;
    float hue;
    float gamma;
    float luminance;
    float crt;
    float curvature;
    float scanlines;
    float mask;
    float vignette;
    float flipX;
    float flipY;
    float lcd;
    float lcdGrid;
    float yuv;
    float maskStyle;
    float composite;
    float lcdColor;
    float peaking;
    float peakR;
    float peakG;
    float peakB;
    float zebra;
    float falseColor;
    float falseColorCount;
    float lut;
    float lutMinR;
    float lutMinG;
    float lutMinB;
    float lutMaxR;
    float lutMaxG;
    float lutMaxB;
};

struct WaveformParams {
    uint columns;
    uint levels;
    uint samplesX;
    uint samplesY;
    float yuv;
    float flipX;
    float flipY;
    float rangeLow;
    float rangeHigh;
};

struct VOut {
    float4 position [[position]];
    float2 uv;
};

vertex VOut quad_vertex(uint vid [[vertex_id]]) {
    float2 corners[4] = { float2(0, 0), float2(1, 0), float2(0, 1), float2(1, 1) };
    float2 c = corners[vid];
    VOut out;
    out.position = float4(c.x * 2 - 1, 1 - c.y * 2, 0, 1);
    out.uv = c;
    return out;
}

static float3 srgb_to_linear(float3 c) {
    return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
}

static float3 rotate_hue(float3 c, float angle) {
    const float3x3 toYIQ = float3x3(float3(0.299, 0.596, 0.211), float3(0.587, -0.274, -0.523), float3(0.114, -0.322, 0.312));
    const float3x3 toRGB = float3x3(float3(1.0, 1.0, 1.0), float3(0.956, -0.272, -1.106), float3(0.621, -0.647, 1.703));
    float3 yiq = toYIQ * c;
    float s = sin(angle), k = cos(angle);
    yiq.yz = float2(yiq.y * k - yiq.z * s, yiq.y * s + yiq.z * k);
    return toRGB * yiq;
}

static float3 fetch(texture2d<float> tex, texture2d<float> chroma, sampler smp, float2 src, float yuv) {
    if (yuv > 0.5) {
        int mode = int(yuv + 0.5);
        float y = tex.sample(smp, src).r;
        float2 c = chroma.sample(smp, src).rg - 128.0 / 255.0;
        if (mode == 2 || mode == 4) {
            y = (y - 16.0 / 255.0) * (255.0 / 219.0);
            c *= 255.0 / 224.0;
        }
        return mode <= 2
            ? float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x)
            : float3(y + 1.402 * c.y, y - 0.344136 * c.x - 0.714136 * c.y, y + 1.772 * c.x);
    }
    return tex.sample(smp, src).rgb;
}

// Luma of the camera's signal as a fraction of 100 IRE, before any adjustment. Video-range Y runs from 16 (0 IRE) to 235 (100 IRE).
static float signal_luma(texture2d<float> tex, sampler smp, float2 src, float yuv) {
    if (yuv > 0.5) {
        int mode = int(yuv + 0.5);
        float y = tex.sample(smp, src).r;
        return (mode == 2 || mode == 4) ? (y - 16.0 / 255.0) * (255.0 / 219.0) : y;
    }
    return dot(tex.sample(smp, src).rgb, float3(0.2126, 0.7152, 0.0722));
}

static float3 apply_lut(texture3d<float> lut, float3 c, constant Uniforms &u) {
    constexpr sampler lutSampler(filter::linear, address::clamp_to_edge);
    float3 lo = float3(u.lutMinR, u.lutMinG, u.lutMinB);
    float3 hi = float3(u.lutMaxR, u.lutMaxG, u.lutMaxB);
    float3 t = saturate((c - lo) / (hi - lo));
    float n = u.lut;
    return lut.sample(lutSampler, t * ((n - 1) / n) + 0.5 / n).rgb;
}

static float3 false_colour(float y, constant float4 *bands, int count) {
    for (int i = 0; i < count; i++) {
        float4 b = bands[i];
        if (y < b.x || i == count - 1) {
            return b.y < 0 ? float3(saturate(y)) : b.yzw;
        }
    }
    return float3(saturate(y));
}

// Per-channel transmission of one screen pixel, for the three CRT mask styles.
static float3 crt_mask(uint2 p, float style) {
    const float lo = 0.3;
    uint col = p.x % 3;
    if (style < 0.5) {
        return float3(col == 0 ? 1 : lo, col == 1 ? 1 : lo, col == 2 ? 1 : lo);
    }
    if (style < 1.5) {
        uint tri = p.x / 3;
        uint row = (p.y + (tri & 1) * 2) % 4;
        float gap = row == 3 ? 0.25 : 1.0;
        return float3(col == 0 ? 1 : lo, col == 1 ? 1 : lo, col == 2 ? 1 : lo) * gap;
    }
    uint rowIn = p.y % 4;
    uint c = (p.x + (p.y & 1)) % 3;
    float gap = rowIn == 3 ? 0.25 : 1.0;
    return float3(c == 0 ? 1 : lo, c == 1 ? 1 : lo, c == 2 ? 1 : lo) * gap;
}

fragment float4 present_fragment(VOut in [[stage_in]],
                                 texture2d<float> tex [[texture(0)]],
                                 texture2d<float> chroma [[texture(1)]],
                                 texture3d<float> lut [[texture(2)]],
                                 sampler smp [[sampler(0)]],
                                 constant Uniforms &u [[buffer(0)]],
                                 constant float4 *bands [[buffer(1)]]) {
    float2 uv = in.uv;

    if (u.crt > 0.5 && u.curvature > 0) {
        float2 c = uv * 2 - 1;
        c *= 1 + u.curvature * (c.yx * c.yx);
        uv = c * 0.5 + 0.5;
        if (any(uv < 0) || any(uv > 1)) { return float4(0, 0, 0, 1); }
    }

    float2 src = u.uvRect.xy + uv * u.uvRect.zw;
    if (u.flipX > 0.5) { src.x = 1 - src.x; }
    if (u.flipY > 0.5) { src.y = 1 - src.y; }
    float3 color;
    if (u.composite > 0) {
        float d = u.uvRect.z * 0.003 * (0.5 + u.composite);
        const float3x3 toYIQ = float3x3(float3(0.299, 0.596, 0.211), float3(0.587, -0.274, -0.523), float3(0.114, -0.322, 0.312));
        const float3x3 toRGB = float3x3(float3(1.0, 1.0, 1.0), float3(0.956, -0.272, -1.106), float3(0.621, -0.647, 1.703));
        float3 centre = toYIQ * fetch(tex, chroma, smp, src, u.yuv);
        float2 iq = centre.yz * 0.3;
        float yNear = 0;
        for (int k = 1; k <= 2; k++) {
            float2 offset = float2(d * k, 0);
            float3 a = toYIQ * fetch(tex, chroma, smp, src + offset, u.yuv);
            float3 b = toYIQ * fetch(tex, chroma, smp, src - offset, u.yuv);
            float w = k == 1 ? 0.25 : 0.1;
            iq += (a.yz + b.yz) * w;
            if (k == 1) { yNear = a.x + b.x; }
        }
        float ySoft = mix(centre.x, 0.5 * centre.x + 0.25 * yNear, 0.8 * u.composite);
        color = toRGB * float3(ySoft, mix(centre.yz, iq, u.composite));
    } else {
        color = fetch(tex, chroma, smp, src, u.yuv);
    }
    if (u.lut > 0.5) { color = apply_lut(lut, color, u); }

    color = pow(max(color, 0.0), 1.0 / max(u.gamma, 0.05));
    color = (color - 0.5) * u.contrast + 0.5 + u.brightness;
    float luma = dot(color, float3(0.2126, 0.7152, 0.0722));
    color = mix(float3(luma), color, u.saturation);
    if (u.hue != 0) { color = rotate_hue(color, u.hue); }

    if (u.crt > 0.5) {
        float line = fract(src.y * u.sourceSize.y);
        float beam = 0.5 + 0.5 * cos((line - 0.5) * 2 * M_PI_F);
        color *= mix(1.0, beam, u.scanlines) * (1 + 0.6 * u.scanlines);

        float3 m = crt_mask(uint2(in.position.xy), u.maskStyle);
        float3 mean = float3(u.maskStyle < 0.5 ? 0.533 : 0.433);
        color *= mix(float3(1), m, u.mask) / mix(float3(1), mean, u.mask);

        float v = uv.x * uv.y * (1 - uv.x) * (1 - uv.y) * 16;
        color *= mix(1.0, pow(saturate(v), 0.3), u.vignette);
    }

    if (u.lcdColor > 0.5) {
        const float3x3 mixer = float3x3(float3(0.90, 0.07, 0.03), float3(0.07, 0.86, 0.07), float3(0.03, 0.07, 0.90));
        color = saturate(color);
        color = mixer * color;
        color = color * float3(1.0, 0.985, 0.93) * 0.94 + float3(0.03, 0.028, 0.022);
    }

    if (u.lcd > 0.5) {
        // Dark gaps between source pixels, like the grid on a handheld's LCD.
        // Measured in screen pixels, so the gap stays about one pixel wide at any scale.
        float2 pxPerTexel = u.destSize / (u.sourceSize * u.uvRect.zw);
        float2 cell = fract(src * u.sourceSize);
        float2 edgePx = min(cell, 1 - cell) * pxPerTexel;
        float g = smoothstep(0.15, 0.75, edgePx.x) * smoothstep(0.15, 0.75, edgePx.y);
        // Below about two screen pixels per source pixel a grid only darkens the picture.
        float strength = u.lcdGrid * saturate(min(pxPerTexel.x, pxPerTexel.y) - 1.5);
        color *= mix(1.0, g, strength) * (1 + 0.3 * strength);
    }

    if (u.falseColor > 0.5 || u.zebra > 0 || u.peaking > 0) {
        float y = signal_luma(tex, smp, src, u.yuv);
        if (u.falseColor > 0.5) { color = false_colour(y, bands, int(u.falseColorCount)); }
        if (u.zebra > 0 && y >= u.zebra) {
            float stripe = fract((in.position.x + in.position.y) / 16.0);
            if (stripe < 0.5) { color = float3(0.05); }
        }
        if (u.peaking > 0) {
            // Laplacian of luma over the neighbouring source pixels: large where detail is sharp.
            float2 d = 1.0 / u.sourceSize;
            float l = signal_luma(tex, smp, src - float2(d.x, 0), u.yuv);
            float r = signal_luma(tex, smp, src + float2(d.x, 0), u.yuv);
            float t = signal_luma(tex, smp, src - float2(0, d.y), u.yuv);
            float b = signal_luma(tex, smp, src + float2(0, d.y), u.yuv);
            float edge = abs(4 * y - l - r - t - b);
            float k = smoothstep(u.peaking, u.peaking * 1.6, edge);
            color = mix(color, float3(u.peakR, u.peakG, u.peakB), k);
        }
    }

    float3 linear = srgb_to_linear(saturate(color));
    return float4(linear * u.luminance, 1);
}


// Counts each sampled pixel into its column and luma level, for the waveform.
kernel void waveform_accumulate(texture2d<float> tex [[texture(0)]],
                                device atomic_uint *bins [[buffer(0)]],
                                constant WaveformParams &p [[buffer(1)]],
                                uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= p.samplesX || gid.y >= p.samplesY) { return; }
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(p.samplesX, p.samplesY);
    float y = signal_luma(tex, smp, uv, p.yuv);
    float x = p.flipX > 0.5 ? 1 - uv.x : uv.x;
    uint column = min(uint(x * p.columns), p.columns - 1);
    float t = (y - p.rangeLow) / (p.rangeHigh - p.rangeLow);
    uint level = uint(clamp(t * float(p.levels - 1) + 0.5, 0.0, float(p.levels - 1)));
    atomic_fetch_add_explicit(&bins[level * p.columns + column], 1, memory_order_relaxed);
}

fragment float4 waveform_fragment(VOut in [[stage_in]],
                                  const device uint *bins [[buffer(0)]],
                                  constant WaveformParams &p [[buffer(1)]]) {
    float2 uv = in.uv;
    float value = mix(p.rangeHigh, p.rangeLow, uv.y);
    uint column = min(uint(uv.x * p.columns), p.columns - 1);
    uint level = uint(clamp(((value - p.rangeLow) / (p.rangeHigh - p.rangeLow)) * float(p.levels - 1) + 0.5, 0.0, float(p.levels - 1)));
    float perColumn = float(p.samplesX * p.samplesY) / float(p.columns);
    float count = float(bins[level * p.columns + column]);
    float trace = saturate(sqrt(count / (perColumn * 0.015)));

    // Graticule every 10 IRE, brighter at 0, 50 and 100.
    float pxPerUnit = 1.0 / max(fwidth(value), 1e-5);
    float ire = value * 10;
    float nearest = round(ire);
    float distPx = abs(ire - nearest) / 10 * pxPerUnit;
    float line = (nearest >= 0 && nearest <= 10) ? 1 - smoothstep(0.5, 1.5, distPx) : 0;
    float major = (nearest == 0 || nearest == 5 || nearest == 10) ? 0.45 : 0.18;
    float over = value > 1.0 ? 0.08 : 0;

    float2 edgePx = min(uv, 1 - uv) / max(fwidth(uv), 1e-5);
    float border = min(edgePx.x, edgePx.y) < 1.5 ? 0.35 : 0;

    float3 traceColor = float3(0.75, 1.0, 0.8);
    float3 rgb = float3(max(line * major, border)) + float3(over, 0, 0) + traceColor * trace;
    float alpha = saturate(0.6 + max(line * major, border) + trace);
    // The target is linear extended sRGB; the graticule and trace are authored in display terms.
    return float4(srgb_to_linear(saturate(rgb)), alpha);
}
