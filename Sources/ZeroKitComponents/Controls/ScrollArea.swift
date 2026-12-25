import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A clipped region that scrolls its content, with fading scrollbars. Given a `width`, what fills is that wide and text breaks at it.
  public func scrollArea(_ id: String, height: CGFloat, width: CGFloat? = nil, label: String? = nil,
                         keepsState: Bool = false, _ content: @MainActor () -> KitBox) -> KitBox {
    let inside = width.map { content().fitted(to: $0) } ?? content()
    let control = keeper.scrollArea(id, label: label, staysKept: keepsState)
    return box(CGSize(width: width ?? inside.size.width, height: height), as: .control("Scroll area"), part: control.part(\.root)) { [self] ctx, frame in
      drawScrolling(ctx, control, in: frame, content: inside.size) { draw(inside, in: $0) }
    }
  }

  /// A scroll area's parts, `draw` given where its content is now, and its bars over that.
  func drawScrolling(_ ctx: RenderContext, _ control: ControlKeeper.ScrollAreaInstance, in frame: CGRect, content size: CGSize,
                     _ draw: (CGRect) -> Void) {
    let content = control.api.layout(in: frame, content: size)
    ui.part(control.part(\.root), frame: frame) { _ in
      ui.part(control.part(\.viewport), frame: frame, clip: frame) { _ in
        ui.part(control.part(\.content), frame: content) { _ in draw(content) }
      }
      for axis in [Axis.vertical, .horizontal] {
        let key = ScrollAreaState.key(axis)
        let track = control.api.track(axis, in: frame.insetBy(dx: 2, dy: 2), thickness: 5)
        ui.part(control.part(\.scrollbar, key), frame: track) { bar in
          let handle = control.api.thumb(axis, in: track)
          ui.part(control.part(\.thumb, key), frame: handle) { look in
            var color = ctx.palette.textPrimary
            color.w = 0.22 + 0.16 * max(look.hover, look.press)
            ctx.addRect(handle, radiusPt: 2.5, fill: color, opacity: bar.presence)
          }
        }
      }
    }
  }
}
