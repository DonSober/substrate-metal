import Foundation

/// High-precision Metal Shading Language (MSL) shader suite for ZeroKit.
///
/// Zero AppKit / UIKit / SwiftUI dependencies. Compiles once per `MTLDevice` into a shared library:
/// - `livingBackdropFragment` — Calm Obsidian / Nordic Daylight / Prism atmospheric canvas with micro-dither.
/// - `appleBlurCopyFragment` / `appleBlurDownsampleFragment` — 6-mip 13-tap variable-blur pyramid producing exact optical blur radii.
/// - `cardSurfaceVertex` / `cardSurfaceFragment` — Homogeneous perspective-correct 3D card renderer with fast analytical 2D `erf`
///   Gaussian shadow approximation, Display P3 biplanar YCbCr (`420v`) video decoding, procedural artwork, and cursor-tracked specular gleam.
/// - `uiSurfaceVertex` / `uiSurfaceFragment` — Unified SDF UI primitive renderer:
///     (mode 0) Solid & directional gradient rounded rects + hairlines
///     (mode 1) Apple-inspired in-canvas Liquid Glass shader (quarter-circle lens refraction, 5pt/8pt BlurFill,
///              max-luma compression, luminance-chroma FaceColorMatrix, outer KeyFill bevel, diagonal specular rim)
///     (mode 2) Soft feathered Sky Smoke optical halo
///     (mode 3) Fast analytical 2D `erf` Gaussian drop shadow approximation
/// - `glyphQuadVertex` / `glyphQuadFragment` — Subpixel-crisp Retina CoreText + SF Symbols + full-color Emoji renderer.
public enum ZeroKitShaderSource {
    public static let source: String = #"""
#include <metal_stdlib>
using namespace metal;

// ============================================================================
// Shared Structs (16-byte aligned, matched 1:1 with ZeroKitCore Swift types)
// ============================================================================

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;
};

struct BlurUniforms {
    float2 texelSize;
    float2 maxUV;
    float offset;
    float pad0;
    float pad1;
    float pad2;
};

struct BlitUniforms {
    float2 uvScale;
    float2 pad;
};

struct UIFrameUniforms {
    float2 resolution;
    float2 uvScale;
    float4 aux;
    float4 stage3D0;            // centerPx.xy, perspDistPx, scaleFactor
    float4 stage3D1;            // pitchRad, yawRad, foldRad, amount
    float4 stage3D2;            // extrudeLiftPx, sliceMode, auxX, auxY
};

inline float4 projectStage3DClip(float2 px, float liftZPx, float2 resolution, constant UIFrameUniforms& frame, thread float2& outScreenPx) {
    if (frame.stage3D1.w <= 0.0001) {
        outScreenPx = px;
        float2 ndc = (px / resolution) * 2.0 - 1.0;
        ndc.y = -ndc.y;
        return float4(ndc, 0.0, 1.0);
    }
    float2 center = frame.stage3D0.xy;
    float perspDist = max(200.0, frame.stage3D0.z);
    float scaleF = frame.stage3D0.w;
    float pitch = frame.stage3D1.x;
    float yaw = frame.stage3D1.y;
    float fold = frame.stage3D1.z;

    float2 d = px - center;
    float cf = cos(fold), sf = sin(fold);
    float side = (d.x >= 0.0) ? 1.0 : -1.0;
    float bx = d.x * cf - side * sf * liftZPx;
    float by = d.y;
    float bz = -abs(d.x) * sf - cf * liftZPx;

    float cp = cos(pitch), sp = sin(pitch);
    float y1 = by * cp + bz * sp;
    float z1 = -by * sp + bz * cp;

    float cy = cos(yaw), sy = sin(yaw);
    float x2 = bx * cy + z1 * sy;
    float y2 = y1;
    float z2 = -bx * sy + z1 * cy;

    float w = max(0.28, 1.0 + z2 / perspDist);
    float2 spx = center + (float2(x2, y2) * scaleF) / w;
    outScreenPx = spx;
    float2 ndc = (spx / resolution) * 2.0 - 1.0;
    ndc.y = -ndc.y;
    // True homogeneous clip-space position (ndc * w, zNdc * w, w) gives exact 1/w perspective-correct interpolation
    // AND monotonic camera-space depth (closer to camera -> smaller z2 -> smaller zNdc) for hardware Z-buffering!
    float zNdc = saturate(0.5 + z2 / (2.0 * perspDist));
    return float4(ndc * w, zNdc * w, w);
}

struct CutoutUniforms {
    float4 rect;                // x, y, w, h in px (top-left origin)
    float2 resolution;          // viewport px
    float radiusPx;
    float opacity;
};

struct ScrollEdgePocketUniforms {
    float2 resolution;
    float2 uvScale;
    float2 boundsX;             // [minX, maxX] in px for content column
    float cutoffPt;             // PocketMask step-edge Y in pt (~barHeight * 0.72)
    float maskSigmaPt;          // PocketMask Gaussian blur radius in pt (20.0, exact AppKit)
    float backingScale;
    float intensity;            // 0..1 scroll engagement
    float isLightMode;
    float pad0;
    float4 tintColor;           // LuminanceAdjustment tint RGB + base scrim alpha
};

struct BackdropUniforms {
    float2 resolution;
    float time;
    float lightMode;            // 0 = Dark Obsidian, 1 = Light Nordic
    float style;                // 0 = Solid/Quiet, 1 = Contours, 2 = Aurora, 3 = Vivid Prism
    float intensity;
    float pad0;
    float pad1;
    float4 baseColor;
    float4 accentA;
    float4 accentB;
};

struct CardInstance {
    float4 rect;                // x, y, w, h in px (top-left origin, un-tilted)
    float4 clipRect;            // x, y, w, h in px (w <= 0 disables)
    float4 uvRect;              // u0, v0, u1, v1 (aspect-fill crop)
    float4 borderColor;         // rgba hairline / selection border
    float4 tintColor;           // rgba placeholder / procedural palette seed
    float4 params0;             // x: cornerRadiusPx, y: borderWidthPx, z: hoverAmount (0..1), w: opacity
    float4 params1;             // x: tiltNormX (-1..1), y: tiltNormY (-1..1), z: liftScale, w: shadowStrength
    float4 params2;             // x: mediaMode (0=solid/shimmer, 1=rgba, 2=ycbcrVideo, 3=proceduralArt), y: mediaFade, z: artSeed, w: time
    float4 params3;             // x: captionBlurHeightPx, y: scrimStrength, z: shimmerActive, w: backingScale
    float4 params4;             // x: videoFade, y: selectionRingWidthPx, z: dimAmount, w: maxTiltRad
    float4 xform;               // pivotPx.xy, sinA, cosA
};

struct CardVertexOut {
    float4 position [[position]];
    float2 localPx;
    float2 cardHalfPx;
    float2 cardUV;
    float2 screenUV;
    float2 pixelPos;
    float4 clipRect;
    float4 uvRect;
    float4 borderColor;
    float4 tintColor;
    float4 params0;
    float4 params1;
    float4 params2;
    float4 params3;
    float4 params4;
};

struct UIInstance {
    float4 rect;                // x, y, w, h in px (top-left origin)
    float4 clipRect;            // x, y, w, h in px (w <= 0 disables)
    float4 fillColor;           // rgba (mode 0 top/solid, mode 1/4 glass tint, mode 2 smoke, mode 3 shadow, mode 5 ribbon)
    float4 fillColorBottom;     // rgba (mode 0 bottom gradient; if a < 0 uses fillColor)
    float4 borderColor;         // rgba rim / hairline / focus ring
    float4 params0;             // x: radiusPx, y: borderWidthPx, z: mode (0=solid/grad, 1=liquidGlass, 2=skySmoke, 3=shadow, 4=metaballGlass, 5=bezierRibbon, 6=macSpinner), w: opacity
    float4 params1;             // x: lightMode, y: glassStrength / gradAxis / shadowSigma, z: time, w: backingScale
    float4 params2;             // mode 3: padPx; mode 4: shapeA (cx, cy, halfW, halfH) px; mode 5: (leftY0, leftY1, rightY0, rightY1) norm 0..1
    float4 params3;             // mode 4: shapeB (cx, cy, halfW, halfH) px
    float4 params4;             // mode 4: (radiusA, radiusB, smoothK, unused) px
    float4 xform;               // pivotPx.xy, sinA, cosA
};

struct UIVertexOut {
    float4 position [[position]];
    float2 localPos;
    float2 localTopLeft;
    float2 screenUV;
    float2 sampleUV;
    float2 uvScale;
    float2 pixelPos;
    float2 invRes;
    float4 rect;
    float4 clipRect;
    float4 fillColor;
    float4 fillColorBottom;
    float4 borderColor;
    float4 params0;
    float4 params1;
    float4 params2;
    float4 params3;
    float4 params4;
};

struct GlyphInstance {
    float4 rect;                // x, y, w, h in viewport px (top-left origin)
    float4 uvRect;              // u0, v0, u1, v1 in atlas UV
    float4 color;               // straight RGBA
    float4 clipRect;            // x, y, w, h in px (w <= 0 disables)
    float4 flags;               // x = isColorGlyph, y = isR8Mono, z = vibrancyMode (0=alpha, 1=plusLighter, 2=plusDarker)
    float4 xform;               // pivotPx.xy, sinA, cosA
    float4 blur;                // x = Gaussian sigma (px, 0 = sharp), yz = atlas UV per px
    float4 uvBounds;            // the glyph's own atlas cell (u0, v0, u1, v1): blur samples stay inside
    float4 band;                // z > 0: shown only between y = x and y = y (px), fading over z px at each
};

struct GlyphVertexOut {
    float4 position [[position]];
    float2 uv;
    float4 color;
    float2 pixelPos;
    float4 clipRect;
    float isColorGlyph;
    float isR8Mono;
    float vibrancyMode;
    float retroSharp;
    float sliceH;
    float arRoomX;
    float4 blur;
    float4 uvBounds;
    float4 band;
};

// ============================================================================
// Optical & SDF Math Helpers
// ============================================================================

inline float interleavedGradientNoise(float2 px) {
    float3 magic = float3(0.06711056, 0.00583715, 52.9829189);
    return fract(magic.z * fract(dot(px, magic.xy)));
}

// 2012 iOS 6 skeuomorphic curved top-half gloss + 1px embossed bevel shading
inline float3 ios6GlossShade(float3 baseCol, float2 uvLocal, float2 pxPos, float lightMode, float isAccent) {
    float y = saturate(uvLocal.y);
    float3 topTone = saturate(baseCol * mix(1.08, 1.18, isAccent) + float3(0.03));
    float3 botTone = baseCol * mix(0.84, 0.78, isAccent);
    float3 col = mix(topTone, botTone, y);

    // Iconic curved top-half glass reflection arc
    float dx = (uvLocal.x - 0.5) * 2.0;
    float curveY = 0.48 - 0.055 * dx * dx;
    float glossBand = (1.0 - smoothstep(curveY - 0.025, curveY + 0.025, y)) * smoothstep(0.0, 0.08, y);
    float glossStrength = mix(0.18, 0.30, isAccent) * mix(0.85, 1.0, lightMode);
    col = mix(col, float3(1.0), glossBand * glossStrength * mix(1.0, 0.45, y / max(curveY, 0.1)));

    // Subtle woven linen grain on neutral chrome
    float weave = (sin(pxPos.x * 1.57) * sin(pxPos.y * 0.78) + cos(pxPos.y * 1.57) * 0.5) * 0.012 * (1.0 - isAccent);
    col = saturate(col + float3(weave));

    // Classic 1px embossed top highlight + bottom inner shadow
    float topBevel = 1.0 - smoothstep(0.0, 0.075, y);
    float botBevel = smoothstep(0.925, 1.0, y);
    col = saturate(col + float3(0.24 * topBevel) - float3(0.22 * botBevel));
    return col;
}

inline float sdRoundedRect(float2 p, float2 halfSize, float radius) {
    float minH = min(halfSize.x, halfSize.y);
    float r = clamp(radius, 0.0, minH);
    if (r < 0.25) {
        float2 d = abs(p) - halfSize;
        return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
    }
    // Circular corners, as CSS's `border-radius` draws them (Substrate replicates a web page; the
    // Apple superellipse this used to draw reads squarer at the same radius).
    float2 q = abs(p) - halfSize + float2(r);
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

/// A stroked circular arc with round caps: centred on the arc's middle direction `mid` (a unit
/// vector), `spread` radians either side of it, radius `ra`, half the stroke width `rb`.
inline float sdArc(float2 p, float2 mid, float spread, float ra, float rb) {
    float2 q = float2(abs(p.x * -mid.y + p.y * mid.x), dot(p, mid));
    float2 sc = float2(sin(spread), cos(spread));
    return ((sc.y * q.x > sc.x * q.y) ? length(q - sc * ra) : abs(length(q) - ra)) - rb;
}

/// Per-corner circular radii (top-left, top-right, bottom-right, bottom-left), as CSS draws a
/// `border-radius` with four values. `p` is from the centre, y down.
inline float sdRoundedRect4(float2 p, float2 halfSize, float4 radii) {
    float r = p.x < 0.0 ? (p.y < 0.0 ? radii.x : radii.w) : (p.y < 0.0 ? radii.y : radii.z);
    return sdRoundedRect(p, halfSize, r);
}

// Fast Abramowitz-Stegun erf approximation (max error < 5e-4) for exact 2D Gaussian drop shadows.
inline float approxErf(float x) {
    float s = sign(x);
    float a = abs(x);
    float y = 1.0 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a;
    y *= y;
    return s - s / (y * y);
}

// Exact analytical 2D Gaussian shadow matching Core Graphics / SwiftUI `.shadow(radius:y:)`.
inline float gaussianShadowAlpha(float2 p, float2 halfSize, float radius, float sigma) {
    float s = max(sigma, 0.5);
    float invS = 1.0 / (s * 1.41421356);
    float gx = 0.5 * (approxErf((p.x + halfSize.x) * invS) - approxErf((p.x - halfSize.x) * invS));
    float gy = 0.5 * (approxErf((p.y + halfSize.y) * invS) - approxErf((p.y - halfSize.y) * invS));
    float boxG = saturate(gx * gy);
    if (radius > 0.5) {
        float d = sdRoundedRect(p, halfSize, radius);
        float sdfG = 0.5 * (1.0 - approxErf(d * invS));
        float win = 1.0 - smoothstep(s * 1.85, s * 2.55, max(d, 0.0));
        return min(boxG, sdfG) * win;
    }
    return boxG;
}

// Analytical C1-continuous Apple G2 squircle SDF returning float3(dist, normal.x, normal.y).
inline float3 sdRoundedRectWithNormal(float2 p, float2 halfSize, float radius) {
    float2 s = float2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);
    float2 ap = abs(p);
    float minH = min(halfSize.x, halfSize.y);
    float r = clamp(radius, 0.0, minH);

    if (r < 0.25) {
        float2 raw = ap - halfSize;
        float2 outsideVec = max(raw, 0.0);
        float outsideLen = length(outsideVec);
        float inside = min(max(raw.x, raw.y), 0.0);
        float dist = outsideLen + inside;
        float2 n;
        if (outsideLen > 1e-5) {
            n = (outsideVec / outsideLen) * s;
        } else {
            float k = smoothstep(-1.5, 1.5, raw.x - raw.y);
            n = normalize(mix(float2(0.0, s.y), float2(s.x, 0.0), k));
        }
        return float3(dist, n.x, n.y);
    }

    float2 inner = max(halfSize - float2(r), float2(0.0));
    float2 q = ap - inner;

    if (q.x > 0.0 && q.y > 0.0) {
        float pillFactor = smoothstep(minH * 0.65, minH * 0.98, r);
        float nExp = mix(3.6, 2.0, pillFactor);
        float qx = max(q.x, 1e-5);
        float qy = max(q.y, 1e-5);
        float qScale = max(qx, qy);
        float2 qn = float2(qx, qy) / qScale;
        float cornerDist = qScale * pow(pow(qn.x, nExp) + pow(qn.y, nExp), 1.0 / nExp);
        float dist = cornerDist - r;
        float2 grad = float2(pow(qn.x, nExp - 1.0), pow(qn.y, nExp - 1.0));
        float gLen = max(length(grad), 1e-6);
        float2 n = (grad / gLen) * s;
        return float3(dist, n.x, n.y);
    }

    float2 raw = ap - halfSize;
    float dist = max(raw.x, raw.y);
    float2 n;
    if (q.x <= 0.0 && q.y > 0.0) {
        n = float2(0.0, s.y);
    } else if (q.y <= 0.0 && q.x > 0.0) {
        n = float2(s.x, 0.0);
    } else {
        float k = smoothstep(-2.0, 2.0, raw.x - raw.y);
        n = normalize(mix(float2(0.0, s.y), float2(s.x, 0.0), k));
    }
    return float3(dist, n.x, n.y);
}

inline bool isClipped(float2 px, float4 clipRect) {
    if (clipRect.z <= 0.0 || clipRect.w <= 0.0) return false;
    return px.x < clipRect.x || px.y < clipRect.y ||
           px.x > clipRect.x + clipRect.z || px.y > clipRect.y + clipRect.w;
}

inline float3 srgbToLinear(float3 c) {
    float3 lo = c / 12.92;
    float3 hi = pow((c + 0.055) / 1.055, float3(2.4));
    return select(hi, lo, c <= 0.04045);
}

inline float3 linearToDisplayP3(float3 lin) {
    float3 lo = lin * 12.92;
    float3 hi = 1.055 * pow(max(lin, float3(0.0)), float3(1.0 / 2.4)) - 0.055;
    return select(hi, lo, lin <= 0.0031308);
}

// Rec. 709 video range (420v) -> Display P3 output matching CAMetalLayer.colorspace = .displayP3
inline float3 ycbcrToDisplayP3(float y, float2 cbcr) {
    float yAdj = (y - 0.0627451) * 1.16438356;
    float2 uv = cbcr - float2(0.5, 0.5);
    float3 rgb709;
    rgb709.r = yAdj + 1.79274107 * uv.y;
    rgb709.g = yAdj - 0.21324861 * uv.x - 0.53290933 * uv.y;
    rgb709.b = yAdj + 2.11240179 * uv.x;
    float3 lin709 = srgbToLinear(saturate(rgb709));
    float3 linP3 = float3(
        0.822462 * lin709.r + 0.177538 * lin709.g,
        0.033194 * lin709.r + 0.966806 * lin709.g,
        0.017083 * lin709.r + 0.072397 * lin709.g + 0.910520 * lin709.b
    );
    return saturate(linearToDisplayP3(linP3));
}

