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
  private typealias Instance = PrimitiveInstance<ButtonOptions, ButtonState, ButtonApi, ButtonSlots>
  private struct Kept {
    let instance: Instance
    /// The last frame that drew it.
    var frame: Int
  }

  public let ui: ZeroKitRenderer
  /// Called with the id of the element pressed.
  public var pressed: (String) -> Void
  private let prefix: String
  private var buttons: [String: Kept] = [:]
  /// How many it keeps before it lets go of those that are gone.
  private var room = 200

  /// `prefix`: keeps the same ids apart when one renderer has several of these.
  public init(_ ui: ZeroKitRenderer, prefix: String = "", pressed: @escaping (String) -> Void) {
    self.ui = ui
    self.prefix = prefix
    self.pressed = pressed
  }

  /// The part an element's button is, to hold it in a state or give it focus.
  public func part(_ id: String) -> PartRef { PartRef(prefix + id, "root") }

  public func state(_ style: StateStyle, _ id: String, isOn: Bool) -> PartState { ui.state(of: part(id), isOn: isOn) }

  public func button(_ ctx: RenderContext, id: String, frame: CGRect, label: String) {
    let instance: Instance
    if let found = buttons.index(forKey: id) {
      buttons.values[found].frame = ui.frame
      instance = buttons.values[found].instance
      if instance.state.label != label { instance.setOptions(options(id, label)) }
    } else {
      if buttons.count >= room { forget() }
      instance = ZeroKitUI.button.make(id: prefix + id, host: ui.runtime, options: options(id, label))
      buttons[id] = Kept(instance: instance, frame: ui.frame)
    }
    ui.part(instance.part(\.root), frame: frame) { [ui] in
      // Over any glass, and round as the pill is.
      ui.drawFocusRing($0.frame, amount: $0.focus, radius: Float($0.frame.height / 2 + ui.tokens.ringOutset), layer: .overlay)
    }
  }

  /// Lets go of those that neither this frame nor the last one drew, since a list that scrolls keeps bringing new ids.
  private func forget() {
    for (id, kept) in buttons where kept.frame < ui.frame - 1 {
      kept.instance.destroy()
      buttons[id] = nil
    }
    room = max(200, buttons.count * 2)
  }

  private func options(_ id: String, _ label: String) -> ButtonOptions {
    ButtonOptions(.run { [weak self] _ in self?.pressed(id) }) { $0.label = label }
  }
}
