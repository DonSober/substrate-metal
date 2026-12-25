import CoreGraphics
import Foundation
import Metal
import simd

// MARK: - GPU Structs (16-byte aligned, matched 1:1 with ZeroKitShaders.swift)

public struct BlurUniformsGPU {
    public var texelSize: SIMD2<Float>
    public var maxUV: SIMD2<Float>
    public var offset: Float
    public var pad0: Float = 0
    public var pad1: Float = 0
    public var pad2: Float = 0

    public init(texelSize: SIMD2<Float>, maxUV: SIMD2<Float>, offset: Float) {
        self.texelSize = texelSize
        self.maxUV = maxUV
        self.offset = offset
    }
}

public struct BlitUniformsGPU {
    public var uvScale: SIMD2<Float>
    public var pad: SIMD2<Float> = .zero

    public init(uvScale: SIMD2<Float>) {
        self.uvScale = uvScale
    }
}

public struct UIFrameUniformsGPU {
    public var resolution: SIMD2<Float>
    public var uvScale: SIMD2<Float>
    public var aux: SIMD4<Float> = .zero
    public var stage3D0: SIMD4<Float> = .zero // (centerPx.x, centerPx.y, perspDistPx, scaleFactor)
    public var stage3D1: SIMD4<Float> = .zero // (pitchRad, yawRad, foldRad, amount)
    public var stage3D2: SIMD4<Float> = .zero // (extrudeLiftPx, sliceMode, auxX, auxY)

    public init(
        resolution: SIMD2<Float>,
        uvScale: SIMD2<Float>,
        aux: SIMD4<Float> = .zero,
        stage3D0: SIMD4<Float> = .zero,
        stage3D1: SIMD4<Float> = .zero,
        stage3D2: SIMD4<Float> = .zero
    ) {
        self.resolution = resolution
        self.uvScale = uvScale
        self.aux = aux
        self.stage3D0 = stage3D0
        self.stage3D1 = stage3D1
        self.stage3D2 = stage3D2
    }
}

/// N-Body Liquid-Crystal SDF field uniforms (up to 10 capsules/orbs + 3 capillary ripple impulses + 2 stacked shadows, 464 bytes).
public struct LiquidFieldUniformsGPU: Sendable {
    public var meta: SIMD4<Float>      // x: count (0..10), y: smoothKPt, z: frost (0..1), w: rippleCount (0..3)
    public var shapes0: SIMD4<Float>   // cx, cy, halfW, halfH (in pt)
    public var shapes1: SIMD4<Float>
    public var shapes2: SIMD4<Float>
    public var shapes3: SIMD4<Float>
    public var shapes4: SIMD4<Float>
    public var shapes5: SIMD4<Float>
    public var shapes6: SIMD4<Float>
    public var shapes7: SIMD4<Float>
    public var shapes8: SIMD4<Float>
    public var shapes9: SIMD4<Float>
    public var radii0: SIMD4<Float>    // x: radiusPt, y: sinA, z: cosA, w: jiggleScale
    public var radii1: SIMD4<Float>
    public var radii2: SIMD4<Float>
    public var radii3: SIMD4<Float>
    public var radii4: SIMD4<Float>
    public var radii5: SIMD4<Float>
    public var radii6: SIMD4<Float>
    public var radii7: SIMD4<Float>
    public var radii8: SIMD4<Float>
    public var radii9: SIMD4<Float>
    public var ripple0: SIMD4<Float>   // xy: centerPt, z: ageSeconds, w: amplitude
    public var ripple1: SIMD4<Float>
    public var ripple2: SIMD4<Float>
    public var style: SIMD4<Float>     // x: lightMode, y: time, z: stacked shadow count (0..2), w: grounded shadow strength
    public var shadowGeom0: SIMD4<Float> // stacked shadows, first on top: offset x, y (pt), blur (pt, CSS), unused
    public var shadowGeom1: SIMD4<Float>
    public var shadowColor0: SIMD4<Float> // straight-alpha RGBA
    public var shadowColor1: SIMD4<Float>

    public static let empty = LiquidFieldUniformsGPU(
        meta: .zero,
        shapes0: .zero, shapes1: .zero, shapes2: .zero, shapes3: .zero, shapes4: .zero,
        shapes5: .zero, shapes6: .zero, shapes7: .zero, shapes8: .zero, shapes9: .zero,
        radii0: .zero, radii1: .zero, radii2: .zero, radii3: .zero, radii4: .zero,
        radii5: .zero, radii6: .zero, radii7: .zero, radii8: .zero, radii9: .zero,
        ripple0: .zero, ripple1: .zero, ripple2: .zero,
        style: .zero,
        shadowGeom0: .zero, shadowGeom1: .zero, shadowColor0: .zero, shadowColor1: .zero
    )

    /// Scales every shape, its place and its shadows about `pivot` (`withScale`).
    mutating func scaleShapes(by factor: Float, about pivot: SIMD2<Float>) {
        func shape(_ s: SIMD4<Float>) -> SIMD4<Float> {
            SIMD4(pivot.x + (s.x - pivot.x) * factor, pivot.y + (s.y - pivot.y) * factor, s.z * factor, s.w * factor)
        }
        for row in [\Self.shapes0, \.shapes1, \.shapes2, \.shapes3, \.shapes4, \.shapes5, \.shapes6, \.shapes7,
                    \.shapes8, \.shapes9] { self[keyPath: row] = shape(self[keyPath: row]) }
        for row in [\Self.radii0, \.radii1, \.radii2, \.radii3, \.radii4, \.radii5, \.radii6, \.radii7,
                    \.radii8, \.radii9] { self[keyPath: row].x *= factor }
        shadowGeom0 *= factor
        shadowGeom1 *= factor
    }
}

/// One shadow of a liquid field, as CSS `box-shadow` describes it (in points): it follows the
/// field's fused outline, and isn't drawn beneath the glass.
public struct LiquidFieldShadow: Sendable, Equatable {
    public var color: SIMD4<Float>
    public var offsetPt: SIMD2<Float>
    /// CSS blur radius: a Gaussian with σ = blur / 2.
    public var blurPt: Float

    public init(color: SIMD4<Float>, offsetPt: SIMD2<Float>, blurPt: Float) {
        self.color = color
        self.offsetPt = offsetPt
        self.blurPt = blurPt
    }
}

/// Optional homogeneous `1/w` 3D perspective & open-book V-fold camera transform applied on the GPU
/// to selected render layers (e.g. `.baseChrome`), paired with exact closed-form CPU ray–plane
/// `project` / `unproject` so live text editing, selection, and orb dragging remain 1:1 in 3D.
public struct StagePerspective3D: Equatable, Sendable {
    public var amount: Float          // 0 = flat 2D, 1 = full 3D
    public var centerPt: SIMD2<Float> // Spread center in pt (spine lies at x = centerPt.x)
    public var pitchRad: Float        // X tilt (+ tilts top away from viewer, bottom toward viewer)
    public var yawRad: Float          // Y orbit/parallax rotation
    public var foldRad: Float         // Open-book V-fold angle per side around spine x = centerPt.x
    public var scaleFactor: Float     // Gentle camera pull-back (e.g. 0.90 at full 3D)
    public var perspDistPt: Float     // Focal distance in pt (e.g. 1350.0)
    public var glyphExtrudeDepthPt: Float // 3D extruded glyph thickness along page normal (0 = flat 2D ink)
    public var arCrystalStrength: Float   // 0 = standard, 0..1 = translucent 3D AR crystal/glass glyphs with room lighting
    public var arDeskHorizonYPt: Float    // > 0 = Y horizon (pt) of reflective desk surface for live mirrored reflections
    public var layerMask: UInt8       // Bitmask of affected RenderLayers

    public static let flat = StagePerspective3D(
        amount: 0,
        centerPt: .zero,
        pitchRad: 0,
        yawRad: 0,
        foldRad: 0,
        scaleFactor: 1.0,
        perspDistPt: 1350.0,
        glyphExtrudeDepthPt: 0.0,
        arCrystalStrength: 0.0,
        arDeskHorizonYPt: 0.0,
        layerMask: 0
    )

    public init(
        amount: Float,
        centerPt: SIMD2<Float>,
        pitchRad: Float,
        yawRad: Float,
        foldRad: Float,
        scaleFactor: Float = 1.0,
        perspDistPt: Float = 1350.0,
        glyphExtrudeDepthPt: Float = 0.0,
        arCrystalStrength: Float = 0.0,
        arDeskHorizonYPt: Float = 0.0,
        layerMask: UInt8 = 1 << RenderLayer.baseChrome.rawValue
    ) {
        self.amount = amount
        self.centerPt = centerPt
        self.pitchRad = pitchRad
        self.yawRad = yawRad
        self.foldRad = foldRad
        self.scaleFactor = scaleFactor
        self.perspDistPt = max(200.0, perspDistPt)
        self.glyphExtrudeDepthPt = max(0.0, glyphExtrudeDepthPt)
        self.arCrystalStrength = max(0.0, min(1.0, arCrystalStrength))
        self.arDeskHorizonYPt = max(0.0, arDeskHorizonYPt)
        self.layerMask = layerMask
    }

    public func isActive(forLayer layerIndex: Int) -> Bool {
        amount > 0.0001 && ((layerMask & (1 << UInt8(layerIndex))) != 0)
    }

    /// Exact CPU mirror of the GPU vertex shader's 3D open-book projection with page-normal Z-lift.
    /// Returns projected screen point in pt AND homogeneous `w` (for perspective radius scaling).
    public func project(pagePt: CGPoint, liftZPt: Float = 0) -> (screenPt: CGPoint, w: Float) {
        guard amount > 0.0001 else { return (pagePt, 1.0) }
        let dx = Float(pagePt.x) - centerPt.x
        let dy = Float(pagePt.y) - centerPt.y

        let cf = cosf(foldRad), sf = sinf(foldRad)
        let side: Float = dx >= 0 ? 1.0 : -1.0
        let bx = dx * cf - side * sf * liftZPt
        let by = dy
        let bz = -abs(dx) * sf - cf * liftZPt

        let cp = cosf(pitchRad), sp = sinf(pitchRad)
        let y1 = by * cp + bz * sp
        let z1 = -by * sp + bz * cp

        let cy = cosf(yawRad), sy = sinf(yawRad)
        let x2 = bx * cy + z1 * sy
        let y2 = y1
        let z2 = -bx * sy + z1 * cy

        let w = max(0.28, 1.0 + z2 / perspDistPt)
        let screenX = centerPt.x + (x2 * scaleFactor) / w
        let screenY = centerPt.y + (y2 * scaleFactor) / w
        return (CGPoint(x: CGFloat(screenX), y: CGFloat(screenY)), w)
    }

    /// Exact closed-form ray–plane inverse of `project(pagePt:liftZPt:)` across both hinged book pages.
    public func unproject(screenPt: CGPoint, liftZPt: Float = 0) -> CGPoint {
        guard amount > 0.0001 else { return screenPt }
        let sfInv = 1.0 / max(0.05, scaleFactor)
        let u = (Float(screenPt.x) - centerPt.x) * sfInv
        let v = (Float(screenPt.y) - centerPt.y) * sfInv

        let cp = cosf(pitchRad), sp = sinf(pitchRad)
        let cy = cosf(yawRad), sy = sinf(yawRad)

        func inverseRotate(_ p: SIMD3<Float>) -> SIMD3<Float> {
            // Undo yaw (-yaw), then undo pitch (-pitch)
            let rx = p.x * cy - p.z * sy
            let ry = p.y
            let rz = p.x * sy + p.z * cy
            return SIMD3<Float>(rx, ry * cp - rz * sp, ry * sp + rz * cp)
        }

        let ob = inverseRotate(SIMD3<Float>(0, 0, -perspDistPt))
        let db = inverseRotate(SIMD3<Float>(u, v, perspDistPt))

        let cf = max(0.1, cosf(foldRad)), sf = sinf(foldRad)

        // Right page plane (dx >= 0): bx*sin(fold) + bz*cos(fold) = -liftZ
        let numR = -liftZPt - (ob.x * sf + ob.z * cf)
        let denR = db.x * sf + db.z * cf
        if abs(denR) > 1e-5 {
            let wR = numR / denR
            let bxR = ob.x + wR * db.x
            let dxR = (bxR + sf * liftZPt) / cf
            if dxR >= -0.01 {
                let dyR = ob.y + wR * db.y
                return CGPoint(x: CGFloat(centerPt.x + dxR), y: CGFloat(centerPt.y + dyR))
            }
        }

        // Left page plane (dx <= 0): -bx*sin(fold) + bz*cos(fold) = -liftZ
        let numL = -liftZPt - (-ob.x * sf + ob.z * cf)
        let denL = -db.x * sf + db.z * cf
        if abs(denL) > 1e-5 {
            let wL = numL / denL
            let bxL = ob.x + wL * db.x
            let dxL = (bxL - sf * liftZPt) / cf
            let dyL = ob.y + wL * db.y
            return CGPoint(x: CGFloat(centerPt.x + dxL), y: CGFloat(centerPt.y + dyL))
        }
        return screenPt
    }
}

public struct CutoutUniformsGPU {
    public var rect: SIMD4<Float>
    public var resolution: SIMD2<Float>
    public var radiusPx: Float
    public var opacity: Float

    public init(rect: SIMD4<Float>, resolution: SIMD2<Float>, radiusPx: Float, opacity: Float) {
        self.rect = rect
        self.resolution = resolution
        self.radiusPx = radiusPx
        self.opacity = opacity
    }
}

public struct ScrollEdgePocketUniformsGPU {
    public var resolution: SIMD2<Float>
    public var uvScale: SIMD2<Float>
    public var boundsX: SIMD2<Float>
    public var cutoffPt: Float
    public var maskSigmaPt: Float
    public var backingScale: Float
    public var intensity: Float
    public var isLightMode: Float
    public var pad0: Float = 0
    public var tintColor: SIMD4<Float>

    public init(
        resolution: SIMD2<Float>,
        uvScale: SIMD2<Float>,
        boundsX: SIMD2<Float>,
        cutoffPt: Float,
        maskSigmaPt: Float,
        backingScale: Float,
        intensity: Float,
        isLightMode: Float,
        tintColor: SIMD4<Float>
    ) {
        self.resolution = resolution
        self.uvScale = uvScale
        self.boundsX = boundsX
        self.cutoffPt = cutoffPt
        self.maskSigmaPt = maskSigmaPt
        self.backingScale = backingScale
        self.intensity = intensity
        self.isLightMode = isLightMode
        self.tintColor = tintColor
    }
}

/// Configuration for macOS 26/27 `NSScrollPocket`-style soft top scroll-edge blur rendered in Metal.
public struct ScrollEdgePocketConfig: Sendable {
    public let barHeightPt: Float
    public let pocketExtentPt: Float
    public let leadingInsetPt: Float
    public let trailingInsetPt: Float
    public let intensity: Float
    public let maskSigmaPt: Float
    public let tintColor: SIMD4<Float>

