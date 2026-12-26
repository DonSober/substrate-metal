/// A build without the tooling (`SUBSTRATE_NO_TOOLING`, in `Package.swift`). This file is built in place of the `Tooling`
/// folder, whose `Tooling.swift` says the same two things the other way.
extension Page {
  /// Whether this build has the playground, the design system's pages and the inspector.
  public nonisolated static let hasTooling = false

  static func makeTooling(_ site: ToolingSite) -> (any PageTooling)? { nil }
}
