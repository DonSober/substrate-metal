import CoreGraphics
import Foundation
import ImageIO
import MetalKit
import ZeroKitCore

/// One piece of glass on the Liquid Glass story's stage: a rounded rect of liquid glass in a
/// preset's material, dragged freely over the backdrop.
struct GlassElement: Equatable {
  let id: Int
  var preset: GlassPreset
  /// Centre, from the stage's top-left (pt).
  var center: CGPoint
  var size: CGSize
  var radius: CGFloat

  func rect(in stage: CGRect) -> CGRect {
    CGRect(x: stage.minX + center.x - size.width / 2, y: stage.minY + center.y - size.height / 2,
           width: size.width, height: size.height)
  }
}

/// An OKLCH colour the backdrop controls edit.
struct LabColor: Equatable {
  var l: Double
  var c: Double
  var h: Double
  var rgba: SIMD4<Float> { DisplayColor.oklch(l, c, h) }
}

/// What sits behind the glass: a solid colour or a gradient, then an image, then text, in that
/// order, all on the base layer the glass samples.
struct LabBackdrop {
  enum Base: Int { case solid, gradient }
  var base: Base = .gradient
  var color = LabColor(l: 0.80, c: 0.13, h: 250)
  var color2 = LabColor(l: 0.90, c: 0.10, h: 40)
  /// `addRect`'s gradient axis: 0 down, 1 across, 2 diagonal.
  var axis = 2

  var showsText = true
  var text = TextEditorState(text: GlassStory.sampleCopy)
  var textSize: Double = 22
  var textWeight = 1
  var textLineHeight: Double = 1.35
  var ink = LabColor(l: 0.25, c: 0.02, h: 260)

  var image: MTLTexture?
  var imageName: String?
  var imageScale: Double = 1
  var imageX: Double = 0
  var imageY: Double = 0
  var imageOpacity: Double = 1

  static let weights: [(label: String, role: FontRole)] = [
    ("Regular", .regular), ("Medium", .medium), ("Semibold", .semibold), ("Bold", .bold),
  ]
}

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

/// A folder of knobs, one per stage of the effect (glass-material.md).
struct MaterialStage {
  let key: String
  let title: String
  let knobs: [MaterialKnob]

