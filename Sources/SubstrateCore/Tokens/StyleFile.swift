import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle

/// Where what's been changed in named styles is kept: `Resources/styles.json`.
enum StyleFile {
  static let url = PresetFile.url(checkedIn: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/styles.json"))

  /// The checked-in file, else the one built in. A property or a token that's gone since is left out, and given back.
  /// Throws if the file is there and can't be read: nothing is replaced then.
  @MainActor @discardableResult static func load() throws -> [String] {
    let found = FileManager.default.fileExists(atPath: url.path) ? url : Bundle.module.url(forResource: "styles", withExtension: "json")
    guard let found else { return [] }
    return try load(Data(contentsOf: found))
  }

  /// Returns what it couldn't use.
  @MainActor static func load(_ data: Data) throws -> [String] {
    try StyleLibrary.shared.load(data, tokens: .init(sizes: AppTokens.saved, colors: AppTokens.Palette.all.hues, texts: AppTokens.Text.all + KitTokens.texts))
  }
}