    public init(
        barHeightPt: Float = 62,
        pocketExtentPt: Float = 116,
        leadingInsetPt: Float = 0,
        trailingInsetPt: Float = 0,
        intensity: Float = 1.0,
        maskSigmaPt: Float = 20.0,
        tintColor: SIMD4<Float>
    ) {
        self.barHeightPt = barHeightPt
        self.pocketExtentPt = pocketExtentPt
        self.leadingInsetPt = leadingInsetPt
        self.trailingInsetPt = trailingInsetPt
        self.intensity = max(0, min(1, intensity))
        self.maskSigmaPt = maskSigmaPt
        self.tintColor = tintColor
    }
}

public enum BackdropStyle: Float, CaseIterable, Sendable {
    case solid = 0
    case contours = 1
    case aurora = 2
    case vividPrism = 3
}

public struct BackdropUniformsGPU {
    public var resolution: SIMD2<Float> = .zero
    public var time: Float = 0
    public var lightMode: Float = 0
    public var style: Float = 1
    public var intensity: Float = 1.0
    public var pad0: Float = 0
    public var pad1: Float = 0
    public var baseColor: SIMD4<Float> = SIMD4<Float>(0.045, 0.048, 0.058, 1.0)
    public var accentA: SIMD4<Float> = SIMD4<Float>(0.16, 0.34, 0.62, 1.0)
    public var accentB: SIMD4<Float> = SIMD4<Float>(0.42, 0.22, 0.58, 1.0)

    public init() {}
}

public struct CardInstanceGPU {
    public var rect: SIMD4<Float>
    public var clipRect: SIMD4<Float>
    public var uvRect: SIMD4<Float>
    public var borderColor: SIMD4<Float>
    public var tintColor: SIMD4<Float>
    public var params0: SIMD4<Float>
    public var params1: SIMD4<Float>
    public var params2: SIMD4<Float>
    public var params3: SIMD4<Float>
    public var params4: SIMD4<Float>
    public var xform: SIMD4<Float>      // pivotPx.xy, sinA, cosA (default 0,0,0,1)

    public init(
        rect: SIMD4<Float>,
        clipRect: SIMD4<Float>,
        uvRect: SIMD4<Float>,
        borderColor: SIMD4<Float>,
        tintColor: SIMD4<Float>,
        params0: SIMD4<Float>,
        params1: SIMD4<Float>,
        params2: SIMD4<Float>,
        params3: SIMD4<Float>,
        params4: SIMD4<Float>,
        xform: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1)
    ) {
        self.rect = rect
        self.clipRect = clipRect
        self.uvRect = uvRect
        self.borderColor = borderColor
        self.tintColor = tintColor
        self.params0 = params0
        self.params1 = params1
        self.params2 = params2
        self.params3 = params3
        self.params4 = params4
        self.xform = xform
    }
}

public struct UIInstanceGPU {
    public var rect: SIMD4<Float>
    public var clipRect: SIMD4<Float>
    public var fillColor: SIMD4<Float>
    public var fillColorBottom: SIMD4<Float>
    public var borderColor: SIMD4<Float>
    public var params0: SIMD4<Float>
    public var params1: SIMD4<Float>
    public var params2: SIMD4<Float>
    public var params3: SIMD4<Float>
    public var params4: SIMD4<Float>
    public var xform: SIMD4<Float>      // pivotPx.xy, sinA, cosA (default 0,0,0,1)

    public init(
        rect: SIMD4<Float>,
        clipRect: SIMD4<Float>,
        fillColor: SIMD4<Float>,
        fillColorBottom: SIMD4<Float> = SIMD4<Float>(0, 0, 0, -1),
        borderColor: SIMD4<Float> = .zero,
        params0: SIMD4<Float>,
        params1: SIMD4<Float>,
        params2: SIMD4<Float> = .zero,
        params3: SIMD4<Float> = .zero,
        params4: SIMD4<Float> = .zero,
        xform: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1)
    ) {
        self.rect = rect
        self.clipRect = clipRect
        self.fillColor = fillColor
        self.fillColorBottom = fillColorBottom
        self.borderColor = borderColor
        self.params0 = params0
        self.params1 = params1
        self.params2 = params2
        self.params3 = params3
        self.params4 = params4
        self.xform = xform
    }
}

/// How a sprite (`addIconSprite`) combines with what's under it.
/// - `.normal`: standard `sourceOver` alpha compositing.
/// - `.multiply`: CSS's `mix-blend-mode: multiply`, `dst × (1 − a + a × rgb)`: the sprite darkens
///   what's beneath it and white leaves it unchanged. Draw a group that multiplies as a whole (an
///   element's fill, pattern and border) as one sprite.
public enum SpriteBlend: Sendable {
    case normal
    case multiply
}

/// Apple Liquid Glass foreground vibrancy (`CAFilter(type: "vibrantColorMatrix", inputBackdropAware: 1, inputClamp: 1)`):
/// - `.none`: standard `sourceOver` alpha compositing.
/// - `.plusLighter`: Dark Aqua Liquid Glass vibrancy (`clamp(dst + rgb * cov, 0, 1)`).
///   Apple's live runtime uses `rgb = +0.95` for primary labels/symbols and `+0.30` for `.secondary` labels.
/// - `.plusDarker`: Light Aqua Liquid Glass vibrancy (`clamp(dst - rgb * cov, 0, 1)`).
///   Apple's live runtime uses `rgb = 1.00` (`-1.00`) for primary labels/symbols and `0.40` (`-0.40`) for `.secondary` labels.
public enum GlyphVibrancy: UInt8, Sendable {
    case none = 0
    case plusLighter = 1
    case plusDarker = 2

    public static func glassPrimary(isLightMode: Bool) -> (color: SIMD4<Float>, vibrancy: GlyphVibrancy) {
        if isLightMode {
            return (SIMD4<Float>(1.0, 1.0, 1.0, 1.0), .plusDarker)
        } else {
            return (SIMD4<Float>(0.95, 0.95, 0.95, 1.0), .plusLighter)
        }
    }

    public static func glassSecondary(isLightMode: Bool) -> (color: SIMD4<Float>, vibrancy: GlyphVibrancy) {
        if isLightMode {
            return (SIMD4<Float>(0.40, 0.40, 0.40, 1.0), .plusDarker)
        } else {
            return (SIMD4<Float>(0.30, 0.30, 0.30, 1.0), .plusLighter)
        }
    }
}

public struct GlyphInstanceGPU {
    public var rect: SIMD4<Float>       // x, y, w, h in px
    public var uvRect: SIMD4<Float>     // u0, v0, u1, v1
    public var color: SIMD4<Float>      // straight RGBA
    public var clipRect: SIMD4<Float>   // x, y, w, h in px
    public var flags: SIMD4<Float>      // x: isColorGlyph, y: isR8Mono, z: vibrancyMode
    public var xform: SIMD4<Float>      // pivotPx.xy, sinA, cosA (default 0,0,0,1)
    public var blur: SIMD4<Float>       // x: Gaussian sigma in px (0 = sharp), yz: atlas UV per px
    public var uvBounds: SIMD4<Float>   // the glyph's own atlas cell, which blur samples stay inside
    public var band: SIMD4<Float> = .zero // z > 0: shown only between y = x and y = y px, fading over z px

    public init(rect: SIMD4<Float>, uvRect: SIMD4<Float>, color: SIMD4<Float>, clipRect: SIMD4<Float>, isColorGlyph: Float, isR8Mono: Float, vibrancyMode: Float = 0, retroSharp: Float = 0, xform: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1), blur: SIMD4<Float> = .zero, uvBounds: SIMD4<Float> = .zero) {
        self.rect = rect
        self.uvRect = uvRect
        self.color = color
        self.clipRect = clipRect
        self.flags = SIMD4<Float>(isColorGlyph, isR8Mono, vibrancyMode, retroSharp)
        self.xform = xform
        self.blur = blur
        self.uvBounds = uvBounds
    }
}

// MARK: - OKLab Perceptual Palette

public struct ZeroKitPalette: Sendable {
    public let isLight: Bool
    public let light: Float
    public let canvasBg: SIMD4<Float>
    public let surface: SIMD4<Float>
    public let surfaceElevated: SIMD4<Float>
    public let surfaceSubtle: SIMD4<Float>
    public let border: SIMD4<Float>
    public let borderStrong: SIMD4<Float>
    public let textPrimary: SIMD4<Float>
    public let textSecondary: SIMD4<Float>
    public let textMuted: SIMD4<Float>
    public let accent: SIMD4<Float>
    public let accentSoft: SIMD4<Float>
    public let good: SIMD4<Float>
    public let warn: SIMD4<Float>
    public let danger: SIMD4<Float>
    public let glassTint: SIMD4<Float>
    public let glassBorder: SIMD4<Float>

    public static func resolved(
        isLight: Bool,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false
    ) -> ZeroKitPalette {
        let borderBoost: Float = increaseContrast ? 2.1 : 1.0
        let mutedBoost: Float = increaseContrast ? 1.15 : 1.0
        if isLight {
            return ZeroKitPalette(
                isLight: true,
                light: 1.0,
                canvasBg: SIMD4<Float>(0.961, 0.961, 0.969, 1.0),
                surface: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
                surfaceElevated: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
                surfaceSubtle: SIMD4<Float>(0.0, 0.0, 0.0, increaseContrast ? 0.09 : 0.05),
                border: SIMD4<Float>(0.0, 0.0, 0.0, min(0.55, 0.10 * borderBoost)),
                borderStrong: SIMD4<Float>(0.0, 0.0, 0.0, min(0.75, 0.16 * borderBoost)),
                textPrimary: SIMD4<Float>(0.0, 0.0, 0.0, increaseContrast ? 1.0 : 0.88),
                textSecondary: SIMD4<Float>(0.0, 0.0, 0.0, min(1.0, 0.56 * mutedBoost)),
                textMuted: SIMD4<Float>(0.0, 0.0, 0.0, min(1.0, 0.38 * mutedBoost)),
                accent: SIMD4<Float>(0.0, 0.478, 1.0, 1.0),
                accentSoft: SIMD4<Float>(0.0, 0.478, 1.0, increaseContrast ? 0.20 : 0.12),
                good: SIMD4<Float>(0.141, 0.541, 0.239, 1.0),
                warn: SIMD4<Float>(0.788, 0.416, 0.0, 1.0),
                danger: SIMD4<Float>(0.843, 0.0, 0.082, 1.0),
                glassTint: reduceTransparency ? SIMD4<Float>(0.98, 0.98, 0.985, 0.97) : SIMD4<Float>(1.0, 1.0, 1.0, 0.06),
                glassBorder: SIMD4<Float>(increaseContrast ? 0.15 : 1.0, increaseContrast ? 0.15 : 1.0, increaseContrast ? 0.16 : 1.0, 0.50)
            )
        } else {
            return ZeroKitPalette(
                isLight: false,
                light: 0.0,
                canvasBg: SIMD4<Float>(0.118, 0.118, 0.122, 1.0),
                surface: SIMD4<Float>(0.149, 0.149, 0.157, 1.0),
                surfaceElevated: SIMD4<Float>(0.184, 0.184, 0.192, 1.0),
                surfaceSubtle: SIMD4<Float>(1.0, 1.0, 1.0, increaseContrast ? 0.11 : 0.06),
                border: SIMD4<Float>(1.0, 1.0, 1.0, min(0.50, 0.10 * borderBoost)),
                borderStrong: SIMD4<Float>(1.0, 1.0, 1.0, min(0.70, 0.16 * borderBoost)),
                textPrimary: SIMD4<Float>(1.0, 1.0, 1.0, increaseContrast ? 1.0 : 0.90),
                textSecondary: SIMD4<Float>(1.0, 1.0, 1.0, min(1.0, 0.62 * mutedBoost)),
                textMuted: SIMD4<Float>(1.0, 1.0, 1.0, min(1.0, 0.42 * mutedBoost)),
                accent: SIMD4<Float>(0.039, 0.518, 1.0, 1.0),
                accentSoft: SIMD4<Float>(0.039, 0.518, 1.0, increaseContrast ? 0.24 : 0.15),
                good: SIMD4<Float>(0.188, 0.820, 0.345, 1.0),
                warn: SIMD4<Float>(1.0, 0.624, 0.039, 1.0),
                danger: SIMD4<Float>(1.0, 0.271, 0.227, 1.0),
                glassTint: reduceTransparency ? SIMD4<Float>(0.15, 0.15, 0.16, 0.97) : SIMD4<Float>(0.14, 0.14, 0.15, 0.10),
                glassBorder: SIMD4<Float>(1.0, 1.0, 1.0, min(0.65, 0.18 * borderBoost))
            )
        }
    }

    /// Perceptual OKLab lightness shift (Björn Ottosson OKLab) for crisp hover/pressed states.
    public static func shiftOKLabLightness(_ rgba: SIMD4<Float>, deltaL: Float) -> SIMD4<Float> {
        func toLinear(_ c: Float) -> Float {
            c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
        }
        func toSRGB(_ c: Float) -> Float {
            let cl = max(0, min(1, c))
            return cl <= 0.0031308 ? cl * 12.92 : 1.055 * powf(cl, 1.0 / 2.4) - 0.055
        }
        let r = toLinear(rgba.x), g = toLinear(rgba.y), b = toLinear(rgba.z)
        let l = cbrtf(max(0, 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b))
        let m = cbrtf(max(0, 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b))
        let s = cbrtf(max(0, 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b))

        var L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bk = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        L = max(0.0, min(1.0, L + deltaL))

        let l2 = L + 0.3963377774 * a + 0.2158037573 * bk
        let m2 = L - 0.1055613458 * a - 0.0638541728 * bk
        let s2 = L - 0.0894841775 * a - 1.2914855480 * bk
        let l3 = l2 * l2 * l2, m3 = m2 * m2 * m2, s3 = s2 * s2 * s2
        let outR = toSRGB(+4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3)
        let outG = toSRGB(-1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3)
        let outB = toSRGB(-0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3)
        return SIMD4<Float>(outR, outG, outB, rgba.w)
    }
}

// MARK: - Render Layers, Hit Regions, Scroll Zones & Semantic AX

/// Strict painter-order Z-layers. Layers 0..2 render into `sceneTex` before Pass 1 blur;
/// layers 3 and up render after Pass 1 blur so Liquid Glass refracts everything beneath it.
public enum RenderLayer: Int, CaseIterable, Sendable {
    case baseChrome = 0
    case cards = 1
    case cardOverlays = 2
    case glassChrome = 3
    case promotedCard = 4
    case overlay = 5
}

public enum AXRole: String, Codable, Sendable {
    case button
    case toggle
    case tab
    case slider
    case popUpButton
    case menu
    case menuItem
    case progressIndicator
    case link
    case image
    case table
    case cell
    case textField
    case textArea
    case searchField
    case card
    case scrollArea
    case list
    case row
    case group
    case heading
    case staticText
}

