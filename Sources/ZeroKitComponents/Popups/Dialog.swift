import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// A button in a dialog.
public struct DialogAction {
  enum Kind { case cancel, primary, danger }
  public var title: String
  var kind: Kind
  var action: (@MainActor () async throws -> Void)?

  init(title: String, kind: Kind, action: (@MainActor () async throws -> Void)? = nil) {
    self.title = title
    self.kind = kind
    self.action = action
  }

  public static var cancel: DialogAction { DialogAction(title: "Cancel", kind: .cancel) }

  public static func primary(_ title: String, action: @escaping @MainActor () async throws -> Void) -> DialogAction {
    DialogAction(title: title, kind: .primary, action: action)
  }

  public static func danger(_ title: String, action: @escaping @MainActor () async throws -> Void) -> DialogAction {
    DialogAction(title: title, kind: .danger, action: action)
  }

  /// A danger action used only to describe a confirmation, whose caller runs the work itself.
  public static func danger(_ title: String) -> DialogAction {
    DialogAction(title: title, kind: .danger)
  }
}

@MainActor final class DialogSlot {
  typealias Instance = PrimitiveInstance<DialogOptions, DialogState, DialogApi, DialogSlots>
  let instance: Instance
  var title: String
  var message: String
  var actions: [DialogAction]
  var isAlert: Bool

  init(_ instance: Instance, title: String, message: String, actions: [DialogAction], isAlert: Bool) {
    self.instance = instance
    self.title = title
    self.message = message
    self.actions = actions
    self.isAlert = isAlert
  }
}

extension Kit {
  /// A dialog opened by a control, with a title, message and actions along its bottom right.
  public func dialog(_ id: String, isOpen: Control<Bool>, title: String, message: String = "",
                     actions: [DialogAction] = [.cancel], keepsState: Bool = false) -> KitBox {
    let slot = touch(&dialogs, id, keep: keepsState) {
      let options = DialogOptions(popup: PopupOptions(open: isOpen, modality: .full))
      let instance = ZeroKitUI.dialog.make(id: id, host: ui.runtime, options: options)
      return SlotBox(DialogSlot(instance, title: title, message: message, actions: actions, isAlert: false)) {
        $0.instance.destroy()
      }
    }
    slot.value.title = title
    slot.value.message = message
    slot.value.actions = actions
    slot.value.instance.setOptions(DialogOptions(popup: PopupOptions(open: isOpen, modality: .full)))
    queue(PopupDraw(id: "dialog/\(id)", order: 100) { [weak self] ctx, viewport in
      guard let self, let slot = self.dialogs[id]?.value else { return }
      self.drawDialog(slot, ctx: ctx, viewport: viewport)
    })
    // A dialog has no place in the page's layout.
    return box(.zero) { _, _ in }
  }

  /// Asks a question and returns true when the danger or primary action is chosen.
  public func confirm(_ title: String, message: String = "", action: DialogAction) async -> Bool {
    let id = "confirm-\(UUID().uuidString)"
    let instance = ZeroKitUI.alertDialog.make(id: id, host: ui.runtime, options: DialogOptions())
    let slot = DialogSlot(instance, title: title, message: message, actions: [.cancel, action], isAlert: true)
    activeDialogs[id] = slot
    defer {
      activeDialogs[id] = nil
      instance.destroy()
    }
    let result = await instance.api.confirm()
    return result
  }

  func drawDialog(_ slot: DialogSlot, ctx: RenderContext, viewport: CGSize) {
    let instance = slot.instance
    guard instance.api.popup.state.isMounted else { return }
    let size = CGSize(width: 340, height: slot.message.isEmpty ? 150 : 174)
    let contentFrame = CGRect(x: (viewport.width - size.width) / 2, y: (viewport.height - size.height) / 2,
                              width: size.width, height: size.height)
    ui.part(instance.part(\.backdrop, ""), frame: CGRect(origin: .zero, size: viewport), z: 100) { look in
      ctx.withOpacity(look.presence) {
        ctx.addRect(CGRect(origin: .zero, size: viewport), fill: SIMD4(0, 0, 0, 0.3), layer: .glassChrome)
      }
    }
    ui.part(instance.part(\.content, ""), frame: contentFrame, z: 101) { look in
      ctx.withOpacity(look.presence) {
        self.drawPanel(ctx, contentFrame, radius: self.theme.panel.radius, layer: .glassChrome)
        let titleFrame = CGRect(x: contentFrame.minX + 20, y: contentFrame.minY + 20, width: contentFrame.width - 40, height: 22)
        self.ui.part(instance.part(\.title), frame: titleFrame) { _ in
          Surface.label(ctx, slot.title, TextStyle(.semibold, 15), x: titleFrame.minX, in: titleFrame,
                        color: ctx.palette.textPrimary, layer: .glassChrome)
        }
        if !slot.message.isEmpty {
          let messageFrame = CGRect(x: contentFrame.minX + 20, y: contentFrame.minY + 46, width: contentFrame.width - 40, height: 36)
          self.ui.part(instance.part(\.description), frame: messageFrame) { _ in
            Surface.label(ctx, slot.message, self.theme.text, x: messageFrame.minX, in: messageFrame,
                          color: ctx.palette.textSecondary, layer: .glassChrome)
          }
        }
        let buttonHeight: CGFloat = 28
        var x = contentFrame.maxX - 20
        for (index, action) in slot.actions.enumerated().reversed() {
          let style = self.dialogButtonStyle(action.kind)
          let width = ceil(self.labelWidth(action.title) + style.padding * 2)
          x -= width
          let frame = CGRect(x: x, y: contentFrame.maxY - 20 - buttonHeight, width: width, height: buttonHeight)
          let key = "action-\(index)"
          let props = DialogCloseProps(label: action.title, value: action.kind == .cancel ? "cancel" : DialogApi.confirmed,
                                       action: action.action)
          self.ui.part(instance.part(\.close, key, props), frame: frame) { look in
            self.drawButton(look, title: action.title, icon: nil, style: style, layer: .glassChrome)
          }
          x -= 8
        }
      }
    }
  }

  private func dialogButtonStyle(_ kind: DialogAction.Kind) -> ButtonStyle {
    switch kind {
    case .cancel: return theme[button: .standard]
    case .primary: return theme[button: .primary]
    case .danger: return ButtonStyle(height: 28, padding: 12, face: .solid, ink: .danger, hoverWash: 0.08, pressWash: 0.14)
    }
  }
}
