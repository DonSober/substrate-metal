import CoreGraphics
import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUIAdapter

/// The developer tooling, as the page and its host see it: the playground and the design system's pages, and the inspector, whose
/// circle lies over every page and takes input before it.
///
/// All of it is in the `Tooling` folder, and this is the only way in. Nothing outside the folder names what's in it. A build
/// with `SUBSTRATE_NO_TOOLING` set leaves the folder out, and `Page.tooling` is nil there: `tools/check.sh` builds the app that
/// way too, so code that comes to need the tooling stops the push.
@MainActor
public protocol PageTooling: AnyObject {
  // MARK: Its pages

  /// The page it has for an item in the rail, if it has one.
  func page(for item: NavItem) -> (any PanelPage)?
  /// Asks the user for an image file and calls back with it, to put behind the playground's glass. Set by the platform layer.
  var chooseImage: ((@escaping (URL) -> Void) -> Void)? { get set }

  // MARK: The inspector's circle

  /// Whether the circle is there. Off until the host turns it on.
  var isEnabled: Bool { get set }
  /// The corner it sits in, by name. Setting a name that's none of them changes nothing.
  var corner: String { get set }
  /// It was dragged to another corner. Set by the platform layer, which remembers it.
  var onMove: (String) -> Void { get set }
  /// Settings › Accessibility › Reduce motion.
  var reduceMotion: Bool { get set }
  /// Leaves out the panel's line pointing to H (it has been used before).
  func hideHelpHint()
  /// Called when H is first used. Set by the platform layer, which remembers it.
  var onFirstHelp: (() -> Void)? { get set }

  // MARK: Input, which the inspector takes before the page

  /// Whether `point` is on the inspector: what's under it isn't pointed at, scrolled or zoomed.
  func covers(_ point: CGPoint) -> Bool
  /// Returns whether to draw.
  func pointerMoved(to point: CGPoint?) -> Bool
  /// Returns whether the press was its own.
  func press(at point: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool
  /// Whether it holds the press: the drag and the release are its own then.
  var isPressed: Bool { get }
  func drag(to point: CGPoint)
  func release()
  /// Whether it's picking, and `point` is on what can be picked.
  func wantsCrosshair(at point: CGPoint) -> Bool
  func key(_ event: KeyEvent) -> Bool
  func keyUp(_ event: KeyEvent) -> Bool

  // MARK: Frames

  /// Another page is opening.
  func leavePage()
  /// Moves what moves by itself. Returns whether it wants another frame.
  func advance(dtMs: Double) -> Bool
  /// Draws the inspector over the page.
  func draw(_ ctx: RenderContext, viewport: CGSize)
}

/// What the tooling is given of the page it works on.
@MainActor
struct ToolingSite {
  let ui: ZeroKitRenderer
  /// The app's own controls in each state.
  let states: ControlStates
  /// The invoices as the page opened: what the playground's stories show.
  let seed: [Doc]
  let days: Days
  let avatars: Avatars
  let measurer: TextMeasuring
  let appearance: Appearance
  /// The state and the geometry.
  let shared: PageShared
  let invoices: InvoicesPage
  /// The page that's open.
  let open: () -> any PanelPage
  /// Applies an action, as the page's own controls do.
  let apply: (Action) -> Void
  let reduceMotion: () -> Bool
  /// Puts text on the clipboard.
  let copy: (String) -> Void
}