public struct HitRegion: Sendable {
    public let id: String
    public let rectPt: CGRect
    public let clipRectPt: CGRect?
    public let zOrder: Int
    public let role: AXRole
    public let label: String
    public let value: String?
    public let groupID: String?
    public let isSelected: Bool
    public let isEnabled: Bool
    public let isInteractive: Bool
    public let bodyPivotPt: CGPoint
    public let bodyAngleRad: Float
    /// What it does, read out by VoiceOver after its label.
    public let help: String?

    public init(
        id: String,
        rectPt: CGRect,
        clipRectPt: CGRect? = nil,
        zOrder: Int = 0,
        role: AXRole = .button,
        label: String = "",
        value: String? = nil,
        groupID: String? = nil,
        isSelected: Bool = false,
        isEnabled: Bool = true,
        isInteractive: Bool = true,
        bodyPivotPt: CGPoint = .zero,
        bodyAngleRad: Float = 0,
        help: String? = nil
    ) {
        self.id = id
        self.rectPt = rectPt
        self.clipRectPt = clipRectPt
        self.zOrder = zOrder
        self.role = role
        self.label = label
        self.value = value
        self.groupID = groupID
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.isInteractive = isInteractive
        self.bodyPivotPt = bodyPivotPt
        self.bodyAngleRad = bodyAngleRad
        self.help = help
    }

    /// Exact point hit-test accounting for optional 2D rigid-body rotation (`bodyAngleRad` around `bodyPivotPt`).
    public func containsScreenPoint(_ pointPt: CGPoint) -> Bool {
        if abs(bodyAngleRad) <= 1e-5 {
            return rectPt.contains(pointPt)
        }
        let dx = Float(pointPt.x - bodyPivotPt.x)
        let dy = Float(pointPt.y - bodyPivotPt.y)
        let c = cosf(-bodyAngleRad)
        let s = sinf(-bodyAngleRad)
        let localPt = CGPoint(
            x: bodyPivotPt.x + CGFloat(dx * c - dy * s),
            y: bodyPivotPt.y + CGFloat(dx * s + dy * c)
        )
        return rectPt.contains(localPt)
    }

    /// Screen-space center of this hit region after any 2D rigid-body rotation.
    public var screenCenterPt: CGPoint {
        let mid = CGPoint(x: rectPt.midX, y: rectPt.midY)
        if abs(bodyAngleRad) <= 1e-5 { return mid }
        let dx = Float(mid.x - bodyPivotPt.x)
        let dy = Float(mid.y - bodyPivotPt.y)
        let c = cosf(bodyAngleRad)
        let s = sinf(bodyAngleRad)
        return CGPoint(
            x: bodyPivotPt.x + CGFloat(dx * c - dy * s),
            y: bodyPivotPt.y + CGFloat(dx * s + dy * c)
        )
    }

    /// Screen-space axis-aligned bounding box of this hit region after any 2D rigid-body rotation (used by VoiceOver/AX frames).
    public var screenBoundingRectPt: CGRect {
        if abs(bodyAngleRad) <= 1e-5 { return rectPt }
        let c = CGFloat(cosf(bodyAngleRad))
        let s = CGFloat(sinf(bodyAngleRad))
        let corners = [
            CGPoint(x: rectPt.minX, y: rectPt.minY),
            CGPoint(x: rectPt.maxX, y: rectPt.minY),
            CGPoint(x: rectPt.maxX, y: rectPt.maxY),
            CGPoint(x: rectPt.minX, y: rectPt.maxY)
        ]
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for pt in corners {
            let dx = pt.x - bodyPivotPt.x
            let dy = pt.y - bodyPivotPt.y
            let rx = bodyPivotPt.x + dx * c - dy * s
            let ry = bodyPivotPt.y + dx * s + dy * c
            minX = min(minX, rx)
            minY = min(minY, ry)
            maxX = max(maxX, rx)
            maxY = max(maxY, ry)
        }
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }
}

public struct ScrollZone: Sendable {
    public let id: String
    public let rectPt: CGRect
    public let isHorizontal: Bool

    public init(id: String, rectPt: CGRect, isHorizontal: Bool) {
        self.id = id
        self.rectPt = rectPt
        self.isHorizontal = isHorizontal
    }
}

public struct CardDrawCommand {
    public var instance: CardInstanceGPU
    public let rgbaTexture: MTLTexture?
    public let videoYTexture: MTLTexture?
    public let videoCbCrTexture: MTLTexture?
    public let retainedRefs: [AnyObject]

    public init(
        instance: CardInstanceGPU,
        rgbaTexture: MTLTexture? = nil,
        videoYTexture: MTLTexture? = nil,
        videoCbCrTexture: MTLTexture? = nil,
        retainedRefs: [AnyObject] = []
    ) {
        self.instance = instance
        self.rgbaTexture = rgbaTexture
        self.videoYTexture = videoYTexture
        self.videoCbCrTexture = videoCbCrTexture
        self.retainedRefs = retainedRefs
    }
}

public struct ScrollbarGeometry: Sendable {
    public let id: String
    public let trackRectPt: CGRect
    public let thumbRectPt: CGRect
    public let hitRectPt: CGRect
    public let maxOffset: Float
    public let isHorizontal: Bool

    public init(id: String, trackRectPt: CGRect, thumbRectPt: CGRect, hitRectPt: CGRect, maxOffset: Float, isHorizontal: Bool) {
        self.id = id
        self.trackRectPt = trackRectPt
        self.thumbRectPt = thumbRectPt
        self.hitRectPt = hitRectPt
        self.maxOffset = maxOffset
        self.isHorizontal = isHorizontal
    }
}

public struct BehindWindowCutout: Sendable {
    public let rectPx: SIMD4<Float>
    public let radiusPx: Float
    public let opacity: Float

    public init(rectPx: SIMD4<Float>, radiusPx: Float, opacity: Float = 1.0) {
        self.rectPx = rectPx
        self.radiusPx = radiusPx
        self.opacity = opacity
    }
}

// MARK: - Immutable RenderScene + Agent JSON Introspection

public struct RenderScene {
    public let viewportPt: CGSize
    public let scale: Float
    public let isLightMode: Bool
    public let backdrop: BackdropUniformsGPU
    public let clearColor: SIMD4<Float>
    public private(set) var layerUI: [[UIInstanceGPU]]
    public private(set) var layerCards: [[CardDrawCommand]]
    public private(set) var layerGlyphs: [[[GlyphInstanceGPU]]]
    public private(set) var layerVibrantLighterGlyphs: [[[GlyphInstanceGPU]]]
    public private(set) var layerVibrantDarkerGlyphs: [[[GlyphInstanceGPU]]]
    public let cachedTotalUIInstances: Int
    public let cachedTotalCards: Int
    public let cachedTotalGlyphQuads: Int
    public let glassBandsPx: [SIMD4<Float>]
    public let cutouts: [BehindWindowCutout]
    public let scrollEdgePocket: ScrollEdgePocketConfig?
    public let stage3D: StagePerspective3D
    /// The frame's liquid fields; a mode-10 instance names its own in `params3.x`.
    public let liquidFields: [LiquidFieldUniformsGPU]
    /// The frame's distinct glass materials; a glass instance names its own in `params2.y`.
    public let glassMaterials: [GlassMaterial]
    /// Where glass lying on other glass samples (px), or nil if the frame has none: the region the
    /// compositor captures again with the glass beneath drawn in.
    public let raisedGlassPx: SIMD4<Float>?
    /// The largest `withZoom` factor any glass was drawn under.
    public let glassZoom: Float
    /// Which of the arrays above to draw over the page's first three layers, bottom to top: the rest of the page's,
    /// then each floor's.
    let layersAbove: [Int]
    /// How many of those lie under the highest floor with raised glass, that floor included: what such glass can see.
    let layersUnderRaisedGlass: Int
    public let hitRegions: [HitRegion]
    public let scrollZones: [ScrollZone]
    public let scrollbars: [String: ScrollbarGeometry]
    public let namedRectsPt: [String: CGRect]
    public let isAnimating: Bool

    public var needsBlurPyramid: Bool { !glassBandsPx.isEmpty }

    public var totalUIInstances: Int { cachedTotalUIInstances }
    public var totalCards: Int { cachedTotalCards }
    public var totalGlyphQuads: Int { cachedTotalGlyphQuads }

    /// Releases transient GPU instance arrays once `Compositor.encode` has copied them to Metal ring
    /// buffers, keeping `RenderContext`'s backing arrays uniquely referenced (refcount == 1) so the
    /// next frame's `beginFrame()` avoids 120 Hz Swift copy-on-write reallocations (~1.3 MB/frame).
    public mutating func releaseGeometryStorage() {
        layerUI = []
        layerCards = []
        layerGlyphs = []
        layerVibrantLighterGlyphs = []
        layerVibrantDarkerGlyphs = []
    }

    public func hitTest(pointPt: CGPoint, includeNonInteractive: Bool = false) -> HitRegion? {
        var best: HitRegion?
        for region in hitRegions {
            guard region.isEnabled else { continue }
            if !includeNonInteractive && !region.isInteractive { continue }
            if let clip = region.clipRectPt, !clip.contains(pointPt) { continue }
            guard region.containsScreenPoint(pointPt) else { continue }
            if best == nil || region.zOrder >= best!.zOrder {
                best = region
            }
        }
        return best
    }

    public func horizontalScrollZone(at pointPt: CGPoint) -> ScrollZone? {
        scrollZones.last { $0.isHorizontal && $0.rectPt.contains(pointPt) }
    }

    /// Structured Agent Ghost-Click diagnostic explaining why a click at `pointPt` succeeded or
    /// was intercepted by another region (higher z-order, disabled, or clipped).
    public struct GhostClickDiagnostic: Codable, Sendable {
        public let target: String
        public let pointPt: [Double]
        public let visible: Bool
        public let enabled: Bool
        public let reachable: Bool
        public let actualWinner: String?
        public let interceptedBy: String?
        public let reason: String
        public let candidateCount: Int

        public init(
            target: String,
            pointPt: [Double],
            visible: Bool,
            enabled: Bool,
            reachable: Bool,
            actualWinner: String?,
            interceptedBy: String?,
            reason: String,
            candidateCount: Int
        ) {
            self.target = target
            self.pointPt = pointPt
            self.visible = visible
            self.enabled = enabled
            self.reachable = reachable
            self.actualWinner = actualWinner
            self.interceptedBy = interceptedBy
            self.reason = reason
            self.candidateCount = candidateCount
        }
    }

    public static func diagnoseClick(in regions: [HitRegion], at pointPt: CGPoint, intendedTargetID: String) -> GhostClickDiagnostic {
        let targetRegion = regions.first { $0.id == intendedTargetID }
        let visible = targetRegion != nil
        let enabled = targetRegion?.isEnabled ?? false

        var candidates: [HitRegion] = []
        var winner: HitRegion?
        for r in regions {
            if let clip = r.clipRectPt, !clip.contains(pointPt) { continue }
            if r.containsScreenPoint(pointPt) {
                candidates.append(r)
                if r.isEnabled && (winner == nil || r.zOrder >= winner!.zOrder) {
                    winner = r
                }
            }
        }

        let reachable: Bool
        let interceptedBy: String?
        let reason: String
        if !visible {
            reachable = false
            interceptedBy = winner?.id
            reason = "targetNotInScene"
        } else if !enabled {
            reachable = false
            interceptedBy = winner?.id
            reason = "targetDisabled"
        } else if let tr = targetRegion, !tr.containsScreenPoint(pointPt) {
            reachable = false
            interceptedBy = winner?.id
            reason = "pointOutsideTargetBounds"
        } else if let tr = targetRegion, let clip = tr.clipRectPt, !clip.contains(pointPt) {
            reachable = false
            interceptedBy = winner?.id
            reason = "clippedByAncestor"
        } else if winner?.id == intendedTargetID {
            reachable = true
            interceptedBy = nil
            reason = "ok"
        } else {
            reachable = false
            interceptedBy = winner?.id
            reason = "higherZOrder"
        }

        return GhostClickDiagnostic(
            target: intendedTargetID,
            pointPt: [(Double(pointPt.x) * 10).rounded() / 10, (Double(pointPt.y) * 10).rounded() / 10],
            visible: visible,
            enabled: enabled,
            reachable: reachable,
            actualWinner: winner?.id,
            interceptedBy: interceptedBy,
            reason: reason,
            candidateCount: candidates.count
        )
    }

    public func diagnoseClick(at pointPt: CGPoint, intendedTargetID: String) -> GhostClickDiagnostic {
        Self.diagnoseClick(in: hitRegions, at: pointPt, intendedTargetID: intendedTargetID)
    }

