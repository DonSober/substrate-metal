// swift-tools-version: 6.0
import PackageDescription

// Substrate, rebuilt on Metal. The whole surface is one ZeroKit canvas (ZeroKitCore draws it,
// ZeroKitMac hosts it). ZeroKit is MIT; it is pinned to a commit so the look can't drift under us.
let package = Package(
  name: "Substrate",
  platforms: [.macOS(.v14)],
  dependencies: [
    .package(url: "https://github.com/OskarGroth/ZeroKit.git", revision: "899a888209b6b6df86fd5c227afd680d04ea5e5f")
  ],
  targets: [
    .executableTarget(
      name: "Substrate",
      dependencies: [
        .product(name: "ZeroKitCore", package: "ZeroKit"),
        .product(name: "ZeroKitMac", package: "ZeroKit"),
      ],
      path: "Sources/Substrate",
      swiftSettings: [.swiftLanguageMode(.v5)]
    )
  ]
)
