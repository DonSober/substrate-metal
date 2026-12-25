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
  var textSize: Double = 28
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

  /// The backdrop's copy, in the middle of `box`, wrapped word by word; blank lines kept.
  private func drawCopy(_ ctx: RenderContext, _ text: String, in box: CGRect) {
    let size = CGFloat(textSize)
    let role = Self.weights[textWeight].role
    let lineHeight = (size * CGFloat(textLineHeight)).rounded()
    let color = ink.rgba
    var lines: [String] = []
    for paragraph in text.components(separatedBy: "\n") {
      var line = ""
      func flush() {
        lines.append(line)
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
    var y = max(box.minY, (box.midY - lineHeight * CGFloat(lines.count) / 2).rounded())
    for line in lines where y + lineHeight <= box.maxY + 8 {
      _ = ctx.drawText(line, xPt: Float(box.minX), yPt: Float(y), role: role, sizePt: size, color: color, clipPt: box, layer: .baseChrome)
      y += lineHeight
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
