import CoreGraphics
import ZeroKitCore

/// One tunable value of a material: a lane of one of its rows.
struct MaterialKnob {
  let id: String
  let label: String
  let row: WritableKeyPath<GlassMaterial, SIMD4<Float>>
  let lane: Int
  let range: ClosedRange<Double>
  let step: Double
  /// What it does, for the panel's help mode.
  let help: String
}

/// Some knobs, one lot per stage of the effect (glass-material.md).
struct MaterialStage {
  let key: String
  let title: String
  /// What it does to the glass.
  let help: String
  let knobs: [MaterialKnob]

  /// Every stage of a `GlassMaterial`, in the order the shader runs them. Frost (the macro that
  /// re-resolves every frost-driven value) and the light direction are drawn by hand.
  @MainActor static let all: [MaterialStage] = {
    func k(_ id: String, _ label: String, _ row: WritableKeyPath<GlassMaterial, SIMD4<Float>>, _ lane: Int,
           _ range: ClosedRange<Double>, _ step: Double = 0.01, _ help: String) -> MaterialKnob {
      MaterialKnob(id: "gl.m.\(id)", label: label, row: row, lane: lane, range: range, step: step, help: help)
    }
    return [
      MaterialStage(key: "refraction", title: "Refraction", help: "How the glass bends and enlarges what's behind it.", knobs: [
        k("magnify", "Magnification", \.lens, 0, 1...3, 0.01,
          "Enlarges what shows through the glass, about its centre. 1 is life size."),
        k("inAmount", "Inner amount", \.innerRefraction, 0, -120...0, 0.5,
          "How far the rim bends what's behind it, in points. The further from 0, the stronger the bend."),
        k("inHeight", "Inner height", \.innerRefraction, 1, 1...60, 0.5,
          "How deep the bend reaches in from the edge, in points."),
        k("strength", "Strength", \.innerRefraction, 2, 0...2, 0.01,
          "Scales all the bending and the edge light together. 0 is flat glass."),
        k("dispersion", "Dispersion", \.innerRefraction, 3, 0...0.5, 0.005,
          "Splits edges into colour where the glass bends, blue bending further than red. 0 turns it off."),
        k("outAmount", "Outer amount", \.outerRefraction, 0, 0...100, 0.5,
          "How far outside the glass its outermost point looks, in points."),
        k("outHeight", "Outer height", \.outerRefraction, 1, 1...80, 0.5,
          "How gradually that outer bend eases off inward, in points."),
        k("outOpacity", "Outer opacity", \.outerRefraction, 2, 0...1, 0.01,
          "How strongly the outer bend shows on the outermost point. 0 turns it off."),
        k("outSharpen", "Outer sharpen", \.outerRefraction, 3, 0...3, 0.05,
          "How much sharper the outer bend is than the inner blur. No effect while the inner blur is 0."),
      ]),
      MaterialStage(key: "frost", title: "Frost", help: "How blurred things look through the glass.", knobs: [
        k("blurR", "Inner blur", \.frost, 1, 0...20, 0.1,
          "The largest blur of what's behind the glass, in points. Deep, Mid and Rim blur set how much of it each part gets."),
        k("fillR", "Blur fill", \.frost, 2, 0...20, 0.1,
          "A second blur that lightens the glass with the colours around. This is what washes out dark text. 0 turns it off."),
        k("fillMix", "Blur fill mix", \.frost, 3, 0...1, 0.01,
          "How much of the blur fill covers the sharper view."),
        k("deep", "Deep blur", \.blurProfile, 0, 0...1, 0.01,
          "The share of Inner blur used in the middle of the glass."),
        k("mid", "Mid blur", \.blurProfile, 1, 0...1, 0.01,
          "The share of Inner blur used just inside the edge."),
        k("rim", "Rim blur", \.blurProfile, 2, 0...1, 0.01,
          "The share of Inner blur used at the very edge."),
        k("depth", "Deep at", \.blurProfile, 3, 1...80, 0.5,
          "How far in from the edge counts as the middle, in points."),
      ]),
      MaterialStage(key: "face", title: "Face", help: "How the glass changes the colors behind it.", knobs: [
        k("dLuma", "Dark max luma", \.faceDark, 0, 0...1, 0.01,
          "Holds back bright content behind the glass. Dark appearance only, which the app doesn't have yet."),
        k("dWhite", "Dark white", \.faceDark, 1, 0...2, 0.01,
          "How bright white looks through the glass. Dark appearance only, which the app doesn't have yet."),
        k("dBlack", "Dark black", \.faceDark, 2, 0...1, 0.01,
          "How light black looks through the glass. Dark appearance only, which the app doesn't have yet."),
        k("dSat", "Dark saturation", \.faceDark, 3, 0...2, 0.01,
          "How vivid colours look through the glass. Dark appearance only, which the app doesn't have yet."),
        k("lLuma", "Light max luma", \.faceLight, 0, 0...1, 0.01,
          "Darkens bright content behind the glass. 0 leaves it alone."),
        k("lWhite", "Light white", \.faceLight, 1, 0...2, 0.01,
          "How bright white looks through the glass. 1 leaves it alone."),
        k("lBlack", "Light black", \.faceLight, 2, 0...1, 0.01,
          "How light black looks through the glass. 0 keeps true black; higher washes it out."),
        k("lSat", "Light saturation", \.faceLight, 3, 0...2, 0.01,
          "How vivid colours look through the glass. 1 leaves them alone, 0 is grey."),
        k("lFill", "Light fill", \.faceLightFill, 3, 0...1, 0.01,
          "White laid evenly over what shows through. 0 is none."),
      ]),
      MaterialStage(key: "bleed", title: "Edge bleed", help: "Blurred color from around the glass, seeping in at its edge.", knobs: [
        k("reach", "Reach", \.edgeBleed, 0, 0...120, 0.5,
          "How far in and how blurred the surrounding colour bleeds at the edge, in points."),
        k("opDark", "Opacity dark", \.edgeBleed, 1, 0...1, 0.01,
          "How strongly the edge bleed shows. Dark appearance only, which the app doesn't have yet."),
        k("opLight", "Opacity light", \.edgeBleed, 2, 0...1, 0.01,
          "How strongly the edge bleed shows. 0 turns it off."),
        k("bdWhite", "Dark white", \.bleedDark, 0, 0...2, 0.01,
          "How bright white is in the bled colour. Dark appearance only, which the app doesn't have yet."),
        k("bdBlack", "Dark black", \.bleedDark, 1, 0...1, 0.01,
          "How light black is in the bled colour. Dark appearance only, which the app doesn't have yet."),
        k("bdSat", "Dark saturation", \.bleedDark, 2, 0...2, 0.01,
          "How vivid the bled colour is. Dark appearance only, which the app doesn't have yet."),
        k("blWhite", "Light white", \.bleedLight, 0, 0...2, 0.01,
          "How bright white is in the bled colour."),
        k("blBlack", "Light black", \.bleedLight, 1, 0...1, 0.01,
          "How light black is in the bled colour."),
        k("blSat", "Light saturation", \.bleedLight, 2, 0...2, 0.01,
          "How vivid the bled colour is."),
      ]),
      MaterialStage(key: "ring", title: "Ring shadow", help: "A soft shadow just inside the glass's edge.", knobs: [
        k("rsOffset", "Offset", \.ringShadow, 0, 0...24, 0.5,
          "How far down the soft shadow inside the edge is moved, in points."),
        k("rsBlur", "Blur", \.ringShadow, 1, 0.5...20, 0.5,
          "How soft the shadow inside the edge is, in points."),
        k("rsBand", "Band", \.ringShadow, 2, 0...3, 0.05,
          "How wide the shadow inside the edge is, as a multiple of its blur."),
        k("rsOpacity", "Opacity", \.ringShadow, 3, 0...0.5, 0.005,
          "How dark the shadow inside the edge is. 0 turns it off."),
      ]),
      MaterialStage(key: "tint", title: "Tint", help: "A color laid into the glass.", knobs: [
        k("tR", "Red", \.tint, 0, 0...1, 0.01,
          "The tint's red."),
        k("tG", "Green", \.tint, 1, 0...1, 0.01,
          "The tint's green."),
        k("tB", "Blue", \.tint, 2, 0...1, 0.01,
          "The tint's blue."),
        k("tA", "Strength", \.tint, 3, 0...1, 0.01,
          "How much the tint colours the glass. 0 is untinted."),
        k("tDark", "Dark tone", \.tintModel, 0, 0...1, 0.01,
          "How much of the tint shows over dark content. Lower keeps the darks darker."),
        k("tLight", "Light tone mix", \.tintModel, 1, 0...1, 0.01,
          "How far the tint goes toward white over bright content."),
        k("tKeepD", "Chroma kept, dark", \.tintModel, 2, 0...1, 0.01,
          "How much of the backdrop's own colour a dark tint lets through."),
        k("tKeepL", "Chroma kept, light", \.tintModel, 3, 0...1, 0.01,
          "How much of the backdrop's own colour a light tint lets through."),
      ]),
      MaterialStage(key: "rim", title: "Rim light", help: "The light along the glass's edge.", knobs: [
        k("spW", "Specular width", \.specular, 0, 0...6, 0.1,
          "The width of the thin bright line along the edge, in points."),
        k("spCos", "Specular spread", \.specular, 1, -1...1, 0.01,
          "How far round the edge the bright line runs. Lower wraps further, higher narrows it to the lit side."),
        k("spI", "Specular intensity", \.specular, 2, 0...3, 0.01,
          "How bright the thin line along the edge is."),
        k("men", "Meniscus", \.specular, 3, 0...1, 0.01,
          "A highlight where two pieces of glass flow together."),
        k("dfW", "Diffuse depth", \.diffuse, 0, 0...30, 0.5,
          "How far in the soft glow reaches from the edge, in points."),
        k("dfCos", "Diffuse spread", \.diffuse, 1, -1...1, 0.01,
          "How far round the edge the soft glow runs. Lower wraps further, higher narrows it to the lit side."),
        k("dfFall", "Diffuse falloff", \.diffuse, 2, 0...30, 0.1,
          "How quickly the soft glow fades. Higher fades sooner."),
        k("dfI", "Diffuse intensity", \.diffuse, 3, 0...3, 0.01,
          "How bright the soft glow is."),
      ]),
      MaterialStage(key: "bevel", title: "Bevel", help: "The thin dark line just outside the glass, and where the light comes from.", knobs: [
        k("bvW", "Width", \.bevel, 0, 0...3, 0.05,
          "The width of the thin dark line just outside the glass, in points."),
        k("bvDark", "Darken", \.bevel, 1, 0...1, 0.01,
          "How much that line darkens the page."),
        k("bvCosD", "Spread, dark", \.bevel, 2, -1...1, 0.01,
          "How far round the glass the dark line runs. Dark appearance only, which the app doesn't have yet."),
        k("bvCosL", "Spread, light", \.bevel, 3, -1...1, 0.01,
          "How far round the glass the dark line runs. Lower wraps further."),
      ]),
    ]
  }()