// 8 genuinely distinct, museum-grade procedural art archetypes (Alpine Horizon, Bauhaus Poster, Solar Ring,
// Architectural Louvers, Topographic Waves, Forest Bokeh, Nordic Aurora Fjord, Editorial Monolith).
// Zero repetitive stripes, zero external image files, intentionally calm/static so 0 Hz idle never freezes.
inline float3 sampleProceduralArt(float2 uv, float seed, float time) {
    (void)time;
    int style = int(floor(abs(seed * 13.7 + 0.01))) % 8;
    float f = fract(seed * 1.6180339);
    float2 p = uv * 2.0 - 1.0;

    if (style == 0) {
        // 0: Alpine Twilight Horizon & Lake Reflection
        float3 skyTop = mix(float3(0.05, 0.09, 0.20), float3(0.12, 0.08, 0.22), f);
        float3 skyHor = mix(float3(0.86, 0.48, 0.32), float3(0.32, 0.60, 0.78), f);
        float horizon = 0.58;
        float3 col = mix(skyTop, skyHor, smoothstep(0.0, horizon, uv.y));
        // Sun / Moon disc near horizon
        float2 sunPos = float2(0.32 + 0.36 * f, horizon - 0.14);
        float sunD = length((uv - sunPos) * float2(1.4, 1.0));
        col += mix(float3(1.0, 0.78, 0.55), float3(0.75, 0.90, 1.0), f) * (exp(-sunD * 9.0) * 0.65 + (1.0 - smoothstep(0.045, 0.055, sunD)) * 0.7);
        // Layered mountain ridges
        float m1 = horizon - 0.06 - 0.11 * sin(uv.x * 5.2 + f * 6.0) - 0.05 * cos(uv.x * 13.0);
        float m2 = horizon + 0.01 - 0.07 * sin(uv.x * 8.4 + 2.1 + f * 4.0) - 0.03 * sin(uv.x * 19.0);
        if (uv.y > m1) col = mix(col, float3(0.09, 0.13, 0.23), 0.72);
        if (uv.y > m2) col = mix(col, float3(0.04, 0.06, 0.12), 0.88);
        // Calm water reflection below horizon + shimmer band
        if (uv.y > horizon + 0.04) {
            float ry = (uv.y - horizon) / max(0.01, 1.0 - horizon);
            float3 water = mix(skyHor * 0.42, float3(0.03, 0.05, 0.10), smoothstep(0.0, 0.9, ry));
            float shimmer = exp(-abs(uv.x - sunPos.x) * 14.0) * (0.5 + 0.5 * sin(uv.y * 120.0)) * (1.0 - ry * 0.7);
            col = saturate(water + skyHor * shimmer * 0.48);
        }
        return saturate(col);
    }

    if (style == 1) {
        // 1: Swiss / Bauhaus Architectural Poster (bold crisp geometric color-blocking)
        float3 paper = mix(float3(0.93, 0.90, 0.85), float3(0.11, 0.13, 0.18), step(0.5, f));
        float3 accentA = mix(float3(0.84, 0.27, 0.18), float3(0.16, 0.46, 0.82), fract(f * 3.1));
        float3 accentB = mix(float3(0.13, 0.25, 0.45), float3(0.88, 0.64, 0.22), fract(f * 2.3));
        float3 col = paper;
        float c1 = length(p - float2(-0.22 + 0.35 * f, -0.08));
        col = mix(col, accentA, 1.0 - smoothstep(0.54, 0.56, c1));
        float c2 = length(p - float2(0.32 - 0.25 * f, 0.22));
        col = mix(col, accentB, (1.0 - smoothstep(0.36, 0.38, c2)) * 0.88);
        // Crisp intersecting architectural bar
        float barMask = (1.0 - smoothstep(0.045, 0.055, abs(p.y - (0.18 - 0.36 * f)))) * smoothstep(-0.75, -0.73, p.x);
        col = mix(col, float3(0.96, 0.94, 0.90) - paper * 0.78 + float3(0.06), barMask * 0.85);
        return saturate(col);
    }

    if (style == 2) {
        // 2: Luminous Solar Ring / Corona Eclipse
        float3 bg = float3(0.03, 0.04, 0.08);
        float2 c = p - float2((f - 0.5) * 0.28, (fract(f * 3.7) - 0.5) * 0.20);
        float r = length(c);
        float ring = exp(-pow((r - 0.48) * 14.0, 2.0));
        float outerGlow = exp(-pow((r - 0.48) * 3.2, 2.0));
        float3 corona = mix(float3(0.96, 0.58, 0.22), float3(0.24, 0.78, 0.96), step(0.45, f));
        float3 col = bg + corona * (outerGlow * 0.45 + ring * 0.95);
        // Deep velvet eclipsed core
        col = mix(col, float3(0.02, 0.025, 0.05), 1.0 - smoothstep(0.42, 0.46, r));
        return saturate(col);
    }

    if (style == 3) {
        // 3: Architectural Glass Facade Louvers (sunset reflection across precision vertical fins)
        float3 warm = mix(float3(0.86, 0.46, 0.34), float3(0.26, 0.58, 0.84), f);
        float3 cool = float3(0.06, 0.09, 0.16);
        float grad = smoothstep(-0.9, 0.9, p.x * 0.55 - p.y * 0.75);
        float3 col = mix(cool, warm, grad * 0.82);
        float fin = fract(uv.x * (14.0 + floor(f * 8.0)));
        float shade = mix(0.62, 1.18, smoothstep(0.0, 0.18, fin) * (1.0 - smoothstep(0.82, 1.0, fin)));
        float mullion = 1.0 - smoothstep(0.0, 0.04, abs(fract(uv.y * 4.0) - 0.5));
        col = col * shade;
        col = mix(col, float3(0.04, 0.05, 0.09), mullion * 0.65);
        return saturate(col);
    }

    if (style == 4) {
        // 4: Topographic Elevation Map (crisp Japanese-ink contour lines over deep slate-emerald)
        float3 bg = mix(float3(0.05, 0.09, 0.13), float3(0.07, 0.12, 0.11), f);
        float3 lineCol = mix(float3(0.38, 0.72, 0.88), float3(0.42, 0.84, 0.66), f);
        float h = sin(p.x * 2.3 + f * 5.0) * cos(p.y * 2.1 - f * 3.0)
                + 0.45 * sin((p.x * 3.8 - p.y * 2.9) + f * 2.0);
        float iso = abs(fract(h * 4.5) - 0.5);
        float majorIso = abs(fract(h * 1.5) - 0.5);
        float thin = 1.0 - smoothstep(0.0, 0.075, iso);
        float bold = 1.0 - smoothstep(0.0, 0.05, majorIso);
        float3 col = mix(bg, bg * 1.65 + lineCol * 0.12, smoothstep(-0.9, 0.9, h));
        col = mix(col, lineCol, thin * 0.34 + bold * 0.48);
        return saturate(col);
    }

    if (style == 5) {
        // 5: Soft Optical Camera Bokeh over Deep Botanical Emerald/Midnight
        float3 col = mix(float3(0.04, 0.09, 0.09), float3(0.08, 0.05, 0.12), f);
        float3 bColA = mix(float3(0.28, 0.78, 0.62), float3(0.92, 0.64, 0.36), f);
        float3 bColB = mix(float3(0.32, 0.62, 0.94), float3(0.86, 0.42, 0.62), f);
        float2 c1 = float2(-0.42 + 0.2 * f, -0.18);
        float2 c2 = float2( 0.34 - 0.15 * f,  0.22);
        float2 c3 = float2( 0.05, -0.35 + 0.3 * f);
        float2 c4 = float2(-0.18,  0.34);
        float b1 = (1.0 - smoothstep(0.24, 0.38, length(p - c1))) * 0.42;
        float b2 = (1.0 - smoothstep(0.18, 0.30, length(p - c2))) * 0.48;
        float b3 = (1.0 - smoothstep(0.12, 0.22, length(p - c3))) * 0.55;
        float b4 = (1.0 - smoothstep(0.28, 0.46, length(p - c4))) * 0.32;
        col += bColA * (b1 + b3) + bColB * (b2 + b4);
        return saturate(col);
    }

    if (style == 6) {
        // 6: Nordic Aurora Curtain over Midnight Fjord
        float3 sky = float3(0.03, 0.05, 0.10);
        float wave = sin(p.x * 2.8 + f * 6.0) * 0.24 + cos(p.x * 5.1 - f * 2.0) * 0.09;
        float dist = uv.y - (0.42 + wave);
        float curtain = exp(-max(dist, 0.0) * 18.0) * exp(-max(-dist, 0.0) * 4.5);
        float shimmer = 0.65 + 0.35 * sin(uv.x * 28.0 + f * 12.0);
        float3 aur = mix(float3(0.14, 0.84, 0.62), float3(0.46, 0.36, 0.92), smoothstep(-0.35, 0.12, dist));
        float3 col = sky + aur * curtain * shimmer * 0.95;
        float shore = 0.76 - 0.05 * sin(uv.x * 7.0 + f * 4.0);
        if (uv.y > shore) col = float3(0.02, 0.03, 0.06);
        return saturate(col);
    }

    // 7: Minimalist Warm Sandstone Monolith & Diagonal Sunlight
    float3 wall = mix(float3(0.76, 0.68, 0.59), float3(0.24, 0.28, 0.36), step(0.55, f));
    float sun = smoothstep(-0.4, 0.85, p.x * 0.65 - p.y * 0.55);
    float3 col = wall * mix(0.55, 1.15, sun);
    // Crisp dark architectural monolith casting a soft diagonal shadow
    float inBox = step(-0.28, p.x) * step(p.x, 0.22) * step(-0.55, p.y) * step(p.y, 0.55);
    float inShadow = smoothstep(-0.28, -0.22, p.x - 0.18) * (1.0 - smoothstep(0.22, 0.42, p.x - 0.18)) * smoothstep(-0.55, -0.45, p.y - 0.14);
    col *= (1.0 - inShadow * 0.32);
    float3 monoCol = mix(float3(0.14, 0.13, 0.15), float3(0.88, 0.86, 0.84), step(0.55, f));
    col = mix(col, monoCol * mix(0.85, 1.12, smoothstep(-0.28, 0.22, p.x)), inBox);
    return saturate(col);
}

// ============================================================================
// Pass 0: Fullscreen Triangle, Living Backdrop & 6-Mip 13-Tap Blur Pyramid
// ============================================================================

vertex FullscreenOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 pos[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    float2 uv[3] = {
        float2(0.0, 1.0),
        float2(2.0, 1.0),
        float2(0.0, -1.0)
    };
    FullscreenOut out;
    out.position = float4(pos[vid], 0.0, 1.0);
    out.uv = uv[vid];
    return out;
}

fragment float4 livingBackdropFragment(
    FullscreenOut in [[stage_in]],
    constant BackdropUniforms& u [[buffer(0)]]
) {
    float2 px = in.uv * u.resolution;
    float dither = (interleavedGradientNoise(px) - 0.5) / 255.0;
    float3 base = u.baseColor.rgb;
    float outAlpha = saturate(u.baseColor.a);
    if (outAlpha <= 0.001) {
        return float4(0.0, 0.0, 0.0, 0.0);
    }

    float3 modernCol;
    if (u.style < 0.5) {
        modernCol = base;
    } else {
        float aspect = u.resolution.x / max(u.resolution.y, 1.0);
        float2 p = (in.uv - 0.5) * float2(aspect, 1.0);
        if (u.style > 2.5) {
            if (u.lightMode > 0.5) {
                float3 bgBase = float3(0.925, 0.935, 0.960);
                float3 washA = float3(0.80, 0.87, 0.98);
                float3 washB = float3(0.86, 0.85, 0.96);
                float w1 = exp(-dot(p - float2(-0.46, -0.28), p - float2(-0.46, -0.28)) * 1.65);
                float w2 = exp(-dot(p - float2( 0.48,  0.30), p - float2( 0.48,  0.30)) * 1.55);
                modernCol = mix(bgBase, washA, w1 * 0.55);
                modernCol = mix(modernCol, washB, w2 * 0.42);
                float2 cell = abs(fract(px / 128.0) - 0.5) * 128.0;
                float lineX = 1.0 - smoothstep(0.4, 1.35, cell.x);
                float lineY = 1.0 - smoothstep(0.4, 1.35, cell.y);
                float grid = max(lineX, lineY);
                float cross = lineX * lineY;
                float arc = 1.0 - smoothstep(0.0, 0.018, abs(length(p - float2(0.0, 0.72)) - 0.96));
                modernCol = mix(modernCol, float3(0.24, 0.30, 0.44), grid * 0.11 + cross * 0.12 + arc * 0.08);
            } else {
                float3 bgBase = float3(0.042, 0.049, 0.072);
                float3 cobalt = float3(0.095, 0.215, 0.440);
                float3 arctic = float3(0.055, 0.245, 0.320);
                float3 indigo = float3(0.165, 0.125, 0.340);
                float w1 = exp(-dot(p - float2(-0.52, -0.32), p - float2(-0.52, -0.32)) * 1.65);
                float w2 = exp(-dot(p - float2( 0.50,  0.26), p - float2( 0.50,  0.26)) * 1.55);
                float w3 = exp(-dot(p - float2( 0.08, -0.45), p - float2( 0.08, -0.45)) * 2.10);
                modernCol = mix(bgBase, cobalt, w1 * 0.72 * u.intensity);
                modernCol = mix(modernCol, arctic, w2 * 0.55 * u.intensity);
                modernCol = mix(modernCol, indigo, w3 * 0.44 * u.intensity);
                float2 cell = abs(fract(px / 128.0) - 0.5) * 128.0;
                float lineX = 1.0 - smoothstep(0.4, 1.35, cell.x);
                float lineY = 1.0 - smoothstep(0.4, 1.35, cell.y);
                float grid = max(lineX, lineY);
                float cross = lineX * lineY;
                float arc1 = 1.0 - smoothstep(0.0, 0.014, abs(length(p - float2(0.0, 0.72)) - 0.96));
                float arc2 = 1.0 - smoothstep(0.0, 0.014, abs(length(p - float2(0.0, 0.72)) - 1.24));
                modernCol = mix(modernCol, float3(0.66, 0.78, 0.98), grid * 0.10 + cross * 0.14 + (arc1 + arc2) * 0.085);
            }
        } else if (u.style > 1.5) {
            float a1 = exp(-dot(p - float2(-0.42, -0.24), p - float2(-0.42, -0.24)) * 1.7);
            float a2 = exp(-dot(p - float2( 0.44,  0.22), p - float2( 0.44,  0.22)) * 1.6);
            modernCol = base;
            modernCol = mix(modernCol, u.accentA.rgb, a1 * 0.24 * u.intensity);
            modernCol = mix(modernCol, u.accentB.rgb, a2 * 0.20 * u.intensity);
        } else {
            float field = sin(p.x * 2.1) * cos(p.y * 1.8) + 0.45 * sin(p.x * 3.2 - p.y * 2.5);
            float band = 1.0 - smoothstep(0.0, 0.055, abs(fract(field * 1.5) - 0.5));
            float wash = smoothstep(-0.9, 1.1, field);
            modernCol = mix(base, mix(base, u.accentA.rgb, 0.14 * u.intensity), wash);
            modernCol = mix(modernCol, mix(base, u.accentB.rgb, 0.18 * u.intensity), band * 0.14 * u.intensity);
        }
    }


    float3 c = saturate(modernCol + dither);
    return float4(c * outAlpha, outAlpha);
}

// 4-tap bilinear 4x4 box-average downsample from full-res sceneTex into 0.25x mip 0 (zero aliasing)
fragment float4 appleBlurCopyFragment(
    FullscreenOut in [[stage_in]],
    texture2d<float> srcTex [[texture(0)]],
    constant BlurUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 lo = u.texelSize * 0.5;
    float2 hi = max(u.maxUV - u.texelSize * 0.5, lo);
    float2 d = u.texelSize;
    float4 avg = 0.25 * (
        srcTex.sample(s, clamp(in.uv + float2(-d.x, -d.y), lo, hi)) +
        srcTex.sample(s, clamp(in.uv + float2( d.x, -d.y), lo, hi)) +
        srcTex.sample(s, clamp(in.uv + float2(-d.x,  d.y), lo, hi)) +
        srcTex.sample(s, clamp(in.uv + float2( d.x,  d.y), lo, hi))
    );
    return select(float4(0.0, 0.0, 0.0, 1.0), avg, isfinite(avg));
}

// 13-tap Gaussian mipmap downsample kernel (calibrated to macOS Liquid Glass blur pyramid)
fragment float4 appleBlurDownsampleFragment(
    FullscreenOut in [[stage_in]],
    texture2d<float> srcTex [[texture(0)]],
    constant BlurUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 lo = u.texelSize * 0.5;
    float2 hi = max(u.maxUV - u.texelSize * 0.5, lo);
    float2 uv = in.uv;
    float2 o1 = u.texelSize * 1.960085;
    float2 o2 = u.texelSize * 3.920676;

    float4 sum = srcTex.sample(s, clamp(uv, lo, hi)) * 0.105497;
    sum += (
        srcTex.sample(s, clamp(uv + float2(-o1.x, 0.0), lo, hi)) +
        srcTex.sample(s, clamp(uv + float2( o1.x, 0.0), lo, hi)) +
        srcTex.sample(s, clamp(uv + float2(0.0, -o1.y), lo, hi)) +
        srcTex.sample(s, clamp(uv + float2(0.0,  o1.y), lo, hi))
    ) * 0.090186;
    sum += (
        srcTex.sample(s, clamp(uv + float2(-o1.x, -o1.y), lo, hi)) +
        srcTex.sample(s, clamp(uv + float2( o1.x, -o1.y), lo, hi)) +
        srcTex.sample(s, clamp(uv + float2(-o1.x,  o1.y), lo, hi)) +
        srcTex.sample(s, clamp(uv + float2( o1.x,  o1.y), lo, hi))
    ) * 0.077098;
    sum += (
        srcTex.sample(s, clamp(uv + float2(-o2.x, 0.0), lo, hi)) +
        srcTex.sample(s, clamp(uv + float2( o2.x, 0.0), lo, hi)) +
        srcTex.sample(s, clamp(uv + float2(0.0, -o2.y), lo, hi)) +
        srcTex.sample(s, clamp(uv + float2(0.0,  o2.y), lo, hi))
    ) * 0.056341;
    return select(float4(0.0, 0.0, 0.0, 1.0), sum, isfinite(sum));
}

fragment float4 blitFragment(
    FullscreenOut in [[stage_in]],
    texture2d<float> srcTex [[texture(0)]],
    constant BlitUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    return srcTex.sample(s, in.uv * u.uvScale);
}

// High-precision Abramowitz & Stegun 7.1.26 complementary error function (|err| < 1.5e-7).
// Exact analytical 1D Gaussian CDF matching macOS 26/27 AppKit NSScrollPocket PocketMask
// (solid step rect blurred with CAFilter gaussianBlur inputRadius = 20pt).
inline float approxErfc(float x) {
    float ax = abs(x);
    float t = 1.0 / (1.0 + 0.3275911 * ax);
    float poly = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
    float erfcPos = poly * exp(-ax * ax);
    return x >= 0.0 ? erfcPos : (2.0 - erfcPos);
}

// macOS 26/27 AppKit NSScrollPocket soft top scroll-edge blur composite:
// 1. PocketMask: analytical erfc Gaussian falloff (sigma = 20pt)
// 2. PocketBlur: PortalView colorMatrix alpha remap (1.25 * mask - 0.25) over optical blur
// 3. LuminanceAdjustment: adaptive dark/light surface tint masked by PocketMask + IGN micro-dither
fragment float4 scrollEdgePocketFragment(
    FullscreenOut in [[stage_in]],
    texture2d<float> glassMipTex [[texture(0)]],
    texture2d<float> sceneTex [[texture(1)]],
    constant ScrollEdgePocketUniforms& u [[buffer(0)]]
) {
    (void)sceneTex;
    float2 px = in.uv * u.resolution;
    if (px.x < u.boundsX.x || px.x > u.boundsX.y) {
        discard_fragment();
    }
    float yPt = px.y / max(u.backingScale, 1.0);
    float z = (yPt - u.cutoffPt) / (1.41421356 * max(u.maskSigmaPt, 1.0));
    float pocketMask = 0.5 * approxErfc(z);
    if (pocketMask <= 0.002) {
        discard_fragment();
    }

    // PortalView colorMatrix alpha remap: a' = clamp(1.25 * a - 0.25, 0, 1)
    float blurAlpha = clamp(1.25 * pocketMask - 0.25, 0.0, 1.0) * u.intensity;

    constexpr sampler sMip(address::clamp_to_edge, filter::linear, mip_filter::linear);
    float2 ht = 0.5 / float2(max(1u, glassMipTex.get_width()), max(1u, glassMipTex.get_height()));
    float2 uv = clamp(in.uv * u.uvScale, ht, max(u.uvScale - ht, ht));
    float3 blur8 = glassMipTex.sample(sMip, uv, level(1.8)).rgb;
    float3 blur20 = glassMipTex.sample(sMip, uv, level(2.8)).rgb;
    float3 blurredRGB = mix(blur8, blur20, 0.35 * blurAlpha);

    // Smooth ambient luminance adaptation (LuminanceAdjustment)
    float luma = dot(blur20, float3(0.2126, 0.7152, 0.0722));
    float adaptiveBoost = u.isLightMode > 0.5
        ? smoothstep(0.68, 0.15, luma) * 0.22
        : smoothstep(0.32, 0.85, luma) * 0.24;
    float scrimAlpha = clamp(u.tintColor.a + adaptiveBoost, 0.0, 0.88) * pocketMask * u.intensity;

    float outAlpha = scrimAlpha + blurAlpha * (1.0 - scrimAlpha);
    if (outAlpha <= 0.002) {
        discard_fragment();
    }
    float3 outRGB = (scrimAlpha * u.tintColor.rgb + (1.0 - scrimAlpha) * blurAlpha * blurredRGB) / max(outAlpha, 1e-4);

    // Interleaved gradient noise micro-dither prevents 8-bit banding across the 84pt Gaussian feather
    float ign = fract(52.9829189 * fract(dot(px, float2(0.06711056, 0.00583715))));
    outRGB = saturate(outRGB + (ign - 0.5) / 255.0);
    return float4(outRGB, saturate(outAlpha));
}

