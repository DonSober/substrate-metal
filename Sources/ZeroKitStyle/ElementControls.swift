import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// What a tray asks of whatever keeps an app's controls. `ElementButtons` is a ready one.
@MainActor
public protocol ElementControls: AnyObject {
  /// What a control is doing, before or after it's rendered. `style` is what it's about to be drawn by.
  func state(_ style: StateStyle, _ id: String, isOn: Bool) -> PartState
  /// Makes `frame` a button that VoiceOver calls `label`.
  func button(_ ctx: RenderContext, id: String, frame: CGRect, label: String)
}

extension StateStyle {
  /// How a control looks now. Without `controls` it's only part of a picture, at rest.
  @MainActor
  public func look(_ controls: (any ElementControls)?, _ id: String, isOn: Bool = false) -> StateLook {
    look(controls?.state(self, id, isOn: isOn) ?? PartState(isOn: isOn))
  }
}

/// A ZeroKitUI button for each element with an id and a label: press, keyboard, focus ring and VoiceOver. Make one,
/// keep it, and hand it to every tray drawn between `ui.begin` and `ui.end`.
@MainActor
public final class ElementButtons: ElementControls {
  public let ui: ZeroKitRenderer
  /// Called with the id of the element pressed.
  public var pressed: (String) -> Void
  private let keeper: ControlKeeper
  private let prefix: String
  /// How many buttons there may be before it lets go of those that are gone. None: `keeper` is someone else's to sweep.
  private var room: Int?

  /// With a keeper of its own.
  public init(_ ui: ZeroKitRenderer, prefix: String = "", pressed: @escaping (String) -> Void) {
    self.ui = ui
    keeper = ControlKeeper(ui)
    self.prefix = prefix
    self.pressed = pressed
    room = 200
  }

  /// With its buttons among those `keeper` has, like a `Kit`'s. `prefix` keeps the same ids apart.
  public init(_ keeper: ControlKeeper, prefix: String, pressed: @escaping (String) -> Void) {
    ui = keeper.ui
    self.keeper = keeper
    self.prefix = prefix
    self.pressed = pressed
  }

  /// The part an element's button is, to hold it in a state or give it focus.
  public func part(_ id: String) -> PartRef { PartRef(prefix + id, "root") }

  public func state(_ style: StateStyle, _ id: String, isOn: Bool) -> PartState { ui.state(of: part(id), isOn: isOn) }

  public func button(_ ctx: RenderContext, id: String, frame: CGRect, label: String) {
    if let room, keeper.count >= room {
      // A list that scrolls keeps bringing new ids.
      keeper.sweep(unusedFor: 1)
      self.room = max(200, keeper.count * 2)
    }
    let button = keeper.button(prefix + id, label: label) { [weak self] in self?.pressed(id) }
    ui.part(button.part(\.root), frame: frame) { [ui] in
      // Over any glass, and round as the pill is.
      ui.drawFocusRing($0.frame, amount: $0.focus, radius: Float($0.frame.height / 2 + ui.tokens.ringOutset), layer: .overlay)
    }
  }
}
