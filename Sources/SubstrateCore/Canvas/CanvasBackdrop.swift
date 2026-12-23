import CoreGraphics
import Foundation
import ImageIO
import MetalKit
import ZeroKitCore

/// An OKLCH colour the backdrop controls edit.
struct LabColor: Equatable, Codable {
  var l: Double
  var c: Double
  var h: Double
  var rgba: SIMD4<Float> { DisplayColor.oklch(l, c, h) }
}

/// What sits behind the glass: a solid colour or a gradient, then an image, then text, in that
/// order, all on the base layer the glass samples.
struct CanvasBackdrop {
  enum Base: Int { case solid, gradient }
  var base: Base = .gradient
  var color = LabColor(l: 0.80, c: 0.13, h: 250)
  var color2 = LabColor(l: 0.90, c: 0.10, h: 40)
  /// `addRect`'s gradient axis: 0 down, 1 across, 2 diagonal.
  var axis = 2

  var showsText = true
  var text = TextEditorState(text: CanvasBackdrop.sampleCopy)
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

  nonisolated static let sampleCopy = """
    Liquid Glass bends what sits behind it. Fine type, thin strokes and hard edges show how far the \
    refraction reaches and how much the frost softens.

    INV-2041 · Northwind Studio · $12,480.00 · Due Jan 15
    """

  // MARK: Drawing

  func draw(_ ctx: RenderContext, in stage: CGRect) {
    let b = self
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
    let size = CGFloat(textSize)
    let role = Self.weights[textWeight].role
    let lineHeight = (size * CGFloat(textLineHeight)).rounded()
    let color = ink.rgba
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

  // MARK: Settings

  /// The rows of the Backdrop toggle's settings, ids under `bd.`. `field` draws the text's editor.
  @MainActor
  func rows(_ b: DialBuilder, field: (CGRect) -> Void) {
    b.segmented("bd.base", "Fill", options: ["Solid", "Gradient"], selected: base.rawValue)
    colorSliders(b, "bd.c1", color, label: base == .gradient ? "From" : "Colour")
    if base == .gradient {
      colorSliders(b, "bd.c2", color2, label: "To")
      b.segmented("bd.axis", "Direction", options: ["Down", "Across", "Diagonal"], selected: axis)
    }
    b.caption("Text")
    b.segmented("bd.text", "Show", options: ["Off", "On"], selected: showsText ? 1 : 0)
    if showsText {
      field(b.reserve("bd.copyText", height: 96))
      b.slider("bd.textSize", "Size", value: textSize, range: 8...120, step: 1) { "\(Int($0)) pt" }
      b.segmented("bd.weight", nil, options: Self.weights.map(\.label), selected: textWeight)
      b.slider("bd.leading", "Line height", value: textLineHeight, range: 0.9...2.5, step: 0.05) {
        String(format: "%.2f", $0)
      }
      colorSliders(b, "bd.ink", ink, label: "Ink")
    }
    b.caption("Image")
    b.buttons([(id: "bd.image.choose", label: image == nil ? "Choose image…" : "Replace…", style: .plain),
               (id: "bd.image.clear", label: "Clear", style: .plain)])
    if let imageName { b.note(imageName) }
    if image != nil {
      b.slider("bd.imgScale", "Scale", value: imageScale, range: 0.2...4, step: 0.05) { String(format: "%.2f×", $0) }
      b.slider("bd.imgX", "Offset x", value: imageX, range: -1...1, step: 0.01) { String(format: "%.2f", $0) }
      b.slider("bd.imgY", "Offset y", value: imageY, range: -1...1, step: 0.01) { String(format: "%.2f", $0) }
      b.slider("bd.imgOpacity", "Opacity", value: imageOpacity, range: 0...1, step: 0.01) { String(format: "%.2f", $0) }
    }
  }

  @MainActor
  private func colorSliders(_ b: DialBuilder, _ id: String, _ c: LabColor, label: String) {
    b.slider("\(id).l", "\(label) lightness", value: c.l, range: 0...1, step: 0.01) { String(format: "%.2f", $0) }
    b.slider("\(id).c", "\(label) chroma", value: c.c, range: 0...0.37, step: 0.005) { String(format: "%.3f", $0) }
    b.slider("\(id).h", "\(label) hue", value: c.h, range: 0...360, step: 1) { "\(Int($0))°" }
  }

  mutating func set(_ id: String, to v: Double) {
    switch id {
    case "bd.textSize": textSize = v
    case "bd.leading": textLineHeight = v
    case "bd.imgScale": imageScale = v
    case "bd.imgX": imageX = v
    case "bd.imgY": imageY = v
    case "bd.imgOpacity": imageOpacity = v
    default:
      for (prefix, path) in [("bd.c1", \CanvasBackdrop.color), ("bd.c2", \.color2), ("bd.ink", \.ink)] {
        guard id.hasPrefix(prefix + ".") else { continue }
        switch id.dropFirst(prefix.count + 1) {
        case "l": self[keyPath: path].l = v
        case "c": self[keyPath: path].c = v
        case "h": self[keyPath: path].h = v
        default: break
        }
      }
    }
  }

  mutating func choose(_ i: Int, of id: String) {
    switch id {
    case "bd.base": base = Base(rawValue: i) ?? .solid
    case "bd.axis": axis = i
    case "bd.text": showsText = i == 1
    case "bd.weight": textWeight = i
    default: break
    }
  }

  // MARK: Image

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
}

/// What lies under a component that floats over the page: glass needs something to bend.
enum StoryBackdrop: Int {
  case canvas, invoices

  static func control(_ value: StoryBackdrop) -> StoryControl {
    .choice("behind", "Behind", ["Canvas", "Invoices"], value.rawValue,
            help: "What's under the glass: the empty canvas, or a table of invoices.")
  }

  @MainActor
  func draw(_ ctx: RenderContext, _ stage: CGRect, _ env: StoryEnvironment) {
    guard self == .invoices else { return }
    _ = env.drawRows(ctx, stage, DocRowStoryState(docs: Array(env.docs.prefix(6)), selected: [], selecting: false, hovered: nil), nil)
  }
}
