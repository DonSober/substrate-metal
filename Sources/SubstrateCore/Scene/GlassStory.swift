import CoreGraphics
import Foundation
import ImageIO
import MetalKit
import ZeroKitCore
import ZeroKitUIAdapter
import ZeroKitUI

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

/// The Liquid Glass story: the app's glass controls, working, over an editable backdrop, and the
/// named presets they're drawn in, tuned in a DialKit panel. Save writes `glass-presets.json`.
/// Which surface uses which preset is picked in each component's own story. Glass is judged by what
/// it does to what's behind it, so the backdrop (colour, gradient, image, text) is as editable as
/// the glass, and Option-drag moves a component anywhere over it.
@MainActor
final class GlassStory {
  nonisolated static let sampleCopy = """
    Liquid Glass bends what sits behind it. Fine type, thin strokes and hard edges show how far the \
    refraction reaches and how much the frost softens.

    INV-2041 · Northwind Studio · $12,480.00 · Due Jan 15
    """

  let items: [GlassCanvasItem]
  /// The preset the panel edits.
  var editing = GlassPreset.house.id
  private var backdrop = LabBackdrop()
  private var openFolders: Set<String> = ["presets", "backdrop", "refraction", "shadows"]
  private var status: String?

  /// Opens a file chooser for an image and calls back with its URL (set by the platform layer).
  var chooseImage: ((@escaping (URL) -> Void) -> Void)?
  /// Hands text to the clipboard (set by the platform layer).
  var copy: ((String) -> Void)?
  private var pendingImage: URL?

  // Text editing (the backdrop's copy, and a preset's name).
  private var editsCopy = false
  private var editsName = false
  var isEditingText: Bool { editsCopy || editsName }
  private let ui: ZeroKitRenderer
  private lazy var copyField = FieldControl(
    ui: ui, id: "gl.copyText", label: "Backdrop text", placeholder: "Backdrop text",
    text: Control(get: { [unowned self] in backdrop.text.text }, set: { [unowned self] new, _ in backdrop.text.setText(new) }),
    isFocused: { [unowned self] in editsCopy },
    focusChanged: { [unowned self] in editsCopy = $0 })
  private lazy var nameField = FieldControl(
    ui: ui, id: "gl.name", label: "Preset name", placeholder: "Preset name",
    text: Control(get: { [unowned self] in library.preset(editing)?.name ?? "" },
                  set: { [unowned self] new, _ in library.rename(editing, to: new) }),
    isFocused: { [unowned self] in editsName },
    focusChanged: { [unowned self] in editsName = $0 })

  // Pointer.
  private var pointer: CGPoint?
  private(set) var hits: [DialHit] = []
  private var panelControls: PanelControls?
  private var moving: (item: GlassCanvasItem, grab: CGSize)?
  /// A press on the canvas, held: its components hear of the drag.
  private var holdsCanvas = false
  private static let panelID = "gl.panel"
  private var lastStage: CGRect = .zero
  /// The stage's zoom, from the last draw.
  private weak var zoom: StageZoom?
  /// A press on the bare backdrop while zoomed, dragging the view.
  private var panning: CGPoint?

  private let help: DialHelp
  private let entry: DialEntry

  private let settings: StageSettings
  private let library = GlassPresetLibrary.shared

  init(help: DialHelp, entry: DialEntry, settings: StageSettings, env: StoryEnvironment) {
    ui = env.ui
    self.settings = settings
    self.entry = entry
    self.help = help
    items = GlassCanvasItem.all(env)
  }

  /// The preset being edited, or the house once it's gone (deleted, or undone).
  private var preset: GlassPreset {
    if let preset = library.preset(editing) { return preset }
    editing = GlassPreset.house.id
    return library.preset(editing) ?? .house
  }

  // MARK: Layout

  private static let inset: CGFloat = 16

  private func panel(in area: CGRect) -> CGRect {
    let maxH = area.height - Self.inset * 2
    return CGRect(x: area.maxX - Self.inset - DialStyle.panelWidth, y: area.minY + Self.inset,
                  width: DialStyle.panelWidth, height: max(120, min(maxH, max(0, (panelControls?.contentHeight(Self.panelID) ?? 0) - 6) + 20 + help.footerHeight)))
  }

