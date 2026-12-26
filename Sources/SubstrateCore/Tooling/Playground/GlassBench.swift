import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUIAdapter

/// Where a glass preset is judged: a piece of it, or a component that wears it, over a backdrop you can change. Drag the piece
/// to see it bend what it passes over.
@MainActor
final class GlassBench {
  enum Piece: String, CaseIterable {
    case panel, pill, buttons
    var name: String { rawValue.capitalized }
  }

  var backdrop = CanvasBackdrop()
  /// A plain piece, or the id of the `CatalogItem` that wears it.
  var subject = Piece.panel.rawValue
  var piece: Piece? { Piece(rawValue: subject) }
  var size = CGSize(width: 300, height: 190)
  var corner = 28.0
  /// How far apart the buttons are: near enough, they run together.
  var apart = 8.0
  /// As with Reduce Transparency on.
  var isSolid = false
  /// How far it's been dragged from the middle.
  private(set) var offset = CGSize.zero
  private var grab: CGPoint?

  /// Opens a file chooser and calls back with the image's URL. Set by the platform layer.
  var chooseImage: ((@escaping (URL) -> Void) -> Void)?
  private var chosen: URL?
  /// Why the last image didn't open.
  private(set) var problem: String?

  func pickImage() { chooseImage? { [weak self] in self?.chosen = $0 } }

  func clearImage() { (backdrop.image, backdrop.imageName) = (nil, nil) }

  /// The box a plain piece fills.
  private func faces(_ piece: Piece, in stage: CGRect) -> [CGRect] {
    let center = CGPoint(x: stage.midX + offset.width, y: stage.midY + offset.height)
    func box(_ width: CGFloat, _ height: CGFloat, x: CGFloat = 0) -> CGRect {
      CGRect(x: (center.x + x - width / 2).rounded(), y: (center.y - height / 2).rounded(), width: width, height: height)
    }
    switch piece {
    case .panel: return [box(size.width, size.height)]
    case .pill: return [box(150, 40)]
    case .buttons: return (-1...1).map { box(48, 48, x: CGFloat($0) * (48 + CGFloat(apart))) }
    }
  }

  /// Where a component goes: its stage, moved as far as it's been dragged.
  func stage(in stage: CGRect) -> CGRect { stage.offsetBy(dx: offset.width, dy: offset.height) }

  func drawBackdrop(_ ctx: RenderContext, in stage: CGRect) {
    if let url = chosen {
      chosen = nil
      if let image = CanvasBackdrop.texture(from: url, device: ctx.atlas.device) {
        (backdrop.image, backdrop.imageName, problem) = (image, url.lastPathComponent, nil)
      } else {
        problem = "Couldn't read \(url.lastPathComponent)"
      }
    }
    backdrop.draw(ctx, in: stage)
  }

  func drawPiece(_ ctx: RenderContext, _ piece: Piece, _ preset: GlassPreset, in stage: CGRect) {
    let faces = faces(piece, in: stage), style = preset.style.resolved
    if piece == .panel {
      Chrome.glass(ctx, faces[0], radius: CGFloat(corner), style: style)
    } else {
      Surface.glassFaces(ctx, faces, style: style, colors: AppTokens.color(named:))
    }
  }

  // MARK: Dragging

  /// Takes hold of the piece, or with Option of whatever is there.
  func press(at point: CGPoint, in stage: CGRect, isOption: Bool) -> Bool {
    guard isOption || piece.map({ faces($0, in: stage).contains { $0.contains(point) } }) == true else { return false }
    grab = CGPoint(x: point.x - offset.width, y: point.y - offset.height)
    return true
  }

  func drag(to point: CGPoint, in stage: CGRect) -> Bool {
    guard let grab else { return false }
    offset = CGSize(width: max(-stage.width / 2, min(stage.width / 2, point.x - grab.x)), height: max(-stage.height / 2, min(stage.height / 2, point.y - grab.y)))
    return true
  }

  func release() -> Bool {
    defer { grab = nil }
    return grab != nil
  }

  func cursor(at point: CGPoint, in stage: CGRect) -> TimelineCursor? {
    if grab != nil { return .grabbing }
    return piece.map { faces($0, in: stage).contains { $0.contains(point) } } == true ? .grab : nil
  }

  func center() { offset = .zero }
}
