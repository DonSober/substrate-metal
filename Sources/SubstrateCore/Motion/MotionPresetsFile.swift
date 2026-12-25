import Foundation
import ZeroKitMotion

/// Where Substrate keeps its tuned transitions: `Resources/motion-presets.json`.
extension MotionLibrary {
  /// The checked-in file, when running from the source tree; Save writes here.
  static let sourceURL: URL = PresetFile.url(checkedIn: URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/motion-presets.json"))

  /// The copy bundled with the build, for runs away from the source tree.
  static var bundledURL: URL? { Bundle.module.url(forResource: "motion-presets", withExtension: "json") }

  /// Loads the source tree's file if it's there, else the bundled one. Replaces every override.
  func loadDefaultFile() {
    let url = FileManager.default.fileExists(atPath: Self.sourceURL.path) ? Self.sourceURL : Self.bundledURL
    guard let url, let data = try? Data(contentsOf: url) else { return }
    try? load(data)
  }
}