  /// Every stage of a `GlassMaterial`, in the order the shader runs them. Frost (the macro that
  /// re-resolves every frost-driven value) and the light direction are drawn by hand.
  @MainActor static let all: [MaterialStage] = {
    func k(_ id: String, _ label: String, _ row: WritableKeyPath<GlassMaterial, SIMD4<Float>>, _ lane: Int,
           _ range: ClosedRange<Double>, _ step: Double = 0.01, _ help: String) -> MaterialKnob {
      MaterialKnob(id: "gl.m.\(id)", label: label, row: row, lane: lane, range: range, step: step, help: help)
    }
    return [
      MaterialStage(key: "refraction", title: "Refraction", knobs: [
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
      MaterialStage(key: "frost", title: "Frost", knobs: [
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
      MaterialStage(key: "face", title: "Face", knobs: [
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
      MaterialStage(key: "bleed", title: "Edge bleed", knobs: [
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
      MaterialStage(key: "ring", title: "Ring shadow", knobs: [
        k("rsOffset", "Offset", \.ringShadow, 0, 0...24, 0.5,
          "How far down the soft shadow inside the edge is moved, in points."),
        k("rsBlur", "Blur", \.ringShadow, 1, 0.5...20, 0.5,
          "How soft the shadow inside the edge is, in points."),
        k("rsBand", "Band", \.ringShadow, 2, 0...3, 0.05,
          "How wide the shadow inside the edge is, as a multiple of its blur."),
        k("rsOpacity", "Opacity", \.ringShadow, 3, 0...0.5, 0.005,
          "How dark the shadow inside the edge is. 0 turns it off."),
      ]),
      MaterialStage(key: "tint", title: "Tint", knobs: [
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
      MaterialStage(key: "rim", title: "Rim light", knobs: [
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
      MaterialStage(key: "bevel", title: "Bevel", knobs: [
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

/// The Liquid Glass story: any number of glass elements over an editable backdrop, the material
/// of each preset tuned by stage in a DialKit panel, Save writing `glass-presets.json`. Glass is
/// judged by what it does to what's behind it, so the backdrop (colour, gradient, image, text) is
/// as editable as the glass, and every element can be dragged anywhere over it.
///
/// Pills are raised glass: over a house they refract it along with the backdrop. Elements of the
/// same preset don't refract each other.
@MainActor
final class GlassStory {
  nonisolated static let sampleCopy = """
    Liquid Glass bends what sits behind it. Fine type, thin strokes and hard edges show how far the \
    refraction reaches and how much the frost softens.

    INV-2041 · Northwind Studio · $12,480.00 · Due Jan 15
    """

  private(set) var elements: [GlassElement] = []
  private var nextID = 0
  private(set) var selected: Int?
  var editing: GlassPreset = .house
  private var backdrop = LabBackdrop()
  private var openFolders: Set<String> = ["glass", "backdrop", "refraction"]
  private var status: String?

  /// Opens a file chooser for an image and calls back with its URL (set by the platform layer).
  var chooseImage: ((@escaping (URL) -> Void) -> Void)?
  /// Hands text to the clipboard (set by the platform layer).
  var copy: ((String) -> Void)?
  private var pendingImage: URL?

  // Text editing (the backdrop's copy).
  private(set) var isEditingText = false
  private(set) var textLayout: TextEditorLayout?
  private(set) var textFieldRect: CGRect = .zero

  // Pointer.
  private var pointer: CGPoint?
  private var pressed: String?
  private(set) var hits: [DialHit] = []
  private var dragging: (index: Int, grab: CGPoint)?
  private var panelScroll: CGFloat = 0
  private var panelContent: CGFloat = 0
  private var lastStage: CGRect = .zero
  /// The stage's zoom, from the last draw.
  private weak var zoom: StageZoom?
  /// A press on the bare backdrop while zoomed, dragging the view.
  private var panning: CGPoint?

  private let help: DialHelp
  private let entry: DialEntry

  private let settings: StageSettings

  init(help: DialHelp, entry: DialEntry, settings: StageSettings) {
    self.settings = settings
    self.entry = entry
    self.help = help
    // Over the copy, so the first thing on the stage is text being bent.
    add(.house, center: CGPoint(x: 0.30, y: 0.13), size: CGSize(width: 300, height: 140), radius: 28)
    add(.pill, center: CGPoint(x: 0.66, y: 0.23), size: CGSize(width: 140, height: 44), radius: 22)
    add(.pill, center: CGPoint(x: 0.80, y: 0.10), size: CGSize(width: 44, height: 44), radius: 22)
    selected = 0
  }

  /// `center` as a fraction of the stage, resolved on the first draw.
  private var unplaced: Set<Int> = []

  private func add(_ preset: GlassPreset, center: CGPoint, size: CGSize, radius: CGFloat) {
    elements.append(GlassElement(id: nextID, preset: preset, center: center, size: size, radius: radius))
    unplaced.insert(nextID)
    nextID += 1
  }

  // MARK: Layout

  private static let inset: CGFloat = 16

  private func panel(in area: CGRect) -> CGRect {
    let maxH = area.height - Self.inset * 2
    return CGRect(x: area.maxX - Self.inset - DialStyle.panelWidth, y: area.minY + Self.inset,
                  width: DialStyle.panelWidth, height: max(120, min(maxH, panelContent + 20 + help.footerHeight)))
  }

  private func stage(in area: CGRect) -> CGRect {
    let p = panel(in: area)
    return CGRect(x: area.minX + 24, y: area.minY + Self.inset, width: max(120, p.minX - area.minX - 40),
                  height: area.height - Self.inset * 2)
  }

  // MARK: Drawing

  func draw(in ctx: RenderContext, area: CGRect, zoom: StageZoom) {
    let stage = stage(in: area)
    lastStage = stage
    self.zoom = zoom
    for i in elements.indices where unplaced.contains(elements[i].id) {
      elements[i].center = CGPoint(x: (elements[i].center.x * stage.width).rounded(),
                                   y: (elements[i].center.y * stage.height).rounded())
      unplaced.remove(elements[i].id)
    }
    if let url = pendingImage {
      pendingImage = nil
      loadImage(url, device: ctx.atlas.device)
    }
    zoom.draw(ctx, in: stage) {
      drawBackdrop(ctx, stage)
      settings.draw(ctx) { drawGlass(ctx, stage) }
    }
    let hovered = pointer.flatMap { p in hits.last(where: { $0.rect.contains(p) })?.id }
    hits = drawPanel(ctx, panel(in: area), hovered: hovered)
  }

  private func drawBackdrop(_ ctx: RenderContext, _ stage: CGRect) {
    let b = backdrop
    ctx.addRect(stage, radiusPt: 12, fill: b.color.rgba, fillBottom: b.base == .gradient ? b.color2.rgba : nil,
                gradientAxis: Float(b.axis), layer: .baseChrome)
    if let image = b.image {
      // Aspect fill, scaled about the stage's centre and moved by up to half the stage.
      let aspect = CGFloat(image.width) / CGFloat(max(1, image.height))
      var size = CGSize(width: stage.width, height: stage.width / aspect)
      if size.height < stage.height { size = CGSize(width: stage.height * aspect, height: stage.height) }
      size = CGSize(width: size.width * b.imageScale, height: size.height * b.imageScale)
      let center = CGPoint(x: stage.midX + stage.width / 2 * b.imageX, y: stage.midY + stage.height / 2 * b.imageY)
      let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width,
                        height: size.height)
      ctx.addIconSprite(rect, texture: image, opacity: Float(b.imageOpacity), clipPt: stage, layer: .baseChrome)
    }
    if b.showsText {
      drawCopy(ctx, b.text.text, in: stage.insetBy(dx: 36, dy: 32))
    }
  }

  /// The backdrop's copy, wrapped to `box` word by word; blank lines kept.
  private func drawCopy(_ ctx: RenderContext, _ text: String, in box: CGRect) {
    let size = CGFloat(backdrop.textSize)
    let role = LabBackdrop.weights[backdrop.textWeight].role
    let lineHeight = (size * CGFloat(backdrop.textLineHeight)).rounded()
    let color = backdrop.ink.rgba
    var y = box.minY
    for paragraph in text.components(separatedBy: "\n") {
      var line = ""
      func flush() {
        if !line.isEmpty, y < box.maxY {
          _ = ctx.drawText(line, xPt: Float(box.minX), yPt: Float(y), role: role, sizePt: size, color: color,
                           clipPt: box, layer: .baseChrome)
        }
        y += lineHeight
        line = ""
      }
      for word in paragraph.split(separator: " ", omittingEmptySubsequences: false) {
        let candidate = line.isEmpty ? String(word) : line + " " + word
        if !line.isEmpty, ctx.atlas.measureWidth(text: candidate, role: role, sizePt: size) > box.width {
          flush()
          line = String(word)
        } else {
          line = candidate
        }
      }
      flush()
    }
  }

  private func drawGlass(_ ctx: RenderContext, _ stage: CGRect) {
    for (i, element) in elements.enumerated() {
      let r = element.rect(in: stage)
      let radius = Float(min(element.radius, min(r.width, r.height) / 2))
      let shape = (centerPt: SIMD2<Float>(Float(r.midX), Float(r.midY)),
                   halfSizePt: SIMD2<Float>(Float(r.width / 2), Float(r.height / 2)), radiusPt: radius,
                   angleRad: Float(0))
      ctx.addLiquidField(boundsPt: r.insetBy(dx: -14, dy: -14), shapes: [shape], smoothKPt: Chrome.glassBlend,
                         shadows: Chrome.glassShadows, material: element.preset.material,
                         raised: element.preset == .pill, clipPt: stage,
                         layer: .glassChrome)
      ctx.registerHit(HitRegion(id: "gl.element.\(element.id)", rectPt: r, clipRectPt: stage, zOrder: 5,
                                role: .button, label: "\(element.preset.label) glass \(i + 1)", isSelected: selected == i))
      if selected == i {
        // A quiet ring just outside the selected element, over the glass.
        // The same size on screen at any zoom.
        let gap = 4 / CGFloat(ctx.zoom)
        ctx.addRect(r.insetBy(dx: -gap, dy: -gap), radiusPt: radius + Float(gap), fill: .zero, border: DialStyle.focus,
                    borderWidthPt: 1 / ctx.zoom, opacity: 0.7, clipPt: stage, layer: .overlay)
      }
    }
  }

  private func drawPanel(_ ctx: RenderContext, _ rect: CGRect, hovered: String?) -> [DialHit] {
    DialBuilder.card(ctx, rect)
    let clip = help.content(of: rect)
    let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                        top: rect.minY + 4 - panelScroll, clip: clip, hovered: hovered, active: pressed,
                        entry: entry, help: PanelHelp.glass)
    let start = b.y
    var fieldRect: CGRect?
    ctx.withClip(clip) {
      b.title("Liquid Glass", note: "\(elements.count) glass")
      b.buttons([(id: "gl.save", label: "Save", style: .primary), (id: "gl.copy", label: "Copy", style: .plain),
                 (id: "gl.reset", label: "Reset", style: .plain)])
      if let status { b.note(status) }

      if b.folder("gl.folder.glass", "Glass", open: openFolders.contains("glass")) {
        b.buttons([(id: "gl.add.house", label: "Add house", style: .plain),
                   (id: "gl.add.pill", label: "Add pill", style: .plain),
                   (id: "gl.remove", label: "Remove", style: .plain)])
        for (i, e) in elements.enumerated() {
          b.listRow("gl.select.\(i)", "\(e.preset.label) \(i + 1)",
                    detail: "\(Int(e.size.width))×\(Int(e.size.height))", selected: selected == i, modified: false)
        }
        if let i = selected, elements.indices.contains(i) {
          let e = elements[i]
          b.segmented("gl.preset", "Preset", options: GlassPreset.allCases.map(\.label),
                      selected: GlassPreset.allCases.firstIndex(of: e.preset) ?? 0)
          b.slider("gl.width", "Width", value: e.size.width, range: 16...600, step: 1) { "\(Int($0)) pt" }
          b.slider("gl.height", "Height", value: e.size.height, range: 16...400, step: 1) { "\(Int($0)) pt" }
          b.slider("gl.radius", "Radius", value: min(e.radius, min(e.size.width, e.size.height) / 2),
                   range: 0...200, step: 0.5) { String(format: "%.1f pt", $0) }
        }
        b.segmented("gl.reduceTransparency", "Reduce transparency", options: ["Off", "On"],
                    selected: settings.reduceTransparency ?? ctx.reduceTransparency ? 1 : 0)
      }

      if b.folder("gl.folder.backdrop", "Backdrop", open: openFolders.contains("backdrop")) {
        let bd = backdrop
        b.segmented("gl.base", "Fill", options: ["Solid", "Gradient"], selected: bd.base.rawValue)
        colorSliders(b, "gl.c1", bd.color, label: bd.base == .gradient ? "From" : "Colour")
        if bd.base == .gradient {
          colorSliders(b, "gl.c2", bd.color2, label: "To")
          b.segmented("gl.axis", "Direction", options: ["Down", "Across", "Diagonal"], selected: bd.axis)
        }
        b.caption("Text")
        b.segmented("gl.text", "Show", options: ["Off", "On"], selected: bd.showsText ? 1 : 0)
        if bd.showsText {
          fieldRect = b.reserve("gl.copyText", height: 96)
          b.slider("gl.textSize", "Size", value: bd.textSize, range: 8...120, step: 1) { "\(Int($0)) pt" }
          b.segmented("gl.weight", nil, options: LabBackdrop.weights.map(\.label), selected: bd.textWeight)
          b.slider("gl.leading", "Line height", value: bd.textLineHeight, range: 0.9...2.5, step: 0.05) {
            String(format: "%.2f", $0)
          }
          colorSliders(b, "gl.ink", bd.ink, label: "Ink")
        }
        b.caption("Image")
        b.buttons([(id: "gl.image.choose", label: bd.image == nil ? "Choose image…" : "Replace…", style: .plain),
                   (id: "gl.image.clear", label: "Clear", style: .plain)])
        if let name = bd.imageName { b.note(name) }
        if bd.image != nil {
          b.slider("gl.imgScale", "Scale", value: bd.imageScale, range: 0.2...4, step: 0.05) { String(format: "%.2f×", $0) }
          b.slider("gl.imgX", "Offset x", value: bd.imageX, range: -1...1, step: 0.01) { String(format: "%.2f", $0) }
          b.slider("gl.imgY", "Offset y", value: bd.imageY, range: -1...1, step: 0.01) { String(format: "%.2f", $0) }
          b.slider("gl.imgOpacity", "Opacity", value: bd.imageOpacity, range: 0...1, step: 0.01) {
            String(format: "%.2f", $0)
          }
        }
      }

      let preset = editing
      let m = preset.material
      let modified = GlassPresetLibrary.shared.isModified(preset)
      b.caption("Material")
      b.segmented("gl.editing", nil, options: GlassPreset.allCases.map { p in
        GlassPresetLibrary.shared.isUnsaved(p) ? "\(p.label) •" : p.label
      }, selected: GlassPreset.allCases.firstIndex(of: preset) ?? 0)
      b.slider("gl.frostMacro", "Frost", value: Double(m.frost.x), range: 0...1, step: 0.01) {
        String(format: "%.2f", $0)
      }
      if modified { b.buttons([(id: "gl.resetPreset", label: "Reset \(preset.label)", style: .plain)]) }
      for stage in MaterialStage.all {
        if b.folder("gl.folder.\(stage.key)", stage.title, open: openFolders.contains(stage.key)) {
          for knob in stage.knobs {
            let v = Double(m[keyPath: knob.row][knob.lane])
            b.slider(knob.id, knob.label, value: v, range: knob.range, step: knob.step) { v in
              knob.step >= 1 ? "\(Int(v.rounded()))" : knob.step >= 0.1 ? String(format: "%.1f", v)
                : knob.step >= 0.01 ? String(format: "%.2f", v) : String(format: "%.3f", v)
            }
          }
          if stage.key == "refraction" {
            b.segmented("gl.fringes", "Fringes", options: ["Spectrum", "Warm/cool"], selected: m.dispersionStyle.rawValue)
          }
          if stage.key == "bevel" {
            let angle = atan2(Double(m.bevelAxis.x), Double(-m.bevelAxis.y)) * 180 / .pi
            b.slider("gl.lightAngle", "Light from", value: angle, range: -180...180, step: 1) { "\(Int($0.rounded()))°" }
          }
        }
      }
      b.space(4)
    }
    panelContent = b.y - start
    help.draw(ctx, panel: rect, controls: b.controls, pointer: pointer, pressed: pressed != nil)

    // The copy's text field, over its reserved row.
    if let field = fieldRect, field.intersects(clip) {
      textFieldRect = field
      textLayout = ctx.textEditor(id: "gl.copyText", rect: field, state: backdrop.text, placeholder: "Backdrop text",
                                  role: .systemRegular, fontSizePt: 12, multiline: true, isFocused: isEditingText,
                                  clipPt: clip, layer: .baseChrome)
    } else {
      textFieldRect = .zero
      textLayout = nil
      if isEditingText { isEditingText = false }
    }
    return b.hits
  }

  private func colorSliders(_ b: DialBuilder, _ id: String, _ c: LabColor, label: String) {
    b.slider("\(id).l", "\(label) lightness", value: c.l, range: 0...1, step: 0.01) { String(format: "%.2f", $0) }
    b.slider("\(id).c", "\(label) chroma", value: c.c, range: 0...0.37, step: 0.005) { String(format: "%.3f", $0) }
    b.slider("\(id).h", "\(label) hue", value: c.h, range: 0...360, step: 1) { "\(Int($0))°" }
  }

  // MARK: Image

  private func loadImage(_ url: URL, device: MTLDevice) {
    guard let texture = Self.texture(from: url, device: device) else {
      status = "Couldn't read \(url.lastPathComponent)"
      return
    }
    backdrop.image = texture
    backdrop.imageName = url.lastPathComponent
    status = nil
  }

  /// The image at `url` redrawn into Display P3 (the canvas's space), its longest side at most
  /// 2048 px.
  nonisolated static func texture(from url: URL, device: MTLDevice) -> MTLTexture? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 2048,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
          let p3 = CGColorSpace(name: CGColorSpace.displayP3),
          let bitmap = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: p3,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let redrawn = bitmap.makeImage() else { return nil }
    return try? MTKTextureLoader(device: device).newTexture(
      cgImage: redrawn, options: [.SRGB: false, .textureUsage: MTLTextureUsage.shaderRead.rawValue])
  }

  // MARK: Input

  func pointerMoved(to point: CGPoint?) -> Bool {
    let before = pointer
    pointer = point
    return before != point
  }

  /// Returns whether the press landed on the story.
  func pointerDown(at point: CGPoint, in area: CGRect) -> Bool {
    pointer = point
    if textFieldRect.contains(point) {
      isEditingText = true
      return true
    }
    isEditingText = false
    if let hit = hits.last(where: { $0.rect.contains(point) }) {
      pressed = hit.id
      if case .slider = hit.kind { drag(hit, to: point) }
      return true
    }
    let stage = stage(in: area)
    if stage.contains(point) {
      let screen = point
      let point = zoom?.content(point) ?? point
      if let i = elements.indices.reversed().first(where: { elements[$0].rect(in: stage).contains(point) }) {
        selected = i
        editing = elements[i].preset
        let r = elements[i].rect(in: stage)
        dragging = (i, CGPoint(x: point.x - r.midX, y: point.y - r.midY))
      } else {
        selected = nil
        if zoom?.isZoomed == true { panning = screen }
      }
    }
    return area.contains(point)
  }

  func pointerDragged(to point: CGPoint) {
    pointer = point
    if let from = panning {
      panning = point
      zoom?.pan(dx: from.x - point.x, dy: from.y - point.y)
      return
    }
    if let (i, grab) = dragging, elements.indices.contains(i) {
      let s = lastStage
      let point = zoom?.content(point) ?? point
      // Whole points at 100%, finer the closer the view.
      let grid = zoom?.factor.rounded(.down) ?? 1
      // The centre stays on the stage, so an element can't be lost off its edge.
      let x = min(max(point.x - grab.x, s.minX), s.maxX) - s.minX
      let y = min(max(point.y - grab.y, s.minY), s.maxY) - s.minY
      elements[i].center = CGPoint(x: (x * grid).rounded() / grid, y: (y * grid).rounded() / grid)
      return
    }
    if let id = pressed, let hit = hits.last(where: { $0.id == id }) { drag(hit, to: point) }
  }

  func pointerUp(at point: CGPoint) {
    dragging = nil
    panning = nil
    guard let id = pressed, let hit = hits.last(where: { $0.id == id }) else { return }
    pressed = nil
    guard hit.rect.contains(point) else { return }
    switch hit.kind {
    case .segment(let i): choose(i, of: String(id.dropLast(String(i).count + 1)))
    case .button: press(id)
    default: break
    }
  }

  func scroll(by dy: CGFloat, in area: CGRect) -> Bool {
    guard let p = pointer else { return false }
    let rect = panel(in: area)
    guard rect.contains(p) else { return false }
    let next = max(0, min(max(0, panelContent + 8 + help.footerHeight - rect.height), panelScroll + dy))
    defer { panelScroll = next }
    return next != panelScroll
  }

  // MARK: Text

  func editText(_ mutate: (inout TextEditorState) -> Void) {
    mutate(&backdrop.text)
  }

  var text: TextEditorState { backdrop.text }

  func endEditingText() { isEditingText = false }

  // MARK: Controls

  private func drag(_ hit: DialHit, to point: CGPoint) {
    if let v = hit.sliderValue(at: point.x) { setSlider(hit.id, to: v) }
  }

  /// A slider dragged or typed into.
  func setSlider(_ id: String, to v: Double) {
    if let knob = MaterialStage.knobs[id] {
      GlassPresetLibrary.shared.update(editing) { $0[keyPath: knob.row][knob.lane] = Float(v) }
      status = nil
      return
    }
    if let i = selected, elements.indices.contains(i) {
      switch id {
      case "gl.width": elements[i].size.width = v; return
      case "gl.height": elements[i].size.height = v; return
      case "gl.radius": elements[i].radius = v; return
      default: break
      }
    }
    switch id {
    case "gl.frostMacro":
      GlassPresetLibrary.shared.update(editing) { $0.setFrost(Float(v)) }
      status = nil
    case "gl.lightAngle":
      let rad = v * .pi / 180
      GlassPresetLibrary.shared.update(editing) {
        $0.bevelAxis.x = Float(sin(rad))
        $0.bevelAxis.y = Float(-cos(rad))
      }
      status = nil
    case "gl.textSize": backdrop.textSize = v
    case "gl.leading": backdrop.textLineHeight = v
    case "gl.imgScale": backdrop.imageScale = v
    case "gl.imgX": backdrop.imageX = v
    case "gl.imgY": backdrop.imageY = v
    case "gl.imgOpacity": backdrop.imageOpacity = v
    default:
      for (prefix, path) in [("gl.c1", \LabBackdrop.color), ("gl.c2", \.color2), ("gl.ink", \.ink)] {
        guard id.hasPrefix(prefix + ".") else { continue }
        switch id.dropFirst(prefix.count + 1) {
        case "l": backdrop[keyPath: path].l = v
        case "c": backdrop[keyPath: path].c = v
        case "h": backdrop[keyPath: path].h = v
        default: break
        }
      }
    }
  }

  private func choose(_ i: Int, of id: String) {
    switch id {
    case "gl.preset":
      guard let s = selected, elements.indices.contains(s) else { return }
      elements[s].preset = GlassPreset.allCases[i]
      editing = elements[s].preset
    case "gl.editing": editing = GlassPreset.allCases[i]
    case "gl.fringes":
      GlassPresetLibrary.shared.update(editing) { $0.dispersionStyle = GlassMaterial.DispersionStyle(rawValue: i) ?? .spectrum }
      status = nil
    case "gl.base": backdrop.base = LabBackdrop.Base(rawValue: i) ?? .solid
    case "gl.axis": backdrop.axis = i
    case "gl.text": backdrop.showsText = i == 1
    case "gl.reduceTransparency": settings.reduceTransparency = i == 1
    case "gl.weight": backdrop.textWeight = i
    default: break
    }
  }

  private func press(_ id: String) {
    if id.hasPrefix("gl.folder.") {
      let key = String(id.dropFirst("gl.folder.".count))
      if openFolders.contains(key) { openFolders.remove(key) } else { openFolders.insert(key) }
      return
    }
    if id.hasPrefix("gl.select."), let i = Int(id.dropFirst("gl.select.".count)), elements.indices.contains(i) {
      selected = i
      editing = elements[i].preset
      return
    }
    switch id {
    case "gl.add.house", "gl.add.pill":
      let preset: GlassPreset = id == "gl.add.house" ? .house : .pill
      let size = preset == .house ? CGSize(width: 260, height: 120) : CGSize(width: 120, height: 40)
      let offset = CGFloat(elements.count % 5) * 16
      elements.append(GlassElement(id: nextID, preset: preset,
                                   center: CGPoint(x: (lastStage.width / 2 + offset).rounded(),
                                                   y: (lastStage.height / 2 + offset).rounded()),
                                   size: size, radius: preset == .house ? 26 : 20))
      nextID += 1
      selected = elements.count - 1
      editing = preset
    case "gl.remove":
      guard let i = selected, elements.indices.contains(i) else { return }
      elements.remove(at: i)
      selected = elements.isEmpty ? nil : min(i, elements.count - 1)
    case "gl.image.choose":
      chooseImage? { [weak self] url in self?.pendingImage = url }
    case "gl.image.clear":
      backdrop.image = nil
      backdrop.imageName = nil
    case "gl.resetPreset":
      GlassPresetLibrary.shared.reset(editing)
      status = nil
    case "gl.save":
      do {
        try GlassPresetLibrary.shared.save()
        status = "Saved to glass-presets.json"
      } catch {
        status = "Couldn't save: \(error.localizedDescription)"
      }
    case "gl.copy":
      if let data = try? GlassPresetLibrary.shared.encoded(), let json = String(data: data, encoding: .utf8) {
        copy?(json)
        status = "Copied the presets as JSON."
      }
    case "gl.reset":
      for preset in GlassPreset.allCases { GlassPresetLibrary.shared.reset(preset) }
      status = nil
    default:
      break
    }
  }
}