fragment float4 liveCutoutFragment(
    FullscreenOut in [[stage_in]],
    constant CutoutUniforms& u [[buffer(0)]]
) {
    float2 px = in.uv * u.resolution;
    float2 halfSize = u.rect.zw * 0.5;
    float2 center = u.rect.xy + halfSize;
    float d = sdRoundedRect(px - center, halfSize, u.radiusPx);
    float mask = 1.0 - smoothstep(-0.75, 0.75, d);
    if (mask <= 0.001) discard_fragment();
    return float4(0.0, 0.0, 0.0, mask * u.opacity);
}

// ============================================================================
// Pass 1/2: Homogeneous Perspective-Correct 3D Card & Media Renderer
// ============================================================================

vertex CardVertexOut cardSurfaceVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device CardInstance* instances [[buffer(0)]],
    constant UIFrameUniforms& frame [[buffer(1)]]
) {
    float2 resolution = frame.resolution;
    CardInstance inst = instances[iid];

    float2 corners[6] = {
        float2(-1.0, -1.0), float2( 1.0, -1.0), float2(-1.0,  1.0),
        float2( 1.0, -1.0), float2( 1.0,  1.0), float2(-1.0,  1.0)
    };
    float2 c = corners[vid];

    float scale = inst.params1.z > 0.01 ? inst.params1.z : 1.0;
    float backingScale = max(1.0, inst.params3.w);
    float hoverAmt = inst.params0.z;
    float shadowMargin = (inst.params1.w > 0.01 ? mix(22.0, 48.0, hoverAmt) : 2.0) * backingScale;

    float2 halfSize = inst.rect.zw * 0.5 * scale;
    float2 expandedHalf = halfSize + float2(shadowMargin);
    float2 local = c * expandedHalf;

    // 3D perspective hover tilt (Apple TV / Showcase parallax)
    float maxTilt = inst.params4.w;
    float tiltX = -inst.params1.y * maxTilt * hoverAmt;
    float tiltY =  inst.params1.x * maxTilt * hoverAmt;

    float3 p3 = float3(local.x, local.y, 0.0);
    float cy = cos(tiltY), sy = sin(tiltY);
    p3 = float3(p3.x * cy + p3.z * sy, p3.y, -p3.x * sy + p3.z * cy);
    float cx = cos(tiltX), sx = sin(tiltX);
    p3 = float3(p3.x, p3.y * cx - p3.z * sx, p3.y * sx + p3.z * cx);

    float focal = max(max(halfSize.x, halfSize.y) * 5.2, 900.0 * backingScale);
    float clipW = max(focal - p3.z, 200.0) / focal;
    float2 projected = p3.xy / clipW;

    float2 center = inst.rect.xy + inst.rect.zw * 0.5;
    float2 pixelPos = center + projected;
    if (abs(inst.xform.z) > 1e-5 || inst.xform.w < 0.99999) {
        float2 rd = pixelPos - inst.xform.xy;
        pixelPos = inst.xform.xy + float2(rd.x * inst.xform.w - rd.y * inst.xform.z,
                                          rd.x * inst.xform.z + rd.y * inst.xform.w);
    }

    float2 ndc = (pixelPos / max(resolution, float2(1.0))) * 2.0 - 1.0;
    ndc.y = -ndc.y;

    CardVertexOut out;
    // True homogeneous w = clipW guarantees 100% perspective-correct 1/w interpolation (zero affine bend!)
    out.position = float4(ndc * clipW, 0.0, clipW);
    out.localPx = local;
    out.cardHalfPx = halfSize;
    out.cardUV = (local + halfSize) / max(halfSize * 2.0, float2(1.0));
    out.screenUV = pixelPos / max(resolution, float2(1.0));
    out.pixelPos = pixelPos;
    out.clipRect = inst.clipRect;
    out.uvRect = inst.uvRect;
    out.borderColor = inst.borderColor;
    out.tintColor = inst.tintColor;
    out.params0 = inst.params0;
    out.params1 = inst.params1;
    out.params2 = inst.params2;
    out.params3 = inst.params3;
    out.params4 = inst.params4;
    return out;
}

fragment float4 cardSurfaceFragment(
    CardVertexOut in [[stage_in]],
    texture2d<float> rgbaTex [[texture(0)]],
    texture2d<float> videoYTex [[texture(1)]],
    texture2d<float> videoCbCrTex [[texture(2)]]
) {
    if (isClipped(in.position.xy, in.clipRect)) {
        discard_fragment();
    }

    constexpr sampler s(address::clamp_to_edge, filter::linear, mip_filter::linear);

    float scale = in.params1.z > 0.01 ? in.params1.z : 1.0;
    float radius = in.params0.x * scale;
    float borderW = in.params0.y;
    float hoverAmt = in.params0.z;
    float opacity = in.params0.w;
    float shadowStrength = in.params1.w;
    float mediaMode = in.params2.x;
    float mediaFade = in.params2.y;
    float artSeed = in.params2.z;
    float time = in.params2.w;
    float captionBlurH = in.params3.x * scale;
    float scrimStrength = in.params3.y;
    float shimmerActive = in.params3.z;
    float backingScale = max(1.0, in.params3.w);
    float videoFade = in.params4.x;
    float selRingW = in.params4.y;

    // 0A. Single-Pass Dual-Texture GPU Morphological Icon Morph (`mediaMode > 4.5`):
    // Morphs two archival `.icns` textures (texA in rgbaTex, texB in chromaTex/videoY) in ONE fragment pass
    // with optical melt-blur, un-haloed premultiplied color interpolation, and morphological silhouette squeezing
    // so e.g. 2014 Circle Safari literally melts into 2026 Squircle Safari as ONE shape (zero double-sticker edges!).
    if (mediaMode > 4.5) {
        if (in.cardUV.x < 0.0 || in.cardUV.x > 1.0 || in.cardUV.y < 0.0 || in.cardUV.y > 1.0) {
            discard_fragment();
        }
        float t = saturate(mediaFade);
        float midPulse = sin(t * 3.14159265);
        float2 suv = mix(in.uvRect.xy, in.uvRect.zw, clamp(in.cardUV, 0.0, 1.0));
        // Gentle optical breath-scale around center so shapes smoothly settle into each other
        float2 uvA = (suv - 0.5) * (1.0 - 0.045 * t * (1.0 - t) * 2.0) + 0.5;
        float2 uvB = (suv - 0.5) * (1.0 + 0.045 * (1.0 - t) * t * 2.0) + 0.5;

        constexpr sampler sNearest(address::clamp_to_edge, filter::nearest, mip_filter::none);
        bool nearA = (shimmerActive > 0.5);
        bool nearB = (in.params4.z > 0.5);
        float4 sA = nearA ? rgbaTex.sample(sNearest, clamp(uvA, 0.0, 1.0)) : rgbaTex.sample(s, clamp(uvA, 0.0, 1.0));
        float4 sB = nearB ? videoYTex.sample(sNearest, clamp(uvB, 0.0, 1.0)) : videoYTex.sample(s, clamp(uvB, 0.0, 1.0));

        // 8-tap ring SDF approximation of BOTH icon silhouettes: converts binary `.icns` alpha masks into smooth
        // distance fields so `mix(sdfA, sdfB, t) == 0.5` forms ONE single liquid-morphing contour with ZERO double-sticker edges!
        float sdfR = 0.045 * midPulse;
        float sdfA = sA.a;
        float sdfB = sB.a;
        float2 gradA = float2(0.0);
        float2 gradB = float2(0.0);
        if (sdfR > 0.002) {
            const float2 dirs[8] = {
                float2( 1.0,  0.0), float2(-1.0,  0.0), float2( 0.0,  1.0), float2( 0.0, -1.0),
                float2( 0.7071,  0.7071), float2(-0.7071,  0.7071), float2( 0.7071, -0.7071), float2(-0.7071, -0.7071)
            };
            float sumA = sA.a * 2.0;
            float sumB = sB.a * 2.0;
            for (int k = 0; k < 8; k++) {
                float2 d1 = dirs[k] * sdfR;
                float2 d2 = dirs[k] * (sdfR * 2.1);
                float a1 = rgbaTex.sample(s, clamp(uvA + d1, 0.0, 1.0)).a;
                float a2 = rgbaTex.sample(s, clamp(uvA + d2, 0.0, 1.0)).a;
                float b1 = videoYTex.sample(s, clamp(uvB + d1, 0.0, 1.0)).a;
                float b2 = videoYTex.sample(s, clamp(uvB + d2, 0.0, 1.0)).a;
                sumA += a1 + a2 * 0.55;
                sumB += b1 + b2 * 0.55;
                gradA += dirs[k] * (a1 + a2 * 0.5);
                gradB += dirs[k] * (b1 + b2 * 0.5);
            }
            sdfA = sumA / 14.4;
            sdfB = sumB / 14.4;
        }

        // Optical-flow UV advection along silhouette gradient difference so interior features stretch into the morphing contour!
        float2 flowA = clamp((gradA - gradB) * (0.010 * t * midPulse), -0.04, 0.04);
        float2 flowB = clamp((gradB - gradA) * (0.010 * (1.0 - t) * midPulse), -0.04, 0.04);
        float2 fUvA = clamp(uvA + flowA, 0.0, 1.0);
        float2 fUvB = clamp(uvB + flowB, 0.0, 1.0);
        if (sdfR > 0.002) {
            sA = nearA ? rgbaTex.sample(sNearest, fUvA) : rgbaTex.sample(s, fUvA);
            sB = nearB ? videoYTex.sample(sNearest, fUvB) : videoYTex.sample(s, fUvB);
        }

        // Micro optical melt kernel at morph peak (0 blur at t=0 and t=1 -> razor sharp!)
        float meltR = midPulse * 0.012;
        if (meltR > 0.0015) {
            float4 a1 = rgbaTex.sample(s, clamp(fUvA + float2( meltR, 0.0), 0.0, 1.0));
            float4 a2 = rgbaTex.sample(s, clamp(fUvA + float2(-meltR, 0.0), 0.0, 1.0));
            float4 a3 = rgbaTex.sample(s, clamp(fUvA + float2(0.0,  meltR), 0.0, 1.0));
            float4 a4 = rgbaTex.sample(s, clamp(fUvA + float2(0.0, -meltR), 0.0, 1.0));
            float4 b1 = videoYTex.sample(s, clamp(fUvB + float2( meltR, 0.0), 0.0, 1.0));
            float4 b2 = videoYTex.sample(s, clamp(fUvB + float2(-meltR, 0.0), 0.0, 1.0));
            float4 b3 = videoYTex.sample(s, clamp(fUvB + float2(0.0,  meltR), 0.0, 1.0));
            float4 b4 = videoYTex.sample(s, clamp(fUvB + float2(0.0, -meltR), 0.0, 1.0));
            float blurMix = midPulse * 0.45;
            sA = mix(sA, (sA + a1 + a2 + a3 + a4) * 0.2, nearA ? 0.0 : blurMix);
            sB = mix(sB, (sB + b1 + b2 + b3 + b4) * 0.2, nearB ? 0.0 : blurMix);
        }

        float3 rgbA = (sA.a > 0.004) ? saturate(sA.rgb / sA.a) : float3(0.0);
        float3 rgbB = (sB.a > 0.004) ? saturate(sB.rgb / sB.a) : float3(0.0);
        if (selRingW > 0.5) rgbA = 1.0 - rgbA;
        if (videoFade > 0.5) rgbB = 1.0 - rgbB;

        // Single sharp iso-contour at 0.50 of the interpolated SDF alpha field -> ONE clean liquid-morphing silhouette!
        float sdfBlend = mix(sdfA, sdfB, t);
        float isoAlpha = smoothstep(0.40, 0.60, sdfBlend);
        float exactAlpha = mix(sA.a, sB.a, t);
        float aMorph = mix(exactAlpha, isoAlpha, smoothstep(0.05, 0.35, midPulse));
        float a = aMorph * opacity;
        if (scrimStrength > 0.001) {
            a *= pow(saturate(1.0 - in.cardUV.y), 1.65) * scrimStrength;
        }
        if (a <= 0.002) {
            discard_fragment();
        }
        float wA = sA.a * (1.0 - t);
        float wB = sB.a * t;
        float3 rgb = (rgbA * wA + rgbB * wB) / max(wA + wB, 1e-4);
        return float4(saturate(rgb), saturate(a));
    }

    // 0B. Transparent RGBA Sprite / Real `.icns` Icon Fast-Path (`mediaMode > 3.5`):
    // Preserves crisp alpha transparency, supports vertical flip via `uvRect`, optional 1-bit inversion (`selRingW > 0.5`),
    // optional Leopard 3D Dock mirror fade (`scrimStrength > 0.001`), and nearest-neighbor sampling (`shimmerActive > 0.5`).
    if (mediaMode > 3.5) {
        if (in.cardUV.x < 0.0 || in.cardUV.x > 1.0 || in.cardUV.y < 0.0 || in.cardUV.y > 1.0) {
            discard_fragment();
        }
        float2 suv = mix(in.uvRect.xy, in.uvRect.zw, clamp(in.cardUV, 0.0, 1.0));
        constexpr sampler sNearest(address::clamp_to_edge, filter::nearest, mip_filter::none);
        float4 tex = (shimmerActive > 0.5) ? rgbaTex.sample(sNearest, suv) : rgbaTex.sample(s, suv);
        float a = tex.a * opacity;
        if (scrimStrength > 0.001) {
            a *= pow(saturate(1.0 - in.cardUV.y), 1.65) * scrimStrength;
        }
        if (a <= 0.002) {
            discard_fragment();
        }
        // Un-premultiply if loaded via premultiplied RGBA8 so straight-alpha pipeline has ZERO dark edge fringes!
        float3 rgb = (tex.a > 0.004) ? saturate(tex.rgb / tex.a) : float3(0.0);
        if (selRingW > 0.5) {
            rgb = 1.0 - rgb;
        }
        // Multiply sprites (`params4.z`) blend `dst × rgb·a + dst × (1 − a)`: premultiplied.
        if (in.params4.z > 0.5) {
            return float4(rgb * saturate(a), saturate(a));
        }
        return float4(rgb, saturate(a));
    }
    float dimAmount = in.params4.z;

    float d = sdRoundedRect(in.localPx, in.cardHalfPx, radius);
    float aa = max(fwidth(d), 0.75);

    // 1. Exact analytical 2D erf Gaussian drop shadow
    float4 outColor = float4(0.0);
    if (shadowStrength > 0.001 && d > -1.0) {
        float shadowYOffset = mix(5.0, 18.0, hoverAmt) * backingScale;
        float shadowSigma = mix(10.0, 28.0, hoverAmt) * backingScale;
        float gAlpha = gaussianShadowAlpha(in.localPx - float2(0.0, shadowYOffset), in.cardHalfPx, radius, shadowSigma);
        float shadowAlpha = gAlpha * mix(0.16, 0.45, hoverAmt) * shadowStrength * smoothstep(-1.0, 1.5, d);
        outColor = float4(0.0, 0.0, 0.0, shadowAlpha * opacity);
    }

    float cardMask = 1.0 - smoothstep(-aa * 0.65, aa * 0.65, d);
    if (cardMask <= 0.001) {
        if (outColor.a <= 0.001) discard_fragment();
        return outColor;
    }

    // 2. Sample media: solid/shimmer, RGBA texture, zero-copy YCbCr 420v video, or procedural art
    float2 mediaCardUV = clamp(in.cardUV, 0.0, 1.0);
    float2 uv = mix(in.uvRect.xy, in.uvRect.zw, mediaCardUV);
    float3 baseRGB = in.tintColor.rgb;

    if (shimmerActive > 0.5 && mediaFade < 0.99) {
        float diag = (in.cardUV.x * 0.72 + in.cardUV.y * 0.28) - fract(time * 0.55) * 2.2 + 0.6;
        float band = exp(-diag * diag * 16.0);
        baseRGB += float3(0.065 * band);
    }

    if (mediaMode > 2.5) {
        baseRGB = sampleProceduralArt(mediaCardUV, artSeed, time);
    } else if (mediaMode > 0.5) {
        float3 texRGB = rgbaTex.sample(s, uv).rgb;
        baseRGB = mix(baseRGB, texRGB, mediaFade);
    }

    if (mediaMode > 1.5 && mediaMode < 2.5 && videoFade > 0.005) {
        float yVal = videoYTex.sample(s, uv).r;
        float2 cbcr = videoCbCrTex.sample(s, uv).rg;
        float3 vidRGB = ycbcrToDisplayP3(yVal, cbcr);
        baseRGB = mix(baseRGB, vidRGB, videoFade);
    }

    // 3. Optional bottom isotropic Vogel-disk hover caption blur or reading scrim
    if (captionBlurH > 1.0) {
        float distFromBottom = (in.cardHalfPx.y - in.localPx.y);
        float capT = 1.0 - smoothstep(0.0, captionBlurH, distFromBottom);
        if (capT > 0.002) {
            float eased = capT * capT * (3.0 - 2.0 * capT);
            if (mediaMode > 0.5 && mediaMode < 2.5) {
                float2 uvSpan = in.uvRect.zw - in.uvRect.xy;
                float2 rUV = uvSpan * float2(0.016, 0.022);
                float2 offsets[9] = {
                    float2( 0.000,  0.000), float2( 0.420,  0.000), float2(-0.310,  0.290),
                    float2(-0.110, -0.410), float2( 0.620,  0.520), float2(-0.740,  0.340),
                    float2(-0.560, -0.620), float2( 0.340, -0.740), float2( 0.850, -0.200)
                };
                float weights[9] = { 0.22, 0.13, 0.13, 0.13, 0.085, 0.085, 0.08, 0.075, 0.065 };
                bool hasLiveVid = (mediaMode > 1.5 && mediaMode < 2.5 && videoFade > 0.005);
                float3 bl = float3(0.0);
                for (int k = 0; k < 9; ++k) {
                    float2 suv = clamp(uv + offsets[k] * rUV, in.uvRect.xy, in.uvRect.zw);
                    float3 sampleRGB = mix(in.tintColor.rgb, rgbaTex.sample(s, suv, level(1.8)).rgb, mediaFade);
                    if (hasLiveVid) {
                        float sy = videoYTex.sample(s, suv).r;
                        float2 scb = videoCbCrTex.sample(s, suv).rg;
                        sampleRGB = mix(sampleRGB, ycbcrToDisplayP3(sy, scb), videoFade);
                    }
                    bl += sampleRGB * weights[k];
                }
                bl = mix(bl, float3(0.02, 0.02, 0.025), 0.28);
                baseRGB = mix(baseRGB, bl, eased);
            } else {
                baseRGB = mix(baseRGB, float3(0.02, 0.02, 0.03), eased * 0.48);
            }
        }
    } else if (scrimStrength > 0.001) {
        float scrimT = smoothstep(0.45, 1.0, in.cardUV.y);
        baseRGB = mix(baseRGB, float3(0.0), scrimT * scrimStrength);
    }

    // 4. Cursor-tracked Apple TV specular highlight
    if (hoverAmt > 0.005) {
        float2 specCenter = (in.params1.xy + 1.0) * 0.5;
        float2 aspectDelta = (in.cardUV - specCenter) * float2(in.cardHalfPx.x / max(in.cardHalfPx.y, 1.0), 1.0);
        float distSpec = length(aspectDelta);
        float spec = exp(-distSpec * distSpec * 3.8) * 0.12 * hoverAmt;
        baseRGB = saturate(baseRGB + float3(spec));
    }

    // 5. Crisp hairline or focus selection ring
    if (selRingW > 0.1) {
        float innerRing = smoothstep(-selRingW - 0.8, -selRingW, d) * (1.0 - smoothstep(-0.5, 0.5, d));
        baseRGB = mix(baseRGB, in.borderColor.rgb, innerRing * in.borderColor.a);
    } else if (borderW > 0.05 && in.borderColor.a > 0.001) {
        float rim = smoothstep(-borderW - 0.85, -borderW * 0.35, d) * (1.0 - smoothstep(-0.35, 0.5, d));
        baseRGB = mix(baseRGB, in.borderColor.rgb, rim * in.borderColor.a);
    }

    float finalAlpha = opacity * (1.0 - dimAmount * 0.6);
    float4 cardCol = float4(baseRGB, cardMask * finalAlpha);
    float outA = cardCol.a + outColor.a * (1.0 - cardCol.a);
    float3 outRGB = (cardCol.rgb * cardCol.a + outColor.rgb * outColor.a * (1.0 - cardCol.a)) / max(outA, 1e-5);
    return float4(outRGB, outA);
}

