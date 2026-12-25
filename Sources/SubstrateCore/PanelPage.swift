import CoreGraphics
import ZeroKitComponents
import ZeroKitCore

/// What fills the panel for an item in the rail. A new one is a class with a `draw`, and a line in `Page.make`.
///
/// ZeroKitUI's parts take their input before a page hears of it, so one made of parts alone, as the design system is, needs no more
/// than `draw`. The rest is for what a page does itself. A `Bool` says whether it used the input, which draws a frame.
@MainActor public protocol PanelPage: AnyObject {
  func draw(in ctx: RenderContext, area: CGRect)
  /// Moves what moves by itself. Returns whether it wants another frame.
  func advance(dtMs: Double) -> Bool
  /// A saved or tuned design value changed.
  func tokensChanged()
  /// Another page is opening.
  func leave()
  /// What draws it, if it's a kit: the inspector picks from its elements.
  var elements: Kit? { get }

  /// Takes every press on it, VoiceOver's too, before what's under the press can act on it.
  var takesEveryPress: Bool { get }
  func pointerMoved(to point: CGPoint?) -> Bool
  /// A press before the parts hear of it, and one they left.
  func pressBeforeParts(at point: CGPoint, modifiers: KeyModifiers) -> Bool
  func press(at point: CGPoint) -> Bool
  func drag(to point: CGPoint) -> Bool
  func release(at point: CGPoint) -> Bool
  /// The hand to show at `point`.
  func cursor(at point: CGPoint) -> TimelineCursor?

  /// A scroll the parts left.
  func scroll(by dy: CGFloat, wheel: Bool, momentum: Bool) -> Bool
  func endScroll() -> Bool
  func swipe(_ swipe: PanelSwipe) -> Bool
  /// Whether a pinch and ⌘-scroll zoom it.
  var zooms: Bool { get }
  func zoom(by ratio: CGFloat) -> Bool

  /// A key before the focused part hears of it, and one it left.
  func keyBeforeParts(_ event: KeyEvent) -> Bool
  func key(_ event: KeyEvent) -> Bool
  func keyUp(_ event: KeyEvent) -> Bool
}

/// A sideways swipe over one of the canvas's scroll zones, once a frame.
public struct PanelSwipe {
  public var zone: String, dx: CGFloat
  public var began = false, ended = false, isMomentum = false, cancelled = false

  public init(zone: String, dx: CGFloat, began: Bool, ended: Bool, isMomentum: Bool, cancelled: Bool) {
    (self.zone, self.dx, self.began, self.ended, self.isMomentum, self.cancelled) = (zone, dx, began, ended, isMomentum, cancelled)
  }
}

extension PanelPage {
  public func advance(dtMs: Double) -> Bool { false }
  public func tokensChanged() {}
  public func leave() {}
  public var elements: Kit? { nil }
  public var takesEveryPress: Bool { false }
  public func pointerMoved(to point: CGPoint?) -> Bool { false }
  public func pressBeforeParts(at point: CGPoint, modifiers: KeyModifiers) -> Bool { false }
  public func press(at point: CGPoint) -> Bool { false }
  public func drag(to point: CGPoint) -> Bool { false }
  public func release(at point: CGPoint) -> Bool { false }
  public func cursor(at point: CGPoint) -> TimelineCursor? { nil }
  public func scroll(by dy: CGFloat, wheel: Bool, momentum: Bool) -> Bool { false }
  public func endScroll() -> Bool { false }
  public func swipe(_ swipe: PanelSwipe) -> Bool { false }
  public var zooms: Bool { false }
  public func zoom(by ratio: CGFloat) -> Bool { false }
  public func keyBeforeParts(_ event: KeyEvent) -> Bool { false }
  public func key(_ event: KeyEvent) -> Bool { false }
  public func keyUp(_ event: KeyEvent) -> Bool { false }
}

/// The invoices. Their state and motion are `Page`'s, so this only hands it their input.
@MainActor final class InvoicesPage: PanelPage {
  private unowned let page: Page

  init(_ page: Page) { self.page = page }

  func draw(in ctx: RenderContext, area: CGRect) { page.drawInvoices(ctx) }
  func pointerMoved(to point: CGPoint?) -> Bool { page.pointerMovedOverInvoices(to: point) }
  func press(at point: CGPoint) -> Bool { page.pressHeatmap(at: point) }
  func drag(to point: CGPoint) -> Bool { page.dragHeatmap(to: point) }
  func release(at point: CGPoint) -> Bool { page.releaseHeatmap() }
  func cursor(at point: CGPoint) -> TimelineCursor? { page.heatmapCursor(at: point) }
  func scroll(by dy: CGFloat, wheel: Bool, momentum: Bool) -> Bool { page.scrollInvoices(by: dy, wheel: wheel, momentum: momentum) }
  func endScroll() -> Bool { page.endInvoicesScroll() }
  func swipe(_ swipe: PanelSwipe) -> Bool { page.swipeHeatmap(swipe) }

  func key(_ event: KeyEvent) -> Bool {
    guard let action = InputMap.action(forKey: event, in: page.state) else { return false }
    page.apply(action)
    return true
  }
}
