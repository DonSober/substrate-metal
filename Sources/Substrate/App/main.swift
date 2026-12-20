import AppKit
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers
import ZeroKitCore
import SubstrateMotion
import ZeroKitMac

// Substrate (Metal). `swift run Substrate` opens the window.
// `swift run Substrate --snapshot shots/x.png [--change week|month|next|prev|focus] [--at 300]`
// renders one frame off screen at 2x. `--at` steps the springs that many ms after the change.

struct Options {
  var snapshot: String?
  var change: String?
  var at: Double = 0
  var today: Date = Date()

  init(arguments: [String]) {
    var iterator = arguments.dropFirst().makeIterator()
    while let arg = iterator.next() {
      switch arg {
      case "--snapshot": snapshot = iterator.next()
      case "--change": change = iterator.next()
      case "--at": at = Double(iterator.next() ?? "0") ?? 0
      default: break
      }
    }
  }
}

@MainActor
func parseChange(_ name: String) -> Action? {
  switch name {
  case "week": .choosePeriod(.week)
  case "month": .choosePeriod(.month)
  case "next": .stepPeriod(1)
  case "prev": .stepPeriod(-1)
  case "focus": .focusSearch
  default: nil
  }
}

@MainActor
func savePNG(_ image: CGImage, to path: String) throws {
  let url = URL(fileURLWithPath: path)
  try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    throw CocoaError(.fileWriteUnknown)
  }
  CGImageDestinationAddImage(dest, image, nil)
  guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

@MainActor
func makeCanvas(controller: SubstrateController) throws -> ZeroKitCanvasView {
  guard let device = MTLCreateSystemDefaultDevice() else {
    throw CocoaError(.featureUnsupported)
  }
  let canvas = try ZeroKitCanvasView(frame: NSRect(origin: .zero, size: Layout.viewport), device: device)
  canvas.controller = controller
  controller.canvasView = canvas
  return canvas
}

/// Registers the bundled Geist faces before any text is laid out.
func registerFonts() {
  let names = ["Geist-Regular", "Geist-Medium", "Geist-SemiBold", "Geist-Bold", "Geist-Italic", "GeistMono-Regular", "GeistMono-Medium"]
  let urls = names.compactMap { Bundle.module.url(forResource: $0, withExtension: "ttf", subdirectory: "Fonts") }
  GeistFonts.register(urls: urls)
  if !GeistFonts.isRegistered { fputs("Substrate: Geist not registered; using the system font\n", stderr) }
}

@MainActor
func runSnapshot(_ options: Options, path: String) throws {
  let controller = SubstrateController(today: options.today)
  let canvas = try makeCanvas(controller: controller)
  // First capture builds the scene once, so measurements and the springs' rest positions exist.
  _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
  if let name = options.change, let action = parseChange(name) {
    controller.apply(action)
  }
  let dt: Float = 1.0 / 120.0
  var elapsed: Double = 0
  while elapsed < options.at / 1000 {
    _ = controller.step(dt: dt, viewportPt: Layout.viewport, now: elapsed)
    elapsed += Double(dt)
  }
  let result = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
  try savePNG(result.image, to: path)
  print("wrote \(path)")
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  let options: Options
  var window: NSWindow?

  init(options: Options) {
    self.options = options
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let controller = SubstrateController(today: options.today)
    do {
      let canvas = try makeCanvas(controller: controller)
      window = AppKitWindowHost(size: Layout.viewport).present(content: canvas)
      NSApp.activate(ignoringOtherApps: true)
    } catch {
      fputs("Substrate: \(error)\n", stderr)
      NSApp.terminate(nil)
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let options = Options(arguments: CommandLine.arguments)
registerFonts()
if let path = options.snapshot {
  MainActor.assumeIsolated {
    do {
      try runSnapshot(options, path: path)
    } catch {
      fputs("snapshot failed: \(error)\n", stderr)
      exit(1)
    }
  }
  exit(0)
}

MainActor.assumeIsolated {
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  let delegate = AppDelegate(options: options)
  app.delegate = delegate
  app.run()
}