    /// Deterministic JSON snapshot of the entire rendered scene for headless coding-agent verification.
    public func dumpSceneJSON() -> String {
        struct RectDTO: Encodable {
            let x: Double, y: Double, w: Double, h: Double
            init(_ r: CGRect) {
                x = (Double(r.origin.x) * 10).rounded() / 10
                y = (Double(r.origin.y) * 10).rounded() / 10
                w = (Double(r.size.width) * 10).rounded() / 10
                h = (Double(r.size.height) * 10).rounded() / 10
            }
        }
        struct HitDTO: Encodable {
            let id: String
            let role: String
            let label: String
            let value: String?
            let groupID: String?
            let selected: Bool
            let enabled: Bool
            let zOrder: Int
            let rect: RectDTO
        }
        struct SceneDTO: Encodable {
            let viewportPt: [Double]
            let scale: Float
            let isLightMode: Bool
            let needsBlurPyramid: Bool
            let glassBandCount: Int
            let totalUIInstances: Int
            let totalCards: Int
            let totalGlyphQuads: Int
            let hitRegionCount: Int
            let namedRects: [String: RectDTO]
            let accessibilityNodes: [HitDTO]
        }

        let named = Dictionary(uniqueKeysWithValues: namedRectsPt.map { ($0.key, RectDTO($0.value)) })
        let axNodes = hitRegions.map {
            HitDTO(
                id: $0.id,
                role: $0.role.rawValue,
                label: $0.label,
                value: $0.value,
                groupID: $0.groupID,
                selected: $0.isSelected,
                enabled: $0.isEnabled,
                zOrder: $0.zOrder,
                rect: RectDTO($0.rectPt)
            )
        }
        let dto = SceneDTO(
            viewportPt: [Double(viewportPt.width), Double(viewportPt.height)],
            scale: scale,
            isLightMode: isLightMode,
            needsBlurPyramid: needsBlurPyramid,
            glassBandCount: glassBandsPx.count,
            totalUIInstances: totalUIInstances,
            totalCards: totalCards,
            totalGlyphQuads: totalGlyphQuads,
            hitRegionCount: hitRegions.count,
            namedRects: named,
            accessibilityNodes: axNodes
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(dto), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

// MARK: - Immediate-Mode Per-Frame RenderContext

public final class RenderContext {
    public let atlas: GlyphAtlas
    public private(set) var viewportPt: CGSize = .zero
    public private(set) var scale: Float = 2.0
    public private(set) var isLightMode: Bool = false
    public private(set) var reduceTransparency: Bool = false
    public private(set) var increaseContrast: Bool = false
    public private(set) var palette: ZeroKitPalette = .resolved(isLight: false)

    public var backdrop = BackdropUniformsGPU()
    public var clearColor = SIMD4<Float>(0.048, 0.052, 0.064, 1.0)
    public var stage3D: StagePerspective3D = .flat
    /// The liquid fields added this frame, each drawn and blended on its own. No cap: the
    /// compositor stages them in a ring buffer that grows to fit.
    public private(set) var liquidFields: [LiquidFieldUniformsGPU] = []
    /// The distinct glass materials added this frame (`internGlassMaterial`), staged with the fields.
    public private(set) var glassMaterials: [GlassMaterial] = []
    private var raisedGlassPx: SIMD4<Float>?
    /// The highest floor with raised glass on it.
    private var raisedGlassFloor = 0
    private var glassZoom: Float = 1

    /// The zoom in force (`withZoom`): 1 outside one. `scale` already includes it.
    public private(set) var zoom: Float = 1
    /// Where the zoomed content's origin sits on the canvas (px).
    private var zoomOriginPx = SIMD2<Float>(0, 0)

    /// The index of `material` in this frame's table, adding it if it's new. Frames hold a handful
    /// (one per preset in use), so a linear search is the cheap way.
    public func internGlassMaterial(_ material: GlassMaterial) -> Int {
        if let index = glassMaterials.firstIndex(of: material) { return index }
        glassMaterials.append(material)
        return glassMaterials.count - 1
    }
    public var isAnimating: Bool = false

    private var layerUI: [[UIInstanceGPU]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerCards: [[CardDrawCommand]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerGlyphs: [[[GlyphInstanceGPU]]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerVibrantLighterGlyphs: [[[GlyphInstanceGPU]]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerVibrantDarkerGlyphs: [[[GlyphInstanceGPU]]] = Array(repeating: [], count: RenderLayer.allCases.count)
    /// Where the floor being drawn on has its layers in the arrays above.
    private var firstLayer = 0
    /// The floors drawn on this frame. The one at `i` has its layers after the page's and those of the ones before it.
    private var floors: [Int] = []
    private var rawGlassRectsPx: [SIMD4<Float>] = []
    private var cutouts: [BehindWindowCutout] = []
    private var scrollEdgePocket: ScrollEdgePocketConfig?
    public private(set) var hitRegions: [HitRegion] = []
    private var scrollZones: [ScrollZone] = []
    private var scrollbars: [String: ScrollbarGeometry] = [:]
    private var namedRectsPt: [String: CGRect] = [:]

    /// Sets the premultiplied opacity of the living backdrop (`0.0` = fully transparent for behind-window desktop glass).
    public func setBackdropAlpha(_ alpha: Float) {
        let a = max(0, min(1, alpha))
        backdrop.baseColor.w = a
        clearColor = SIMD4<Float>(clearColor.x * a, clearColor.y * a, clearColor.z * a, a)
    }

    /// Configures a macOS 26/27 `NSScrollPocket`-style soft top scroll-edge blur veil that dissolves
    /// scrolled content cleanly behind floating Liquid Glass toolbar pills (0 `NSScrollView` / 0 `NSToolbar`).
    public func setScrollEdgePocket(
        barHeightPt: Float = 62,
        pocketExtentPt: Float = 116,
        leadingInsetPt: Float = 0,
        trailingInsetPt: Float = 0,
        intensity: Float,
        maskSigmaPt: Float = 20.0,
        tintColor: SIMD4<Float>? = nil
    ) {
        let clamped = max(0, min(1, intensity))
        guard clamped > 0.002 else { return }
        let defaultTint = isLightMode
            ? SIMD4<Float>(0.955, 0.960, 0.972, 0.44)
            : SIMD4<Float>(0.048, 0.052, 0.064, 0.50)
        if reduceTransparency {
            // Respect Reduce Transparency with a crisp opaque gradient-free header scrim
            let bandW = max(1, Float(viewportPt.width) - leadingInsetPt - trailingInsetPt)
            addRect(
                CGRect(x: CGFloat(leadingInsetPt), y: 0, width: CGFloat(bandW), height: CGFloat(barHeightPt)),
                fill: SIMD4<Float>(palette.canvasBg.x, palette.canvasBg.y, palette.canvasBg.z, 0.96 * clamped),
                layer: .glassChrome
            )
            return
        }
        scrollEdgePocket = ScrollEdgePocketConfig(
            barHeightPt: barHeightPt,
            pocketExtentPt: pocketExtentPt,
            leadingInsetPt: leadingInsetPt,
            trailingInsetPt: trailingInsetPt,
            intensity: clamped,
            maskSigmaPt: maskSigmaPt,
            tintColor: tintColor ?? defaultTint
        )
        // Ensure the 6-mip variable-blur pyramid covers the top scroll pocket band
        let minXPx = leadingInsetPt * scale
        let maxXPx = max(minXPx + 2, (Float(viewportPt.width) - trailingInsetPt) * scale)
        rawGlassRectsPx.append(SIMD4<Float>(minXPx, 0, maxXPx - minXPx, pocketExtentPt * scale))
    }
    /// Punches an anti-aliased rounded-rect alpha cutout through layers `0..2` so a behind-window
    /// desktop vibrancy/glass layer shines through while layers 3 and up render borders, rims, and text on top.
    public func addBehindWindowCutout(_ rectPt: CGRect, radiusPt: Float, opacity: Float = 1.0) {
        guard rectPt.width > 1, rectPt.height > 1, opacity > 0.002 else { return }
        cutouts.append(BehindWindowCutout(
            rectPx: toPx(rectPt),
            radiusPx: radiusPt * scale,
            opacity: max(0, min(1, opacity))
        ))
    }

    public init(atlas: GlyphAtlas) {
        self.atlas = atlas
    }

    public func beginFrame(
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        time: Float = 0,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false
    ) {
        self.viewportPt = viewportPt
        self.scale = max(1.0, scale)
        self.isLightMode = isLightMode
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.palette = ZeroKitPalette.resolved(
            isLight: isLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )

        for i in 0..<layerUI.count {
            layerUI[i].removeAll(keepingCapacity: true)
            layerCards[i].removeAll(keepingCapacity: true)
            for p in 0..<layerGlyphs[i].count {
                layerGlyphs[i][p].removeAll(keepingCapacity: true)
            }
            for p in 0..<layerVibrantLighterGlyphs[i].count {
                layerVibrantLighterGlyphs[i][p].removeAll(keepingCapacity: true)
            }
            for p in 0..<layerVibrantDarkerGlyphs[i].count {
                layerVibrantDarkerGlyphs[i][p].removeAll(keepingCapacity: true)
            }
        }
        rawGlassRectsPx.removeAll(keepingCapacity: true)
        cutouts.removeAll(keepingCapacity: true)
        scrollEdgePocket = nil
        stage3D = .flat
        raisedGlassPx = nil
        raisedGlassFloor = 0
        glassZoom = 1
        zoom = 1
        zoomOriginPx = .zero
        firstLayer = 0
        floors.removeAll(keepingCapacity: true)
        floor = 0
        liquidFields.removeAll(keepingCapacity: true)
        glassMaterials.removeAll(keepingCapacity: true)
        hitRegions.removeAll(keepingCapacity: true)
        scrollZones.removeAll(keepingCapacity: true)
        scrollbars.removeAll(keepingCapacity: true)
        namedRectsPt.removeAll(keepingCapacity: true)

        backdrop = BackdropUniformsGPU()
        backdrop.resolution = SIMD2<Float>(Float(viewportPt.width) * self.scale, Float(viewportPt.height) * self.scale)
        backdrop.time = time
        backdrop.lightMode = isLightMode ? 1.0 : 0.0
        backdrop.baseColor = palette.canvasBg
        backdrop.accentA = isLightMode
            ? SIMD4<Float>(0.84, 0.89, 0.96, 1.0)
            : SIMD4<Float>(0.10, 0.22, 0.38, 1.0)
        backdrop.accentB = isLightMode
            ? SIMD4<Float>(0.90, 0.90, 0.92, 1.0)
            : SIMD4<Float>(0.16, 0.17, 0.20, 1.0)
        clearColor = palette.canvasBg
        isAnimating = false
    }

    public func finishScene() -> RenderScene {
        let pxW = max(1.0, Float(viewportPt.width) * scale)
        let pxH = max(1.0, Float(viewportPt.height) * scale)
        let bands = Self.mergedGlassBands(rawGlassRectsPx, viewportPx: SIMD2<Float>(pxW, pxH), maxBands: 6)
        let sumPages: ([[[GlyphInstanceGPU]]]) -> Int = { layers in
            layers.reduce(0) { acc, pages in acc + pages.reduce(0) { $0 + $1.count } }
        }
        let totalUI = layerUI.reduce(0) { $0 + $1.count }
        let totalCardCount = layerCards.reduce(0) { $0 + $1.count }
        let totalGlyphs = sumPages(layerGlyphs) + sumPages(layerVibrantLighterGlyphs) + sumPages(layerVibrantDarkerGlyphs)
        return RenderScene(
            viewportPt: viewportPt,
            scale: scale,
            isLightMode: isLightMode,
            backdrop: backdrop,
            clearColor: clearColor,
            layerUI: layerUI,
            layerCards: layerCards,
            layerGlyphs: layerGlyphs,
            layerVibrantLighterGlyphs: layerVibrantLighterGlyphs,
            layerVibrantDarkerGlyphs: layerVibrantDarkerGlyphs,
            cachedTotalUIInstances: totalUI,
            cachedTotalCards: totalCardCount,
            cachedTotalGlyphQuads: totalGlyphs,
            glassBandsPx: bands,
            cutouts: cutouts,
            scrollEdgePocket: scrollEdgePocket,
            stage3D: stage3D,
            liquidFields: liquidFields,
            glassMaterials: glassMaterials,
            raisedGlassPx: raisedGlassPx,
            glassZoom: glassZoom,
            layersAbove: layersAbove(),
            layersUnderRaisedGlass: RenderLayer.allCases.count * (1 + floors.count { $0 <= raisedGlassFloor }) - 3,
            hitRegions: hitRegions,
            scrollZones: scrollZones,
            scrollbars: scrollbars,
            namedRectsPt: namedRectsPt,
            isAnimating: isAnimating
        )
    }

    // MARK: - Registration Helpers

    public func recordNamedRect(_ name: String, rectPt: CGRect) {
        namedRectsPt[name] = zoomed(rectPt)
    }

    public var currentHitRegions: [HitRegion] { hitRegions }

    public func registerHit(_ region: HitRegion) {
        guard scopedClipPt != nil || zoom != 1 || floor != 0 else {
            hitRegions.append(region)
            return
        }
        let clip: CGRect? = switch (region.clipRectPt, scopedClipPt) {
        case (let own?, let scoped?): own.intersection(scoped)
        case (let own, let scoped): own ?? scoped
        }
        hitRegions.append(HitRegion(
            id: region.id, rectPt: zoomed(region.rectPt), clipRectPt: clip.map(zoomed), zOrder: region.zOrder + floor * Self.floorHeight, role: region.role,
            label: region.label, value: region.value, groupID: region.groupID, isSelected: region.isSelected,
            isEnabled: region.isEnabled, isInteractive: region.isInteractive, bodyPivotPt: region.bodyPivotPt,
            bodyAngleRad: region.bodyAngleRad, help: region.help))
    }

    // MARK: - Floors

    /// The floor being drawn on: 0 for the page.
    public private(set) var floor = 0
    /// How much higher in the stack of hit regions each floor is than the one under it. A region's own `zOrder` counts
    /// from its floor.
    public static let floorHeight = 10_000

    /// Draws `body` over everything on a lower floor, text and glass included. A floor has every layer afresh, so what's
    /// drawn on it draws as it would on a page, and any clip or zoom around it stops at its edge. Floors may be drawn
    /// in any order, and one may be gone back to.
    public func withFloor<T>(_ number: Int, _ body: () throws -> T) rethrows -> T {
        let outer = (scale: scale, zoom: zoom, origin: zoomOriginPx, clip: scopedClipPt)
        scale /= zoom
        zoom = 1
        zoomOriginPx = .zero
        scopedClipPt = nil
        defer {
            scale = outer.scale
            zoom = outer.zoom
            zoomOriginPx = outer.origin
            scopedClipPt = outer.clip
        }
        return try onFloor(number, body)
    }

    /// Draws `body` over what this floor has so far, in the same clip and zoom: what lies on glass, or a label that has
    /// to cover another. It goes up one floor, so leave room between those you number.
    public func raised<T>(_ body: () throws -> T) rethrows -> T { try onFloor(floor + 1, body) }

    private func onFloor<T>(_ number: Int, _ body: () throws -> T) rethrows -> T {
        let outer = (floor: floor, first: firstLayer), perFloor = RenderLayer.allCases.count
        defer { (floor, firstLayer) = outer }
        floor = number
        if number == 0 {
            firstLayer = 0
        } else {
            let place = floors.firstIndex(of: number) ?? floors.count
            if place == floors.count { floors.append(number) }
            firstLayer = (place + 1) * perFloor
            while layerUI.count < firstLayer + perFloor {
                layerUI.append([])
                layerCards.append([])
                layerGlyphs.append([])
                layerVibrantLighterGlyphs.append([])
                layerVibrantDarkerGlyphs.append([])
            }
        }
        return try body()
    }

    @inline(__always)
    private func at(_ layer: RenderLayer) -> Int { firstLayer + layer.rawValue }

    /// Where `withOpacity` or `withScale` found a layer. One of a floor first drawn on since had nothing in it.
    @inline(__always)
    private func start(_ starts: [Int], _ layer: Int) -> Int { layer < starts.count ? starts[layer] : 0 }

    private func layersAbove() -> [Int] {
        let perFloor = RenderLayer.allCases.count
        var layers = Array(3..<perFloor)
        for place in floors.indices.sorted(by: { floors[$0] < floors[$1] }) {
            layers += (place + 1) * perFloor..<(place + 2) * perFloor
        }
        return layers
    }

    /// The clip every draw and hit region inside `withClip` is held to (Substrate addition).
    public private(set) var scopedClipPt: CGRect?

    /// Runs `body` with everything it draws and every hit region it registers clipped to `rectPt`,
    /// intersected with any clip already in force and with each call's own `clipPt`.
    public func withClip<T>(_ rectPt: CGRect, _ body: () throws -> T) rethrows -> T {
        let outer = scopedClipPt
        scopedClipPt = outer.map { $0.intersection(rectPt) } ?? rectPt
        defer { scopedClipPt = outer }
        return try body()
    }

    /// Draws `body` scaled by `factor`, content point `p` landing on canvas point
    /// `p * factor + offsetPt`. Unlike `withScale` it isn't a stretch: everything is drawn at the
    /// larger scale, so edges, glyphs and glass gain detail, and glass keeps its optics (refraction,
    /// blur and rim are in content points). Clips and hit regions made inside are in content points
    /// and are mapped out; a clip already in force keeps holding. For liquid fields and plain UI:
    /// `addLiquidGlass` draws, but its frost blur doesn't grow with the zoom.
    public func withZoom(_ factor: Float, offsetPt: CGPoint, _ body: () -> Void) {
        let outer = (scale: scale, zoom: zoom, origin: zoomOriginPx, clip: scopedClipPt)
        defer {
            scale = outer.scale
            zoom = outer.zoom
            zoomOriginPx = outer.origin
            scopedClipPt = outer.clip
        }
        zoomOriginPx = outer.origin + SIMD2(Float(offsetPt.x), Float(offsetPt.y)) * outer.scale
        scale = outer.scale * factor
        zoom = outer.zoom * factor
        let f = CGFloat(factor)
        scopedClipPt = outer.clip.map {
            CGRect(x: ($0.minX - offsetPt.x) / f, y: ($0.minY - offsetPt.y) / f, width: $0.width / f, height: $0.height / f)
        }
        body()
    }

    /// A content rect on the canvas (pt): itself outside `withZoom`. Pointer input arrives in these.
    public func zoomed(_ r: CGRect) -> CGRect {
        guard zoom != 1, !r.isNull else { return r }
        let z = CGFloat(zoom), base = CGFloat(scale / zoom)
        return CGRect(x: r.minX * z + CGFloat(zoomOriginPx.x) / base, y: r.minY * z + CGFloat(zoomOriginPx.y) / base,
                      width: r.width * z, height: r.height * z)
    }

    /// The scale glyphs of `sizePt` are rasterized at. Under a zoom, the next power of two (capped
    /// so a glyph stays well inside an atlas page), so a pinch doesn't fill the atlas with a bitmap
    /// per step; the quads are drawn down to size.
    private func glyphRasterScale(sizePt: CGFloat) -> Float {
        guard zoom != 1 else { return scale }
        let base = scale / zoom
        let wanted = base * exp2(ceilf(log2f(max(1, zoom)) - 1e-4))
        return max(base, min(wanted, 480 / Float(max(1, sizePt))))
    }

    public func registerScrollbar(_ geom: ScrollbarGeometry) {
        scrollbars[geom.id] = geom
    }

    public func registerScrollZone(id: String, rectPt: CGRect, isHorizontal: Bool = false) {
        scrollZones.append(ScrollZone(id: id, rectPt: zoomed(rectPt), isHorizontal: isHorizontal))
    }

    @inline(__always)
    public func toPx(_ r: CGRect) -> SIMD4<Float> {
        SIMD4<Float>(
            Float(r.origin.x) * scale + zoomOriginPx.x,
            Float(r.origin.y) * scale + zoomOriginPx.y,
            Float(r.size.width) * scale,
            Float(r.size.height) * scale
        )
    }

    @inline(__always)
    public func toClipPx(_ clipPt: CGRect?) -> SIMD4<Float> {
        let combined: CGRect? = switch (clipPt, scopedClipPt) {
        case (nil, nil): nil
        case (let own?, nil): own
        case (nil, let scoped?): scoped
        case (let own?, let scoped?): own.intersection(scoped)
        }
        guard let c = combined else { return .zero }
        // CRITICAL: A non-nil empty/null clip rect (e.g. from `cardRect.intersection(viewport)` when scrolled offscreen)
        // MUST reject all fragments rather than collapsing to `.zero` (which the shader treats as unclipped!).
        if c.isNull || c.isEmpty || c.width <= 0 || c.height <= 0 {
            return SIMD4<Float>(-1_000_000, -1_000_000, 1, 1)
        }
        return toPx(c)
    }

    // MARK: - Primitives: Solid, Gradient, Liquid Glass, Sky Smoke, Analytical Shadow

    /// Draws `body` in the light or the dark palette, whichever the rest of the window is in, like a dark page in a light app.
    public func withAppearance(isLight: Bool, _ body: () -> Void) {
        guard isLight != isLightMode else { return body() }
        let outer = (isLightMode, palette)
        isLightMode = isLight
        palette = .resolved(isLight: isLight, reduceTransparency: reduceTransparency, increaseContrast: increaseContrast)
        defer { (isLightMode, palette) = outer }
        body()
    }

    /// Temporarily overrides `increaseContrast` & `reduceTransparency` (and resolved `palette`) for a scoped sub-pass.
    public func withAccessibilityOverrides(increaseContrast: Bool, reduceTransparency: Bool, _ body: () -> Void) {
        let prevC = self.increaseContrast
        let prevT = self.reduceTransparency
        let prevP = self.palette
        self.increaseContrast = increaseContrast
        self.reduceTransparency = reduceTransparency
        self.palette = ZeroKitPalette.resolved(
            isLight: isLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        defer {
            self.increaseContrast = prevC
            self.reduceTransparency = prevT
            self.palette = prevP
        }
        body()
    }

    /// A circular arc stroked `lineWidthPt` wide with round caps, as SVG draws a dashed circle's
    /// stroke: centred on `center`, radius `radiusPt`, from `startRad` (0 is +x, y down) through
    /// `sweepRad` clockwise.
    public func addArc(center: CGPoint, radiusPt: Float, startRad: Float, sweepRad: Float, lineWidthPt: Float,
                       color: SIMD4<Float>, opacity: Float = 1, clipPt: CGRect? = nil, layer: RenderLayer = .baseChrome) {
        guard sweepRad > 0, opacity > 0.002 else { return }
        let reach = CGFloat(radiusPt + lineWidthPt)
        let box = CGRect(x: center.x - reach, y: center.y - reach, width: reach * 2, height: reach * 2)
        let half = min(sweepRad, 2 * .pi) / 2
        let inst = UIInstanceGPU(
            rect: toPx(box),
            clipRect: toClipPx(clipPt),
            fillColor: color,
            params0: SIMD4<Float>(Float(reach) * scale, 0, 0.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 0, backdrop.time, scale),
            params2: SIMD4<Float>(0, 0, 1, 1),
            params3: SIMD4<Float>(startRad + half, half, radiusPt * scale, lineWidthPt * 0.5 * scale)
        )
        layerUI[at(layer)].append(inst)
    }

    /// Multiplies the opacity of the rects, arcs, sprites and glyphs drawn in `body` by `opacity`
    /// (CSS `opacity` on a box whose content doesn't overlap itself).
    public func withOpacity(_ opacity: Float, _ body: () -> Void) {
        guard opacity < 0.999 else {
            body()
            return
        }
        let uiStarts = layerUI.map(\.count)
        let cardStarts = layerCards.map(\.count)
        let glyphStarts = layerGlyphs.map { $0.map(\.count) }
        body()
        for l in 0..<layerUI.count where start(uiStarts, l) < layerUI[l].count {
            for i in start(uiStarts, l)..<layerUI[l].count { layerUI[l][i].params0.w *= opacity }
        }
        for l in 0..<layerCards.count where start(cardStarts, l) < layerCards[l].count {
            for i in start(cardStarts, l)..<layerCards[l].count { layerCards[l][i].instance.params0.w *= opacity }
        }
        for l in 0..<layerGlyphs.count {
            for p in 0..<layerGlyphs[l].count {
                let from = l < glyphStarts.count && p < glyphStarts[l].count ? glyphStarts[l][p] : 0
                for i in from..<layerGlyphs[l][p].count { layerGlyphs[l][p][i].color.w *= opacity }
            }
        }
    }

    /// Scales what `body` draws about `pivotPt` (CSS `scale` on a box): rects and their corner
    /// radius and border, arcs, sprites, glyphs and liquid fields (their shapes and shadows; the
    /// material's optics keep their size). Clips stay where they are. Not for per-corner radii or
    /// raised glass.
    public func withScale(_ factor: Float, pivotPt: CGPoint, _ body: () -> Void) {
        guard abs(factor - 1) > 1e-5 else {
            body()
            return
        }
        let uiStarts = layerUI.map(\.count)
        let cardStarts = layerCards.map(\.count)
        let glyphStarts = layerGlyphs.map { $0.map(\.count) }
        let fieldStart = liquidFields.count
        body()
        for i in fieldStart..<liquidFields.count {
            let pivot = SIMD2(Float(pivotPt.x), Float(pivotPt.y)) + zoomOriginPx / scale
            liquidFields[i].scaleShapes(by: factor, about: pivot)
        }
        let px = Float(pivotPt.x) * scale + zoomOriginPx.x, py = Float(pivotPt.y) * scale + zoomOriginPx.y
        func scaled(_ r: SIMD4<Float>) -> SIMD4<Float> {
            SIMD4(px + (r.x - px) * factor, py + (r.y - py) * factor, r.z * factor, r.w * factor)
        }
        for l in 0..<layerUI.count where start(uiStarts, l) < layerUI[l].count {
            for i in start(uiStarts, l)..<layerUI[l].count {
                layerUI[l][i].rect = scaled(layerUI[l][i].rect)
                layerUI[l][i].params0.x *= factor
                layerUI[l][i].params0.y *= factor
                // An arc's radius and half stroke (see `addArc`).
                if layerUI[l][i].params3.z > 0 {
                    layerUI[l][i].params3.z *= factor
                    layerUI[l][i].params3.w *= factor
                }
            }
        }
        for l in 0..<layerCards.count where start(cardStarts, l) < layerCards[l].count {
            for i in start(cardStarts, l)..<layerCards[l].count {
                layerCards[l][i].instance.rect = scaled(layerCards[l][i].instance.rect)
                layerCards[l][i].instance.params0.x *= factor
                layerCards[l][i].instance.params0.y *= factor
            }
        }
        for l in 0..<layerGlyphs.count {
            for p in 0..<layerGlyphs[l].count {
                let from = l < glyphStarts.count && p < glyphStarts[l].count ? glyphStarts[l][p] : 0
                for i in from..<layerGlyphs[l][p].count { layerGlyphs[l][p][i].rect = scaled(layerGlyphs[l][p][i].rect) }
            }
        }
    }

    /// Shows the glyphs drawn in `body` only between `topPt` and `bottomPt`, fading out over
    /// `featherPt` at each edge (a CSS mask gradient across a clipped line).
    public func withGlyphBand(topPt: CGFloat, bottomPt: CGFloat, featherPt: CGFloat, _ body: () -> Void) {
        let starts = layerGlyphs.map { $0.map(\.count) }
        body()
        let band = SIMD4<Float>(Float(topPt) * scale + zoomOriginPx.y, Float(bottomPt) * scale + zoomOriginPx.y, max(Float(featherPt) * scale, 0.001), 0)
        for l in 0..<layerGlyphs.count {
            for p in 0..<layerGlyphs[l].count {
                let from = l < starts.count && p < starts[l].count ? starts[l][p] : 0
                for i in from..<layerGlyphs[l][p].count { layerGlyphs[l][p][i].band = band }
            }
        }
    }

    /// Applies a 2D rigid-body translation + rotation around `pivotPt` to ALL GPU primitives
    /// (UI rects, Liquid Glass, shadows, cards, Retina glyphs) AND clickable `HitRegion`s emitted
    /// inside `body`, keeping live UI components 100% interactive even while tumbling across the screen!
    public func withRigidBody(
        offsetPt: CGPoint,
        pivotPt: CGPoint,
        angleRad: Float,
        _ body: () -> Void
    ) {
        let hasOffset = abs(offsetPt.x) > 0.001 || abs(offsetPt.y) > 0.001
        let hasAngle = abs(angleRad) > 1e-4
        guard hasOffset || hasAngle else {
            body()
            return
        }
        let uiStarts = layerUI.map(\.count)
        let cardStarts = layerCards.map(\.count)
        let glyphStarts = layerGlyphs.map { $0.map(\.count) }
        let vlStarts = layerVibrantLighterGlyphs.map { $0.map(\.count) }
        let vdStarts = layerVibrantDarkerGlyphs.map { $0.map(\.count) }
        let glassStart = rawGlassRectsPx.count
        let hitStart = hitRegions.count

        body()

        let dxPx = Float(offsetPt.x) * scale
        let dyPx = Float(offsetPt.y) * scale
        let newPivotPt = CGPoint(x: pivotPt.x + offsetPt.x, y: pivotPt.y + offsetPt.y)
        let pivPx = SIMD2<Float>(Float(newPivotPt.x) * scale, Float(newPivotPt.y) * scale) + zoomOriginPx
        let sinA = hasAngle ? sinf(angleRad) : 0
        let cosA = hasAngle ? cosf(angleRad) : 1
        let xf = SIMD4<Float>(pivPx.x, pivPx.y, sinA, cosA)

        for l in 0..<layerUI.count {
            if start(uiStarts, l) < layerUI[l].count {
                for i in start(uiStarts, l)..<layerUI[l].count {
                    layerUI[l][i].rect.x += dxPx
                    layerUI[l][i].rect.y += dyPx
                    if hasAngle {
                        layerUI[l][i].clipRect = .zero
                        layerUI[l][i].xform = xf
                    } else if layerUI[l][i].clipRect.z > 0 {
                        layerUI[l][i].clipRect.x += dxPx
                        layerUI[l][i].clipRect.y += dyPx
                    }
                }
            }
            if start(cardStarts, l) < layerCards[l].count {
                for i in start(cardStarts, l)..<layerCards[l].count {
                    var inst = layerCards[l][i].instance
                    inst.rect.x += dxPx
                    inst.rect.y += dyPx
                    if hasAngle {
                        inst.clipRect = .zero
                        inst.xform = xf
                    } else if inst.clipRect.z > 0 {
                        inst.clipRect.x += dxPx
                        inst.clipRect.y += dyPx
                    }
                    let cmd = layerCards[l][i]
                    layerCards[l][i] = CardDrawCommand(
                        instance: inst,
                        rgbaTexture: cmd.rgbaTexture,
                        videoYTexture: cmd.videoYTexture,
                        videoCbCrTexture: cmd.videoCbCrTexture,
                        retainedRefs: cmd.retainedRefs
                    )
                }
            }
            func transformGlyphPages(_ pages: inout [[GlyphInstanceGPU]], starts: [Int]) {
                for p in 0..<pages.count {
                    let s = p < starts.count ? starts[p] : 0
                    if s < pages[p].count {
                        for i in s..<pages[p].count {
                            pages[p][i].rect.x += dxPx
                            pages[p][i].rect.y += dyPx
                            if hasAngle {
                                pages[p][i].clipRect = .zero
                                pages[p][i].xform = xf
                            } else if pages[p][i].clipRect.z > 0 {
                                pages[p][i].clipRect.x += dxPx
                                pages[p][i].clipRect.y += dyPx
                            }
                        }
                    }
                }
            }
            transformGlyphPages(&layerGlyphs[l], starts: l < glyphStarts.count ? glyphStarts[l] : [])
            transformGlyphPages(&layerVibrantLighterGlyphs[l], starts: l < vlStarts.count ? vlStarts[l] : [])
            transformGlyphPages(&layerVibrantDarkerGlyphs[l], starts: l < vdStarts.count ? vdStarts[l] : [])
        }

        if glassStart < rawGlassRectsPx.count {
            for i in glassStart..<rawGlassRectsPx.count {
                var r = rawGlassRectsPx[i]
                r.x += dxPx
                r.y += dyPx
                if hasAngle {
                    // Expand AABB for rotated glass rect so blur pyramid covers full rotated bounds
                    let cx = r.x + r.z * 0.5
                    let cy = r.y + r.w * 0.5
                    let rdx = cx - pivPx.x
                    let rdy = cy - pivPx.y
                    let ncx = pivPx.x + rdx * cosA - rdy * sinA
                    let ncy = pivPx.y + rdx * sinA + rdy * cosA
                    let bw = abs(r.z * cosA) + abs(r.w * sinA)
                    let bh = abs(r.z * sinA) + abs(r.w * cosA)
                    r = SIMD4<Float>(ncx - bw * 0.5, ncy - bh * 0.5, bw, bh)
                }
                rawGlassRectsPx[i] = r
            }
        }

        if hitStart < hitRegions.count {
            for i in hitStart..<hitRegions.count {
                let h = hitRegions[i]
                hitRegions[i] = HitRegion(
                    id: h.id,
                    rectPt: h.rectPt.offsetBy(dx: offsetPt.x, dy: offsetPt.y),
                    clipRectPt: hasAngle ? nil : h.clipRectPt?.offsetBy(dx: offsetPt.x, dy: offsetPt.y),
                    zOrder: h.zOrder,
                    role: h.role,
                    label: h.label,
                    value: h.value,
                    groupID: h.groupID,
                    isSelected: h.isSelected,
                    isEnabled: h.isEnabled,
                    isInteractive: h.isInteractive,
                    bodyPivotPt: newPivotPt,
                    bodyAngleRad: angleRad,
                    help: h.help
                )
            }
        }
    }

    public func addRect(
        _ rectPt: CGRect,
        radiusPt: Float = 0,
        fill: SIMD4<Float>,
        fillBottom: SIMD4<Float>? = nil,
        gradientAxis: Float = 0,
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        opacity: Float = 1.0,
        continuous: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        specialMaterial: Float = 0,
        specialStrength: Float = 1.0,
        cornerRadiiPt: SIMD4<Float>? = nil
    ) {
        guard rectPt.width > 0.1, rectPt.height > 0.1, opacity > 0.002 else { return }
        // Four radii (top-left, top-right, bottom-right, bottom-left): `radiusPt` only keeps the
        // shape off the square fast path.
        let radiusPt = cornerRadiiPt.map { max(radiusPt, $0.max()) } ?? radiusPt
        let inst = UIInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            fillColor: fill,
            fillColorBottom: fillBottom ?? SIMD4<Float>(0, 0, 0, -1),
            borderColor: border,
            params0: SIMD4<Float>(radiusPt * scale, borderWidthPt * scale, 0.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, gradientAxis, backdrop.time, scale),
            params2: SIMD4<Float>(continuous ? 1.0 : 0.0, specialMaterial, 0, specialStrength),
            params4: (cornerRadiiPt ?? .zero) * scale
        )
        layerUI[at(layer)].append(inst)
    }

    /// Emits a clear refractive Liquid Glass control lens (macOS 27 `LiftLayer` for pressed Switches & Sliders).
    /// `tint` is a perceptual RGBA tint: RGB is the stain colour, alpha its strength.
    /// Respects `reduceTransparency` by falling back cleanly to a crisp opaque elevated capsule.
    public func addClearGlassLens(
        _ rectPt: CGRect,
        radiusPt: Float,
        tint: SIMD4<Float> = .zero,
        strength: Float = 1.0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, opacity > 0.002 else { return }
        if reduceTransparency {
            let opaqueFill = isLightMode
                ? SIMD4<Float>(1.0, 1.0, 1.0, 0.96)
                : SIMD4<Float>(0.22, 0.22, 0.24, 0.96)
            let borderCol = isLightMode
                ? SIMD4<Float>(0.0, 0.0, 0.0, 0.35)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.45)
            addRect(rectPt, radiusPt: radiusPt, fill: opaqueFill, border: borderCol, borderWidthPt: 1.0, opacity: opacity, continuous: true, clipPt: clipPt, layer: layer)
            return
        }
        let rectPx = toPx(rectPt)
        rawGlassRectsPx.append(rectPx)
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: toClipPx(clipPt),
            fillColor: tint,
            borderColor: .zero,
            params0: SIMD4<Float>(radiusPt * scale, 0, 7.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, strength, backdrop.time, scale),
            params2: SIMD4<Float>(increaseContrast ? 1.0 : 0.0, 0, 0, 0)
        )
        layerUI[at(layer)].append(inst)
    }

    /// Live-reversed macOS 27.2 WindowServer window & sidebar material variants (mode 8).
    public enum AppleWindowMaterialVariant: Float, Sendable {
        /// Exact macOS 27.2 `NSGlassEffectView` Sidebar (`blur=10`, `White=0.50`, `Black=0.10`, `Sat=0.60`, `OuterRefr=0`, `Bleed=0`, `Chameleon=0.10` dark / `White=1.03`, `Black=0.40`, `Sat=1.20`, `Fill=(1,1,1,0.20)`, `MaxLuma=0.85` light).
        case sidebarGlass = 0.0
        /// Exact macOS 27.2 `CUIWindowFrameLayer` + `CAChameleonLayer` (`#1E1E1E` + 10% desktop wallpaper tint dark / `#FFFFFF` light).
        case windowBackground = 1.0
        /// Exact macOS 27.2 `NSVisualEffectView.Material.underWindowBackground` / `.sidebar` (`blur=30`, `sat=2.4`, `#282828@0.80`, `lightenBlend 0.140`, `Chameleon=0.05`).
        case underWindowBackground = 2.0
        /// Authentic macOS 26/27 borderless top menu bar progressive blur & tonal scrim fading seamlessly into the wallpaper (zero bottom edge!).
        case menuBarProgressiveScrim = 3.0
    }

    /// Mode 8: Live-reversed macOS 27.2 window/sidebar material sampling the shared blur pyramid.
    public func addAppleWindowMaterial(
        _ rectPt: CGRect,
        radiusPt: Float = 0,
        variant: AppleWindowMaterialVariant,
        tint: SIMD4<Float>? = nil,
        border: SIMD4<Float>? = nil,
        borderWidthPt: Float = 0,
        continuous: Bool = true,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, opacity > 0.002 else { return }
        let rectPx = toPx(rectPt)
        rawGlassRectsPx.append(rectPx)
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: toClipPx(clipPt),
            fillColor: tint ?? .zero,
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: border ?? .zero,
            params0: SIMD4<Float>(radiusPt * scale, borderWidthPt * scale, 8.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 1.0, backdrop.time, scale),
            params2: SIMD4<Float>(continuous ? 1.0 : 0.0, variant.rawValue, 1.0, 0)
        )
        layerUI[at(layer)].append(inst)
    }

    /// Analytical ray-traced 3D crystal glass sphere (`mode == 9.0`) that seamlessly morphs from a 2D Liquid Glass orb
    /// (`morph3D = 0`) into a true solid refractive glass sphere (`morph3D = 1`) with Snell double refraction, RGB chromatic
    /// dispersion sampling the live Metal scene behind it, Schlick Fresnel mirror rim, and dynamic studio softbox skylight.
    /// `tint` is a perceptual RGBA tint: RGB is the stain colour, alpha its strength.
    public func addCrystalSphere3D(
        _ rectPt: CGRect,
        morph3D: Float,
        orbitYaw: Float = 0,
        orbitPitch: Float = 0,
        isHovered: Bool = false,
        spinAngle: Float = 0,
        eraBeachball: Bool = false,
        tint: SIMD4<Float> = .zero,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome
    ) {
        let rPx = toPx(rectPt)
        let radPx = min(rPx.z, rPx.w) * 0.5
        if !reduceTransparency {
            rawGlassRectsPx.append(rPx)
        }
        let inst = UIInstanceGPU(
            rect: rPx,
            clipRect: toClipPx(clipPt),
            fillColor: tint,
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: SIMD4<Float>(1, 1, 1, 0.45),
            params0: SIMD4<Float>(radPx, 1.0 * scale, 9.0, max(0, min(1, opacity))),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, isHovered ? 1.0 : 0.0, backdrop.time, scale),
            params2: SIMD4<Float>(max(0, min(1, morph3D)), orbitYaw, orbitPitch, reduceTransparency ? 1.0 : 0.0),
            params3: SIMD4<Float>(spinAngle, eraBeachball ? 1.0 : 0.0, 0, 0),
            params4: .zero
        )
        layerUI[at(layer)].append(inst)
    }

    public func addSkySmoke(
        _ rectPt: CGRect,
        radiusPt: Float,
        tint: SIMD4<Float>,
        featherPt: Float = 28,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, opacity > 0.002 else { return }
        let expanded = rectPt.insetBy(dx: CGFloat(-featherPt), dy: CGFloat(-featherPt))
        let rectPx = toPx(expanded)
        rawGlassRectsPx.append(rectPx)
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: toClipPx(clipPt),
            fillColor: tint,
            params0: SIMD4<Float>(radiusPt * scale, 0, 2.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 1.0, backdrop.time, scale),
            params2: SIMD4<Float>(featherPt * scale, 0, 0, 0)
        )
        layerUI[at(layer)].append(inst)
    }

    /// Mode 10: N-Body 3D Liquid-Crystal SDF Field (up to 10 rounded shapes fused by a smooth
    /// minimum, with drop shadows along the fused outline and traveling capillary ripples). It has no chromatic
    /// dispersion unless its material asks for it (`innerRefraction.w`).
    ///
    /// `raised`: it lies on other glass in this layer, so it samples the page with that glass drawn
    /// in, whatever the order they're added in. Raised glass doesn't see other raised glass (two
    /// surfaces, a lower and a raised one), nor glyphs and sprites drawn on the glass layer itself.
    public func addLiquidField(
        boundsPt: CGRect,
        shapes: [(centerPt: SIMD2<Float>, halfSizePt: SIMD2<Float>, radiusPt: Float, angleRad: Float)],
        smoothKPt: Float = 44.0,
        frost: Float = 0.18,
        shadows: [LiquidFieldShadow]? = nil,
        tint: SIMD4<Float> = .zero,
        ripples: [(centerPt: SIMD2<Float>, age: Float, amplitude: Float)] = [],
        material: GlassMaterial? = nil,
        raised: Bool = false,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome
    ) {
        guard !shapes.isEmpty, boundsPt.width > 2, boundsPt.height > 2 else { return }
        // `frost` and `tint` are shorthands for the default material; a material, when given,
        // carries both, and the shader reads every look value from it (the instance index in params2.y).
        let resolved = material ?? .liquidField(frost: frost, tint: tint)
        let materialIndex = internGlassMaterial(resolved)
        let bboxPx = toPx(boundsPt)
        rawGlassRectsPx.append(bboxPx)
        glassZoom = max(glassZoom, zoom)
        if raised {
            // Everything it can sample sharp: its own box plus its furthest refraction.
            let m = SIMD4<Float>(repeating: (resolved.reachPt + 4) * scale)
            var lo = SIMD2(bboxPx.x - m.x, bboxPx.y - m.y)
            var hi = SIMD2(bboxPx.x + bboxPx.z + m.x, bboxPx.y + bboxPx.w + m.y)
            raisedGlassFloor = max(raisedGlassFloor, floor)
            if let r = raisedGlassPx {
                lo = simd_min(lo, SIMD2(r.x, r.y))
                hi = simd_max(hi, SIMD2(r.x + r.z, r.y + r.w))
            }
            raisedGlassPx = SIMD4(lo.x, lo.y, hi.x - lo.x, hi.y - lo.y)
        }
        // The shader works in canvas points at this scale, so a zoom's origin shifts the shapes.
        let shift = zoomOriginPx / scale

        var lf = LiquidFieldUniformsGPU.empty
        let n = min(10, shapes.count)
        let rN = min(3, ripples.count)
        lf.meta = SIMD4<Float>(Float(n), max(2.0, smoothKPt), max(0.0, min(1.0, frost)), Float(rN))
        // nil keeps the field's own grounded shadow; otherwise up to two stacked shadows.
        let stacked = Array((shadows ?? []).prefix(2))
        lf.style = SIMD4<Float>(isLightMode ? 1.0 : 0.0, backdrop.time, Float(stacked.count), shadows == nil ? 1 : 0)
        func geom(_ sh: LiquidFieldShadow) -> SIMD4<Float> { SIMD4(sh.offsetPt.x, sh.offsetPt.y, max(0, sh.blurPt), 0) }
        if stacked.count > 0 { lf.shadowGeom0 = geom(stacked[0]); lf.shadowColor0 = stacked[0].color }
        if stacked.count > 1 { lf.shadowGeom1 = geom(stacked[1]); lf.shadowColor1 = stacked[1].color }

        func packShape(_ idx: Int) -> (SIMD4<Float>, SIMD4<Float>) {
            guard idx < n else { return (.zero, .zero) }
            let s = shapes[idx]
            return (
                SIMD4<Float>(s.centerPt.x + shift.x, s.centerPt.y + shift.y, max(2.0, s.halfSizePt.x), max(2.0, s.halfSizePt.y)),
                SIMD4<Float>(s.radiusPt, sinf(s.angleRad), cosf(s.angleRad), 1.0)
            )
        }
        (lf.shapes0, lf.radii0) = packShape(0)
        (lf.shapes1, lf.radii1) = packShape(1)
        (lf.shapes2, lf.radii2) = packShape(2)
        (lf.shapes3, lf.radii3) = packShape(3)
        (lf.shapes4, lf.radii4) = packShape(4)
        (lf.shapes5, lf.radii5) = packShape(5)
        (lf.shapes6, lf.radii6) = packShape(6)
        (lf.shapes7, lf.radii7) = packShape(7)
        (lf.shapes8, lf.radii8) = packShape(8)
        (lf.shapes9, lf.radii9) = packShape(9)
        if rN > 0 { lf.ripple0 = SIMD4<Float>(ripples[0].centerPt.x + shift.x, ripples[0].centerPt.y + shift.y, ripples[0].age, ripples[0].amplitude) }
        if rN > 1 { lf.ripple1 = SIMD4<Float>(ripples[1].centerPt.x + shift.x, ripples[1].centerPt.y + shift.y, ripples[1].age, ripples[1].amplitude) }
        if rN > 2 { lf.ripple2 = SIMD4<Float>(ripples[2].centerPt.x + shift.x, ripples[2].centerPt.y + shift.y, ripples[2].age, ripples[2].amplitude) }
        let fieldIndex = liquidFields.count
        liquidFields.append(lf)

        let inst = UIInstanceGPU(
            rect: bboxPx,
            clipRect: toClipPx(clipPt),
            // Perceptual tint (straight alpha RGB, strength in alpha), applied to the glass face beneath its rim light.
            fillColor: SIMD4<Float>(tint.x, tint.y, tint.z, max(0, min(1, tint.w))),
            borderColor: palette.glassBorder,
            params0: SIMD4<Float>(0, 0, 10.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 1.0, backdrop.time, scale),
            // x: Reduce Transparency, y: the material's index in `glassMaterials`, z: raised.
            params2: SIMD4<Float>(reduceTransparency ? 1.0 : 0.0, Float(materialIndex), raised ? 1 : 0, 0),
            // y: how many mip levels the zoom moves a blur of the same size in points.
            params3: SIMD4<Float>(Float(fieldIndex), log2f(max(1, zoom)), 0, 0),
            params4: .zero
        )
        layerUI[at(layer)].append(inst)
        if reduceTransparency { outlineReduced(shapes, opacity: opacity, clipPt: clipPt, layer: layer) }
    }

    /// One rounded rect of glass in `material`: a liquid field with a single shape.
    public func addLiquidGlass(
        _ rectPt: CGRect,
        radiusPt: Float,
        material: GlassMaterial,
        shadows: [LiquidFieldShadow] = [],
        raised: Bool = false,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, opacity > 0.002 else { return }
        // Room for the rim's antialiasing, the bevel and each shadow (its offset plus three σ).
        let reach = shadows.map { max(abs($0.offsetPt.x), abs($0.offsetPt.y)) + $0.blurPt * 1.5 }.max() ?? 0
        let outset = CGFloat(max(reach, material.bevel.x) + 2)
        addLiquidField(
            boundsPt: rectPt.insetBy(dx: -outset, dy: -outset),
            shapes: [(centerPt: SIMD2(Float(rectPt.midX), Float(rectPt.midY)),
                      halfSizePt: SIMD2(Float(rectPt.width / 2), Float(rectPt.height / 2)),
                      radiusPt: min(radiusPt, Float(min(rectPt.width, rectPt.height) / 2)), angleRad: 0)],
            smoothKPt: 2, shadows: shadows, material: material, raised: raised, opacity: opacity, clipPt: clipPt,
            layer: layer)
    }

    /// Reduce Transparency draws glass as one flat colour, so each shape gets an outline to keep a
    /// pill apart from the house under it.
    private func outlineReduced(
        _ shapes: [(centerPt: SIMD2<Float>, halfSizePt: SIMD2<Float>, radiusPt: Float, angleRad: Float)],
        opacity: Float, clipPt: CGRect?, layer: RenderLayer
    ) {
        for s in shapes where s.angleRad == 0 {
            let rect = CGRect(x: CGFloat(s.centerPt.x - s.halfSizePt.x), y: CGFloat(s.centerPt.y - s.halfSizePt.y),
                              width: CGFloat(s.halfSizePt.x * 2), height: CGFloat(s.halfSizePt.y * 2))
            addRect(rect, radiusPt: s.radiusPt, fill: .zero, border: palette.borderStrong, borderWidthPt: 1,
                    opacity: opacity, clipPt: clipPt, layer: layer)
        }
    }

    /// Mode 5: Analytical GPU Cubic Bezier Ribbon connecting `(leftY0..leftY1)` to `(rightY0..rightY1)`
    /// inside `boundsPt` with zero CPU triangle tessellation.
    public func addBezierRibbon(
        in boundsPt: CGRect,
        leftY0Pt: Float,
        leftY1Pt: Float,
        rightY0Pt: Float,
        rightY1Pt: Float,
        fill: SIMD4<Float>,
        rim: SIMD4<Float>,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        guard boundsPt.width > 1, boundsPt.height > 1, opacity > 0.002 else { return }
        let h = max(1.0, Float(boundsPt.height))
        let top = Float(boundsPt.minY)
        let nL0 = (leftY0Pt - top) / h
        let nL1 = (leftY1Pt - top) / h
        let nR0 = (rightY0Pt - top) / h
        let nR1 = (rightY1Pt - top) / h
        let inst = UIInstanceGPU(
            rect: toPx(boundsPt),
            clipRect: toClipPx(clipPt),
            fillColor: fill,
            borderColor: rim,
            params0: SIMD4<Float>(0, 0, 5.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 0, backdrop.time, scale),
            params2: SIMD4<Float>(nL0, nL1, nR0, nR1)
        )
        layerUI[at(layer)].append(inst)
    }

    public func addSoftShadow(
        _ rectPt: CGRect,
        radiusPt: Float,
        sigmaPt: Float,
        offsetYPt: Float = 6,
        offsetXPt: Float = 0,
        color: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 0.28),
        opacity: Float = 1.0,
        occluderOpaque: Bool = false,
        clipsToShape: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, opacity > 0.002 else { return }
        let effRadius = radiusPt
        let effSigma = sigmaPt
        let effOffX = offsetXPt
        let effOffY = offsetYPt
        let effColor = color
        let effOp = opacity
        let padPt = max(effSigma * 2.6, 8.0)
        let expanded = CGRect(
            x: rectPt.origin.x + CGFloat(effOffX) - CGFloat(padPt),
            y: rectPt.origin.y + CGFloat(effOffY) - CGFloat(padPt),
            width: rectPt.width + CGFloat(padPt * 2),
            height: rectPt.height + CGFloat(padPt * 2)
        )
        let inst = UIInstanceGPU(
            rect: toPx(expanded),
            clipRect: toClipPx(clipPt),
            fillColor: effColor,
            params0: SIMD4<Float>(effRadius * scale, 0, 3.0, effOp),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, effSigma * scale, effOffX * scale, scale),
            params2: SIMD4<Float>(padPt * scale, clipsToShape ? 2.0 : (occluderOpaque ? 1.0 : 0.0), effOffY * scale, 0)
        )
        layerUI[at(layer)].append(inst)
    }