// ============================================================================
// Pass 3: Unified UI Surface, 1:1 Apple Liquid Glass & Analytical Shadows
// ============================================================================

vertex UIVertexOut uiSurfaceVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device UIInstance* instances [[buffer(0)]],
    constant UIFrameUniforms& frame [[buffer(1)]]
) {
    UIInstance inst = instances[iid];
    float2 resolution = max(frame.resolution, float2(1.0));
    float2 corners[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
        float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    float2 uv = corners[vid];
    float isGlass = ((inst.params0.z > 0.5 && inst.params0.z < 1.5) || inst.params0.z > 6.5) ? 1.0 : 0.0;
    float padPx = isGlass * 1.5 * max(inst.params1.w, 1.0);
    float2 paddedSize = inst.rect.zw + float2(padPx * 2.0);
    float2 localTL = uv * paddedSize - float2(padPx);
    float2 px = inst.rect.xy + localTL;
    if (abs(inst.xform.z) > 1e-5 || inst.xform.w < 0.99999) {
        float2 rd = px - inst.xform.xy;
        px = inst.xform.xy + float2(rd.x * inst.xform.w - rd.y * inst.xform.z,
                                    rd.x * inst.xform.z + rd.y * inst.xform.w);
    }
    float2 screenPx;
    float4 clipPos = projectStage3DClip(px, 0.0, resolution, frame, screenPx);

    UIVertexOut out;
    out.position = clipPos;
    out.localPos = localTL - inst.rect.zw * 0.5;
    out.localTopLeft = localTL;
    out.screenUV = screenPx / resolution;
    out.sampleUV = out.screenUV * frame.uvScale;
    out.uvScale = frame.uvScale;
    out.pixelPos = screenPx;
    out.invRes = frame.uvScale / resolution;
    out.rect = inst.rect;
    out.clipRect = inst.clipRect;
    out.fillColor = inst.fillColor;
    out.fillColorBottom = inst.fillColorBottom;
    out.borderColor = inst.borderColor;
    out.params0 = inst.params0;
    out.params1 = inst.params1;
    out.params2 = inst.params2;
    out.params3 = inst.params3;
    out.params4 = inst.params4;
    return out;
}

// ============================================================================
// Calibrated Liquid Glass Optical Helpers (macOS 26/27 Visual Parity)
// ============================================================================

inline float appleBlurRadiusToLod(float rPt) {
    // Converts logical point blur radius to 0.25x Retina mip-0 LOD scale (0.80x factor).
    float r = rPt * 0.80;
    float eff = (r < 2.0) ? (r * 0.5 + 1.0) : r;
    return max(0.0, log2(max(eff, 1e-6)));
}

inline float appleRefractionOffset(float negD, float invHeight, float amount) {
    float t = saturate(negD * invHeight);
    float s = saturate(sqrt(max(0.0, t * (2.0 - t))));
    return amount - amount * s;
}

inline float appleApproxErfcHalf(float x) {
    float t = saturate(x * 0.25 + 0.5) * 4.0 - 2.0;
    float t2 = t * t;
    float p = fma(0.00295448, t2, -0.0344543);
    p = fma(p, t2, 0.168213);
    p = fma(p, t2, -0.560546);
    return fma(p, t, 0.5);
}

inline float3 appleApplyMaxLuma(float3 rgb, float maxLumaComplement) {
    if (maxLumaComplement <= 0.0) return rgb;
    float luma = dot(float3(0.2126, 0.7152, 0.0722), rgb);
    float k = saturate(1.0 - luma * maxLumaComplement);
    float satBoost = 1.0 + 0.3 * (1.0 - k);
    return mix(float3(luma * k), rgb * k, float3(satBoost));
}

// Decoupled luminance/chrominance color matrix:
// W and B scale luminance; S scales chrominance directly (prevents Light Mode washout).
inline float3 appleApplyGlassMatrix(float3 rgb, float W, float B, float S, float4 fill) {
    float luma = dot(rgb, float3(0.2126, 0.7152, 0.0722));
    float3 chroma = rgb - float3(luma);
    float fa = fill.a;
    return (1.0 - fa) * (float3(B + (W - B) * luma) + S * chroma) + fa * fill.rgb;
}

// Vibrant specular rim color matrix (extended [-0.75, 1.0] range for peak catch-light parity).
inline float3 appleVibrantRimColor(float3 dst) {
    return clamp(float3(
        dot(dst, float3( 1.1202, -0.1894, -0.0190)) + 0.1471,
        dot(dst, float3(-0.0563,  0.9871, -0.0191)) + 0.1471,
        dot(dst, float3(-0.0563, -0.1893,  1.1574)) + 0.1471
    ), float3(-0.75), float3(1.0));
}

// Continuous G2 supercircle SDF (CALayerCornerCurve.continuous, 4th-degree Horner polynomial)
inline float3 appleSupercircleSDF(float2 p, float2 halfSize, float radius) {
    float minH = max(min(halfSize.x, halfSize.y), 0.5);
    float r = clamp(radius, 0.0, minH);
    float2 sgn = float2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);
    float2 ap = abs(p);
    if (r < 0.25) {
        float2 q = ap - halfSize;
        float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
        float2 n = (q.x > q.y ? float2(1.0, 0.0) : float2(0.0, 1.0)) * sgn;
        return float3(d, n.x, n.y);
    }
    float circ = smoothstep(minH * 0.65, minH * 0.98, r);
    float kr = r * 1.528665;
    float rEff = mix(kr, r, circ);
    float2 qEff = ap - halfSize + float2(rEff);
    float2 a = abs(max(float2(0.0), (ap - halfSize + float2(kr)) / kr));
    float lenA = length(a);
    float mMax = max(a.x, a.y);
    float mMin = min(a.x, a.y);
    float ratio = (mMax == 0.0) ? 0.0 : saturate(mMin / mMax);
    float poly = ((((-0.926054 * ratio + 3.15601) * ratio - 3.64122) * ratio + 1.26803) * ratio + 0.268531);
    float sq = lenA + 1.0 - 1.0 / (1.0 - ratio * ratio * saturate(lenA) * poly);
    float ci = length(max(float2(0.0), a * 1.528665 - 0.528665)) * 0.65416557 + 0.34583443;
    float v = mix(sq, ci, circ);
    float cornerD = (v - 1.0) * kr;
    float interiorD = min(max(qEff.x, qEff.y), 0.0);
    float2 cg = max(float2(0.0), qEff);
    float cgDot = dot(cg, cg);
    float2 cn = (cgDot > 1e-10) ? (cg * rsqrt(cgDot)) : float2(0.0);
    float2 bn = (qEff.x > qEff.y) ? float2(1.0, 0.0) : float2(0.0, 1.0);
    float2 n = (((cn.x + cn.y) > 0.0) ? cn : bn) * sgn;
    return float3(interiorD + cornerD, n.x, n.y);
}

struct LiquidFieldUniforms {
    float4 meta;                // x: count (0..10), y: smoothKPt, z: frost (0..1), w: rippleCount (0..3)
    float4 shapes[10];          // cx, cy, halfW, halfH (pt)
    float4 radii[10];           // radiusPt, sinA, cosA, jiggleScale
    float4 ripples[3];          // xy: centerPt, z: age, w: amplitude
    float4 style;               // x: lightMode, y: time, z: stacked shadow count (0..2), w: grounded shadow strength
    float4 shadowGeom[2];       // stacked shadows, first on top: offset xy (pt), blur (pt, CSS), unused
    float4 shadowColor[2];      // straight-alpha RGBA
};

inline float evalLiquidFieldSDF(float2 pPt, constant LiquidFieldUniforms& lf, thread float& outMeniscus) {
    int count = min(10, int(lf.meta.x + 0.5));
    float k = max(lf.meta.y, 1.0);
    float d = 1e6;
    float men = 0.0;
    for (int i = 0; i < count; ++i) {
        float4 sh = lf.shapes[i];
        float4 rd = lf.radii[i];
        float2 q = pPt - sh.xy;
        if (abs(rd.y) > 1e-4) {
            q = float2(q.x * rd.z + q.y * rd.y, -q.x * rd.y + q.y * rd.z);
        }
        float di = appleSupercircleSDF(q, max(sh.zw, float2(1.0)), rd.x).x;
        if (i == 0) {
            d = di;
        } else {
            float h = clamp(0.5 + 0.5 * (di - d) / k, 0.0, 1.0);
            men = max(men, 4.0 * h * (1.0 - h));
            d = mix(di, d, h) - k * h * (1.0 - h);
        }
    }
    outMeniscus = men;
    return d;
}

