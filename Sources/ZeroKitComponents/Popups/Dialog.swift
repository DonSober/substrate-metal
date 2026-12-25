import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitMotion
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

/// A question `confirm` is asking.
@MainActor final class Question {
  let control: ControlKeeper.DialogInstance
  let title: String
  let message: String
  let action: DialogAction
  /// Answered, it goes once it has faded out.
  var isAnswered = false

  init(_ control: ControlKeeper.DialogInstance, title: String, message: String, action: DialogAction) {
    self.control = control
    self.title = title
    self.message = message
    self.action = action
  }
}

extension Kit {
  private static var fade: Presence.Durations { .init(MotionToken.enter, MotionToken.exit) }

  /// A dialog opened by a control, with a title, message and actions along its bottom right. It takes no room in the page.
  ///
  /// - Parameter content: What's between its message and its actions, asked for only while it's open. It's as wide as
  ///   the dialog is inside.
  public func dialog(_ id: String, isOpen: Control<Bool>, title: String, message: String = "", actions: [DialogAction] = [.cancel],
                     keepsState: Bool = false, content: (() -> KitBox)? = nil) {
    let control = keeper.dialog(id, PopupOptions(open: isOpen, modality: .full, animation: Self.fade), staysKept: keepsState)
    drawDialog(control, title: title, message: message, actions: actions, content: content)
  }

  /// Asks a question and returns true when the danger or primary action is chosen.
  public func confirm(_ title: String, message: String = "", action: DialogAction) async -> Bool {
    let control = ZeroKitUI.alertDialog.make(id: "confirm-\(UUID().uuidString)", host: ui.runtime,
                                             options: DialogOptions(popup: PopupOptions(animation: Self.fade)))
    let question = Question(control, title: title, message: message, action: action)
    questions.append(question)
    let answer = await control.api.confirm()
    question.isAnswered = true
    ui.runtime.invalidate()
    return answer
  }

  func draw(_ question: Question, _ ctx: RenderContext) {
    drawDialog(question.control, title: question.title, message: question.message, actions: [.cancel, question.action], content: nil)
  }

  private func drawDialog(_ control: ControlKeeper.DialogInstance, title: String, message: String, actions: [DialogAction],
                          content: (() -> KitBox)?) {
    guard let ctx = ui.context, control.api.popup.state.isMounted else { return }
    let page = CGRect(origin: .zero, size: ctx.viewportPt)
    // On its floor from here, so that a popup drawn while its content is made lies on one above it.
    ui.floor(control.part(\.content, "").ref.description) {
      let box = column(theme.dialog, control.part(\.content, "")) {
        column(.kitWords) {
          column(.none, control.part(\.title)) { paragraph(title, theme.titleText, wrap: .balance) }
          if !message.isEmpty { column(.none, control.part(\.description)) { paragraph(message, ink: .secondary) } }
        }
        if let content { content() }
        if !actions.isEmpty {
          row(.kitActions) {
            spacer()
            for (index, action) in actions.enumerated() {
              let props = DialogCloseProps(label: action.title, value: action.kind == .cancel ? "cancel" : DialogApi.confirmed, action: action.action)
              button(control.part(\.close, "action-\(index)", props), ButtonFace(title: action.title), style(of: action.kind))
            }
          }
        }
      }.limited(maxWidth: page.width - 32).fitted(to: page.width - 32)
      ui.part(control.part(\.backdrop, ""), frame: page) { look in
        ctx.addRect(page, fill: SIMD4(0, 0, 0, 0.3), opacity: look.presence)
      }
      let size = box.size
      draw(box, in: CGRect(x: ((page.width - size.width) / 2).rounded(), y: ((page.height - size.height) / 2).rounded(), width: size.width,
                           height: ceil(size.height)))
    }
  }

  private func style(of kind: DialogAction.Kind) -> ButtonStyle {
    switch kind {
    case .cancel: theme[button: .standard]
    case .primary: theme[button: .primary]
    case .danger: theme.confirmDanger
    }
  }
}
