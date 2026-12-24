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
  private static let fade = Presence.Durations(enter: 0.2, exit: 0.12)

  /// A dialog opened by a control, with a title, message and actions along its bottom right. It takes no room in the page.
  ///
  /// - Parameter content: What's between its message and its actions, asked for only while it's open. It's as wide as
  ///   the dialog is inside.
  @discardableResult
  public func dialog(_ id: String, isOpen: Control<Bool>, title: String, message: String = "", actions: [DialogAction] = [.cancel],
                     keepsState: Bool = false, content: (@MainActor () -> KitBox)? = nil) -> KitBox {
    let control = keeper.dialog(id, PopupOptions(open: isOpen, modality: .full, animation: Self.fade), staysKept: keepsState)
    // One further up than its page's popups: a menu it was opened from is still closing under it.
    float(lift: 1) { [self] in drawDialog($0, $1, control, title: title, message: message, actions: actions, content: content) }
    return box(.zero) { _, _ in }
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

  func draw(_ question: Question, _ ctx: RenderContext, _ page: CGRect) {
    drawDialog(ctx, page, question.control, title: question.title, message: question.message, actions: [.cancel, question.action], content: nil)
  }

  private func drawDialog(_ ctx: RenderContext, _ page: CGRect, _ control: ControlKeeper.DialogInstance, title: String, message: String,
                          actions: [DialogAction], content: (@MainActor () -> KitBox)?) {
    guard control.api.popup.state.isMounted else { return }
    let place = place(), padding = theme.dialogPadding.cg, width = min(theme.dialogWidth.cg, page.width - 32), inner = width - 2 * padding
    let heading = ctx.atlas.layout(Paragraph(title, theme.titleText, wrap: .balance), widthPt: inner)
    let words = message.isEmpty ? nil : ctx.atlas.layout(Paragraph(message, theme.text), widthPt: inner)
    let inside = content?().fitted(to: inner)
    let faces = actions.map { action in
      let face = ButtonFace(title: action.title), style = style(of: action.kind)
      return (action: action, face: face, style: style, size: size(face, style))
    }
    let bar = faces.reduce(0) { max($0, $1.size.height) }
    var height = 2 * padding + heading.size.height
    if let words { height += 6 + words.size.height }
    if let inside { height += 16 + inside.size.height }
    if bar > 0 { height += 20 + bar }
    height = ceil(height)
    let frame = CGRect(x: ((page.width - width) / 2).rounded(), y: ((page.height - height) / 2).rounded(), width: width, height: height)

    ui.part(control.part(\.backdrop, ""), frame: page, z: place.z) { look in
      ctx.addRect(page, fill: SIMD4(0, 0, 0, 0.3), opacity: look.presence, layer: place.glass)
    }
    ui.part(control.part(\.content, ""), frame: frame, z: place.z + 1) { look in
      let shown = look.presence
      @MainActor func body() {
        theme.house(PanelLook.Shape(ctx: ctx, frame: frame, radius: theme.dialogRadius.cg, glass: place.glass, content: place.content), finish)
        let x = frame.minX + padding
        var y = frame.minY + padding
        @MainActor func paragraph(_ lines: ParagraphLayout, _ color: SIMD4<Float>, _ part: AnyPart) {
          let area = CGRect(x: x, y: y, width: inner, height: lines.size.height)
          ui.part(part, frame: area) { _ in ctx.drawParagraph(lines, xPt: Float(x), yPt: Float(y), color: color, layer: place.content) }
          y = area.maxY
        }
        paragraph(heading, ctx.palette.textPrimary, control.part(\.title))
        if let words {
          y += 6
          paragraph(words, ctx.palette.textSecondary, control.part(\.description))
        }
        if let inside { draw(inside, in: CGRect(x: x, y: y + 16, width: inner, height: inside.size.height), layer: place.content) }
        var right = frame.maxX - padding
        for (index, item) in faces.enumerated().reversed() {
          let button = CGRect(x: right - item.size.width, y: frame.maxY - padding - bar / 2 - item.size.height / 2, width: item.size.width,
                              height: item.size.height)
          let props = DialogCloseProps(label: item.action.title, value: item.action.kind == .cancel ? "cancel" : DialogApi.confirmed,
                                       action: item.action.action)
          ui.part(control.part(\.close, "action-\(index)", props), frame: button) { look in
            drawButton(look, look.semantics.isBusy ? ButtonFace(title: "…") : item.face, item.style, layer: place.content)
          }
          right = button.minX - 8
        }
      }
      ctx.withOpacity(shown) { ctx.withScale(0.96 + 0.04 * shown, pivotPt: CGPoint(x: frame.midX, y: frame.midY), body) }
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
