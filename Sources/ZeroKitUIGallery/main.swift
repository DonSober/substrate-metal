import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import ZeroKitMac

// A developer harness for ZeroKitUI on ZeroKit, plainly drawn.
//
//     ZeroKitUIGallery                     opens a window
//     ZeroKitUIGallery --check             plays input through a real canvas; prints JSON; exit 1 on failure
//     ZeroKitUIGallery --snapshot out.png  renders a frame at 2x (--open opens the panel and the dialog)

/// The canvas in a window that isn't shown, or the caller shows.
@MainActor
func makeGallery() throws -> (NSWindow, ZeroKitCanvasView, GalleryPage) {
  let frame = NSRect(origin: .zero, size: GalleryPage.size)
  let canvas = try ZeroKitCanvasView(frame: frame)
  let page = GalleryPage()
  canvas.controller = page
  let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.title = "ZeroKitUI"
  window.contentView = canvas
  return (window, canvas, page)
}

@MainActor
func snapshot(to path: String, open: Bool) throws {
  let (window, canvas, page) = try makeGallery()
  defer { withExtendedLifetime(window) {} }
  canvas.followSystemAppearance = false
  canvas.isLightMode = true
  _ = page.details
  if open {
    page.details.api.setOpen(true, reason: .imperative)
    page.dialog.api.setOpen(true, reason: .imperative)
  }
  // The second frame shows what binding the first one's parts changed.
  _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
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
  func applicationDidFinishLaunching(_ notification: Notification) {
    do {
      let gallery = try makeGallery()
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
  do {
    if arguments.contains("--check") {
      app.setActivationPolicy(.prohibited)
      exit(try runCheck() ? 0 : 1)
    }
    if let index = arguments.firstIndex(of: "--snapshot") {
      guard index + 1 < arguments.count else {
        fputs("ZeroKitUIGallery: --snapshot needs a path\n", stderr)
        exit(64)
      }
      app.setActivationPolicy(.prohibited)
      try snapshot(to: arguments[index + 1], open: arguments.contains("--open"))
      exit(0)
    }
  } catch {
    fputs("ZeroKitUIGallery: \(error)\n", stderr)
    exit(1)
  }
  app.setActivationPolicy(.regular)
  let delegate = GalleryDelegate()
  app.delegate = delegate
  app.run()
}
