import CoreGraphics
import ZeroKitUI

// What the gallery needs that ZeroKitUI has no primitive for.

// MARK: Modal: a button that opens a dialog, standing in for the dialog primitive

struct ModalOptions { var open = Control(initial: false) }
struct ModalState: Equatable { var open: Bool }

@MainActor final class ModalApi {
  private let context: PrimitiveContext<ModalOptions, ModalState>
  init(_ context: PrimitiveContext<ModalOptions, ModalState>) { self.context = context }
  func setOpen(_ open: Bool, reason: ChangeReason, event: InputEvent? = nil) {
    context.change(\.open, \.open, to: open, reason: reason, event: event)
  }
}

@MainActor struct ModalSlots {
  typealias Of<Props> = Slot<ModalState, ModalApi, Props>
  let trigger = Of<Void>(
    "trigger", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics { $0.isExpanded = part.state.open; $0.controls = part.ref("panel"); $0.hasPopup = .dialog }
    },
    press: { part, event in part.api.setOpen(!part.state.open, reason: .triggerPress, event: event) })
  let panel = Of<Void>(
    "panel", role: { _ in .dialog }, present: { $0.state.open }, focus: { _ in .programmatic },
    semantics: { part in Semantics { $0.labelledBy = part.ref("title"); $0.isModal = true } },
    bind: { part in
      let returnTo = part.host.focused
      let pop = part.host.layers.push(.init(content: part.ref, isModal: true, onEscape: { event in
        part.api.setOpen(false, reason: .escapeKey, event: event)
        return true
      }))
      part.host.focus(part.ref)
      return { pop(); part.host.focus(returnTo) }
    })
  let title = Of<String>("title", role: { _ in .heading }, semantics: { part in
    Semantics { $0.label = part.props; $0.level = 2 }
  })
  let close = Of<Void>(
    "close", role: { _ in .button }, focus: { _ in .tabStop }, semantics: { _ in Semantics { $0.label = "Done" } },
    press: { part, event in part.api.setOpen(false, reason: .closePress, event: event) })
}

@MainActor let modal = definePrimitive(
  name: "modal", state: { ModalState(open: $0.open.start) }, sync: { $0.open.sync(&$1.open) },
  api: ModalApi.init, slots: ModalSlots())

// MARK: Area: parts answered by the page, for behaviors used without a primitive

struct AreaState: Equatable {}

/// What a surface is and does.
struct SurfaceProps {
  var role: Role? = .group
  var semantics = Semantics()
  var focus = FocusPolicy.none
  var onKey: (KeyPress) -> Bool = { _ in false }
  var onPointer: (PointerInput) -> Bool = { _ in false }
  var onScroll: (ScrollInput) -> Bool = { _ in false }
  var onFocus: (FocusInput) -> Void = { _ in }
  var onAction: (AccessibilityAction) -> Bool = { _ in false }
}

@MainActor struct AreaSlots {
  /// Plain text.
  let text = Slot<AreaState, Void, String>("text", role: { _ in .text }, semantics: { part in Semantics { $0.label = part.props } })
  /// Scrolls what's inside it, and is nothing by itself.
  let scroller = Slot<AreaState, Void, (ScrollInput) -> Bool>("scroller", onScroll: { part, input in part.props(input) })
  let surface = Slot<AreaState, Void, SurfaceProps>(
    "surface", role: { $0.props.role }, focus: { $0.props.focus }, semantics: { $0.props.semantics },
    onKey: { $0.props.onKey($1) }, onPointer: { $0.props.onPointer($1) }, onScroll: { $0.props.onScroll($1) },
    onFocus: { $0.props.onFocus($1) }, onAction: { $0.props.onAction($1) })
}

@MainActor let area = definePrimitive(name: "area", state: { (_: Void) in AreaState() }, api: { _ in () }, slots: AreaSlots())
typealias Area = PrimitiveInstance<Void, AreaState, Void, AreaSlots>
