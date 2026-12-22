import CoreGraphics
import ZeroKitUI

// Parts answered by the page, for what ZeroKitUI has no primitive for and behaviors used without one.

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

struct ButtonProps {
  var label: String
  var press: () -> Void
}

@MainActor struct AreaSlots {
  let button = Slot<AreaState, Void, ButtonProps>(
    "button", role: { _ in .button }, focus: { _ in .tabStop }, semantics: { part in Semantics { $0.label = part.props.label } },
    press: { part, _ in part.props.press() })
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

/// Options with the ones their initializer doesn't take.
func with<Options>(_ options: Options, _ set: (inout Options) -> Void) -> Options {
  var options = options
  set(&options)
  return options
}
