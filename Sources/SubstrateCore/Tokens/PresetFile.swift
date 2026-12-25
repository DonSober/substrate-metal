import Foundation

/// Where the playground's saved values are read from and written to.
public enum PresetFile {
  /// The checked-in file, or the one of that name in the folder `SUBSTRATE_PRESETS` names: a check
  /// can then load fixed values and press Save without touching the real ones. A file missing from
  /// that folder falls back to the build's bundled copy.
  public static func url(checkedIn: URL) -> URL {
    guard let folder = ProcessInfo.processInfo.environment["SUBSTRATE_PRESETS"], !folder.isEmpty else { return checkedIn }
    return URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(checkedIn.lastPathComponent)
  }
}
