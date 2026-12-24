import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

struct ButtonShape: Equatable {
  var label: String
  var isDisabled: Bool
  var variant: String
  var icon: String?
}

@MainActor final class ButtonSlot {
  typealias Instance = PrimitiveInstance<ButtonOptions, ButtonState, ButtonApi, ButtonSlots>
  let instance: Instance
  var action: @MainActor () throws -> Void = {}
  var shape: ButtonShape
  var style: ButtonStyle
  var width: CGFloat

  init(_ instance: Instance, shape: ButtonShape, style: ButtonStyle, width: CGFloat) {
    self.instance = instance
    self.shape = shape
    self.style = style
    self.width = width
  }
}

@MainActor final class AsyncButtonSlot {
  typealias Instance = PrimitiveInstance<ButtonOptions, ButtonState, ButtonApi, ButtonSlots>
  let instance: Instance
  var action: @MainActor () async throws -> Void = {}
  var shape: ButtonShape
  var style: ButtonStyle
  var width: CGFloat

  init(_ instance: Instance, shape: ButtonShape, style: ButtonStyle, width: CGFloat) {
    self.instance = instance
    self.shape = shape
    self.style = style
    self.width = width
  }
}

extension Kit {
  /// A button, with its action run as soon as it's pressed.
  public func button(_ id: String, _ title: String, variant: ButtonVariant = .standard, icon: Symbol? = nil,
                     label: String? = nil, isDisabled: Bool = false, keepsState: Bool = false,
                     style: ((inout ButtonStyle) -> Void)? = nil,
                     action: @escaping @MainActor () throws -> Void) -> KitBox {
    let name = label ?? title
    let shape = ButtonShape(label: name, isDisabled: isDisabled, variant: variant.name, icon: icon?.name)
    let buttonStyle = resolvedButtonStyle(variant, style)
    let slot = touch(&buttons, id, keep: keepsState) {
      var options = ButtonOptions(.run { [weak self] _ in
        guard let self, let slot = self.buttons[id] else { return }
        try slot.value.action()
      })
      options.label = name
      options.isDisabled = isDisabled
      let instance = ZeroKitUI.button.make(id: id, host: ui.runtime, options: options)
      return SlotBox(ButtonSlot(instance, shape: shape, style: buttonStyle, width: buttonWidth(title, icon: icon, style: buttonStyle))) { $0.instance.destroy() }
    }
    slot.value.action = action
    let changed = slot.value.shape != shape || slot.value.style != buttonStyle
    if changed {
      if slot.value.shape != shape {
        slot.value.shape = shape
        var options = ButtonOptions(.run { [weak self] _ in
          guard let self, let slot = self.buttons[id] else { return }
          try slot.value.action()
        })
        options.label = name
        options.isDisabled = isDisabled
        slot.value.instance.setOptions(options)
      }
      slot.value.style = buttonStyle
      slot.value.width = buttonWidth(title, icon: icon, style: buttonStyle)
    }
    let width = slot.value.width
    return box(CGSize(width: width, height: buttonStyle.height)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      self.ui.part(slot.value.instance.part(\.root), frame: frame) { look in
        self.drawButton(look, title: title, icon: icon, style: buttonStyle, layer: layer)
      }
    }
  }

  /// A button whose action runs asynchronously, showing as pending until it returns.
  public func button(_ id: String, _ title: String, variant: ButtonVariant = .standard, icon: Symbol? = nil,
                     label: String? = nil, isDisabled: Bool = false, keepsState: Bool = false,
                     style: ((inout ButtonStyle) -> Void)? = nil,
                     wait action: @escaping @MainActor () async throws -> Void) -> KitBox {
    let name = label ?? title
    let shape = ButtonShape(label: name, isDisabled: isDisabled, variant: variant.name, icon: icon?.name)
    let buttonStyle = resolvedButtonStyle(variant, style)
    let slot = touch(&asyncButtons, id, keep: keepsState) {
      var options = ButtonOptions(.wait { [weak self] _ in
        guard let self, let slot = self.asyncButtons[id] else { return }
        try await slot.value.action()
      })
      options.label = name
      options.isDisabled = isDisabled
      let instance = ZeroKitUI.button.make(id: id, host: ui.runtime, options: options)
      return SlotBox(AsyncButtonSlot(instance, shape: shape, style: buttonStyle, width: buttonWidth(title, icon: icon, style: buttonStyle))) { $0.instance.destroy() }
    }
    slot.value.action = action
    if slot.value.shape != shape || slot.value.style != buttonStyle {
      if slot.value.shape != shape {
        slot.value.shape = shape
        var options = ButtonOptions(.wait { [weak self] _ in
          guard let self, let slot = self.asyncButtons[id] else { return }
          try await slot.value.action()
        })
        options.label = name
        options.isDisabled = isDisabled
        slot.value.instance.setOptions(options)
      }
      slot.value.style = buttonStyle
      slot.value.width = buttonWidth(title, icon: icon, style: buttonStyle)
    }
    let width = slot.value.width
    return box(CGSize(width: width, height: buttonStyle.height)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      self.ui.part(slot.value.instance.part(\.root), frame: frame) { look in
        let pending = slot.value.instance.state.isPending
        self.drawButton(look, title: pending ? "…" : title, icon: icon, style: buttonStyle, layer: layer)
      }
    }
  }

  func resolvedButtonStyle(_ variant: ButtonVariant, _ change: ((inout ButtonStyle) -> Void)?) -> ButtonStyle {
    var style = theme[button: variant]
    change?(&style)
    return style
  }

  private func buttonWidth(_ title: String, icon: Symbol?, style: ButtonStyle) -> CGFloat {
    let text = title.isEmpty ? 0 : labelWidth(title)
    let iconWidth: CGFloat = icon == nil ? 0 : 16
    let gap: CGFloat = text > 0 && iconWidth > 0 ? 6 : 0
    return ceil(style.padding * 2 + text + iconWidth + gap)
  }

  func drawButton(_ look: PartVisuals, title: String, icon: Symbol?, style: ButtonStyle, layer: RenderLayer) {
    guard let ctx = self.ui.context else { return }
    let state = look.state
    let frame = look.frame
    let opacity: Float = look.isDisabled ? 0.4 : 1
    let inset: CGFloat = style.face == .none ? 0 : 1
    let face = frame.insetBy(dx: inset, dy: inset)
    drawFace(ctx, face, style: style, state: state, opacity: opacity, layer: layer)
    let radius = style.radius ?? face.height / 2
    drawRing(ctx, frame, amount: state.focus, radius: radius, layer: layer)
    let ink: Ink = style.face == .solid ? .white : (look.isDisabled ? .muted : style.ink)
    let color = self.color(ink, ctx)
    let textStyle = theme.text
    let textWidth = title.isEmpty ? 0 : labelWidth(title, textStyle)
    let iconWidth: CGFloat = icon == nil ? 0 : 16
    let gap: CGFloat = textWidth > 0 && iconWidth > 0 ? 6 : 0
    let total = textWidth + iconWidth + gap
    var x = frame.midX - total / 2
    if let icon {
      ctx.draw(icon, center: CGPoint(x: x + iconWidth / 2, y: frame.midY), color: color, opacity: opacity, layer: layer)
      x += iconWidth + gap
    }
    if !title.isEmpty {
      Surface.label(ctx, title, textStyle, x: x.rounded(), in: frame, color: color, opacity: opacity, layer: layer)
    }
  }
}
