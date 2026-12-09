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

fragment float4 present_fragment(VOut in [[stage_in]],
                                 texture2d<float> tex [[texture(0)]],
                                 texture2d<float> chroma [[texture(1)]],
                                 sampler smp [[sampler(0)]],
                                 constant Uniforms &u [[buffer(0)]]) {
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
    if (u.yuv > 0.5) {
        int mode = int(u.yuv + 0.5);
        float y = tex.sample(smp, src).r;
        float2 c = chroma.sample(smp, src).rg - 128.0 / 255.0;
        if (mode == 2 || mode == 4) {
            y = (y - 16.0 / 255.0) * (255.0 / 219.0);
            c *= 255.0 / 224.0;
        }
        color = mode <= 2
            ? float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x)
            : float3(y + 1.402 * c.y, y - 0.344136 * c.x - 0.714136 * c.y, y + 1.772 * c.x);
    } else {
        color = tex.sample(smp, src).rgb;
    }

    color = pow(max(color, 0.0), 1.0 / max(u.gamma, 0.05));
    color = (color - 0.5) * u.contrast + 0.5 + u.brightness;
    float luma = dot(color, float3(0.2126, 0.7152, 0.0722));
    color = mix(float3(luma), color, u.saturation);
    if (u.hue != 0) { color = rotate_hue(color, u.hue); }

    if (u.crt > 0.5) {
        float line = fract(src.y * u.sourceSize.y);
        float beam = 0.5 + 0.5 * cos((line - 0.5) * 2 * M_PI_F);
        color *= mix(1.0, beam, u.scanlines) * (1 + 0.6 * u.scanlines);

        uint m = uint(in.position.x) % 3;
        float3 triad = m == 0 ? float3(1, 0.6, 0.6) : (m == 1 ? float3(0.6, 1, 0.6) : float3(0.6, 0.6, 1));
        color *= mix(float3(1), triad, u.mask) * (1 + 0.35 * u.mask);

        float v = uv.x * uv.y * (1 - uv.x) * (1 - uv.y) * 16;
        color *= mix(1.0, pow(saturate(v), 0.3), u.vignette);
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

    float3 linear = srgb_to_linear(saturate(color));
    return float4(linear * u.luminance, 1);
}
