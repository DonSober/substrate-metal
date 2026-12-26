// swift-tools-version: 6.0
import PackageDescription

// Substrate, rebuilt on Metal.
//
//   SubstrateCore    The page: state, input map, layout, motion, drawing. Platform-neutral
//                    (ZeroKitCore only), so an iOS host can reuse all of it. Its `Tooling` folder is the
//                    playground, the design system's pages and the inspector.
//   Substrate        The macOS app: launch options, window, and the ZeroKit controller adapter.
//
//   ZeroKitCore      The Metal renderer: compositor, shaders, glyph atlas, input helpers.
//   ZeroKitMac       The AppKit host: one canvas view, events, accessibility.
//
// ZeroKit (MIT, github.com/OskarGroth/ZeroKit at 899a888) is copied in and owned, as its author
// intends: change it whenever the app needs a primitive. docs/zerokit/CHANGES.md records how it
// differs from upstream. It and the app target build in Swift 5 mode because ZeroKit's controller
// protocol predates strict concurrency.
//
//   ZeroKitMotion     Motion's solvers, ported exactly, and named transitions that can be tuned. No dependencies.
//   ZeroKitUI         Interaction behaviors and primitives, ported from UI SDK (Apache 2.0). Plain
//                     Swift: no drawing, no AppKit, no Metal. docs/zerokit/UI.md
//   ZeroKitUIAdapter  Renders ZeroKitUI's parts through ZeroKitCore, on the page or on floors over it, feeds them
//                     input, and keeps controls by id.
//   ZeroKitStyle      Styling: tuned tokens, colours, text styles, how a control looks in each state,
//                     and trays of pills. An app names its own values. docs/zerokit/STYLE.md
//   ZeroKitComponents Panels that grow out of what opens them, and the ready-made kit, whose pieces an app can
//                     build its own controls from. docs/zerokit/KIT.md
//   ZeroKit           All of the above in one import, for other packages: the library product.
//   ZeroKitUIGallery  A developer harness for the two: a window, `--check` and `--snapshot`.
/// Swift 6 checks at run time that main-actor closures run on the main thread. Debug builds keep that; release builds don't need it.
let quickRelease: [SwiftSetting] = [.unsafeFlags(["-disable-dynamic-actor-isolation"], .when(configuration: .release))]
/// With SUBSTRATE_NO_TOOLING set the app is built without `Sources/SubstrateCore/Tooling`, and `NoTooling.swift` is built in its
/// place. `tools/check.sh` builds it that way as well, so nothing outside that folder can come to need what's in it.
let hasTooling = Context.environment["SUBSTRATE_NO_TOOLING"] == nil
let package = Package(
  name: "Substrate",
  platforms: [.macOS(.v14)],
  products: [.library(name: "ZeroKit", targets: ["ZeroKit"])],
  targets: [
    .target(
      name: "ZeroKitCore",
      path: "Sources/ZeroKitCore",
      swiftSettings: [.swiftLanguageMode(.v5)],
      linkerSettings: [
        .linkedFramework("Metal"), .linkedFramework("QuartzCore"), .linkedFramework("CoreText"),
        .linkedFramework("CoreGraphics"), .linkedFramework("ImageIO"), .linkedFramework("IOSurface"),
      ]
    ),
    .target(name: "ZeroKitUI", path: "Sources/ZeroKitUI", swiftSettings: quickRelease),
    .target(name: "ZeroKitUIAdapter", dependencies: ["ZeroKitUI", "ZeroKitCore"], path: "Sources/ZeroKitUIAdapter", swiftSettings: quickRelease),
    .target(
      name: "ZeroKitMac",
      dependencies: ["ZeroKitCore", "ZeroKitUI", "ZeroKitUIAdapter"],
      path: "Sources/ZeroKitMac",
      swiftSettings: [.swiftLanguageMode(.v5)],
      linkerSettings: [
        .linkedFramework("AppKit"), .linkedFramework("Metal"), .linkedFramework("QuartzCore"),
      ]
    ),
    .target(name: "ZeroKitStyle", dependencies: ["ZeroKitCore", "ZeroKitUI", "ZeroKitUIAdapter"], path: "Sources/ZeroKitStyle", swiftSettings: quickRelease),
    .target(
      name: "ZeroKitComponents",
      dependencies: ["ZeroKitCore", "ZeroKitUI", "ZeroKitUIAdapter", "ZeroKitStyle", "ZeroKitMotion"],
      path: "Sources/ZeroKitComponents",
      swiftSettings: quickRelease
    ),
    .target(
      name: "ZeroKit",
      dependencies: ["ZeroKitCore", "ZeroKitMac", "ZeroKitUI", "ZeroKitUIAdapter", "ZeroKitStyle", "ZeroKitComponents", "ZeroKitMotion"],
      path: "Sources/ZeroKit"
    ),
    .target(name: "ZeroKitMotion", path: "Sources/ZeroKitMotion", swiftSettings: quickRelease),
    .target(
      name: "SubstrateCore",
      dependencies: ["ZeroKitCore", "ZeroKitUI", "ZeroKitUIAdapter", "ZeroKitStyle", "ZeroKitComponents", "ZeroKitMotion"],
      path: "Sources/SubstrateCore",
      exclude: hasTooling ? ["NoTooling.swift"] : ["Tooling"],
      resources: [.copy("Resources/seed.json"), .copy("Resources/avatars.json"), .copy("Resources/component-tokens.json"),
                  .copy("Resources/motion-presets.json"), .copy("Resources/glass-presets.json"),
                  .copy("Resources/styles.json")],
      swiftSettings: quickRelease
    ),
    .executableTarget(
      name: "Substrate",
      dependencies: ["SubstrateCore", "ZeroKitCore", "ZeroKitMac", "ZeroKitUI", "ZeroKitUIAdapter"],
      path: "Sources/Substrate",
      resources: [.copy("Resources/Fonts"), .copy("Resources/Icons")],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .executableTarget(
      name: "ZeroKitUIGallery",
      dependencies: ["ZeroKitUI", "ZeroKitUIAdapter", "ZeroKitCore", "ZeroKitMac", "ZeroKitStyle", "ZeroKitComponents"],
      path: "Sources/ZeroKitUIGallery"
    ),
    .testTarget(
      name: "ZeroKitMotionTests",
      dependencies: ["ZeroKitMotion"],
      path: "Tests/ZeroKitMotionTests",
      resources: [.copy("Fixtures")]
    ),
    .testTarget(
      name: "SubstrateCoreTests",
      dependencies: ["SubstrateCore", "ZeroKitCore"],
      path: "Tests/SubstrateCoreTests"
    ),
    .testTarget(name: "ZeroKitUITests", dependencies: ["ZeroKitUI"], path: "Tests/ZeroKitUITests"),
  ]
)
