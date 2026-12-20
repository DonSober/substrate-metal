import AppKit
import SubstrateCore

/// The one AppKit piece M1 needs: a window around the Metal canvas. The protocol names no AppKit
/// type, so a UIKit host (a `UIWindowScene` around the iOS canvas) can stand in for it.
@MainActor
protocol WindowHosting: AnyObject {
  associatedtype Content
  /// Shows `content` in a window the host owns until the app quits.
  func present(_ content: Content, size: CGSize, title: String)
}

@MainActor
final class AppKitWindowHost: WindowHosting {
  private(set) var window: NSWindow?

  func present(_ content: NSView, size: CGSize, title: String) {
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.title = title
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    // The web page is light only.
    window.appearance = NSAppearance(named: .aqua)
    let canvas = Theme.canvas
    window.backgroundColor = NSColor(srgbRed: CGFloat(canvas.x), green: CGFloat(canvas.y), blue: CGFloat(canvas.z), alpha: 1)
    window.contentView = content
    window.center()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(content)
    self.window = window
  }
}
