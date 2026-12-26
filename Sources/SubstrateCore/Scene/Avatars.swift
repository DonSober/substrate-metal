import CoreGraphics
import CoreImage
import Foundation
import Metal
import MetalKit

/// Clients' avatars, painted as hashvatar's `renderGradient` paints them on the web
/// (`client-avatar.tsx`): a base colour and six blurred blobs over it, each blended its own way,
/// cut to a circle. The palettes and seeds come from the web (`Resources/avatars.json`). Each is
/// painted once per size and scale and kept as a texture.
@MainActor
final class Avatars {
  private struct Entry: Decodable, Sendable {
    let colors: [[Double]]
    let seeds: [Double]
  }

  private let entries: [String: Entry]
  private var textures: [String: MTLTexture] = [:]
  private var missing: Set<String> = []
  /// A `prewarm` is painting in the background.
  private var warming = false
  private let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

  init() {
    guard let url = Bundle.module.url(forResource: "avatars", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let entries = try? JSONDecoder().decode([String: Entry].self, from: data)
    else {
      assertionFailure("avatars.json is missing or malformed")
      entries = [:]
      return
    }
    self.entries = entries
  }

  private static func key(_ clientId: String, _ size: CGFloat, _ scale: CGFloat) -> String {
    "\(clientId):\(size):\(scale)"
  }

  /// `clientId`'s avatar at `size` points and `scale` pixels per point.
  func texture(_ clientId: String, size: CGFloat, scale: CGFloat, device: MTLDevice) -> MTLTexture? {
    let key = Self.key(clientId, size, scale)
    if let texture = textures[key] { return texture }
    guard !missing.contains(key) else { return nil }
    guard let entry = entries[clientId], let image = Self.paint(entry, size: size, scale: scale, ci: ci),
          let texture = try? MTKTextureLoader(device: device).newTexture(
            cgImage: image, options: [.SRGB: false, .textureUsage: MTLTextureUsage.shaderRead.rawValue])
    else {
      missing.insert(key)
      return nil
    }
    textures[key] = texture
    return texture
  }

  /// Paints the avatars of `clientIds` at `size` and `scale` on a background task, so a row
  /// scrolling into view never waits on Core Image (six blurs and an upload each, a few ms).
  func prewarm(_ clientIds: Set<String>, size: CGFloat, scale: CGFloat, device: MTLDevice) {
    guard !warming else { return }
    let todo = clientIds.compactMap { id -> (key: String, entry: Entry)? in
      let key = Self.key(id, size, scale)
      guard textures[key] == nil, !missing.contains(key), let entry = entries[id] else { return nil }
      return (key, entry)
    }
    guard !todo.isEmpty else { return }
    warming = true
    let ci = self.ci
    Task.detached(priority: .utility) { [weak self] in
      let loader = MTKTextureLoader(device: device)
      var made: [(String, MTLTexture)] = []
      for (key, entry) in todo {
        guard let image = Self.paint(entry, size: size, scale: scale, ci: ci),
              let texture = try? await loader.newTexture(
                cgImage: image, options: [.SRGB: false, .textureUsage: MTLTextureUsage.shaderRead.rawValue])
        else { continue }
        made.append((key, texture))
      }
      let painted = made
      await MainActor.run {
        guard let self else { return }
        for (key, texture) in painted where self.textures[key] == nil { self.textures[key] = texture }
        self.warming = false
      }
    }
  }

  nonisolated private static let shapes: [[(Double, Double)]] = [
    [(0.85, 0.5), (0.75, 0.18), (0.38, 0.22), (0.18, 0.52), (0.38, 0.82), (0.72, 0.78)],
    [(0.22, 0.32), (0.78, 0.28), (0.82, 0.62), (0.5, 0.88), (0.18, 0.68), (0.28, 0.48)],
    [(0.5, 0.12), (0.88, 0.45), (0.72, 0.88), (0.28, 0.82), (0.12, 0.42), (0.35, 0.18)],
    [(0.62, 0.25), (0.9, 0.55), (0.65, 0.9), (0.25, 0.7), (0.1, 0.4), (0.35, 0.15)],
    [(0.15, 0.2), (0.55, 0.08), (0.92, 0.35), (0.78, 0.75), (0.4, 0.92), (0.2, 0.6)],
    [(0.45, 0.08), (0.82, 0.3), (0.7, 0.85), (0.3, 0.88), (0.08, 0.5), (0.25, 0.25)],
  ]
  nonisolated private static let blends: [(CGBlendMode, CGFloat)] = [
    (.normal, 0.9), (.overlay, 0.48), (.softLight, 0.7), (.normal, 0.78), (.overlay, 0.4), (.softLight, 0.6),
  ]

  nonisolated private static func color(_ c: [Double]) -> CGColor {
    // Rounded to 8 bits, as the web's hex strings are.
    guard c.count >= 3 else { return CGColor(gray: 0, alpha: 1) }
    return CGColor(srgbRed: (c[0] * 255).rounded() / 255, green: (c[1] * 255).rounded() / 255,
            blue: (c[2] * 255).rounded() / 255, alpha: 1)
  }

  nonisolated private static func bitmap(_ width: Int, _ height: Int) -> CGContext? {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  }

  nonisolated private static func paint(_ entry: Entry, size: CGFloat, scale: CGFloat, ci: CIContext) -> CGImage? {
    guard entry.colors.count >= 4, entry.seeds.count >= 24 else { return nil }
    let pixels = Int((size * scale).rounded())
    let blur = max(2, (size * 0.21).rounded())
    let pad = (blur * 1.9).rounded(.up)
    let w = size + 2 * pad
    guard let main = Self.bitmap(pixels, pixels) else { return nil }
    main.scaleBy(x: scale, y: scale)
    main.addEllipse(in: CGRect(x: 0, y: 0, width: size, height: size))
    main.clip()
    main.setFillColor(Self.color(entry.colors[0]))
    main.fill(CGRect(x: 0, y: 0, width: size, height: size))
    for i in 0..<6 {
      let s = Array(entry.seeds[(i * 4)..<(i * 4 + 4)])
      let tx = (s[0] - 0.5) * size * 0.35
      let ty = (s[1] - 0.5) * size * 0.35
      let rotate = (s[2] - 0.5) * .pi * 1.2
      let shapeScale = 0.85 + s[3] * 0.5
      guard let off = Self.bitmap(Int((w * scale).rounded()), Int((w * scale).rounded())) else { continue }
      // y runs down, as on the canvas, so the image comes out the canvas's way up.
      off.translateBy(x: 0, y: w * scale)
      off.scaleBy(x: scale, y: -scale)
      off.translateBy(x: pad + size / 2 + tx, y: pad + size / 2 + ty)
      off.rotate(by: rotate)
      off.scaleBy(x: shapeScale, y: shapeScale)
      off.translateBy(x: -size / 2, y: -size / 2)
      let shape = Self.shapes[i]
      off.move(to: CGPoint(x: shape[0].0 * size, y: shape[0].1 * size))
      for p in shape.dropFirst() { off.addLine(to: CGPoint(x: p.0 * size, y: p.1 * size)) }
      off.closePath()
      off.setFillColor(Self.color(entry.colors[1 + i % 3]))
      off.fillPath()
      guard let shapeImage = off.makeImage() else { continue }
      let input = CIImage(cgImage: shapeImage)
      let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: blur * scale).cropped(to: input.extent)
      guard let layer = ci.createCGImage(blurred, from: input.extent) else { continue }
      main.saveGState()
      main.setBlendMode(Self.blends[i].0)
      main.setAlpha(Self.blends[i].1)
      main.draw(layer, in: CGRect(x: -pad, y: -pad, width: w, height: w))
      main.restoreGState()
    }
    return main.makeImage()
  }
}
