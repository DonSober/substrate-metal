// swift-tools-version: 6.0
import PackageDescription

// Substrate, rebuilt on Metal.
//
//   SubstrateMotion  Motion's solvers, ported exactly. No dependencies.
//   SubstrateCore    The page: state, input map, layout, motion, drawing. Platform-neutral
//                    (ZeroKitCore only), so an iOS host can reuse all of it.
//   Substrate        The macOS app: launch options, window, and the ZeroKit controller adapter.
//
// ZeroKit (MIT, commit 899a888) is vendored under Vendor/ZeroKit so milestone 1 can change it;
// see Vendor/ZeroKit/CHANGES.md. It and the app target build in Swift 5 mode because ZeroKit's
// controller protocol predates strict concurrency.
let package = Package(
  name: "Substrate",
  platforms: [.macOS(.v14)],
  targets: [
    .target(
      name: "ZeroKitCore",
      path: "Vendor/ZeroKit/ZeroKitCore",
      swiftSettings: [.swiftLanguageMode(.v5)],
      linkerSettings: [
        .linkedFramework("Metal"), .linkedFramework("QuartzCore"), .linkedFramework("CoreText"),
        .linkedFramework("CoreGraphics"), .linkedFramework("ImageIO"), .linkedFramework("CoreVideo"),
        .linkedFramework("AVFoundation"), .linkedFramework("IOSurface"),
      ]
    ),
    .target(
      name: "ZeroKitMac",
      dependencies: ["ZeroKitCore"],
      path: "Vendor/ZeroKit/ZeroKitMac",
      swiftSettings: [.swiftLanguageMode(.v5)],
      linkerSettings: [
        .linkedFramework("AppKit"), .linkedFramework("Metal"), .linkedFramework("QuartzCore"),
        .linkedFramework("SwiftUI"),
      ]
    ),
    .target(name: "SubstrateMotion", path: "Sources/SubstrateMotion"),
    .target(
      name: "SubstrateCore",
      dependencies: ["ZeroKitCore", "SubstrateMotion"],
      path: "Sources/SubstrateCore",
      resources: [.copy("Resources/seed.json"), .copy("Resources/avatars.json")]
    ),
    .executableTarget(
      name: "Substrate",
      dependencies: ["SubstrateCore", "ZeroKitCore", "ZeroKitMac"],
      path: "Sources/Substrate",
      resources: [.copy("Resources/Fonts"), .copy("Resources/Icons")],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .testTarget(
      name: "SubstrateMotionTests",
      dependencies: ["SubstrateMotion"],
      path: "Tests/SubstrateMotionTests",
      resources: [.copy("Fixtures")]
    ),
    .testTarget(
      name: "SubstrateCoreTests",
      dependencies: ["SubstrateCore", "ZeroKitCore"],
      path: "Tests/SubstrateCoreTests"
    ),
  ]
)