    // MARK: - 3D Perspective Media Card

    public func addCard(
        _ rectPt: CGRect,
        radiusPt: Float = 14,
        border: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0.14),
        borderWidthPt: Float = 0.75,
        tint: SIMD4<Float> = SIMD4<Float>(0.12, 0.13, 0.17, 1.0),
        hoverAmount: Float = 0,
        tiltNorm: SIMD2<Float> = .zero,
        maxTiltRad: Float = 0.085,
        liftScale: Float = 1.0,
        shadowStrength: Float = 1.0,
        rgbaTexture: MTLTexture? = nil,
        uvRectOverride: SIMD4<Float>? = nil,
        proceduralSeed: Float? = nil,
        captionBlurHeightPt: Float = 0,
        scrimStrength: Float = 0,
        selectionRingWidthPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .cards
    ) {
        guard rectPt.width > 1, rectPt.height > 1, opacity > 0.002 else { return }
        let mediaMode: Float
        let uvRect: SIMD4<Float>
        if let tex = rgbaTexture {
            mediaMode = 1.0
            uvRect = uvRectOverride ?? Self.aspectFillUV(
                mediaW: Float(tex.width),
                mediaH: Float(tex.height),
                targetW: Float(rectPt.width),
                targetH: Float(rectPt.height)
            )
        } else if proceduralSeed != nil {
            mediaMode = 3.0
            uvRect = SIMD4<Float>(0, 0, 1, 1)
        } else {
            mediaMode = 0.0
            uvRect = SIMD4<Float>(0, 0, 1, 1)
        }

        let effRadius = radiusPt
        let effBorder = border
        let effBorderW = borderWidthPt
        let inst = CardInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            uvRect: uvRect,
            borderColor: effBorder,
            tintColor: tint,
            params0: SIMD4<Float>(effRadius * scale, effBorderW * scale, hoverAmount, opacity),
            params1: SIMD4<Float>(tiltNorm.x, tiltNorm.y, liftScale, shadowStrength),
            params2: SIMD4<Float>(mediaMode, 1.0, proceduralSeed ?? 0, backdrop.time),
            params3: SIMD4<Float>(captionBlurHeightPt * scale, scrimStrength, 0.0, scale),
            params4: SIMD4<Float>(0.0, selectionRingWidthPt * scale, 0.0, maxTiltRad)
        )
        let cmd = CardDrawCommand(
            instance: inst,
            rgbaTexture: rgbaTexture,
            videoYTexture: nil,
            videoCbCrTexture: nil
        )
        layerCards[at(layer)].append(cmd)
    }

    /// Draws a transparent RGBA icon sprite (e.g. real `.icns`-derived macOS era icon) with crisp alpha,
    /// optional vertical flip + reflection fade (for 2007 Leopard 3D Dock mirror reflections),
    /// optional nearest-neighbor sampling (for 1984 1-bit pixel art), and optional 1-bit pixel inversion.
    public func addIconSprite(
        _ rectPt: CGRect,
        texture: MTLTexture,
        opacity: Float = 1.0,
        flipY: Bool = false,
        reflectionFade: Float = 0.0,
        invert1Bit: Bool = false,
        nearestSampling: Bool = false,
        blend: SpriteBlend = .normal,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .overlay
    ) {
        guard rectPt.width > 1, rectPt.height > 1, opacity > 0.002 else { return }
        let uvRect = flipY ? SIMD4<Float>(0, 1, 1, 0) : SIMD4<Float>(0, 0, 1, 1)
        let inst = CardInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            uvRect: uvRect,
            borderColor: .zero,
            tintColor: .zero,
            params0: SIMD4<Float>(0, 0, 0, opacity),
            params1: SIMD4<Float>(0, 0, 1.0, 0),
            params2: SIMD4<Float>(4.0, 1.0, 0, backdrop.time),
            params3: SIMD4<Float>(0, reflectionFade, nearestSampling ? 1.0 : 0.0, scale),
            // z: multiply (the sprite path has no use for `dimAmount`).
            params4: SIMD4<Float>(0, invert1Bit ? 1.0 : 0.0, blend == .multiply ? 1.0 : 0.0, 0)
        )
        let cmd = CardDrawCommand(
            instance: inst,
            rgbaTexture: texture,
            videoYTexture: nil,
            videoCbCrTexture: nil,
            retainedRefs: []
        )
        layerCards[at(layer)].append(cmd)
    }

    /// Single-pass dual-texture GPU morphological icon morph (`mediaMode == 5.0`).
    /// Smoothly melts two archival `.icns` textures into ONE continuous silhouette with zero double-icon sticker edges!
    public func addMorphingIconSprite(
        _ rectPt: CGRect,
        textureA: MTLTexture,
        textureB: MTLTexture,
        morphT: Float,
        opacity: Float = 1.0,
        flipY: Bool = false,
        reflectionFade: Float = 0.0,
        invertA: Bool = false,
        invertB: Bool = false,
        nearestA: Bool = false,
        nearestB: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .overlay
    ) {
        guard rectPt.width > 1, rectPt.height > 1, opacity > 0.002 else { return }
        let uvRect = flipY ? SIMD4<Float>(0, 1, 1, 0) : SIMD4<Float>(0, 0, 1, 1)
        let inst = CardInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            uvRect: uvRect,
            borderColor: .zero,
            tintColor: .zero,
            params0: SIMD4<Float>(0, 0, 0, opacity),
            params1: SIMD4<Float>(0, 0, 1.0, 0),
            params2: SIMD4<Float>(5.0, max(0, min(1, morphT)), 0, backdrop.time),
            params3: SIMD4<Float>(0, reflectionFade, nearestA ? 1.0 : 0.0, scale),
            params4: SIMD4<Float>(invertB ? 1.0 : 0.0, invertA ? 1.0 : 0.0, nearestB ? 1.0 : 0.0, 0)
        )
        let cmd = CardDrawCommand(
            instance: inst,
            rgbaTexture: textureA,
            videoYTexture: textureB,
            videoCbCrTexture: nil,
            retainedRefs: []
        )
        layerCards[at(layer)].append(cmd)
    }

    /// Appends a custom pre-built `UIInstanceGPU` directly into a render layer (used by extended control primitives).
    public func appendUIInstance(_ inst: UIInstanceGPU, layer: RenderLayer = .baseChrome) {
        layerUI[at(layer)].append(inst)
    }

    // MARK: - Retina Text & SF Symbols

    private static func containsRTLScalar(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (v >= 0x0590 && v <= 0x08FF) || (v >= 0xFB1D && v <= 0xFDFF) || (v >= 0xFE70 && v <= 0xFEFF) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public func drawText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        role: FontRole = .regular,
        sizePt: CGFloat = 13,
        color: SIMD4<Float>,
        opacity: Float = 1.0,
        maxWidthPt: CGFloat? = nil,
        isRTL: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        vibrancy: GlyphVibrancy = .none,
        features: TextFeatures = .none,
        only utf16Range: Range<Int>? = nil
    ) -> Float {
        guard !text.isEmpty, opacity > 0.002 else { return 0 }
        // Glyphs are laid out on their bitmap's pixel grid; under a zoom that grid is then scaled.
        let raster = glyphRasterScale(sizePt: sizePt)
        let useDirectTruncate = !isRTL && maxWidthPt != nil && !Self.containsRTLScalar(text)
        let shaped: ShapedLine
        var directMaxW: Float? = nil
        if useDirectTruncate, let mw = maxWidthPt {
            guard mw > 4 else { return 0 }
            shaped = atlas.shapeLine(text: text, role: role, sizePt: sizePt, scale: raster, isRTL: false, features: features)
            if shaped.widthPt > Float(mw) {
                directMaxW = Float(mw)
            }
        } else {
            let fitted = maxWidthPt.map { atlas.truncateSingleLine(text: text, role: role, sizePt: sizePt, maxWidthPt: $0) } ?? text
            guard !fitted.isEmpty else { return 0 }
            shaped = atlas.shapeLine(text: fitted, role: role, sizePt: sizePt, scale: raster, isRTL: isRTL, features: features)
        }
        let clipPx = toClipPx(clipPt)
        let pen = glyphPen(xPt: xPt, baselinePt: yPt + shaped.ascentPt, sizePt: sizePt, raster: raster, color: color, opacity: opacity,
                           clipPx: clipPx, layer: layer, vibrancy: vibrancy)
        @inline(__always)
        func emitGlyph(_ g: PositionedGlyph, xOffsetPt: Float) { emit(g.entry, xPt: g.xPt + xOffsetPt, yPt: g.yPt, pen) }

        if let maxW = directMaxW {
            let ell = atlas.shapeLine(text: "…", role: role, sizePt: sizePt, scale: raster, isRTL: false)
            let availW = max(0, maxW - ell.widthPt)
            var lastRightPt: Float = 0
            for g in shaped.glyphs {
                let gRight = g.xPt + max(0, g.entry.bearingXPt) + g.entry.widthPt
                if gRight > availW { break }
                emitGlyph(g, xOffsetPt: 0)
                lastRightPt = max(lastRightPt, gRight)
            }
            let ellOrigin = lastRightPt > 0 ? (lastRightPt + 0.5) : 0
            for eg in ell.glyphs {
                emitGlyph(eg, xOffsetPt: ellOrigin)
            }
            return min(maxW, ellOrigin + ell.widthPt)
        } else {
            for g in shaped.glyphs where utf16Range?.contains(g.stringIndex) ?? true {
                emitGlyph(g, xOffsetPt: 0)
            }
            return shaped.widthPt
        }
    }

    /// Draws a paragraph whose lines are known. They're aligned in `widthPt`, which is the widest line unless you say.
    /// `yPt` is the top of the first line, whose letters stand `layout.firstBaselinePt` below it.
    public func drawParagraph(
        _ layout: ParagraphLayout,
        xPt: Float,
        yPt: Float,
        widthPt: CGFloat? = nil,
        color: SIMD4<Float>,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        vibrancy: GlyphVibrancy = .none
    ) {
        guard opacity > 0.002 else { return }
        let raster = glyphRasterScale(sizePt: layout.sizePt), width = widthPt ?? layout.size.width, clipPx = toClipPx(clipPt)
        let lineHeight = Float(layout.lineHeightPt), firstBaseline = yPt + Float(layout.firstBaselinePt)
        // Lines far outside the clip are left out. A clip's height is kept around it, for what's then scaled into view.
        let isClipped = clipPx != .zero, top = clipPx.y - clipPx.w, bottom = clipPx.y + 2 * clipPx.w
        for (i, line) in layout.lines.enumerated() {
            let baseline = firstBaseline + Float(i) * lineHeight
            if isClipped {
                let y = baseline * scale + zoomOriginPx.y
                if y + 2 * lineHeight * scale < top { continue }
                if y - 2 * lineHeight * scale > bottom { break }
            }
            let start = xPt + Float(layout.xPt(of: line, in: width))
            func draw(_ glyphs: GlyphRun, _ range: Range<Int>, _ from: ParagraphLine, at x: Float) {
                let pen = glyphPen(xPt: x, baselinePt: baseline, sizePt: layout.sizePt, raster: raster, color: color, opacity: opacity,
                                   clipPx: clipPx, layer: layer, vibrancy: vibrancy)
                glyphs.place(range, line: from, atlas: atlas, scale: raster) { emit($0, xPt: $1, yPt: $2, pen) }
            }
            draw(line.glyphs, line.glyphRange, line, at: start + Float(line.insetPt))
            if let x = line.ellipsisXPt, let ellipsis = layout.ellipsis {
                let whole = ParagraphLine(utf16Range: 0..<1, visibleUTF16Range: 0..<1, widthPt: 0, glyphs: ellipsis, glyphRange: 0..<ellipsis.glyphs.count)
                draw(ellipsis, whole.glyphRange, whole, at: start + Float(x))
            }
        }
    }

    /// Draws `paragraph` broken for `widthPt`, and returns the size it took.
    @discardableResult
    public func drawParagraph(
        _ paragraph: Paragraph,
        xPt: Float,
        yPt: Float,
        widthPt: CGFloat,
        color: SIMD4<Float>,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        vibrancy: GlyphVibrancy = .none
    ) -> CGSize {
        let layout = atlas.layout(paragraph, widthPt: widthPt)
        drawParagraph(layout, xPt: xPt, yPt: yPt, widthPt: widthPt, color: color, opacity: opacity, clipPt: clipPt, layer: layer, vibrancy: vibrancy)
        return layout.size
    }

    /// What every glyph of a line is drawn with.
    private struct GlyphPen {
        var originPx: SIMD2<Float>
        var raster: Float
        /// From the bitmaps' pixels to the canvas's.
        var k: Float
        var color: SIMD4<Float>
        var clipPx: SIMD4<Float>
        var sharpness: Float
        var layer: Int
        var vibrancy: GlyphVibrancy
    }

    private func glyphPen(xPt: Float, baselinePt: Float, sizePt: CGFloat, raster: Float, color: SIMD4<Float>, opacity: Float, clipPx: SIMD4<Float>,
                          layer: RenderLayer, vibrancy: GlyphVibrancy) -> GlyphPen {
        let xPx = xPt * scale + zoomOriginPx.x, yPx = baselinePt * scale + zoomOriginPx.y
        return GlyphPen(originPx: zoom == 1 ? SIMD2(floorf(xPx + 0.502), floorf(yPx + 0.502)) : SIMD2(xPx, yPx), raster: raster, k: scale / raster,
                        color: SIMD4(color.x, color.y, color.z, color.w * opacity), clipPx: clipPx, sharpness: -Float(sizePt), layer: at(layer), vibrancy: vibrancy)
    }

    @inline(__always)
    private func emit(_ e: GlyphEntry, xPt: Float, yPt: Float, _ pen: GlyphPen) {
        let k = pen.k, raster = pen.raster
        let gx = pen.originPx.x + k * (floorf(xPt * raster + 0.502) + floorf(e.bearingXPt * raster + 0.502))
        let gy = pen.originPx.y - k * (floorf(yPt * raster + 0.502) + floorf(e.bearingYPt * raster + 0.502) + floorf(e.heightPt * raster + 0.502))
        let page = e.pageIndex, layer = pen.layer
        let inst = GlyphInstanceGPU(
            rect: SIMD4<Float>(gx, gy, k * (e.widthPt * raster).rounded(), k * (e.heightPt * raster).rounded()),
            uvRect: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1),
            color: pen.color,
            clipRect: pen.clipPx,
            isColorGlyph: e.isColor ? 1.0 : 0.0,
            isR8Mono: e.isR8 ? 1.0 : 0.0,
            vibrancyMode: e.isColor ? 0.0 : Float(pen.vibrancy.rawValue),
            retroSharp: e.isColor ? 0.0 : pen.sharpness
        )
        switch e.isColor ? .none : pen.vibrancy {
        case .none:
            while layerGlyphs[layer].count <= page { layerGlyphs[layer].append([]) }
            layerGlyphs[layer][page].append(inst)
        case .plusLighter:
            while layerVibrantLighterGlyphs[layer].count <= page { layerVibrantLighterGlyphs[layer].append([]) }
            layerVibrantLighterGlyphs[layer][page].append(inst)
        case .plusDarker:
            while layerVibrantDarkerGlyphs[layer].count <= page { layerVibrantDarkerGlyphs[layer].append([]) }
            layerVibrantDarkerGlyphs[layer][page].append(inst)
        }
    }

    @discardableResult
    public func drawSymbol(
        _ name: String,
        centerXPt: Float,
        centerYPt: Float,
        pointSize: CGFloat = 14,
        drawScale: Float = 1.0,
        role: FontRole = .medium,
        color: SIMD4<Float>,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        vibrancy: GlyphVibrancy = .none,
        blurPt: Float = 0
    ) -> Bool {
        guard opacity > 0.002,
              let e = atlas.symbolEntry(name: name, pointSize: pointSize, role: role, scale: glyphRasterScale(sizePt: pointSize)) else {
            return false
        }
        let clipPx = toClipPx(clipPt)
        let morphed = (color: color, vibrancy: vibrancy)
        let finalColor = SIMD4<Float>(morphed.color.x, morphed.color.y, morphed.color.z, morphed.color.w * opacity)
        let effVib = morphed.vibrancy
        let effScale = scale * max(0.05, drawScale)
        let gw: Float
        let gh: Float
        let gx: Float
        let gy: Float
        if abs(drawScale - 1.0) > 0.001 || zoom != 1 {
            // Preserve exact subpixel center during continuous GPU scale animations (zero 0.5px parity jitter)
            gw = e.widthPt * effScale
            gh = e.heightPt * effScale
            gx = centerXPt * scale + zoomOriginPx.x - gw * 0.5
            gy = centerYPt * scale + zoomOriginPx.y - gh * 0.5
        } else {
            gw = (e.widthPt * scale).rounded()
            gh = (e.heightPt * scale).rounded()
            gx = (centerXPt * scale - gw * 0.5).rounded()
            gy = (centerYPt * scale - gh * 0.5).rounded()
        }

        let layerIdx = at(layer)
        let pageIdx = e.pageIndex
        var rect = SIMD4<Float>(gx, gy, gw, gh)
        var uvRect = SIMD4<Float>(e.u0, e.v0, e.u1, e.v1)
        var blur = SIMD4<Float>.zero
        if blurPt > 0.01, gw > 0, gh > 0 {
            // Room for the spread: the quad and its UVs grow by three sigmas on every side.
            let sigma = blurPt * scale
            let pad = (sigma * 3).rounded(.up)
            let uvPerPx = SIMD2<Float>((e.u1 - e.u0) / gw, (e.v1 - e.v0) / gh)
            rect = SIMD4(gx - pad, gy - pad, gw + 2 * pad, gh + 2 * pad)
            uvRect = SIMD4(e.u0 - pad * uvPerPx.x, e.v0 - pad * uvPerPx.y, e.u1 + pad * uvPerPx.x, e.v1 + pad * uvPerPx.y)
            blur = SIMD4(sigma, uvPerPx.x, uvPerPx.y, 0)
        }
        let inst = GlyphInstanceGPU(
            rect: rect,
            uvRect: uvRect,
            color: finalColor,
            clipRect: clipPx,
            isColorGlyph: 0,
            isR8Mono: 0,
            vibrancyMode: Float(effVib.rawValue),
            blur: blur,
            uvBounds: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1)
        )
        switch effVib {
        case .none:
            while layerGlyphs[layerIdx].count <= pageIdx { layerGlyphs[layerIdx].append([]) }
            layerGlyphs[layerIdx][pageIdx].append(inst)
        case .plusLighter:
            while layerVibrantLighterGlyphs[layerIdx].count <= pageIdx { layerVibrantLighterGlyphs[layerIdx].append([]) }
            layerVibrantLighterGlyphs[layerIdx][pageIdx].append(inst)
        case .plusDarker:
            while layerVibrantDarkerGlyphs[layerIdx].count <= pageIdx { layerVibrantDarkerGlyphs[layerIdx].append([]) }
            layerVibrantDarkerGlyphs[layerIdx][pageIdx].append(inst)
        }
        return true
    }

    // MARK: - Math Helpers (Aspect-Fill, 3D Card Projection, Glass Band Merging)

    public static func aspectFillUV(mediaW: Float, mediaH: Float, targetW: Float, targetH: Float) -> SIMD4<Float> {
        guard mediaW > 0, mediaH > 0, targetW > 0, targetH > 0 else {
            return SIMD4<Float>(0, 0, 1, 1)
        }
        let mediaAspect = mediaW / mediaH
        let targetAspect = targetW / targetH
        if mediaAspect > targetAspect {
            let frac = targetAspect / mediaAspect
            let pad = (1.0 - frac) * 0.5
            return SIMD4<Float>(pad, 0, 1.0 - pad, 1)
        } else {
            let frac = mediaAspect / targetAspect
            let pad = (1.0 - frac) * 0.5
            return SIMD4<Float>(0, pad, 1, 1.0 - pad)
        }
    }

    /// CPU mirror of `cardSurfaceVertex` projection so badges/labels ride in lockstep on 3D-tilted cards.
    public static func projectCardLocalPoint(
        localNorm: SIMD2<Float>,
        cardRectPt: CGRect,
        liftScale: Float,
        hoverAmount: Float,
        tiltNorm: SIMD2<Float>,
        maxTiltRad: Float
    ) -> CGPoint {
        let halfW = Float(cardRectPt.width) * 0.5 * liftScale
        let halfH = Float(cardRectPt.height) * 0.5 * liftScale
        let localX = (localNorm.x * 2.0 - 1.0) * halfW
        let localY = (localNorm.y * 2.0 - 1.0) * halfH

        let tiltX = -tiltNorm.y * maxTiltRad * hoverAmount
        let tiltY =  tiltNorm.x * maxTiltRad * hoverAmount

        let cy = cosf(tiltY), sy = sinf(tiltY)
        var p3 = SIMD3<Float>(localX * cy, localY, -localX * sy)
        let cx = cosf(tiltX), sx = sinf(tiltX)
        p3 = SIMD3<Float>(p3.x, p3.y * cx - p3.z * sx, p3.y * sx + p3.z * cx)

        let focal = max(max(halfW, halfH) * 5.2, 900.0)
        let clipW = max(focal - p3.z, 200.0) / focal
        let cxPt = Float(cardRectPt.midX) + p3.x / clipW
        let cyPt = Float(cardRectPt.midY) + p3.y / clipW
        return CGPoint(x: CGFloat(cxPt), y: CGFloat(cyPt))
    }

    /// Merges overlapping or nearby Liquid Glass rects into at most `maxBands` scissor bands
    /// for bounds tracking and coarse viewport coverage.
    public static func mergedGlassBands(
        _ rects: [SIMD4<Float>],
        viewportPx: SIMD2<Float>,
        maxBands: Int = 6
    ) -> [SIMD4<Float>] {
        guard !rects.isEmpty else { return [] }
        let inflatePx: Float = 48.0
        let mergePad: Float = 44.0
        var bands: [SIMD4<Float>] = []

        for r in rects {
            let minX = max(0, r.x - inflatePx)
            let minY = max(0, r.y - inflatePx)
            let maxX = min(viewportPx.x, r.x + r.z + inflatePx)
            let maxY = min(viewportPx.y, r.y + r.w + inflatePx)
            guard maxX > minX + 1, maxY > minY + 1 else { continue }
            var cand = SIMD4<Float>(minX, minY, maxX - minX, maxY - minY)

            var mergedIdx: Int?
            for i in 0..<bands.count {
                let b = bands[i]
                let overlapX = cand.x <= (b.x + b.z + mergePad) && (cand.x + cand.z + mergePad) >= b.x
                let overlapY = cand.y <= (b.y + b.w + mergePad) && (cand.y + cand.w + mergePad) >= b.y
                if overlapX && overlapY {
                    mergedIdx = i
                    break
                }
            }
            if let idx = mergedIdx {
                let b = bands[idx]
                let nx0 = min(b.x, cand.x)
                let ny0 = min(b.y, cand.y)
                let nx1 = max(b.x + b.z, cand.x + cand.z)
                let ny1 = max(b.y + b.w, cand.y + cand.w)
                cand = SIMD4<Float>(nx0, ny0, nx1 - nx0, ny1 - ny0)
                bands[idx] = cand
            } else {
                bands.append(cand)
            }
        }

        while bands.count > maxBands {
            var bestI = 0, bestJ = 1
            var bestArea = Float.greatestFiniteMagnitude
            for i in 0..<bands.count {
                for j in (i + 1)..<bands.count {
                    let a = bands[i], b = bands[j]
                    let nx0 = min(a.x, b.x), ny0 = min(a.y, b.y)
                    let nx1 = max(a.x + a.z, b.x + b.z), ny1 = max(a.y + a.w, b.y + b.w)
                    let area = (nx1 - nx0) * (ny1 - ny0)
                    if area < bestArea {
                        bestArea = area
                        bestI = i
                        bestJ = j
                    }
                }
            }
            let a = bands[bestI], b = bands[bestJ]
            let nx0 = min(a.x, b.x), ny0 = min(a.y, b.y)
            let nx1 = max(a.x + a.z, b.x + b.z), ny1 = max(a.y + a.w, b.y + b.w)
            bands[bestI] = SIMD4<Float>(nx0, ny0, nx1 - nx0, ny1 - ny0)
            bands.remove(at: bestJ)
        }
        return bands
    }
}
