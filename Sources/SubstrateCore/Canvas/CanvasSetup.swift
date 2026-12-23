import CoreGraphics
import Foundation
import SubstrateMotion

/// A named set of toggles, positions and backdrop: the fast way back to a comparison.
struct CanvasSetup: Codable, Equatable {
  var name: String
  var toggles: [String]
  /// The pieces away from where they start, by id: their centre as fractions of the canvas, x then y.
  var positions: [String: [Double]]?
  /// Nil is the backdrop as it starts.
  var backdrop: BackdropLook?
  /// Made with Duplicate, so it can be deleted.
  var own: Bool?

  /// Whether both put the same things in the same places over the same backdrop.
  func matches(_ other: CanvasSetup) -> Bool {
    let a = positions ?? [:], b = other.positions ?? [:]
    return Set(toggles) == Set(other.toggles) && backdrop == other.backdrop && a.count == b.count
      && a.allSatisfy { id, at in b[id].map { zip(at, $0).allSatisfy { abs($0 - $1) < 0.01 } } ?? false }
  }
}

/// What a setup keeps of a backdrop. The image is left out: it is a file on this Mac.
struct BackdropLook: Codable, Equatable {
  var base: Int
  var color, color2, ink: LabColor
  var axis: Int
  var showsText: Bool
  var text: String
  var textSize: Double
  var textWeight: Int
  var textLineHeight: Double
  var imageScale, imageX, imageY, imageOpacity: Double

  init(_ b: CanvasBackdrop) {
    base = b.base.rawValue
    (color, color2, ink, axis) = (b.color, b.color2, b.ink, b.axis)
    (showsText, text) = (b.showsText, b.text.text)
    (textSize, textWeight, textLineHeight) = (b.textSize, b.textWeight, b.textLineHeight)
    (imageScale, imageX, imageY, imageOpacity) = (b.imageScale, b.imageX, b.imageY, b.imageOpacity)
  }

  /// Leaves the image that's loaded where it is.
  func apply(to b: inout CanvasBackdrop) {
    b.base = CanvasBackdrop.Base(rawValue: base) ?? .solid
    (b.color, b.color2, b.ink, b.axis) = (color, color2, ink, axis)
    b.showsText = showsText
    if b.text.text != text { b.text.setText(text) }
    b.textSize = textSize
    b.textWeight = CanvasBackdrop.weights.indices.contains(textWeight) ? textWeight : 0
    b.textLineHeight = textLineHeight
    (b.imageScale, b.imageX, b.imageY, b.imageOpacity) = (imageScale, imageX, imageY, imageOpacity)
  }
}

/// Every view's setups, in `playground-setups.json`. A change is written at once: a setup isn't a
/// design value, so it's in neither the list of changes nor undo.
@MainActor
final class SetupLibrary {
  static let shared = SetupLibrary(url: sourceURL, fallback: Bundle.module.url(forResource: "playground-setups",
                                                                                withExtension: "json"))

  static let sourceURL = PresetFile.url(checkedIn: URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/playground-setups.json"))

  private(set) var views: [String: [CanvasSetup]] = [:]
  /// What went wrong reading or writing the file.
  private(set) var failure: String?
  /// Bumped on every change.
  private(set) var revision = 0
  private let url: URL
  /// A file that is there but can't be read is never written over.
  private var isUnreadable = false

  init(url: URL, fallback: URL? = nil) {
    self.url = url
    let exists = FileManager.default.fileExists(atPath: url.path)
    guard let from = exists ? url : fallback else { return }
    do {
      views = try JSONDecoder().decode([String: [CanvasSetup]].self, from: Data(contentsOf: from))
    } catch {
      isUnreadable = true
      failure = "Couldn't read \(from.lastPathComponent)"
    }
  }

  func setups(for view: String) -> [CanvasSetup] { views[view] ?? [] }

  /// Keeps `setup` as one of your own, named after `base`. Returns its name.
  @discardableResult
  func duplicate(_ setup: CanvasSetup, named base: String?, in view: String) -> String {
    let taken = Set(setups(for: view).map(\.name))
    let stem = base.map { $0.hasSuffix(" copy") ? $0 : "\($0) copy" } ?? "My setup"
    var copy = setup
    copy.own = true
    copy.name = stem
    var n = 2
    while taken.contains(copy.name) {
      copy.name = "\(stem) \(n)"
      n += 1
    }
    views[view, default: []].append(copy)
    write()
    return copy.name
  }

  /// Deletes one of your own.
  func delete(_ name: String, in view: String) {
    views[view]?.removeAll { $0.name == name && $0.own == true }
    write()
  }

  private func write() {
    revision += 1
    guard !isUnreadable else { return }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    do {
      try encoder.encode(views).write(to: url, options: .atomic)
      failure = nil
    } catch {
      failure = "Couldn't save setups"
    }
  }
}

extension CanvasStage {
  /// The canvas as it is now, with `toggles` on.
  func setup(toggles: Set<String>) -> CanvasSetup {
    var positions: [String: [Double]] = [:]
    for item in items where item.isMoved {
      let size = item.isPlaced ? frame.size : CGSize(width: 1, height: 1)
      positions[item.id] = [item.center.x / max(1, size.width), item.center.y / max(1, size.height)]
        .map { (Double($0) * 1000).rounded() / 1000 }
    }
    let look = BackdropLook(backdrop)
    return CanvasSetup(name: "", toggles: toggles.sorted(), positions: positions.isEmpty ? nil : positions,
                       backdrop: look == BackdropLook(CanvasBackdrop()) ? nil : look)
  }

  /// Puts the pieces and the backdrop as `setup` has them. Its toggles are the strip's to take.
  func apply(_ setup: CanvasSetup) {
    for item in items {
      let at = setup.positions?[item.id]
      item.move(to: at?.count == 2 ? CGPoint(x: at![0], y: at![1]) : nil)
    }
    (setup.backdrop ?? BackdropLook(CanvasBackdrop())).apply(to: &backdrop)
  }
}
