import AppKit

/// The one AppKit piece M1 needs: a window to put the Metal canvas in. It sits behind a protocol
/// so an iOS host can supply a `UIWindowScene` instead, with the same page on top.
@MainActor
protocol WindowHosting {
  /// Makes the window that holds `content` and shows it.
  func present(content: NSView) -> NSWindow
}

@MainActor
final class AppKitWindowHost: WindowHosting {
  let size: CGSize

  init(size: CGSize) {
    self.size = size
  }

  func present(content: NSView) -> NSWindow {
    let rect = NSRect(origin: .zero, size: size)
    let window = NSWindow(
      contentRect: rect,
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.title = "Substrate"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.appearance = NSAppearance(named: .aqua)
    window.backgroundColor = NSColor(srgbRed: 0.949, green: 0.949, blue: 0.949, alpha: 1)
    window.contentView = content
    window.setContentSize(size)
    window.center()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(content)
    return window
  }
}