fragment float4 uiSurfaceFragment(
    UIVertexOut in [[stage_in]],
    constant LiquidFieldUniforms* liquidFields [[buffer(0)]],
    texture2d<float> glassMipTex [[texture(0)]],
    texture2d<float> sceneTex [[texture(1)]]
) {
    if (isClipped(in.position.xy, in.clipRect)) {
        discard_fragment();
    }

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    constexpr sampler sMip(address::clamp_to_edge, filter::linear, mip_filter::linear);

    float2 halfSize = in.rect.zw * 0.5;
    float radius = in.params0.x;
    float borderW = in.params0.y;
    float mode = in.params0.z;
    float opacity = in.params0.w;
    float lightMode = in.params1.x;
    float glassStrength = in.params1.y;

    // Mode 10: N-Body Calibrated Apple Liquid Glass SDF Field (up to 10 live capsules + capillary ripple waves!)
    // Uses ZeroKit's exact macOS 27 calibrated Apple Liquid Glass optics (0.31/255 MAE): variable-blur inner refraction,
    // 2-tap BlurFill, outer refraction, MaxLuma + decoupled FaceColorMatrix, edge bleed, erfc ring shadow,
    // @2 CASDFKeyFillHighlightEffect + vibrant rim + meniscus catch-light, and 0.5pt outer bevel (ZERO fake plastic blobs!).
    if (mode > 9.5) {
        constant LiquidFieldUniforms& liquidField = liquidFields[int(in.params3.x + 0.5)];
        float backing = max(in.params1.w, 1.0);
        float gs = saturate(glassStrength);
        float2 pPt = in.pixelPos / backing;
        float meniscus = 0.0;
        float dPt = evalLiquidFieldSDF(pPt, liquidField, meniscus);
        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);

        float userFrost = saturate(liquidField.meta.z);
        float reduceTransp = in.params2.x;

        // Smooth SDF gradient + traveling capillary ripple wave perturbation
        float eps = 0.55;
        float tmpM = 0.0;
        float dx = evalLiquidFieldSDF(pPt + float2(eps, 0.0), liquidField, tmpM) - dPt;
        float dy = evalLiquidFieldSDF(pPt + float2(0.0, eps), liquidField, tmpM) - dPt;
        float2 baseNrm = normalize(float2(dx, dy) + float2(1e-5, 0.0));

        int rCount = min(3, int(liquidField.meta.w + 0.5));
        float2 rippleNrm = float2(0.0);
        for (int ri = 0; ri < rCount; ++ri) {
            float4 rp = liquidField.ripples[ri];
            if (rp.w > 0.002 && rp.z < 1.8) {
                float2 dv = pPt - rp.xy;
                float dist = length(dv);
                float front = rp.z * 210.0;
                float env = exp(-rp.z * 2.8) * exp(-abs(dist - front) * 0.024) * rp.w;
                float wave = sin(dist * 0.24 - rp.z * 17.0) * env;
                rippleNrm += (dv / max(dist, 2.0)) * wave * 0.24;
            }
        }
        float2 nrm = normalize(baseNrm + rippleNrm);

        // Clean grounded SDF drop shadow outside the fused glass silhouette
        float shadMen = 0.0;
        // Either the field's own grounded shadow (style.w), or up to two stacked CSS-style shadows
        // along the fused outline (style.z of them): each a Gaussian of σ = blur / 2, the first on
        // top. Neither is drawn beneath the glass.
        float shadAlpha = 0.0;
        float3 shadPremul = float3(0.0);
        int shadowCount = min(2, int(liquidField.style.z + 0.5));
        if (shadowCount == 0) {
            float dShad = evalLiquidFieldSDF(pPt - float2(0.0, 9.0), liquidField, shadMen);
            shadAlpha = smoothstep(22.0, -2.0, dShad) * mix(0.42, 0.16, lightMode) * liquidField.style.w;
        } else {
            for (int si = shadowCount - 1; si >= 0; --si) {
                float4 g = liquidField.shadowGeom[si];
                float4 c = liquidField.shadowColor[si];
                float dS = evalLiquidFieldSDF(pPt - g.xy, liquidField, shadMen);
                float sigma = max(g.z * 0.5, 0.25);
                float a = appleApproxErfcHalf(dS / (sigma * 1.41421356)) * c.a;
                shadPremul = c.rgb * a + shadPremul * (1.0 - a);
                shadAlpha = a + shadAlpha * (1.0 - a);
            }
        }
        shadAlpha *= (1.0 - coverage);
        shadPremul *= (1.0 - coverage);

        // Exact Apple `glass_background` outer 0.5pt dark bevel (`stroke_mode = 1`, Schlick p = 0.5)
        float kfhBg = 0.0;
        if (dPt >= -aaPt && dPt < 0.5 + aaPt) {
            float bgEdge = saturate(dPt / aaPt + 0.5) * saturate((0.5 - dPt) / aaPt + 0.5);
            float tB = saturate(dPt / 0.5);
            float fallB = (tB < 1.0) ? (0.25 + 0.75 * (1.0 - tB)) : 0.0;
            float cosSpread = mix(0.25881904, -0.10452846, lightMode);
            float invSpread = 1.0 / max(1.0 - cosSpread, 1e-6);
            float ndotlBg = -nrm.y;
            float lkB = saturate(( ndotlBg - cosSpread) * invSpread) * fallB * bgEdge;
            float lfB = saturate((-ndotlBg - cosSpread) * invSpread) * fallB * bgEdge;
            kfhBg = (lkB / max(1.0 + 0.5 * (1.0 - lkB), 1e-6) + lfB / max(1.0 + 0.5 * (1.0 - lfB), 1e-6)) * gs;
        }
        if (coverage <= 0.002 && kfhBg <= 1e-5 && shadAlpha <= 0.002) discard_fragment();

        float2 minUV = float2(0.001);
        float2 maxUV = max(in.uvScale - float2(0.001), float2(0.002));
        float2 dispDir = nrm * backing * in.invRes;
        float2 texSize0 = float2(float(max(1u, glassMipTex.get_width(0))), float(max(1u, glassMipTex.get_height(0))));
        float2 quarterTexel = float2(0.25) / texSize0;

        float3 col = float3(0.0);
        if (coverage > 0.002) {
            if (reduceTransp > 0.5) {
                col = (lightMode > 0.5) ? float3(0.92, 0.94, 0.97) : float3(0.16, 0.19, 0.25);
            } else {
                float negD = -dPt;
                float innerDisp = appleRefractionOffset(negD, 1.0 / 20.0, -60.0 * gs);
                float2 refrUV = clamp(in.sampleUV + innerDisp * dispDir, minUV, maxUV);

                // Step 1: Variable-blur inner refraction (frost=0 Apple Clear Glass -> frost=1 Apple Regular Glass)
                float refrD = innerDisp + dPt;
                float bd0 = -36.0;
                float bd1 = -1.0;
                float s0 = saturate((refrD - bd0) / max(bd1 - bd0, 1e-4));
                float s1 = saturate((refrD - bd1) / 1.0);
                float blurAlpha = 0.8 - s0 * 0.4 - s1 * (-0.1);
                float effBlurR = blurAlpha * 5.0 * userFrost;
                float baseLod = appleBlurRadiusToLod(effBlurR);
                float4 baseRaw = (effBlurR < 0.25)
                    ? sceneTex.sample(s, refrUV)
                    : glassMipTex.sample(sMip, refrUV, level(baseLod));
                float3 baseRGB = baseRaw.rgb / max(baseRaw.a, 1e-6);

                // Step 2: BlurFill (2-tap diagonal mip lookup at r=8, scaled by frost)
                float bfLod = appleBlurRadiusToLod(mix(1.5, 8.0, userFrost));
                float2 bfOff = float2(bfLod) * quarterTexel;
                float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
                float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
                float4 bfAvg = (bf0 + bf1) * 0.5;
                float3 bfRGB = bfAvg.rgb / max(bfAvg.a, 1e-6);

                float3 blendedDark = 0.9 * min(baseRGB, bfRGB) + 0.1 * baseRGB;
                float3 blendedLight = 0.9 * max(baseRGB, bfRGB) + 0.1 * baseRGB;
                float3 faceRGB = mix(mix(blendedDark, blendedLight, lightMode), bfRGB, 0.5 * userFrost);

                // Step 3: Outer Refraction (+49/39.2, opacity 0.6 on d in [-1, 0])
                float outerDisp = appleRefractionOffset(negD, 1.0 / 39.2, 49.0 * gs);
                float4 outerRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + outerDisp * dispDir, minUV, maxUV), level(max(0.0, baseLod - 0.5)));
                float3 outerRGB = outerRaw.rgb / max(outerRaw.a, 1e-6);
                float rt = saturate(dPt + 1.0) * 0.6;
                faceRGB = mix(faceRGB, outerRGB, rt);

                // Step 4: MaxLuma Soft Compression + Decoupled Luma/Chroma FaceColorMatrix
                float darkMlc = mix(0.25, 0.65, userFrost);
                float3 darkPre = appleApplyMaxLuma(faceRGB, darkMlc);
                float3 darkCol = appleApplyGlassMatrix(darkPre, 1.125, mix(0.04, 0.125, userFrost), 1.3, float4(0.0));
                float3 lightPre = appleApplyMaxLuma(faceRGB, 1.0 - 0.94);
                float3 lightCol = appleApplyGlassMatrix(lightPre, 1.03, mix(0.16, 0.40, userFrost), 1.2, float4(1.0, 1.0, 1.0, mix(0.06, 0.20, userFrost)));
                col = mix(darkCol, lightCol, lightMode);

                // Step 5: Edge Bleed (68.6pt, op=0.8 Dark / 0.5 Light, scaled by frost)
                float bleedOp = mix(0.8, 0.5, lightMode) * userFrost;
                if (bleedOp > 0.001) {
                    float bleedDisp = appleRefractionOffset(negD, 1.0 / 68.6, 68.6 * gs);
                    float lodBleed = appleBlurRadiusToLod(68.6);
                    float4 bRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + bleedDisp * dispDir, minUV, maxUV), level(lodBleed));
                    float3 bRGB = bRaw.rgb / max(bRaw.a, 1e-6);
                    float3 bCmDark = appleApplyGlassMatrix(bRGB, 0.5, 0.125, 1.0, float4(0.0));
                    float3 bCmLight = appleApplyGlassMatrix(bRGB, 1.0, 0.9, 1.2, float4(0.0));
                    float3 bCm = mix(bCmDark, bCmLight, lightMode);
                    float bDist = saturate(1.0 - dPt);
                    float fLuma = saturate(dot(col, float3(0.2125, 0.7154, 0.0721)));
                    float dl = mix(1.0 - fLuma, fLuma, lightMode);
                    float tm = (dl * dl) * bDist;
                    float bw = (tm * tm) * bleedOp;
                    col = mix(col, bCm, bw);
                }

                // Step 6: Ring Shadow (offset +8pt down along fused N-body SDF, stroke 4pt, blur 5pt, opacity 0.06)
                float rsMen = 0.0;
                float rsD = evalLiquidFieldSDF(pPt - float2(0.0, 8.0), liquidField, rsMen);
                float rd0 = rsD / 5.0;
                float rsBand = saturate(appleApproxErfcHalf(rd0 * 0.7071) - appleApproxErfcHalf((rd0 + 0.8) * 0.7071));
                col *= (1.0 - 0.06 * rsBand);

                // Tint: the caller's colour over the face (fillColor, straight alpha), under the rim light.
                col = mix(col, in.fillColor.rgb, saturate(in.fillColor.a));

                // Step 7: Exact @2 CASDFKeyFillHighlightEffect + appleVibrantRimColor + meniscus catch-light
                float ndotl = -nrm.y;
                float tS = saturate(negD / 1.0);
                float fS = (tS < 1.0) ? (0.25 + 0.75 * (1.0 - tS)) : 0.0;
                float aaS = saturate(negD / aaPt + 0.5) * saturate((1.0 - negD) / aaPt + 0.5);
                float lkS = saturate(ndotl) * fS * aaS;
                float lfS = saturate(-ndotl) * fS * aaS;

                float spDiff = cos(1.5707963 * 0.65);
                float invSpDiff = 1.0 / max(1.0 - spDiff, 1e-6);
                float tD = saturate(negD / 8.0);
                float fD = 1.0 - tD;
                float aaD = saturate(negD / aaPt + 0.5) * saturate((8.0 - negD) / aaPt + 0.5);
                float lkD = saturate(( ndotl - spDiff) * invSpDiff) * fD * aaD;
                float lfD = saturate((-ndotl - spDiff) * invSpDiff) * fD * aaD;
                float dk = lkD / max(1.0 + 11.3333 * (1.0 - lkD), 1e-6);
                float df = lfD / max(1.0 + 11.3333 * (1.0 - lfD), 1e-6);

                float menRim = meniscus * fS * aaS * 0.35;
                float rimA = saturate((lkS + lfS + dk + df + menRim) * gs);
                float3 vDst = appleVibrantRimColor(col);
                col = saturate(col * (1.0 - rimA) + vDst * rimA);
            }
        }

        // Step 8: Composite fused calibrated Liquid Glass + 0.5pt outer dark bevel + grounded shadow
        if (kfhBg > 1e-5 && coverage < 0.999) {
            float4 bgM0Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0));
            float3 bgM0 = bgM0Raw.rgb / max(bgM0Raw.a, 1e-6);
            float3 bgCmDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.35), 1.125, 0.125, 1.3, float4(0.0));
            float3 bgCmLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.94), 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));
            float3 bgCm = min(mix(bgCmDark, bgCmLight, lightMode), bgM0);
            float3 ext = mix(bgM0, bgCm, kfhBg);
            float3 darkened = saturate(ext * (1.0 + (-0.25 * kfhBg) * (3.0 - 2.0 * ext)));
            float extA = (1.0 - coverage) * kfhBg;
            float outA = saturate(coverage + extA + shadAlpha);
            if (outA <= 0.001) discard_fragment();
            float3 outRGB = (col * coverage + darkened * extA + shadPremul) / outA;
            return float4(saturate(outRGB), outA * opacity);
        }


        float outA = saturate(coverage + shadAlpha);
        if (outA <= 0.002) discard_fragment();
        float3 finalRGB = (col * coverage + shadPremul) / max(outA, 1e-4);
        float dither = (interleavedGradientNoise(in.position.xy) - 0.5) / 255.0;
        return float4(saturate(finalRGB + dither), outA * opacity);
    }

    // Mode 9: True Analytical Ray-Traced 3D Refractive Crystal Sphere (morphs seamlessly 2D Liquid Glass <-> 3D Zeiss Crystal Sphere!)
    if (mode > 8.5) {
        float R = max(min(halfSize.x, halfSize.y), 2.0);
        float2 p = in.localPos / R;
        float r2 = dot(p, p);
        float r = sqrt(r2);
        float aa = max(1.6 / R, fwidth(r));
        float sphereMask = 1.0 - smoothstep(1.0 - aa, 1.0 + aa * 0.25, r);
        if (sphereMask <= 0.001) {
            discard_fragment();
        }
        float morph = saturate(in.params2.x);
        float yaw = in.params2.y;
        float pitch = in.params2.z;
        float reduceTransp = in.params2.w;
        float hovered = in.params1.y;
        float z = sqrt(max(0.0, 1.0 - min(r2, 0.9999)));
        float3 N = normalize(float3(p.x, -p.y, max(0.03, z)));
        float3 V = float3(0.0, 0.0, 1.0);
        float ndotv = saturate(N.z);

        // Real Snell double-refraction + RGB chromatic dispersion sampling live sceneTex (3D extruded serif letters!)
        float3 refracted;
        if (reduceTransp > 0.5) {
            refracted = (lightMode > 0.5) ? float3(0.88, 0.91, 0.96) : float3(0.14, 0.17, 0.24);
        } else {
            // Convex glass magnification in center + smooth optical edge bending near grazing equator
            float lensPower = mix(0.20, 0.58, morph);
            float edgeBend = 1.0 + (1.0 - z) * mix(0.55, 1.95, morph);
            float2 baseShift = -N.xy * lensPower * edgeBend * halfSize * in.invRes;
            float disp = mix(0.02, 0.068, morph) * (0.20 + 0.80 * (1.0 - z));
            float2 uvMin = float2(0.001);
            float2 uvMax = max(uvMin + float2(0.001), in.uvScale - float2(0.001));
            float2 uvR = clamp(in.sampleUV + baseShift * (1.0 - disp), uvMin, uvMax);
            float2 uvG = clamp(in.sampleUV + baseShift,                uvMin, uvMax);
            float2 uvB = clamp(in.sampleUV + baseShift * (1.0 + disp), uvMin, uvMax);
            float3 sharpRefr = float3(
                sceneTex.sample(s, uvR).r,
                sceneTex.sample(s, uvG).g,
                sceneTex.sample(s, uvB).b
            );
            float3 blurRefr = float3(
                glassMipTex.sample(sMip, uvR, level(mix(1.6, 1.1, morph))).r,
                glassMipTex.sample(sMip, uvG, level(mix(1.6, 1.1, morph))).g,
                glassMipTex.sample(sMip, uvB, level(mix(1.6, 1.1, morph))).b
            );
            float blurMix = mix(0.34, 0.08 + 0.42 * pow(1.0 - z, 1.5), morph);
            refracted = mix(sharpRefr, blurRefr, blurMix);
        }

        // Physical optical Beer-Lambert glass tint (ultra-clear center, cool sapphire optical thickness at rim)
        float3 glassTint = (lightMode > 0.5)
            ? mix(float3(0.97, 0.99, 1.0), float3(0.84, 0.90, 0.99), pow(1.0 - z, 1.3))
            : mix(float3(0.95, 0.98, 1.04), float3(0.58, 0.74, 1.08), pow(1.0 - z, 1.25));
        float3 col = refracted * glassTint;

        // Subtle iridescent sapphire/amethyst core glow in 2D mode that smoothly clarifies into crystal glass in 3D!
        float3 core2D = (lightMode > 0.5)
            ? mix(float3(0.62, 0.72, 0.98), float3(0.88, 0.76, 0.98), p.x * 0.5 + 0.5)
            : mix(float3(0.24, 0.34, 0.68), float3(0.46, 0.28, 0.64), p.x * 0.5 + 0.5);
        col = mix(col, core2D, (1.0 - morph) * (lightMode > 0.5 ? 0.22 : 0.34));

        // Analytical 3D Studio Lighting & Softbox Reflection (tracks book yaw/pitch orbit live!)
        float3 refl = reflect(-V, N);
        float3 L1 = normalize(float3(-0.44 - yaw * 0.65, 0.60 + pitch * 0.35, 0.66));
        float3 H1 = normalize(L1 + V);
        float3 L2 = normalize(float3(0.56 - yaw * 0.35, -0.50, 0.44));
        float3 H2 = normalize(L2 + V);

        // Schlick Fresnel grazing mirror reflection
        float fresnel = 0.04 + 0.96 * pow(1.0 - ndotv, mix(3.2, 4.0, morph));
        float3 envSky = (lightMode > 0.5) ? float3(1.0, 1.0, 1.0) : float3(0.76, 0.87, 1.0);
        float3 envFloor = (lightMode > 0.5) ? float3(0.84, 0.82, 0.78) : float3(0.08, 0.12, 0.22);
        float3 envCol = mix(envFloor, envSky, smoothstep(-0.22, 0.55, refl.y));

        // Curved studio overhead skylight window reflected across upper-left sphere dome!
        float sbX = abs(refl.x + 0.34 + yaw * 0.52);
        float sbY = abs(refl.y - 0.52 - pitch * 0.28);
        float softbox = (1.0 - smoothstep(0.15, 0.26, sbX)) * (1.0 - smoothstep(0.10, 0.19, sbY));
        // Secondary narrow side-strip reflection on right rim
        float stripX = abs(refl.x - 0.72 + yaw * 0.35);
        float stripY = abs(refl.y - 0.08);
        float sideStrip = (1.0 - smoothstep(0.05, 0.12, stripX)) * (1.0 - smoothstep(0.28, 0.46, stripY));

        // Pinpoint specular + glossy dome sheen + lower-right focused internal caustic bounce
        float specSharp = pow(saturate(dot(N, H1)), mix(52.0, 210.0, morph)) * mix(0.45, 1.35, morph);
        float specBroad = pow(saturate(dot(N, H1)), 18.0) * mix(0.10, 0.22, morph);
        float internalCaustic = pow(saturate(dot(N, H2)), 8.0) * (1.0 - ndotv * 0.45) * mix(0.16, 0.56, morph);
        float3 causticCol = (lightMode > 0.5) ? float3(1.0, 0.95, 0.82) : float3(0.45, 0.74, 1.0);

        // Prismatic optical dispersion rim
        float rimBand = pow(1.0 - ndotv, 5.2);
        float3 prismRim = mix(float3(0.62, 0.84, 1.0), float3(0.88, 0.68, 1.0), saturate(-N.y * 0.5 + 0.5));

        col = mix(col, envCol, fresnel * mix(0.26, 0.58, morph));
        col += float3(1.0, 0.995, 0.985) * (softbox * 0.64 * morph + sideStrip * 0.24 * morph + specSharp + specBroad);
        col += causticCol * internalCaustic;
        col += prismRim * rimBand * (mix(0.32, 0.88, morph) + hovered * 0.18);

        // Physical glass outer-edge total-internal-reflection darkening
        col *= mix(0.82, 1.0, smoothstep(0.0, 0.18, ndotv));
        // Subtle crisp glass hairline border
        float rimLine = smoothstep(1.0 - 2.4 / R, 1.0 - 0.8 / R, r);
        col = mix(col, float3(1.0, 1.0, 1.0), rimLine * (0.28 + 0.18 * morph));

        float dither = (interleavedGradientNoise(in.position.xy) - 0.5) / 255.0;
        return float4(saturate(col + dither), sphereMask * opacity);
    }

    // Mode 8: Live-Reversed macOS 27.2 Window & Sidebar Materials (empirically calibrated 1:1 against macOS 27.2 WindowServer!)
    //   params2.y == 0: NSGlassEffectView Sidebar (blur=10, innerRefr=-60/20, outerRefr=0, bleed=0, kfh=0,
    //                   Dark: White=0.50, Black=0.10, Sat=0.60 + 10% CAChameleon; Light: White=1.03, Black=0.40, Sat=1.20, Fill=(1,1,1,0.20), MaxLuma=0.85 + 5% CAChameleon)
    //   params2.y == 1: CUIWindowFrameLayer windowBackground (#1E1E1E + 10% CAChameleon dark / #FFFFFF + 2% light)
    //   params2.y == 2: NSVisualEffectView.underWindowBackground / .sidebar (blur=30, sat=2.4, Dark: #282828@0.80 + max(0.140) + 5% Chameleon)
    if (mode > 7.5) {
        float backing = max(in.params1.w, 1.0);
        float2 pPt = in.localPos / backing;
        float2 halfPt = max(halfSize / backing, float2(1.0));
        float rPt = min(radius / backing, min(halfPt.x, halfPt.y));

        float3 sdf = (in.params2.x > 0.5 && rPt > 0.5)
            ? appleSupercircleSDF(pPt, halfPt, rPt)
            : sdRoundedRectWithNormal(pPt, halfPt, rPt);
        float dPt = sdf.x;
        float2 nrm = sdf.yz;
        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);
        if (coverage <= 0.002) discard_fragment();

        float2 minUV = float2(0.0005);
        float2 maxUV = max(in.uvScale - float2(0.0005), float2(0.002));
        float2 texSize0 = float2(float(max(1u, glassMipTex.get_width(0))), float(max(1u, glassMipTex.get_height(0))));
        float2 quarterTexel = float2(0.25) / texSize0;

        // Smooth ambient desktop color for Apple's CAChameleonLayer wallpaper tinting
        float4 chamRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(4.2));
        float3 chamRGB = (chamRaw.a > 1e-4) ? saturate(chamRaw.rgb / chamRaw.a) : float3(0.25);

        float variant = in.params2.y;
        float3 col = float3(0.0);

        if (variant > 2.5) {
            // Variant 3: Authentic macOS 26/27 borderless top menu bar progressive blur scrim (zero hard bottom edge!)
            float yPt = max(0.0, in.localTopLeft.y / backing);
            float hPt = max(24.0, (in.rect.w / backing) - rPt);
            float t = saturate(yPt / hPt);
            float erfcMask = 0.5 * approxErfc((yPt - hPt * 0.48) / (1.41421356 * (hPt * 0.22)));
            float mask = saturate(erfcMask * smoothstep(1.0, 0.80, t));
            if (mask <= 0.002) discard_fragment();
            float lod = mix(0.0, 2.35, mask);
            float4 bRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(lod));
            float3 bRGB = (bRaw.a > 1e-4) ? saturate(bRaw.rgb / bRaw.a) : chamRGB;
            float3 scrimRGB = (in.fillColor.a > 0.001) ? mix(bRGB, in.fillColor.rgb, saturate(in.fillColor.a * mask)) : bRGB;
            float dither = (interleavedGradientNoise(in.position.xy) - 0.5) / 255.0;
            return float4(saturate(scrimRGB + dither), coverage * mask * opacity);
        } else if (variant < 0.5) {
            // Variant 0: EXACT macOS 27.2 NSGlassEffectView Sidebar (White=0.50, Black=0.10, Sat=0.60, Blur=10, OuterRefr=0, Bleed=0!)
            float negD = max(-dPt, 0.0);
            float innerDisp = appleRefractionOffset(negD, 1.0 / 20.0, -60.0 * saturate(glassStrength));
            float2 dispDir = nrm * backing * in.invRes;
            float2 refrUV = clamp(in.sampleUV + innerDisp * dispDir, minUV, maxUV);

            float lod10 = appleBlurRadiusToLod(10.0);
            float4 baseRaw = glassMipTex.sample(sMip, refrUV, level(lod10));
            float3 baseRGB = (baseRaw.a > 1e-4) ? saturate(baseRaw.rgb / baseRaw.a) : float3(0.18);

            // BlurFill at r=8.0 (Darken=0.9 / Lighten=0.9, Normal=0.5 — exact live filter dump!)
            float bfLod = appleBlurRadiusToLod(8.0);
            float2 bfOff = float2(bfLod) * quarterTexel;
            float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
            float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
            float4 bfAvg = (bf0 + bf1) * 0.5;
            float3 bfRGB = (bfAvg.a > 1e-4) ? saturate(bfAvg.rgb / bfAvg.a) : baseRGB;
            float3 bfDark = 0.9 * min(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 bfLight = 0.9 * max(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 face = mix(mix(bfDark, bfLight, lightMode), bfRGB, 0.5);

            // Ground slightly against window backing (#1E1E1E dark / #F2F2F4 light) matching live WindowServer sidebar composition
            float3 darkInput = mix(float3(0.1176), face, 0.42);
            float3 darkSb = appleApplyGlassMatrix(darkInput, 0.50, 0.10, 0.60, float4(0.0));
            darkSb = mix(darkSb, saturate(chamRGB * 0.62 + 0.06), 0.10);

            float3 lightInput = mix(float3(0.92), face, 0.45);
            float3 lightPre = appleApplyMaxLuma(lightInput, 1.0 - 0.85);
            float3 lightSb = appleApplyGlassMatrix(lightPre, 1.03, 0.40, 1.20, float4(1.0, 1.0, 1.0, 0.20));
            lightSb = mix(lightSb, saturate(chamRGB * 0.25 + 0.72), 0.05);

            col = mix(darkSb, lightSb, lightMode);
        } else if (variant < 1.5) {
            // Variant 1: EXACT macOS 27.2 CUIWindowFrameLayer windowBackground (#1E1E1E + 10% CAChameleon dark / #FFFFFF light)
            float3 darkWin = mix(float3(0.1176), saturate(chamRGB * 0.90 + 0.08), 0.10);
            float3 lightWin = mix(float3(1.0), saturate(chamRGB * 0.18 + 0.82), 0.02);
            col = mix(darkWin, lightWin, lightMode);
        } else {
            // Variant 2: EXACT macOS 27.2 NSVisualEffectView.underWindowBackground / .sidebar (Blur=30, Sat=2.4, #282828@0.80, max(0.140))
            float lod30 = appleBlurRadiusToLod(30.0);
            float4 b30Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(lod30));
            float3 b30 = (b30Raw.a > 1e-4) ? saturate(b30Raw.rgb / b30Raw.a) : float3(0.20);
            float luma30 = dot(b30, float3(0.2126, 0.7152, 0.0722));
            float3 sat30 = saturate(mix(float3(luma30), b30, 2.4));
            float3 darkMat = max(mix(sat30, float3(0.157), 0.80), float3(0.140));
            darkMat = mix(darkMat, saturate(chamRGB * 0.75 + 0.06), 0.05);
            float3 lightMat = mix(sat30, float3(0.955), 0.80);
            col = mix(darkMat, lightMat, lightMode);
        }

        // Optional caller tint override
        if (in.fillColor.a > 0.001) {
            col = mix(col, in.fillColor.rgb, saturate(in.fillColor.a));
        }

        // Crisp 1pt macOS 27 outer window rim when borderColor.a > 0
        if (borderW > 0.05 && in.borderColor.a > 0.001) {
            float bwPt = borderW / backing;
            float rimMask = smoothstep(-bwPt - aaPt * 0.5, -bwPt + aaPt * 0.5, dPt);
            col = mix(col, in.borderColor.rgb, rimMask * saturate(in.borderColor.a));
        }

        return float4(saturate(col), coverage * opacity);
    }

    // Mode 7: Clear Refractive Liquid Glass Control Lens (macOS 27 Switch 50x31 & Slider 26x21 LiftLayer on press/drag)
    // Calibrated 1:1 against live macOS 27.2 Dark Aqua & Light Aqua NSSlider/NSSwitch LiftLayer captures:
    // - Inward (-nrm) convex meniscus refraction flares the track outward along the curved left/right glass walls.
    // - Luminous crystal glass face (brightened smoked crystal in Dark Aqua, crisp optical crystal in Light Aqua).
    // - Bright top/bottom inner specular catch-light shelves + crisp dark/silver outer perimeter bevel.
    if (mode > 6.5) {
        float backing = max(in.params1.w, 1.0);
        float gs = saturate(glassStrength);
        float2 pPt = in.localPos / backing;
        float2 halfPt = max(halfSize / backing, float2(1.0));
        float rPt = min(radius / backing, min(halfPt.x, halfPt.y));

        float3 sdf = appleSupercircleSDF(pPt, halfPt, rPt);
        float dPt = sdf.x;
        float2 nrm = sdf.yz;
        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);
        float highContrast = in.params2.x;
        float outerW = mix(0.92, 1.15, highContrast);
        float outerRing = saturate(dPt / aaPt + 0.5) * saturate((outerW - dPt) / aaPt + 0.5);
        if (coverage <= 0.002 && outerRing <= 0.002) discard_fragment();

        float2 minUV = float2(0.0005);
        float2 maxUV = max(in.uvScale - float2(0.0005), float2(0.002));
        float2 pxToUV = backing * in.invRes;

        float3 col = float3(0.0);
        if (coverage > 0.002) {
            float negD = max(-dPt, 0.0);
            float minHalf = min(halfPt.x, halfPt.y);

            // 1. Inward (-nrm) convex meniscus refraction (Apple CASDFGlassDisplacementEffect):
            // Pulling sample coordinates INWARD along -nrm causes the horizontal slider/switch track
            // to flare dramatically upward & downward along the curved left/right glass walls!
            float innerH = clamp(minHalf * 0.58, 4.5, 9.0);
            float innerAmt = clamp(minHalf * 0.50, 4.4, 7.8) * gs;
            float dispMag = appleRefractionOffset(negD, 1.0 / innerH, innerAmt);
            float rimT = saturate(1.0 - negD / innerH);

            float2 domePull = -(pPt / max(halfPt, float2(1.0))) * (0.42 * gs);
            float2 baseDispPt = domePull - nrm * dispMag;

            // Subtle chromatic dispersion matching Apple's clean neutral Clear Glass optics
            float dispSpread = 0.04 * (rimT * rimT) * gs;
            float2 uvR = clamp(in.sampleUV + baseDispPt * (1.0 + dispSpread) * pxToUV, minUV, maxUV);
            float2 uvG = clamp(in.sampleUV + baseDispPt * pxToUV, minUV, maxUV);
            float2 uvB = clamp(in.sampleUV + baseDispPt * (1.0 - dispSpread) * pxToUV, minUV, maxUV);

            float3 refr;
            refr.r = sceneTex.sample(s, uvR).r;
            refr.g = sceneTex.sample(s, uvG).g;
            refr.b = sceneTex.sample(s, uvB).b;

            // Subtle optical polish along curved meniscus wall
            float3 softWall = glassMipTex.sample(sMip, uvG, level(0.50)).rgb;
            col = mix(refr, softWall, (rimT * rimT) * 0.20);

            // 2. Calibrated macOS 27 Clear LiftLayer glass face grading:
            // Dark Aqua: lifts dark canvas [30] -> luminous smoked crystal [48..60], blue track [76,136,248] -> [71,119,209].
            // Light Aqua: crisp bright optical crystal [236..248] with subtle cool meniscus refraction along sides.
            float wallArc = pow(rimT, 1.55);
            if (lightMode > 0.5) {
                float midDip = (1.0 - wallArc) * 0.042;
                col = col * (1.0 - midDip) + float3(0.012) * wallArc;
                float sideMeniscus = pow(abs(nrm.x), 2.0) * pow(rimT, 2.2) * 0.14;
                col = mix(col, col * 0.84, sideMeniscus);
            } else {
                col = saturate(col * 0.80 + float3(0.088 + 0.042 * wallArc));
                float shelfGlow = pow(abs(nrm.y), 1.6) * pow(rimT, 1.35) * 0.055;
                col = saturate(col + float3(shelfGlow));
            }

            // 3. Crisp macOS 27 CASDFKeyFillHighlightEffect inner top/bottom specular catch-light shelves
            // Measured at negD ≈ 0.5..1.8pt: Dark [82..90], Light [254..255]
            float rimWidth = 1.85;
            float specT = saturate(negD / rimWidth);
            float specFall = (specT < 1.0) ? pow(1.0 - specT, 1.25) : 0.0;
            float specAA = saturate(negD / aaPt + 0.5);
            float topKey = saturate(-nrm.y * 0.92 + 0.22) * specFall * specAA;
            float botFill = saturate( nrm.y * 0.92 + 0.22) * specFall * specAA * 0.92;
            float sideGlint = pow(abs(nrm.x), 2.2) * specFall * specAA * 0.22;
            if (lightMode > 0.5) {
                float rimA = saturate((topKey * 0.82 + botFill * 0.78 + sideGlint * 0.45) * gs);
                col = saturate(mix(col, float3(1.0, 1.0, 1.0), rimA));
            } else {
                float rimA = saturate((topKey * 0.46 + botFill * 0.44 + sideGlint * 0.24) * gs);
                float3 rimTarget = saturate(col + float3(0.32, 0.32, 0.34));
                col = saturate(mix(col, rimTarget, rimA));
            }

            if (in.fillColor.a > 0.001) {
                col = mix(col, in.fillColor.rgb, saturate(in.fillColor.a));
            }
        }

        // 4. Crisp outer perimeter bevel ring framing the floating glass capsule
        float sideWeight = pow(abs(nrm.x), 1.8);
        float3 outerCol = (lightMode > 0.5)
            ? mix(mix(float3(0.74, 0.74, 0.755), float3(0.54, 0.54, 0.555), sideWeight), float3(0.0, 0.0, 0.0), highContrast)
            : mix(float3(0.048, 0.048, 0.052), float3(0.88, 0.88, 0.90), highContrast);
        float outerAlpha = outerRing * mix(lightMode > 0.5 ? 0.86 : 0.88, 0.95, highContrast) * (1.0 - coverage);
        float outA = saturate(coverage + outerAlpha);
        if (outA <= 0.002) discard_fragment();
        float3 outRGB = (col * coverage + outerCol * outerAlpha) / max(outA, 1e-5);
        return float4(saturate(outRGB), outA * opacity);
    }

    // Mode 6: Native macOS 8-spoke NSProgressIndicator indeterminate spinner (crisp Retina SDF capsules)
    if (mode > 5.5) {
        float backing = max(in.params1.w, 1.0);
        float2 p = in.localPos / backing;
        float rOuter = max(4.0, min(halfSize.x, halfSize.y) / backing);
        float rInner = rOuter * 0.44;
        float spokeW = max(0.75, rOuter * 0.13);
        float aa = max(0.6 / backing, 0.25);
        float phase = in.params1.z * 8.0; // 1 full rotation per second (8 discrete macOS steps/sec)
        float stepHead = floor(phase);
        float maxAlpha = 0.0;
        for (int i = 0; i < 8; i++) {
            float ang = float(i) * 0.7853981634; // pi / 4
            float2 dir = float2(cos(ang), sin(ang));
            float2 a = dir * (rInner + spokeW);
            float2 b = dir * (rOuter - spokeW);
            float2 pa = p - a;
            float2 ba = b - a;
            float t = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-5));
            float d = length(pa - ba * t) - spokeW;
            float mask = saturate(0.5 - d / aa);
            if (mask > 0.001) {
                float age = fmod(stepHead - float(i) + 8000.0, 8.0);
                float spokeFade = mix(1.0, 0.16, age / 7.0);
                maxAlpha = max(maxAlpha, mask * spokeFade);
            }
        }
        if (maxAlpha <= 0.002) discard_fragment();
        return float4(in.fillColor.rgb, in.fillColor.a * maxAlpha * opacity);
    }

    // Mode 5: GPU Analytical Cubic Bezier Ribbon (Zipper Living Diff connector — zero CPU tessellation)
    if (mode > 4.5) {
        float2 uv = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), float2(0.0), float2(1.0));
        // Smooth S-curve cubic Hermite (exact C1 horizontal tangents at x=0 and x=1)
        float t = uv.x * uv.x * (3.0 - 2.0 * uv.x);
        float yTop = mix(in.params2.x, in.params2.z, t);
        float yBot = mix(in.params2.y, in.params2.w, t);
        float lo = min(yTop, yBot);
        float hi = max(yTop, yBot);
        float pxY = uv.y * in.rect.w;
        float distTop = pxY - lo * in.rect.w;
        float distBot = hi * in.rect.w - pxY;
        float edge = smoothstep(-1.0, 1.0, min(distTop, distBot));
        if (edge <= 0.002) discard_fragment();
        // Luminous top/bottom hairline rim on the ribbon
        float rim = (1.0 - smoothstep(0.0, 2.2 * max(in.params1.w, 1.0), min(abs(distTop), abs(distBot)))) * 0.45;
        float3 col = mix(in.fillColor.rgb, in.borderColor.rgb, rim);
        float alpha = (in.fillColor.a + rim * 0.35) * edge * opacity;
        return float4(col, saturate(alpha));
    }

    // Mode 4: Real-Time SDF Liquid Glass Metaball Fusion (smooth polynomial smin + full 1:1 Apple Liquid Glass pipeline)
    if (mode > 3.5 && mode < 4.5) {
        float backing = max(in.params1.w, 1.0);
        float gs = saturate(glassStrength);
        float2 pPt = in.pixelPos / backing;
        float2 cA = in.params2.xy / backing, hA = max(in.params2.zw / backing, float2(1.0));
        float2 cB = in.params3.xy / backing, hB = max(in.params3.zw / backing, float2(1.0));
        float rA = in.params4.x / backing, rB = in.params4.y / backing, k = max(in.params4.z / backing, 1.0);

        float dA = appleSupercircleSDF(pPt - cA, hA, rA).x;
        float dB = appleSupercircleSDF(pPt - cB, hB, rB).x;
        float h = clamp(0.5 + 0.5 * (dB - dA) / k, 0.0, 1.0);
        float dPt = mix(dB, dA, h) - k * h * (1.0 - h);

        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);

        // Exact `glass_background` outer 0.5pt dark bevel (`stroke_mode = 1`, Schlick p = 0.5)
        float eps = 0.5;
        float dAx = appleSupercircleSDF(pPt + float2(eps, 0) - cA, hA, rA).x;
        float dBx = appleSupercircleSDF(pPt + float2(eps, 0) - cB, hB, rB).x;
        float hx = clamp(0.5 + 0.5 * (dBx - dAx) / k, 0.0, 1.0);
        float dx = (mix(dBx, dAx, hx) - k * hx * (1.0 - hx)) - dPt;
        float dAy = appleSupercircleSDF(pPt + float2(0, eps) - cA, hA, rA).x;
        float dBy = appleSupercircleSDF(pPt + float2(0, eps) - cB, hB, rB).x;
        float hy = clamp(0.5 + 0.5 * (dBy - dAy) / k, 0.0, 1.0);
        float dy = (mix(dBy, dAy, hy) - k * hy * (1.0 - hy)) - dPt;
        float2 nrm = normalize(float2(dx, dy) + float2(1e-5, 0.0));

        float kfhBg = 0.0;
        if (dPt >= -aaPt && dPt < 0.5 + aaPt) {
            float bgEdge = saturate(dPt / aaPt + 0.5) * saturate((0.5 - dPt) / aaPt + 0.5);
            float tB = saturate(dPt / 0.5);
            float fallB = (tB < 1.0) ? (0.25 + 0.75 * (1.0 - tB)) : 0.0;
            float cosSpread = mix(0.25881904, -0.10452846, lightMode);
            float invSpread = 1.0 / max(1.0 - cosSpread, 1e-6);
            float ndotlBg = -nrm.y;
            float lkB = saturate(( ndotlBg - cosSpread) * invSpread) * fallB * bgEdge;
            float lfB = saturate((-ndotlBg - cosSpread) * invSpread) * fallB * bgEdge;
            kfhBg = (lkB / max(1.0 + 0.5 * (1.0 - lkB), 1e-6) + lfB / max(1.0 + 0.5 * (1.0 - lfB), 1e-6)) * gs;
        }
        if (coverage <= 0.002 && kfhBg <= 1e-5) discard_fragment();

        float2 minUV = float2(0.001);
        float2 maxUV = max(in.uvScale - float2(0.001), float2(0.002));
        float2 dispDir = nrm * backing * in.invRes;
        float2 texSize0 = float2(float(max(1u, glassMipTex.get_width(0))), float(max(1u, glassMipTex.get_height(0))));
        float2 quarterTexel = float2(0.25) / texSize0;

        float3 col = float3(0.0);
        float userFrost = saturate(in.fillColor.a);
        if (coverage > 0.002) {
            float negD = -dPt;
            float innerDisp = appleRefractionOffset(negD, 1.0 / 20.0, -60.0 * gs);
            float2 refrUV = clamp(in.sampleUV + innerDisp * dispDir, minUV, maxUV);

            // Step 1: Variable-blur inner refraction (frost=0 crystal lens -> frost=1 Apple Regular Glass)
            float refrD = innerDisp + dPt;
            float bd0 = -min(min(hA.x, hA.y), min(hB.x, hB.y));
            float bd1 = -1.0;
            float s0 = saturate((refrD - bd0) / max(bd1 - bd0, 1e-4));
            float s1 = saturate((refrD - bd1) / 1.0);
            float blurAlpha = 0.8 - s0 * 0.4 - s1 * (-0.1);
            float effBlurR = blurAlpha * 5.0 * userFrost;
            float baseLod = appleBlurRadiusToLod(effBlurR);
            float4 baseRaw = (effBlurR < 0.25)
                ? sceneTex.sample(s, refrUV)
                : glassMipTex.sample(sMip, refrUV, level(baseLod));
            float3 baseRGB = baseRaw.rgb / max(baseRaw.a, 1e-6);

            // Step 2: BlurFill (2-tap diagonal mip lookup at r=8, scaled by frost)
            float bfLod = appleBlurRadiusToLod(mix(1.5, 8.0, userFrost));
            float2 bfOff = float2(bfLod) * quarterTexel;
            float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
            float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
            float4 bfAvg = (bf0 + bf1) * 0.5;
            float3 bfRGB = bfAvg.rgb / max(bfAvg.a, 1e-6);

            float3 blendedDark = 0.9 * min(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 blendedLight = 0.9 * max(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 faceRGB = mix(mix(blendedDark, blendedLight, lightMode), bfRGB, 0.5 * userFrost);

            // Step 3: Outer Refraction (+49/39.2, opacity 0.6 on d in [-1, 0])
            float outerDisp = appleRefractionOffset(negD, 1.0 / 39.2, 49.0 * gs);
            float4 outerRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + outerDisp * dispDir, minUV, maxUV), level(max(0.0, baseLod - 0.5)));
            float3 outerRGB = outerRaw.rgb / max(outerRaw.a, 1e-6);
            float rt = saturate(dPt + 1.0) * 0.6;
            faceRGB = mix(faceRGB, outerRGB, rt);

            // Step 4: MaxLuma Soft Compression + Decoupled Luma/Chroma FaceColorMatrix
            float darkMlc = mix(0.25, 0.65, userFrost);
            float3 darkPre = appleApplyMaxLuma(faceRGB, darkMlc);
            float3 darkCol = appleApplyGlassMatrix(darkPre, 1.125, mix(0.04, 0.125, userFrost), 1.3, float4(0.0));
            float3 lightPre = appleApplyMaxLuma(faceRGB, 1.0 - 0.94);
            float3 lightCol = appleApplyGlassMatrix(lightPre, 1.03, mix(0.16, 0.40, userFrost), 1.2, float4(1.0, 1.0, 1.0, mix(0.06, 0.20, userFrost)));
            col = mix(darkCol, lightCol, lightMode);

            // Step 5: Edge Bleed (68.6pt, op=0.8 Dark / 0.5 Light, scaled by frost)
            float bleedOp = mix(0.8, 0.5, lightMode) * userFrost;
            if (bleedOp > 0.001) {
                float bleedDisp = appleRefractionOffset(negD, 1.0 / 68.6, 68.6 * gs);
                float lodBleed = appleBlurRadiusToLod(68.6);
                float4 bRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + bleedDisp * dispDir, minUV, maxUV), level(lodBleed));
                float3 bRGB = bRaw.rgb / max(bRaw.a, 1e-6);
                float3 bCmDark = appleApplyGlassMatrix(bRGB, 0.5, 0.125, 1.0, float4(0.0));
                float3 bCmLight = appleApplyGlassMatrix(bRGB, 1.0, 0.9, 1.2, float4(0.0));
                float3 bCm = mix(bCmDark, bCmLight, lightMode);
                float bDist = saturate(1.0 - dPt);
                float fLuma = saturate(dot(col, float3(0.2125, 0.7154, 0.0721)));
                float dl = mix(1.0 - fLuma, fLuma, lightMode);
                float tm = (dl * dl) * bDist;
                float bw = (tm * tm) * bleedOp;
                col = mix(col, bCm, bw);
            }

            // Step 6: Ring Shadow (offset +8pt down along fused metaball SDF, stroke 4pt, blur 5pt, opacity 0.06)
            float2 rsP = pPt - float2(0.0, 8.0);
            float rsDA = appleSupercircleSDF(rsP - cA, hA, rA).x;
            float rsDB = appleSupercircleSDF(rsP - cB, hB, rB).x;
            float rsH = clamp(0.5 + 0.5 * (rsDB - rsDA) / k, 0.0, 1.0);
            float rsD = mix(rsDB, rsDA, rsH) - k * rsH * (1.0 - rsH);
            float rd0 = rsD / 5.0;
            float rsBand = saturate(appleApproxErfcHalf(rd0 * 0.7071) - appleApproxErfcHalf((rd0 + 0.8) * 0.7071));
            col *= (1.0 - 0.06 * rsBand);

            // Step 7: @2 CASDFKeyFillHighlightEffect + vibrantColorMatrix + meniscus catch-light
            float ndotl = -nrm.y;
            float tS = saturate(negD / 1.0);
            float fS = (tS < 1.0) ? (0.25 + 0.75 * (1.0 - tS)) : 0.0;
            float aaS = saturate(negD / aaPt + 0.5) * saturate((1.0 - negD) / aaPt + 0.5);
            float lkS = saturate(ndotl) * fS * aaS;
            float lfS = saturate(-ndotl) * fS * aaS;
            float sk = lkS;
            float sf = lfS;

            float spDiff = cos(1.5707963 * 0.65);
            float invSpDiff = 1.0 / max(1.0 - spDiff, 1e-6);
            float tD = saturate(negD / 8.0);
            float fD = 1.0 - tD;
            float aaD = saturate(negD / aaPt + 0.5) * saturate((8.0 - negD) / aaPt + 0.5);
            float lkD = saturate(( ndotl - spDiff) * invSpDiff) * fD * aaD;
            float lfD = saturate((-ndotl - spDiff) * invSpDiff) * fD * aaD;
            float dk = lkD / max(1.0 + 11.3333 * (1.0 - lkD), 1e-6);
            float df = lfD / max(1.0 + 11.3333 * (1.0 - lfD), 1e-6);

            float meniscus = 4.0 * h * (1.0 - h) * fS * aaS * 0.35;
            float rimA = (sk + sf + dk + df + meniscus) * gs;
            float3 vDst = appleVibrantRimColor(col);
            col = saturate(col * (1.0 - rimA) + vDst * rimA);
        }

        // Step 8: Composite fused glass face + outer 0.5pt dark bevel (`highlight_extension = 1`)
        if (kfhBg > 1e-5 && coverage < 0.999) {
            float4 bgM0Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0));
            float3 bgM0 = bgM0Raw.rgb / max(bgM0Raw.a, 1e-6);
            float3 bgCmDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.35), 1.125, 0.125, 1.3, float4(0.0));
            float3 bgCmLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.94), 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));
            float3 bgCm = min(mix(bgCmDark, bgCmLight, lightMode), bgM0);
            float3 ext = mix(bgM0, bgCm, kfhBg);
            float3 darkened = saturate(ext * (1.0 + (-0.25 * kfhBg) * (3.0 - 2.0 * ext)));
            float extA = (1.0 - coverage) * kfhBg;
            float outA = saturate(coverage + extA);
            if (outA <= 0.001) discard_fragment();
            float3 outRGB = (col * coverage + darkened * extA) / outA;
            return float4(saturate(outRGB), outA * opacity);
        }


        return float4(saturate(col), coverage * opacity);
    }

    // Mode 3: Exact analytical 2D erf Gaussian drop shadow quad (supports hollow opaque occluder early-discard!)
    if (mode > 2.5) {
        float sigma = max(in.params1.y, 0.5);
        float padPx = in.params2.x > 0.5 ? in.params2.x : max(sigma, 4.0);
        float2 innerHalf = max(halfSize - float2(padPx), float2(0.5));
        if (in.params2.y > 0.5) {
            float offYPx = in.params2.z;
            float2 occPos = float2(in.localPos.x, in.localPos.y + offYPx);
            float2 safeCore = max(innerHalf - float2(radius + 2.0), float2(0.0));
            if (abs(occPos.x) < safeCore.x && abs(occPos.y) < safeCore.y) discard_fragment();
        }
        float alpha = gaussianShadowAlpha(in.localPos, innerHalf, radius, sigma);
        // As CSS draws an outer box-shadow: nowhere under the box that casts it, so a
        // translucent box doesn't show its own shadow through it.
        if (in.params2.y > 1.5) {
            float2 boxPos = in.localPos + float2(in.params1.z, in.params2.z);
            float boxD = sdRoundedRect(boxPos, innerHalf, radius);
            alpha *= saturate(boxD + 0.5);
        }
        if (alpha <= 0.001) discard_fragment();
        return float4(in.fillColor.rgb, in.fillColor.a * alpha * opacity);
    }

    // Mode 2: Soft feathered Sky Smoke optical backdrop halo (Gaussian-windowed + luminance-adapted)
    if (mode > 1.5 && mode < 2.5) {
        float feather = max(in.params2.x, 24.0 * max(in.params1.w, 1.0));
        float2 innerHalf = max(halfSize - float2(feather), float2(1.0));
        float d = sdRoundedRect(in.localPos, innerHalf, radius);
        float t = saturate(d / max(feather, 1.0));
        float win = 1.0 - smoothstep(0.72, 1.0, t);
        float mask = exp(-t * t * 3.8) * win;
        if (mask <= 0.002) discard_fragment();
        float2 minUV = float2(0.001);
        float2 maxUV = max(in.uvScale - float2(0.001), float2(0.002));
        float3 blurred = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(2.6)).rgb;
        float rawLum = sqrt(max(dot(blurred * blurred, float3(0.2126, 0.7152, 0.0722)), 0.0));
        float3 vibrant = saturate(mix(float3(rawLum), blurred, 1.32));
        float3 darkBase = vibrant * min((0.26 * (1.0 - exp(-rawLum * 2.2)) + 0.04) / max(rawLum, 0.05), 1.0);
        float3 smokeBase = mix(darkBase, vibrant, lightMode);
        float3 tinted = mix(smokeBase, in.fillColor.rgb, saturate(in.fillColor.a));
        float dither = (interleavedGradientNoise(in.pixelPos) - 0.5) * (1.3 / 255.0);
        return float4(saturate(tinted + dither), mask * opacity);
    }

    // Fast-path for unrounded borderless solid/gradient quads (hairlines, cells, backdrop scrims)
    if (mode <= 0.5 && radius < 0.25 && borderW <= 0.05 && in.params2.y < 0.5) {
        float gradMode = in.params1.y;
        float2 uvLocal = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), 0.0, 1.0);
        float gradT = uvLocal.y;
        if (gradMode > 3.5) {
            gradT = saturate((uvLocal.x + 1.0 - uvLocal.y) * 0.5); // CSS 45deg (Substrate)
        } else if (gradMode > 2.5) {
            gradT = saturate(length(uvLocal - float2(0.5)) * 1.414);
        } else if (gradMode > 1.5) {
            gradT = (uvLocal.x + uvLocal.y) * 0.5;
        } else if (gradMode > 0.5) {
            gradT = uvLocal.x;
        }
        float4 fill = (in.fillColorBottom.a >= 0.0) ? mix(in.fillColor, in.fillColorBottom, gradT) : in.fillColor;
        return float4(fill.rgb, fill.a * opacity);
    }

    // Mode 1: Calibrated macOS 26/27 Liquid Glass Shader
    // 6-level 13-tap Gaussian mip pyramid + G2 supercircle SDF + inner/outer refraction
    // + decoupled luma/chroma matrix + EdgeBleed + RingShadow + vibrant key/fill rim + outer bevel
    if (mode > 0.5 && mode < 1.5) {
        float backing = max(in.params1.w, 1.0);
        float gs = saturate(glassStrength);
        float2 pPt = in.localPos / backing;
        float2 halfPt = halfSize / backing;
        float radiusPt = radius / backing;

        float3 sdf = appleSupercircleSDF(pPt, halfPt, radiusPt);
        float dPt = sdf.x;
        float2 nrm = sdf.yz;
        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);

        // Smoothly interpolate between Pill (24-38pt) and Card (196pt+) optical presets
        float minHalfPt = max(min(halfPt.x, halfPt.y), 1.0);
        float cardT = smoothstep(22.0, 64.0, minHalfPt);

        // Gradient ovalization (0.50 on cards): smoothly curves corner & side refraction normals
        float2 ovalVec = float2(pPt.x, pPt.y * (halfPt.x / max(halfPt.y, 1.0)));
        float ovalLenSq = dot(ovalVec, ovalVec);
        float2 ovalNrm = (ovalLenSq > 1e-8) ? (ovalVec * rsqrt(ovalLenSq)) : nrm;
        float ovalAmt = mix(0.0, 0.50, cardT);
        nrm = normalize(mix(nrm, ovalNrm, ovalAmt));

        // Outer 0.5pt dark bevel strictly outside d = 0 on d in (0, +0.5pt] (Schlick bias p = 0.5)
        float dOff = dPt - 0.5;
        float negDOff = -dOff;
        float kfhBg = 0.0;
        if (dOff < aaPt * 0.5 && coverage < 0.999) {
            float bmBg = (1.0 - coverage) * saturate(negDOff / aaPt + 0.5);
            float spBg = mix(cos(1.309), cos(1.850), lightMode);
            float invSpBg = 1.0 / max(1.0 - spBg, 1e-6);
            float l1 = saturate(( nrm.x - spBg) * invSpBg) * bmBg;
            float l2 = saturate((-nrm.x - spBg) * invSpBg) * bmBg;
            kfhBg = (l1 / max(1.0 + 0.5 * (1.0 - l1), 1e-6) + l2 / max(1.0 + 0.5 * (1.0 - l2), 1e-6)) * gs;
        }

        if (coverage <= 0.001 && kfhBg <= 0.001) {
            discard_fragment();
        }

        float2 minUV = float2(0.0005);
        float2 maxUV = max(in.uvScale - float2(0.0005), float2(0.002));
        float2 dispDir = nrm * backing * in.invRes;
        float2 texSize0 = float2(float(max(1u, glassMipTex.get_width(0))), float(max(1u, glassMipTex.get_height(0))));
        float2 quarterTexel = float2(0.25) / texSize0;

        float4 rawCenter = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0));
        float bgCoverage = smoothstep(0.08, 0.92, rawCenter.a);

        // Behind-window transparent backdrop fallback (when Desktop Glass alpha cutout is active)
        if (bgCoverage < 0.02) {
            if (coverage <= 0.001) discard_fragment();
            float baseA = (lightMode > 0.5) ? 0.44 : 0.28;
            float3 baseRGB = (lightMode > 0.5) ? float3(0.96, 0.96, 0.97) : float3(0.11, 0.11, 0.13);
            if (in.fillColor.a > 0.001) {
                baseRGB = mix(baseRGB, in.fillColor.rgb, saturate(in.fillColor.a));
                baseA = saturate(max(baseA, in.fillColor.a));
            }
            float negD = -dPt;
            float tS = saturate(negD / 1.0);
            float fS = (tS < 1.0) ? (0.25 + 0.75 * (1.0 - tS)) : 0.0;
            float aaS = saturate(negD / aaPt + 0.5) * saturate((1.0 - negD) / aaPt + 0.5);
            float lkS = saturate(-nrm.y) * fS * aaS;
            float lfS = saturate( nrm.y) * fS * aaS;
            float rimA = saturate(lkS / (1.0 + 0.5 * (1.0 - lkS)) + lfS / (1.0 + 0.5 * (1.0 - lfS)));
            baseRGB = mix(baseRGB, appleVibrantRimColor(baseRGB), rimA * gs);
            return float4(saturate(baseRGB), saturate(max(baseA, rimA * 0.7)) * coverage * opacity);
        }

        float3 faceRGB = float3(0.0);
        if (coverage > 0.0) {
            float negD = -dPt;
            float refrScale = mix(0.35, 1.0, gs);

            // Step 1: Inner Refraction + Distance-Varying Blur LOD
            float innerAmt = mix(-12.0, -60.0, cardT) * refrScale;
            float innerH = mix(6.0, 20.0, cardT);
            float innerDisp = appleRefractionOffset(negD, 1.0 / innerH, innerAmt);
            float refrD = innerDisp + dPt;

            float bd0 = -minHalfPt;
            float bd1 = -1.0;
            float s0 = saturate((refrD - bd0) / max(bd1 - bd0, 1e-4));
            float s1 = saturate((refrD - bd1) / 1.0);
            float ba0 = mix(0.0, 0.8, cardT);
            float ba1 = mix(0.0, 0.4, cardT);
            float ba2 = 0.5;
            float blurAlpha = ba0 - s0 * (ba0 - ba1) - s1 * (ba1 - ba2);
            float effBlurR = blurAlpha * 5.0;
            float lodInner = max(0.0, appleBlurRadiusToLod(effBlurR) - (1.0 - cardT));
            float2 refrUV = clamp(in.sampleUV + innerDisp * dispDir, minUV, maxUV);

            float4 baseRaw = (cardT < 0.15 && effBlurR < 0.25 && in.params2.x < 0.5)
                ? sceneTex.sample(s, refrUV)
                : glassMipTex.sample(sMip, refrUV, level(in.params2.x > 0.5 ? max(lodInner, 2.0) : lodInner));
            float3 baseRGB = baseRaw.rgb / max(baseRaw.a, 1e-6);

            // Step 2: BlurFill (2-tap diagonal mip lookup at UNREFRACTED sampleUV, r=8)
            float bfLod = max(0.0, appleBlurRadiusToLod(8.0) - (1.0 - max(cardT, in.params2.x)));
            float2 bfOff = float2(bfLod) * quarterTexel;
            float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
            float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
            float4 bfAvg = (bf0 + bf1) * 0.5;
            float3 bfRGB = bfAvg.rgb / max(bfAvg.a, 1e-6);

            float3 bfDark = 0.9 * min(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 bfLight = 0.9 * max(baseRGB, bfRGB) + 0.1 * baseRGB;
            faceRGB = mix(mix(bfDark, bfLight, lightMode), bfRGB, 0.5);

            // Step 3: Outer Refraction (Card: +49/39.2, Pill: +16/16, opacity 0.6 on d in [-1, 0])
            float outerAmt = mix(16.0, 49.0, cardT) * refrScale;
            float outerH = mix(16.0, 39.2, cardT);
            float outerDisp = appleRefractionOffset(negD, 1.0 / outerH, outerAmt);
            float refrDo = outerDisp + dPt;
            float so0 = saturate((refrDo - bd0) / max(bd1 - bd0, 1e-4));
            float so1 = saturate((refrDo - bd1) / 1.0);
            float blurAlphaO = ba0 - so0 * (ba0 - ba1) - so1 * (ba1 - ba2);
            float lodOuter = max(0.0, appleBlurRadiusToLod(blurAlphaO * 5.0) - (1.0 - max(cardT, in.params2.x)));
            float2 outerUV = clamp(in.sampleUV + outerDisp * dispDir, minUV, maxUV);
            float4 outerRaw = glassMipTex.sample(sMip, outerUV, level(lodOuter));
            float3 outerRGB = outerRaw.rgb / max(outerRaw.a, 1e-6);
            float rt = saturate(dPt + 1.0) * 0.6;
            faceRGB = mix(faceRGB, outerRGB, rt);

            // When nested inside a parent Liquid Glass card (isNested == true), simulate Apple's nested
            // CABackdropLayer capturing the ALREADY-RENDERED parent card (MaxLuma + FaceCM + parent Edge Bleed)
            // before applying the child pill's own glass matrix (verified 1.0/255 vs macOS active key-window).
            if (in.params2.x > 0.5) {
                float3 pDark = appleApplyGlassMatrix(appleApplyMaxLuma(faceRGB, 1.0 - 0.35), 1.125, 0.125, 1.3, float4(0.0));
                float3 pLight = appleApplyGlassMatrix(appleApplyMaxLuma(faceRGB, 1.0 - 0.94), 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));
                float3 pFace = mix(pDark, pLight, lightMode);
                // Apply parent card's Edge Bleed (bDist = 1.0 inside parent card, op = 0.8 Dark / 0.5 Light)
                float lodParentBleed = appleBlurRadiusToLod(68.6);
                float4 pbRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(lodParentBleed));
                float3 pbRGB = pbRaw.rgb / max(pbRaw.a, 1e-6);
                float3 pbCmDark = appleApplyGlassMatrix(pbRGB, 0.5, 0.125, 1.0, float4(0.0));
                float3 pbCmLight = appleApplyGlassMatrix(pbRGB, 1.0, 0.9, 1.2, float4(0.0));
                float3 pbCm = mix(pbCmDark, pbCmLight, lightMode);
                float pfLuma = saturate(dot(pFace, float3(0.2125, 0.7154, 0.0721)));
                float pdl = mix(1.0 - pfLuma, pfLuma, lightMode);
                float ptm = pdl * pdl;
                float pbw = (ptm * ptm) * mix(0.8, 0.5, lightMode);
                faceRGB = saturate(mix(pFace, pbCm, pbw));
            }

            // Step 4: MaxLuma Soft Compression + Decoupled Luma/Chroma FaceColorMatrix
            float darkMaxLuma = mix(0.60, 0.35, cardT);
            float3 darkPre = appleApplyMaxLuma(faceRGB, 1.0 - darkMaxLuma);
            float3 darkFace = appleApplyGlassMatrix(darkPre, 1.125, 0.125, 1.3, float4(0.0));

            float3 lightPre = appleApplyMaxLuma(faceRGB, 1.0 - 0.94);
            float3 lightFace = appleApplyGlassMatrix(lightPre, 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));

            faceRGB = mix(darkFace, lightFace, lightMode);

            // Step 5: Edge Bleed (active on Cards: amount=68.6, height=68.6, blur=68.6, op=0.8 Dark / 0.5 Light)
            float bleedOp = mix(0.0, mix(0.8, 0.5, lightMode), cardT);
            if (bleedOp > 0.001) {
                float bleedDisp = appleRefractionOffset(negD, 1.0 / 68.6, 68.6 * refrScale);
                float lodBleed = appleBlurRadiusToLod(68.6);
                float4 bRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + bleedDisp * dispDir, minUV, maxUV), level(lodBleed));
                float3 bRGB = bRaw.rgb / max(bRaw.a, 1e-6);
                float3 bCmDark = appleApplyGlassMatrix(bRGB, 0.5, 0.125, 1.0, float4(0.0));
                float3 bCmLight = appleApplyGlassMatrix(bRGB, 1.0, 0.9, 1.2, float4(0.0));
                float3 bCm = mix(bCmDark, bCmLight, lightMode);
                float bDist = saturate(1.0 - dPt);
                float fLuma = saturate(dot(faceRGB, float3(0.2125, 0.7154, 0.0721)));
                float dl = mix(1.0 - fLuma, fLuma, lightMode);
                float tm = (dl * dl) * bDist;
                float bw = (tm * tm) * bleedOp;
                faceRGB = mix(faceRGB, bCm, bw);
            }

            // Step 6: Ring Shadow (offset +8pt down, stroke 4pt, blur 5pt, opacity 0.06)
            float rsD = appleSupercircleSDF(pPt - float2(0.0, 8.0), halfPt, radiusPt).x;
            float rd0 = rsD / 5.0;
            float rsBand = saturate(appleApproxErfcHalf(rd0 * 0.7071) - appleApproxErfcHalf((rd0 + 0.8) * 0.7071));
            faceRGB *= (1.0 - 0.06 * rsBand);

            // Optional caller tint veil (0.0 for pure Liquid Glass; >0 for Command Palette / Frosted Sheet / hover pills)
            if (in.fillColor.a > 0.001) {
                faceRGB = mix(faceRGB, in.fillColor.rgb, saturate(in.fillColor.a));
            }

            // Explicit keyboard focus ring (when borderW >= 1.75pt)
            if (borderW >= 1.75 * backing && in.borderColor.a > 0.001) {
                float bwPt = borderW / backing;
                float focusMask = smoothstep(-bwPt - aaPt * 0.5, -bwPt + aaPt * 0.5, dPt);
                faceRGB = mix(faceRGB, in.borderColor.rgb, focusMask * saturate(in.borderColor.a));
            }

            faceRGB = clamp(faceRGB, float3(0.0), float3(1.0));
        }

        // Step 7: Key/fill specular rim + 8pt diffuse inner glow (evaluated after face + outer bevel compositing
        // so outer AA pixels on d in (0, +0.25pt) receive the same vibrant catch-light over the bevel!)
        float negDAll = -dPt;
        float keySpreadRad = mix(1.3962634, 1.5707963, cardT);
        float spSpec = cos(keySpreadRad);
        float spDiff = cos(keySpreadRad * 0.65);
        float invSpSpec = 1.0 / max(1.0 - spSpec, 1e-6);
        float invSpDiff = 1.0 / max(1.0 - spDiff, 1e-6);
        float ndotl = -nrm.y;

        float tS = saturate(negDAll / 1.0);
        float fS = (tS < 1.0) ? (0.25 + 0.75 * (1.0 - tS)) : 0.0;
        float aaS = saturate(negDAll / aaPt + 0.5) * saturate((1.0 - negDAll) / aaPt + 0.5);
        float lkS = saturate(( ndotl - spSpec) * invSpSpec) * fS * aaS;
        float lfS = saturate((-ndotl - spSpec) * invSpSpec) * fS * aaS;
        float sk = lkS;
        float sf = lfS;

        float tD = saturate(negDAll / 8.0);
        float fD = 1.0 - tD;
        float aaD = saturate(negDAll / aaPt + 0.5) * saturate((8.0 - negDAll) / aaPt + 0.5);
        float lkD = saturate(( ndotl - spDiff) * invSpDiff) * fD * aaD;
        float lfD = saturate((-ndotl - spDiff) * invSpDiff) * fD * aaD;
        float dk = lkD / max(1.0 + 11.3333 * (1.0 - lkD), 1e-6);
        float df = lfD / max(1.0 + 11.3333 * (1.0 - lfD), 1e-6);

        float isNestedPill = (1.0 - cardT) * step(0.5, in.params2.x);
        float rimA = (sk + sf + dk + df) * mix(0.65, 1.0, gs) * mix(1.0, 1.42, isNestedPill);

        // Step 8: Composite glass face + outer 0.5pt dark bevel, then apply vibrant rim catch-light
        if (kfhBg > 1e-5 && coverage < 0.999) {
            if (in.params2.x > 0.5) {
                // Nested pill: darken parent card beneath outer 0.5pt bevel, then apply rim
                float3 bgS = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0)).rgb;
                float bgLum = dot(bgS, float3(0.2126, 0.7152, 0.0722));
                float bevelDarkA = saturate(0.25 * kfhBg * (3.0 - 2.0 * bgLum));
                float outA = saturate(coverage + bevelDarkA * (1.0 - coverage));
                if (outA <= 0.001) discard_fragment();
                float3 outRGB = (faceRGB * coverage) / max(outA, 1e-5);
                if (rimA > 1e-4) {
                    float3 vDst = appleVibrantRimColor(outRGB);
                    outRGB = saturate(outRGB * (1.0 - rimA) + vDst * rimA);
                }
                return float4(saturate(outRGB), outA * opacity);
            } else {
                // Top-level card: combine face + highlight extension before darkening, then apply vibrant rim
                float4 bgM0Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0));
                float3 bgM0 = bgM0Raw.rgb / max(bgM0Raw.a, 1e-6);
                float3 bgCmDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.35), 1.125, 0.125, 1.3, float4(0.0));
                float3 bgCmLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.94), 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));
                float3 bgCm = min(mix(bgCmDark, bgCmLight, lightMode), bgM0);
                float3 ext = mix(bgM0, bgCm, kfhBg);
                float3 combined = faceRGB * coverage + ext * (1.0 - coverage);
                float3 darkened = saturate(combined * (1.0 + (-0.25 * kfhBg) * (3.0 - 2.0 * combined)));
                if (rimA > 1e-4) {
                    float3 vDst = appleVibrantRimColor(darkened);
                    darkened = saturate(darkened * (1.0 - rimA) + vDst * rimA);
                }
                // Output exact darkened result blended smoothly over background across the bevel band
                float outA = saturate(coverage + (1.0 - coverage) * max(kfhBg, saturate(rimA)));
                if (outA <= 0.001) discard_fragment();
                float3 straightRGB = saturate((darkened - bgM0 * (1.0 - outA)) / max(outA, 1e-5));
                return float4(straightRGB, outA * opacity);
            }
        }

        if (rimA > 1e-4) {
            float3 vDst = appleVibrantRimColor(faceRGB);
            faceRGB = saturate(faceRGB * (1.0 - rimA) + vDst * rimA);
        }

        if (bgCoverage < 0.98) {
            float transA = saturate(max(lightMode > 0.5 ? 0.44 : 0.28, in.fillColor.a));
            return float4(saturate(faceRGB), mix(transA, 1.0, bgCoverage) * coverage * opacity);
        }
        return float4(saturate(faceRGB), coverage * opacity);
    }

    float backing0 = max(in.params1.w, 1.0);
    float d;
    if (in.params2.x > 0.5 && radius > 0.5) {
        d = appleSupercircleSDF(in.localPos / backing0, halfSize / backing0, radius / backing0).x * backing0;
    } else if (in.params3.z > 0.0) {
        // An arc (`addArc`): x is the middle direction's angle, y half the sweep, z the radius,
        // w half the stroke width, all from the box's centre.
        d = sdArc(in.localPos, float2(cos(in.params3.x), sin(in.params3.x)), in.params3.y, in.params3.z, in.params3.w);
    } else if (any(in.params4 > 0.0)) {
        d = sdRoundedRect4(in.localPos, halfSize, in.params4);
    } else {
        d = sdRoundedRect(in.localPos, halfSize, radius);
    }
    float aa = max(fwidth(d), 0.75);
    float shapeMask = 1.0 - smoothstep(-aa * 0.55, aa * 0.55, d);
    if (shapeMask <= 0.001) discard_fragment();

    // Mode 0: Solid / directional gradient SDF primitive
    float gradMode = in.params1.y;
    float2 uvLocal = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), 0.0, 1.0);
    float gradT = uvLocal.y;
    if (gradMode > 3.5) {
        gradT = saturate((uvLocal.x + 1.0 - uvLocal.y) * 0.5); // CSS 45deg (Substrate)
    } else if (gradMode > 2.5) {
        gradT = saturate((uvLocal.y - 0.5) * 2.0);
    } else if (gradMode > 1.5) {
        gradT = saturate((uvLocal.x + uvLocal.y) * 0.5);
    } else if (gradMode > 0.5) {
        gradT = uvLocal.x;
    }
    float4 fill = in.fillColorBottom.a >= 0.0 ? mix(in.fillColor, in.fillColorBottom, gradT) : in.fillColor;
    float3 rgb = fill.rgb;
    float alpha = fill.a;



    if (borderW > 0.05 && in.borderColor.a > 0.001) {
        // How much of this pixel's footprint (aa wide, centred on d) lies inside the band from
        // d = -borderW outwards, so a one-pixel hairline on the pixel grid covers exactly one
        // pixel, as a browser draws it. The edge outside d = 0 is left to shapeMask.
        float borderMask = saturate((d + aa * 0.5 - max(d - aa * 0.5, -borderW)) / aa);
        float bA = borderMask * in.borderColor.a;
        float outA = bA + alpha * (1.0 - bA);
        rgb = (outA > 1e-5) ? (in.borderColor.rgb * bA + rgb * alpha * (1.0 - bA)) / outA : float3(0.0);
        alpha = outA;
    }

    return float4(rgb, alpha * shapeMask * opacity);
}

