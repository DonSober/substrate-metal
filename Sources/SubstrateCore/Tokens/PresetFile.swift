import Foundation

/// Where the playground's saved values are read from and written to.
public enum PresetFile {
  /// The environment variable that names the folder to use in place of the source tree's.
  static let variable = "SUBSTRATE_PRESETS"

  /// The folder the saved files are in, found once, as the app starts. Save writes there.
  ///
  /// It's the folder `SUBSTRATE_PRESETS` names: a check can then load fixed values and press Save without touching
  /// the real ones. That folder has to exist: see `namedFolderProblem`. A file missing from it falls back to
  /// the build's bundled copy. Without the variable it's `Sources/SubstrateCore/Resources` in the source tree the
  /// running build is in. A build whose products are outside its tree, like one run from Xcode, uses the tree it was
  /// compiled from, if that's still there. With neither there's no folder: the build reads the bundled copies, and
  /// Save refuses (`NoFolder`).
  public static let folder: URL? = {
    guard let named = ProcessInfo.processInfo.environment[variable], !named.isEmpty else {
      return sourceTree(over: Bundle.module.bundleURL) ?? sourceTree(over: URL(fileURLWithPath: #filePath))
    }
    // An app asks `namedFolderProblem` first and exits. This stops a host that didn't ask.
    if let problem = namedFolderProblem { fatalError(problem) }
    return URL(fileURLWithPath: named, isDirectory: true)
  }()

  /// What's wrong with the folder `SUBSTRATE_PRESETS` names, in one line that says what to do, or nil. An empty value
  /// is the same as none. An app asks this as it starts, before anything reads `folder`, and exits with the line.
  public static var namedFolderProblem: String? {
    guard let named = ProcessInfo.processInfo.environment[variable], !named.isEmpty else { return nil }
    let folder = URL(fileURLWithPath: named, isDirectory: true)
    return isFolder(folder) ? nil : "\(variable) names \(folder.path), which isn't a folder. Make it, or unset \(variable)."
  }

  /// The file called `name` in `folder`. With no folder it's the copy bundled with the build, which Save never writes.
  public static func url(_ name: String) -> URL {
    (folder ?? Bundle.module.resourceURL ?? Bundle.module.bundleURL).appendingPathComponent(name)
  }

  /// The saved files' folder in the first folder over `start` that is the package: it holds `Package.swift` and that
  /// folder. The build's own bundle is where to start, since under `swift test` the executable is Xcode's.
  private static func sourceTree(over start: URL) -> URL? {
    var folder = start.standardizedFileURL
    while folder.pathComponents.count > 1 {
      folder.deleteLastPathComponent()
      let resources = folder.appendingPathComponent("Sources/SubstrateCore/Resources", isDirectory: true)
      if FileManager.default.fileExists(atPath: folder.appendingPathComponent("Package.swift").path), isFolder(resources) { return resources }
    }
    return nil
  }

  private static func isFolder(_ url: URL) -> Bool {
    var isFolder: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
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

  /// Why Save can't write when there's no `folder`.
  struct NoFolder: Error, CustomStringConvertible {
    var description: String {
      "This build isn't in a source tree, and the one it was made from is gone, so Save has nowhere to write. "
        + "It's on the values it was built with. Run a build from inside the tree, or name a folder with \(PresetFile.variable)."
    }
  }
}
