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

  /// The saved files that couldn't be read when the app started, by name, with why. The app runs on its built-in values
  /// for one, so Save refuses to write it: that would replace what the file holds with those.
  @MainActor public private(set) static var unread: [String: String] = [:]

  /// Runs the load of the file called `name`. If it fails, the file is kept from Save and the error is given back.
  @MainActor @discardableResult
  static func read(_ name: String, _ load: () throws -> Void) -> (any Error)? {
    do {
      try load()
      unread[name] = nil
      return nil
    } catch {
      unread[name] = error.localizedDescription
      return error
    }
  }

  /// Why Save can't write a file that `read` couldn't load.
  struct Unread: Error, CustomStringConvertible {
    let names: [String]
    var description: String {
      "\(names.joined(separator: " and ")) couldn't be read when the app started, so saving would replace "
        + "\(names.count == 1 ? "it" : "them") with built-in values. Fix \(names.count == 1 ? "the file" : "the files") and open the app again."
    }
  }
}
