import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import ZeroKitMac

// A developer harness for ZeroKitUI on ZeroKit, plainly drawn.
//
//     ZeroKitUIGallery                     opens a window
//     ZeroKitUIGallery --check             plays input through a real canvas; prints JSON; exit 1 on failure
//     ZeroKitUIGallery --snapshot out.png  renders a frame at 2x
//
// `--page controls|navigation|lists|canvas|popups` picks the page the first and last show. In a snapshot,
// `--open` opens the collapsible or the popups beside something, and `--dialog` the dialog and a popover from it.

/// The canvas in a window that isn't shown, or the caller shows.
@MainActor
func makeGallery(page name: String? = nil) throws -> (NSWindow, ZeroKitCanvasView, GalleryPage) {
  let frame = NSRect(origin: .zero, size: GalleryPage.size)
  let canvas = try ZeroKitCanvasView(frame: frame)
  let page = GalleryPage()
  if let name { page.pages.api.select(name) }
  canvas.controller = page
  let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.title = "ZeroKitUI"
  window.contentView = canvas
  return (window, canvas, page)
}

@MainActor
func snapshot(to path: String, page name: String?, open: Bool, dialog: Bool) throws {
  let (window, canvas, page) = try makeGallery(page: name)
  defer { withExtendedLifetime(window) {} }
  canvas.followSystemAppearance = false
  canvas.isLightMode = true
  if open {
    page.controls.details.api.setOpen(true)
  }
  // The second frame shows what binding the first one's parts changed.
  _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
  if name == "popups", open || dialog {
    page.popups.show(dialog: dialog)
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
  }
  let image = try canvas.captureHeadlessSnapshot(scaleOverride: 2).image
  guard let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
  else { throw CocoaError(.fileWriteUnknown) }
  CGImageDestinationAddImage(destination, image, nil)
  guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
  print("wrote \(path)")
}

@MainActor
final class GalleryDelegate: NSObject, NSApplicationDelegate {
  private var shown: (NSWindow, ZeroKitCanvasView, GalleryPage)?
  private let page: String?
  init(page: String?) { self.page = page }
  func applicationDidFinishLaunching(_ notification: Notification) {
    do {
      let gallery = try makeGallery(page: page)
      shown = gallery
      gallery.0.center()
      gallery.0.makeKeyAndOrderFront(nil)
      gallery.0.makeFirstResponder(gallery.1)
      NSApp.activate()
    } catch {
      fputs("ZeroKitUIGallery: \(error)\n", stderr)
      exit(1)
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

MainActor.assumeIsolated {
  let arguments = CommandLine.arguments
  let app = NSApplication.shared
  func value(after option: String) -> String? {
    guard let index = arguments.firstIndex(of: option) else { return nil }
    guard index + 1 < arguments.count else { fail("\(option) needs a value") }
    return arguments[index + 1]
  }
  func fail(_ message: String) -> Never {
    fputs("ZeroKitUIGallery: \(message)\n", stderr)
    exit(64)
  }
  let page = value(after: "--page")
  if let page, !GalleryPage.names.contains(page) { fail("pages are \(GalleryPage.names.joined(separator: ", "))") }
  do {
    if arguments.contains("--check") {
      app.setActivationPolicy(.prohibited)
      exit(try CheckRun().run() ? 0 : 1)
    }
    if let path = value(after: "--snapshot") {
      app.setActivationPolicy(.prohibited)
      try snapshot(to: path, page: page, open: arguments.contains("--open"), dialog: arguments.contains("--dialog"))
      exit(0)
    }
  } catch {
    fputs("ZeroKitUIGallery: \(error)\n", stderr)
    exit(1)
  }
  app.setActivationPolicy(.regular)
  let delegate = GalleryDelegate(page: page)
  app.delegate = delegate
  app.run()
}
