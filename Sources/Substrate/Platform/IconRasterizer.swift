import AppKit
import SubstrateCore
import ZeroKitCore
import ZeroKitMac

/// Rasterizes the bundled web icons for ZeroKit's symbol path, and passes every other name to
/// the SF Symbols rasterizer. Icons are drawn black; ZeroKit keeps their alpha and tints it.
enum IconRasterizer {
  static let rasterizer: SymbolRasterizer = { name, pointSize, role, scale in
    guard name.hasPrefix(Icon.symbolPrefix) else {
      return MacSymbolRasterizer.rasterizer(name, pointSize, role, scale)
    }
    var file = String(name.dropFirst(Icon.symbolPrefix.count))
    let turned = file.hasSuffix(Icon.turnedSuffix)
    if turned { file.removeLast(Icon.turnedSuffix.count) }
    guard let image = source(file) else { return nil }
    return render(image, longestSide: pointSize, scale: scale, turned: turned)
  }

  private static let cache = NSCache<NSString, NSImage>()

  private static func source(_ file: String) -> NSImage? {
    if let image = cache.object(forKey: file as NSString) { return image }
    guard let url = Bundle.module.url(forResource: file, withExtension: "svg", subdirectory: "Icons"),
          let text = try? String(contentsOf: url, encoding: .utf8),
          let image = NSImage(data: Data(text.replacingOccurrences(of: "currentColor", with: "#000").utf8))
    else { return nil }
    cache.setObject(image, forKey: file as NSString)
    return image
  }

  private static func render(_ image: NSImage, longestSide: CGFloat, scale: CGFloat, turned: Bool) -> CGImage? {
    let natural = image.size
    guard natural.width > 0, natural.height > 0 else { return nil }
    let fit = longestSide / max(natural.width, natural.height)
    let size = CGSize(width: natural.width * fit, height: natural.height * fit)
    let width = max(1, Int((size.width * scale).rounded(.up)))
    let height = max(1, Int((size.height * scale).rounded(.up)))
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.scaleBy(x: scale, y: scale)
    if turned {
      context.translateBy(x: size.width, y: size.height)
      context.rotate(by: .pi)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    image.draw(in: CGRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()
  }
}
