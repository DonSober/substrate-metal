import AppKit
import Foundation
import ImageIO
import Metal
import SubstrateCore
import UniformTypeIdentifiers
import ZeroKitCore
import ZeroKitMac

// Substrate (Metal). See `LaunchOptions` for the command line.

/// Registers the bundled Geist faces. Must run before any text is laid out.
func registerFonts() {
  let urls = Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
  GeistFonts.register(urls: urls)
  if let variable = Bundle.module.url(forResource: "Geist-Variable", withExtension: "ttf", subdirectory: "Fonts/Variable") {
    GeistFonts.loadVariable(url: variable)
  }
  if !GeistFonts.isRegistered { fputs("Substrate: Geist did not register; text falls back to the system font\n", stderr) }
}

/// The canvas with a page on it. The page measures text with the canvas's own glyph atlas, so its
/// first widths are already exact.
@MainActor
func makeCanvas(today: Date, viewport: CGSize, appearance: Appearance) throws -> (ZeroKitCanvasView, PageController) {
  guard let device = MTLCreateSystemDefaultDevice() else { throw CocoaError(.featureUnsupported) }
  let canvas = try ZeroKitCanvasView(frame: NSRect(origin: .zero, size: viewport), device: device)
  canvas.compositor.atlas.symbolRasterizer = IconRasterizer.rasterizer
  // The page's theme is light only, until there's a dark one. The glass shaders pick their dark or
  // light material from `isLightMode`, which otherwise follows the view's effective appearance: in
  // the window that's the window's (`.aqua`, `AppKitWindowHost`), but off screen (`--snapshot`,
  // `--agent-inspect`) there is none and the flag starts dark, which drew dark glass over the
  // light page. Pinned here so every path draws the same.
  canvas.followSystemAppearance = false
  canvas.isLightMode = true
  for problem in Page.loadMotionPresets() { fputs("Substrate: \(problem)\n", stderr) }
  let page = Page(today: today, viewport: viewport, measurer: canvas.compositor.atlas, appearance: appearance)
  let controller = PageController(page: page)
  controller.requestRender = { [weak canvas] in canvas?.requestRender() }
  canvas.controller = controller
  return (canvas, controller)
}

extension LaunchOptions {
  /// The page's scroll settings from the command line.
  @MainActor
  func configure(_ page: Page) {
    page.bounces = bounces
    page.tooling?.isEnabled = inspector
    if let momentumFriction { page.momentumFriction = momentumFriction }
  }
}

@MainActor
func runSnapshot(_ options: LaunchOptions, to path: String) throws {
  let (canvas, controller) = try makeCanvas(today: options.today, viewport: options.viewport,
                                            appearance: options.appearance)
  options.configure(controller.page)
  controller.page.scroll(by: options.scrollY)
  let settle = { for _ in 0..<60 { _ = controller.page.advance(dtMs: 1000.0 / 120) } }
  // Pointer moves and clicks go through the canvas's own entry points, over the scene as it stands.
  for (i, point) in options.pointer.enumerated() {
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
    canvas.pointerMoved(to: point)
    // Every point but the last settles before the next.
    if i < options.pointer.count - 1 || !options.clicks.isEmpty || !options.after.isEmpty { settle() }
  }
  for (i, point) in options.clicks.enumerated() {
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
    canvas.pointerMoved(to: point)
    canvas.pointerDown(at: point)
    canvas.pointerUp(at: point)
    if i < options.clicks.count - 1 || !options.after.isEmpty { settle() }
  }
  for (i, point) in options.after.enumerated() {
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
    canvas.pointerMoved(to: point)
    if i < options.after.count - 1 { settle() }
  }
  if !options.typed.isEmpty {
    controller.page.apply(.focusSearch)
    settle()
    // Each key in turn, settling between, into the field as the input method hands text over; "<" is Backspace.
    for (i, key) in options.typed.enumerated() {
      _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
      if key == "<" {
        canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
      } else {
        canvas.insertTyped(String(key))
      }
      if i < options.typed.count - 1 { settle() }
    }
  }
  if let change = options.change { controller.page.apply(change.action) }
  // Whole frames at 120 Hz, like the web harness's clock, so both sides sample the same instants.
  let frames = Int((options.atMs * 120 / 1000).rounded())
  for _ in 0..<frames { _ = controller.page.advance(dtMs: 1000.0 / 120) }
  let result = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
  try savePNG(result.image, to: path)
  print("wrote \(path)")
}

func savePNG(_ image: CGImage, to path: String) throws {
  let url = URL(fileURLWithPath: path)
  try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    throw CocoaError(.fileWriteUnknown)
  }
  CGImageDestinationAddImage(destination, image, nil)
  guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let options: LaunchOptions
  private let host = AppKitWindowHost()
  private var controller: PageController?

  init(options: LaunchOptions) {
    self.options = options
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    do {
      let (canvas, controller) = try makeCanvas(today: options.today, viewport: options.viewport,
                                                appearance: options.appearance)
      self.controller = controller
      options.configure(controller.page)
      if let tooling = controller.page.tooling {
        // The panel's line about holding H goes for good once it has been used.
        let helpUsed = "componentBrowser.helpUsed"
        if UserDefaults.standard.bool(forKey: helpUsed) { tooling.hideHelpHint() }
        tooling.onFirstHelp = { UserDefaults.standard.set(true, forKey: helpUsed) }
        // The inspector's circle, in the corner it was left in.
        let corner = "inspector.corner"
        tooling.isEnabled = true
        if let last = UserDefaults.standard.string(forKey: corner) { tooling.corner = last }
        tooling.onMove = { UserDefaults.standard.set($0, forKey: corner) }
      }
      controller.page.scroll(by: options.scrollY)
      host.present(canvas, size: options.viewport, title: "Substrate")
      // --click in the window: press each point once the first frames are up, as a pointer would.
      for (i, point) in options.clicks.enumerated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1 + 0.6 * Double(i)) { [weak canvas] in
          canvas?.pointerMoved(to: point)
          canvas?.pointerDown(at: point)
          canvas?.pointerUp(at: point)
        }
      }
      NSApp.activate()
    } catch {
      fputs("Substrate: \(error)\n", stderr)
      exit(1)
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// A folder named for the saved values that isn't one is a mistake like a bad argument. Nothing has read it yet.
if let problem = PresetFile.namedFolderProblem {
  fputs("Substrate: \(problem)\n", stderr)
  exit(64) // EX_USAGE
}

let options: LaunchOptions
let inspect: AgentInspectOptions?
do {
  var arguments = CommandLine.arguments
  inspect = try AgentInspectOptions.extract(from: &arguments)
  options = try LaunchOptions(arguments: arguments, headless: inspect != nil)
} catch {
  fputs("Substrate: \(error)\n", stderr)
  exit(64) // EX_USAGE
}
registerFonts()

MainActor.assumeIsolated {
  if let inspect {
    do {
      try runAgentInspect(inspect, options)
      exit(0)
    } catch {
      fputs("Substrate: agent-inspect failed: \(error)\n", stderr)
      exit(1)
    }
  }
  if let path = options.snapshotPath {
    do {
      try runSnapshot(options, to: path)
      exit(0)
    } catch {
      fputs("Substrate: snapshot failed: \(error)\n", stderr)
      exit(1)
    }
  }
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  let delegate = AppDelegate(options: options)
  app.delegate = delegate
  app.run()
}