  @MainActor static let knobs: [String: MaterialKnob] = Dictionary(uniqueKeysWithValues: all.flatMap(\.knobs).map { ($0.id, $0) })
}

/// One tunable value of a drop shadow.
struct ShadowKnob {
  let key: String
  let label: String
  let path: WritableKeyPath<GlassShadow, Float>
  let range: ClosedRange<Double>
  let step: Double
  let help: String

  @MainActor static let all: [ShadowKnob] = [
    ShadowKnob(key: "x", label: "Offset x", path: \.x, range: -24...24, step: 0.5, help: "How far the shadow falls sideways, in points."),
    ShadowKnob(key: "y", label: "Offset y", path: \.y, range: -24...48, step: 0.5, help: "How far the shadow falls downward, in points."),
    ShadowKnob(key: "blur", label: "Blur", path: \.blur, range: 0...80, step: 0.5, help: "How soft the shadow is, as CSS states a blur."),
    ShadowKnob(key: "opacity", label: "Opacity", path: \.opacity, range: 0...0.6, step: 0.005, help: "How dark the shadow is. 0 is none."),
    ShadowKnob(key: "l", label: "Lightness", path: \.lightness, range: 0...1, step: 0.01, help: "How light the shadow's colour is. 0 is black."),
    ShadowKnob(key: "c", label: "Chroma", path: \.chroma, range: 0...0.37, step: 0.005, help: "How vivid the shadow's colour is. 0 is grey."),
    ShadowKnob(key: "h", label: "Hue", path: \.hue, range: 0...360, step: 1, help: "The shadow's hue, in degrees."),
  ]
}

extension MaterialKnob {
  /// Whether moving it changes anything in `material`. Dark appearance values never do, as the app
  /// has none, and an effect at zero shrinks to the slider that turns it on.
  func changes(_ material: GlassMaterial) -> Bool {
    switch id.dropFirst("gl.m.".count) {
    case "dLuma", "dWhite", "dBlack", "dSat", "opDark", "bdWhite", "bdBlack", "bdSat", "bvCosD": false
    case "outAmount", "outHeight", "outSharpen": material.outerRefraction.z > 0
    case "reach", "blWhite", "blBlack", "blSat": material.edgeBleed.z > 0
    case "rsOffset", "rsBlur", "rsBand": material.ringShadow.w > 0
    case "bvDark", "bvCosL": material.bevel.x > 0
    case "tR", "tG", "tB", "tDark", "tLight", "tKeepD", "tKeepL": material.tint.w > 0
    default: true
    }
  }
}