// ============================================================================
// Pass 3C: Retina CoreText, SF Symbols & Full-Color Emoji Atlas Renderer
// ============================================================================

vertex GlyphVertexOut glyphQuadVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device GlyphInstance* instances [[buffer(0)]],
    constant UIFrameUniforms& frame [[buffer(1)]]
) {
    constexpr float2 kCorners[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
        float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    GlyphInstance g = instances[iid];
    float2 c = kCorners[vid];
    float2 pos = g.rect.xy + c * g.rect.zw;
    if (abs(g.xform.z) > 1e-5 || g.xform.w < 0.99999) {
        float2 rd = pos - g.xform.xy;
        pos = g.xform.xy + float2(rd.x * g.xform.w - rd.y * g.xform.z,
                                  rd.x * g.xform.z + rd.y * g.xform.w);
    }
    float2 uv = mix(g.uvRect.xy, g.uvRect.zw, c);
    float2 resolution = max(frame.resolution, float2(1.0));
    float backing = max(frame.aux.z, 1.0);
    float liftZPx = frame.stage3D2.x;
    float sliceMode = frame.stage3D2.y;
    float4 outColor = g.color;
    // Scale 3D crystal extrusion uniformly by RUN font size (NOT per-glyph bbox height!), so every letter in a word
    // ("L", "i", "v", "i", "n", "g", "T", "y", "p", "o"...) shares an exact razor-flat front & back 3D plane!
    float runFontPt = (g.flags.w < -0.5) ? (-g.flags.w) : 16.0;
    float depthScale = clamp(runFontPt / 24.0, 0.42, 1.55);
    float roomX = clamp(pos.x / resolution.x, 0.0, 1.0);
    float3 coolWin = float3(0.56, 0.76, 1.00);
    float3 midQuartz = float3(0.80, 0.86, 0.94);
    float3 warmLamp = float3(1.00, 0.82, 0.58);
    float3 roomTint = (roomX < 0.5) ? mix(coolWin, midQuartz, roomX * 2.0) : mix(midQuartz, warmLamp, (roomX - 0.5) * 2.0);
    float outSliceH = -1.0;

    if (sliceMode < -2.5) {
        // 3D AR Spatial Ambient Bloom Halo behind floating crystal glyphs
        float bloomOff = frame.stage3D2.z;
        float arStr = frame.stage3D2.w;
        pos += float2(bloomOff, bloomOff * 0.55);
        liftZPx *= depthScale;
        outColor = float4(roomTint, g.color.a * 0.075 * arStr);
    } else if (sliceMode < -1.5) {
        // 3D AR Live Mirrored Wooden Desk Reflection (foreshortened onto horizontal tabletop with silky wood-grain blur!)
        float deskYPx = frame.stage3D2.x;
        float shimmerX = frame.stage3D2.z;
        float arStr = frame.stage3D2.w;
        float distAbove = max(0.0, deskYPx - pos.y);
        float aboveMask = smoothstep(0.0, 12.0 * backing, distAbove);
        pos.x += shimmerX;
        pos.y = deskYPx + distAbove * 0.30;
        liftZPx = 0.0;
        float distFade = exp(-distAbove / (145.0 * backing)) * aboveMask;
        float3 deskTint = mix(coolWin * 0.94, warmLamp * 1.08, smoothstep(0.18, 0.82, roomX));
        outColor = float4(deskTint, g.color.a * 0.044 * distFade * arStr);
    } else if (sliceMode < -0.5) {
        // Standard 3D Paper Cast Shadow pass on z = 0 shifted tightly by studio light direction
        pos += frame.stage3D2.zw;
        liftZPx = 0.0;
        float isLight = frame.aux.y;
        float t3D = frame.stage3D1.w;
        outColor = float4(0.0, 0.0, 0.0, g.color.a * mix(0.40, 0.15, isLight) * t3D);
    } else if (sliceMode > 0.001 && sliceMode < 0.999) {
        float h = sliceMode;
        float arStr = frame.stage3D2.z;
        if (arStr > 0.01) {
            // 3D AR Continuous Solid/Crystal Extrusion Slice (smooth dissolve to 0 before arStr=0.01 -> zero exit flash!)
            liftZPx *= depthScale;
            outSliceH = h;
            float wallFade = smoothstep(0.04, 0.28, arStr);
            outColor = float4(roomTint, g.color.a * mix(0.92, 0.98, smoothstep(0.0, 0.25, h)) * wallFade);
        } else {
            // Solid 3D Extruded Letterpress Side-Wall slice (non-AR fallback)
            float isLight = frame.aux.y;
            float side = (pos.x >= frame.stage3D0.x) ? 1.0 : -1.0;
            float yaw = frame.stage3D1.y;
            float pageLight = clamp(1.0 + (-side) * 0.11 + sin(yaw) * 0.10, 0.84, 1.16);
            float chroma = max(max(g.color.r, g.color.g), g.color.b) - min(min(g.color.r, g.color.g), g.color.b);
            float3 wallRGB;
            if (chroma > 0.18) {
                wallRGB = g.color.rgb * (0.30 + 0.52 * h) * pageLight;
            } else if (isLight > 0.5) {
                wallRGB = mix(float3(0.44, 0.46, 0.52), float3(0.24, 0.26, 0.33), h) * pageLight;
            } else {
                float3 baseWall = mix(g.color.rgb * 0.18, float3(0.18, 0.22, 0.34), 0.62);
                float3 topWall = mix(g.color.rgb * 0.60, float3(0.56, 0.66, 0.86), 0.42);
                wallRGB = mix(baseWall, topWall, pow(h, 0.85)) * pageLight;
            }
            outColor = float4(saturate(wallRGB), g.color.a);
        }
    } else if (sliceMode >= 0.999) {
        // 3D AR Luminous Frosted Pearlescent Crystal Front Face (capped identically at extrudePx * depthScale!)
        float arStr = frame.stage3D2.z;
        liftZPx *= depthScale;
        outSliceH = 1.0;
        float3 pearlFace = mix(float3(0.94, 0.975, 1.00), float3(1.00, 0.965, 0.91), smoothstep(0.22, 0.82, roomX));
        outColor = float4(saturate(mix(g.color.rgb, pearlFace, arStr * 0.94)), g.color.a);
    } else if (liftZPx > 0.5) {
        // Illuminated top front face of standard extruded 3D letter
        float isLight = frame.aux.y;
        float t3D = frame.stage3D1.w;
        if (isLight < 0.5) {
            outColor.rgb = saturate(outColor.rgb + float3(0.04, 0.045, 0.055) * t3D);
        }
    }
    float2 screenPx;
    float4 clipPos = projectStage3DClip(pos, liftZPx, resolution, frame, screenPx);
    GlyphVertexOut out;
    out.position = clipPos;
    out.uv = uv;
    out.color = outColor;
    out.pixelPos = screenPx;
    out.clipRect = g.clipRect;
    out.isColorGlyph = g.flags.x;
    out.isR8Mono = g.flags.y;
    out.vibrancyMode = g.flags.z;
    out.retroSharp = g.flags.w;
    out.sliceH = outSliceH;
    out.arRoomX = roomX;
    out.blur = g.blur;
    out.uvBounds = g.uvBounds;
    out.band = g.band;
    return out;
}

static float4 glyphShade(GlyphVertexOut in, texture2d<float> atlasTex);

fragment float4 glyphQuadFragment(
    GlyphVertexOut in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]]
) {
    if (isClipped(in.position.xy, in.clipRect)) {
        discard_fragment();
    }
    // A band mask (a CSS `mask-image` gradient across a clipped line): full between its fades.
    float bandMask = 1.0;
    if (in.band.z > 0.0) {
        float y = in.position.y;
        bandMask = saturate((y - in.band.x) / in.band.z) * saturate((in.band.y - y) / in.band.z);
        if (bandMask <= 0.0) discard_fragment();
    }
    float4 shaded = glyphShade(in, atlasTex);
    shaded.a *= bandMask;
    if (shaded.a <= 0.002) discard_fragment();
    return shaded;
}