  private func stage(in area: CGRect) -> CGRect {
    let p = panel(in: area)
    return CGRect(x: area.minX + 24, y: area.minY + Self.inset, width: max(120, p.minX - area.minX - 40),
                  height: area.height - Self.inset * 2)
  }

  // MARK: Drawing

  func draw(in ctx: RenderContext, area: CGRect, zoom: StageZoom, panel: PanelControls) {
    panelControls = panel
    let stage = stage(in: area)
    lastStage = stage
    self.zoom = zoom
    items.forEach { $0.place(in: stage) }
    if let url = pendingImage {
      pendingImage = nil
      loadImage(url, device: ctx.atlas.device)
    }
    zoom.draw(ctx, in: stage) {
      drawBackdrop(ctx, stage)
      settings.draw(ctx) {
        ctx.withClip(stage) {
          let pointer = canvasPoint(self.pointer)
          for item in items where item.isShown { item.story.draw(in: ctx, stage: item.stage(in: stage), pointer: pointer) }
        }
      }
    }
    let note = "Option-drag to move a component"
    _ = ctx.drawText(note, xPt: Float((stage.midX - ctx.atlas.measureWidth(text: note, role: .systemMedium, sizePt: 12) / 2).rounded()), yPt: DialStyle.top(centringCapsOn: stage.maxY - 16, size: 12, scale: CGFloat(ctx.scale)),
                     role: .systemMedium, sizePt: 12, color: DialStyle.textSecondary, layer: .overlay)
    let hovered = pointer.flatMap { p in hits.last(where: { $0.rect.contains(p) })?.id }
    hits = drawPanel(ctx, self.panel(in: area), hovered: hovered)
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

  private func drawPanel(_ ctx: RenderContext, _ rect: CGRect, hovered: String?) -> [DialHit] {
    DialBuilder.card(ctx, rect)
    let clip = help.content(of: rect)
    var rows: [DialHit] = []
    var drawn: [DialControl] = []
    let preset = preset
    panelControls!.scroll(ctx, Self.panelID, box: clip) { offset in
      let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                          top: rect.minY + 4 - offset, clip: clip, hovered: hovered, panel: panelControls!,
                          entry: entry, help: PanelHelp.glass)
      let start = b.y
      ctx.withClip(clip) {
        b.title("Liquid Glass", note: "\(library.presets.count) presets")
        b.buttons([(id: "gl.save", label: "Save", style: .primary), (id: "gl.copy", label: "Copy", style: .plain),
                   (id: "gl.reset", label: "Reset", style: .plain)])
        if let status { b.note(status) }

        if b.folder("gl.folder.presets", "Presets", open: openFolders.contains("presets")) {
          for p in library.presets {
            let uses = GlassSurface.allCases.count { library.presetID(for: $0) == p.id }
            b.listRow("gl.select.\(p.id)", p.name, detail: "\(uses) \(uses == 1 ? "surface" : "surfaces")",
                      selected: p.id == preset.id, modified: library.isUnsaved(p.id))
          }
          b.buttons([(id: "gl.new", label: "Duplicate", style: .plain),
                     (id: "gl.delete", label: "Delete", style: preset.isBuiltIn ? .disabled : .plain),
                     (id: "gl.resetPreset", label: "Revert", style: .plain)])
          if !preset.isBuiltIn { drawField(nameField, in: b.reserve("gl.name", height: 28), clip: clip, multiline: false) }
          else { editsName = false }
        }

        let style = preset.style, m = style.material
        b.caption("Material")
        b.slider("gl.frostMacro", "Frost", value: Double(m.frost.x), range: 0...1, step: 0.01) {
          String(format: "%.2f", $0)
        }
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

        if b.folder("gl.folder.shadows", "Drop shadows", open: openFolders.contains("shadows")) {
          for (i, shadow) in style.shadows.enumerated() {
            b.caption("Shadow \(i + 1)")
            for knob in ShadowKnob.all {
              b.slider("gl.shadow.\(i).\(knob.key)", knob.label, value: Double(shadow[keyPath: knob.path]),
                       range: knob.range, step: knob.step) { String(format: knob.step >= 0.5 ? "%.1f" : "%.3f", $0) }
            }
            b.buttons([(id: "gl.removeShadow.\(i)", label: "Remove shadow \(i + 1)", style: .plain)])
          }
          if style.shadows.count < GlassStyle.maxShadows {
            b.buttons([(id: "gl.addShadow", label: "Add shadow", style: .plain)])
          } else {
            b.note("Glass casts two shadows at most.")
          }
        }
        if b.folder("gl.folder.merge", "Merging", open: openFolders.contains("merge")) {
          b.slider("gl.merge", "Merge distance", value: Double(style.merge), range: 0...40, step: 0.5) {
            String(format: "%.1f pt", $0)
          }
        }

        if b.folder("gl.folder.canvas", "Canvas", open: openFolders.contains("canvas")) {
          for item in items {
            b.segmented("gl.show.\(item.id)", item.name, options: ["Off", "On"], selected: item.isShown ? 1 : 0)
          }
          b.buttons([(id: "gl.arrange", label: "Put back", style: .plain)])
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
            drawField(copyField, in: b.reserve("gl.copyText", height: 96), clip: clip, multiline: true)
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

        b.space(4)
      }
      rows = b.hits
      drawn = b.controls
      return b.y - start + 6
    }
    help.draw(ctx, panel: rect, controls: drawn, pointer: pointer, pressed: panelControls!.isDragging)

    return rows
  }

  /// A text field in the panel. Drawn inside the panel's scroll area, so presses reach it.
  private func drawField(_ field: FieldControl, in frame: CGRect, clip: CGRect, multiline: Bool) {
    guard frame.intersects(clip) else {
      if field === copyField { editsCopy = false } else { editsName = false }
      return
    }
    let style = TextEditorStyle {
      $0.font = .systemRegular
      $0.fontSizePt = 12
    }
    field.draw(frame: frame, style: style, clip: clip, multiline: multiline)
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

  /// A canvas point in the components' own space, if it's on the canvas.
  private func canvasPoint(_ point: CGPoint?) -> CGPoint? {
    point.flatMap { lastStage.contains($0) ? zoom?.content($0) ?? $0 : nil }
  }

  private var shown: [GlassCanvasItem] { items.filter(\.isShown) }

  func pointerMoved(to point: CGPoint?) -> Bool {
    let before = pointer
    pointer = point
    for item in shown { item.story.pointerMoved(to: canvasPoint(point)) }
    return before != point
  }

  /// Option held: takes hold of the component under the pointer. Returns whether there is one.
  func beginMove(at point: CGPoint) -> Bool {
    guard let p = canvasPoint(point), let item = shown.last(where: { $0.bounds(in: lastStage).contains(p) })
    else { return false }
    let bounds = item.bounds(in: lastStage)
    moving = (item, CGSize(width: p.x - bounds.midX, height: p.y - bounds.midY))
    return true
  }

  /// Returns whether the press landed on the story.
  func pointerDown(at point: CGPoint, in area: CGRect) -> Bool {
    pointer = point
    if let p = canvasPoint(point) {
      holdsCanvas = true
      for item in shown { item.story.press(at: p) }
      if zoom?.isZoomed == true, !shown.contains(where: { $0.bounds(in: lastStage).contains(p) }) { panning = point }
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
    let p = zoom?.content(point) ?? point
    if let (item, grab) = moving {
      let s = lastStage
      // The centre stays on the canvas, so a component can't be lost off its edge.
      item.center = CGPoint(x: (min(max(p.x - grab.width, s.minX), s.maxX) - s.minX).rounded(),
                            y: (min(max(p.y - grab.height, s.minY), s.maxY) - s.minY).rounded())
    } else if holdsCanvas {
      for item in shown { item.story.dragged(to: p) }
    }
  }

  func pointerUp(at point: CGPoint) {
    if holdsCanvas { for item in shown { item.story.released() } }
    holdsCanvas = false
    moving = nil
    panning = nil
  }

  /// A key for the components. Returns whether one used it.
  func key(_ event: KeyEvent) -> Bool {
    // While one is being typed into, the others' shortcuts stay out of it.
    let listening = ui.activeEditor == nil ? shown : shown.filter { $0.story is SearchFieldStory }
    return listening.contains { $0.story.key(event) }
  }

  func advance(dtMs: Double) -> Bool {
    shown.reduce(false) { $1.story.advance(dtMs: dtMs) || $0 }
  }

  func tokensChanged() { items.forEach { $0.story.tokensChanged() } }
  func leave() {
    endEditingText()
    items.forEach { $0.story.leave() }
  }

  // MARK: Text

  func endEditingText() {
    editsCopy = false
    editsName = false
  }

  // MARK: Controls

  /// A slider dragged or typed into.
  func setSlider(_ id: String, to v: Double) {
    let target = preset.id
    status = nil
    if let knob = MaterialStage.knobs[id] {
      library.update(target) { $0.material[keyPath: knob.row][knob.lane] = Float(v) }
      return
    }
    if id.hasPrefix("gl.shadow.") {
      let parts = id.split(separator: ".")
      guard parts.count == 4, let i = Int(parts[2]), let knob = ShadowKnob.all.first(where: { $0.key == parts[3] })
      else { return }
      library.update(target) {
        guard $0.shadows.indices.contains(i) else { return }
        $0.shadows[i][keyPath: knob.path] = Float(v)
      }
      return
    }
    switch id {
    case "gl.merge": library.update(target) { $0.merge = Float(v) }
    case "gl.frostMacro": library.update(target) { $0.material.setFrost(Float(v)) }
    case "gl.lightAngle":
      let rad = v * .pi / 180
      library.update(target) {
        $0.material.bevelAxis.x = Float(sin(rad))
        $0.material.bevelAxis.y = Float(-cos(rad))
      }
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

  func choose(_ i: Int, of id: String) {
    if id.hasPrefix("gl.show.") {
      items.first { "gl.show.\($0.id)" == id }?.isShown = i == 1
      return
    }
    switch id {
    case "gl.fringes":
      library.update(preset.id) { $0.material.dispersionStyle = GlassMaterial.DispersionStyle(rawValue: i) ?? .spectrum }
      status = nil
    case "gl.base": backdrop.base = LabBackdrop.Base(rawValue: i) ?? .solid
    case "gl.axis": backdrop.axis = i
    case "gl.text": backdrop.showsText = i == 1
    case "gl.reduceTransparency": settings.reduceTransparency = i == 1
    case "gl.weight": backdrop.textWeight = i
    default: break
    }
  }

  func press(_ id: String) {
    if id.hasPrefix("gl.folder.") {
      openFolders.formSymmetricDifference([String(id.dropFirst("gl.folder.".count))])
      return
    }
    if id.hasPrefix("gl.select.") {
      editsName = false
      editing = String(id.dropFirst("gl.select.".count))
      return
    }
    if id.hasPrefix("gl.removeShadow."), let i = Int(id.dropFirst("gl.removeShadow.".count)) {
      library.update(preset.id) { if $0.shadows.indices.contains(i) { $0.shadows.remove(at: i) } }
      status = nil
      return
    }
    switch id {
    case "gl.addShadow":
      library.update(preset.id) {
        if $0.shadows.count < GlassStyle.maxShadows { $0.shadows.append(GlassShadow(y: 8, blur: 24, opacity: 0.12)) }
      }
      status = nil
    case "gl.new":
      if let new = library.duplicate(preset.id) {
        editing = new
        status = "Assign it in a component's Glass folder."
      }
    case "gl.delete":
      editsName = false
      library.delete(preset.id)
      editing = GlassPreset.house.id
      status = nil
    case "gl.arrange":
      for item in items {
        item.center = item.home
        item.isPlaced = false
      }
    case "gl.image.choose":
      chooseImage? { [weak self] url in self?.pendingImage = url }
    case "gl.image.clear":
      backdrop.image = nil
      backdrop.imageName = nil
    case "gl.resetPreset":
      library.reset(preset.id)
      status = nil
    case "gl.save":
      do {
        try library.save()
        status = "Saved to glass-presets.json"
      } catch {
        status = "Couldn't save: \(error.localizedDescription)"
      }
    case "gl.copy":
      if let data = try? library.encoded(), let json = String(data: data, encoding: .utf8) {
        copy?(json)
        status = "Copied the presets as JSON."
      }
    case "gl.reset":
      for preset in GlassPreset.builtIns { library.reset(preset.id) }
      status = nil
    default:
      break
    }
  }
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