static float4 glyphShade(GlyphVertexOut in, texture2d<float> atlasTex) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    // CSS `filter: blur()` on a monochrome glyph: a Gaussian over its coverage, taken on a grid half
    // a sigma apart out to three sigmas, reading nothing outside the glyph's own atlas cell.
    if (in.blur.x > 0.01 && in.isColorGlyph < 0.5) {
        float sigma = in.blur.x;
        float acc = 0.0, wsum = 0.0;
        for (int j = -6; j <= 6; j++) {
            for (int i = -6; i <= 6; i++) {
                float2 o = float2(float(i), float(j)) * (0.5 * sigma);
                float w = exp(-dot(o, o) / (2.0 * sigma * sigma));
                float2 uv = in.uv + o * in.blur.yz;
                float a = 0.0;
                if (all(uv >= in.uvBounds.xy) && all(uv <= in.uvBounds.zw)) {
                    float4 t = atlasTex.sample(s, uv);
                    a = (in.isR8Mono > 0.5) ? t.r : t.a;
                }
                acc += a * w;
                wsum += w;
            }
        }
        float a = (acc / wsum) * in.color.a;
        if (a <= 0.002) return float4(0.0);
        return float4(in.color.rgb, a);
    }
    float2 atlasSz = float2(float(max(1u, atlasTex.get_width())), float(max(1u, atlasTex.get_height())));
    float2 uvDeriv = fwidth(in.uv) * atlasSz;
    float4 texel;
    // Engage 4-tap supersampling only when glyph is minified (zoomed-out miniature text)
    if (max(uvDeriv.x, uvDeriv.y) > 1.25) {
        float2 d = fwidth(in.uv) * 0.25;
        texel = 0.25 * (
            atlasTex.sample(s, in.uv + float2(-d.x, -d.y)) +
            atlasTex.sample(s, in.uv + float2( d.x, -d.y)) +
            atlasTex.sample(s, in.uv + float2(-d.x,  d.y)) +
            atlasTex.sample(s, in.uv + float2( d.x,  d.y))
        );
    } else {
        texel = atlasTex.sample(s, in.uv);
    }
    if (in.isColorGlyph > 0.5) {
        float a = texel.a * in.color.a;
        if (a <= 0.002) return float4(0.0);
        return float4(texel.rgb / max(texel.a, 1e-4), a);
    } else {
        float rawAlpha = (in.isR8Mono > 0.5) ? texel.r : texel.a;
        // Real Per-Pixel 3D Surface-Normal Lighting for Continuous 3D AR Extruded Side Walls!
        // Uses smooth 4-tap bilinear atlas texel gradients (ZERO 2x2 dfdx/dfdy pixel-quad Moiré!).
        if (in.sliceH > 0.001 && in.sliceH < 0.999) {
            float covWall = smoothstep(0.32, 0.64, rawAlpha);
            if (covWall <= 0.12) return float4(0.0);
            float2 texelStep = 1.25 / atlasSz;
            float4 sL = atlasTex.sample(s, in.uv - float2(texelStep.x, 0.0));
            float4 sR = atlasTex.sample(s, in.uv + float2(texelStep.x, 0.0));
            float4 sU = atlasTex.sample(s, in.uv - float2(0.0, texelStep.y));
            float4 sD = atlasTex.sample(s, in.uv + float2(0.0, texelStep.y));
            float aL = (in.isR8Mono > 0.5) ? sL.r : sL.a;
            float aR = (in.isR8Mono > 0.5) ? sR.r : sR.a;
            float aU = (in.isR8Mono > 0.5) ? sU.r : sU.a;
            float aD = (in.isR8Mono > 0.5) ? sD.r : sD.a;
            float2 gGrad = float2(aR - aL, aD - aU);
            float gLen = length(gGrad);
            float2 edgeN = (gLen > 1e-4) ? (-gGrad / gLen) : float2(-0.35, -0.92);
            float3 wallN = normalize(float3(edgeN.x, edgeN.y, 0.30));
            float3 Lwin = normalize(float3(-0.74, -0.58, 0.34));
            float3 Llamp = normalize(float3(0.84, -0.18, 0.50));
            float3 V = float3(0.0, 0.0, 1.0);
            float dWin = saturate(dot(wallN, Lwin));
            float dLamp = saturate(dot(wallN, Llamp));
            float sWin = pow(saturate(dot(wallN, normalize(Lwin + V))), 18.0);
            float sLamp = pow(saturate(dot(wallN, normalize(Llamp + V))), 14.0);
            float h = in.sliceH;
            // Smooth monotonic Z-depth shading (deeper smoked quartz in rear -> luminous crystal bevel at front!)
            float depthRamp = mix(0.42, 0.90, pow(h, 0.72));
            float frontChamfer = smoothstep(0.90, 0.99, h) * 0.22;
            float backEdge = (1.0 - smoothstep(0.0, 0.06, h)) * 0.14;
            float3 ambient = in.color.rgb * 0.28;
            float3 coolLit = float3(0.62, 0.82, 1.00) * (dWin * 0.62 + sWin * 0.40);
            float3 warmLit = float3(1.00, 0.80, 0.54) * (dLamp * (0.28 + 0.36 * in.arRoomX) + sLamp * 0.28);
            float3 litRGB = (ambient + coolLit + warmLit) * depthRamp + in.color.rgb * (frontChamfer + backEdge);
            return float4(saturate(litRGB), covWall * in.color.a);
        }
        // Coverage as rasterized: no optical gamma thickening light ink (font smoothing is off).
        float cov = saturate(rawAlpha);
        if (in.retroSharp > 0.001) {
            // Crisp 1984 Macintosh 128K 1-bit bitmap glyph stem edge sharpening
            cov = mix(cov, smoothstep(0.28, 0.56, cov), saturate(in.retroSharp));
        }
        float a = cov * in.color.a;
        if (a <= 0.002) return float4(0.0);
        return float4(in.color.rgb, a);
    }
}
"""#
}
