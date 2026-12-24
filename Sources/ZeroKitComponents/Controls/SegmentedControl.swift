import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// One choice of a segmented control, a radio group or a row of tabs.
public struct Segment: Hashable, Sendable {
  public var key: String
  public var title: String
  public var isDisabled: Bool

  public init(_ key: String, _ title: String? = nil, isDisabled: Bool = false) {
    self.key = key
    self.title = title ?? key
    self.isDisabled = isDisabled
  }

  var item: NavigationItem { NavigationItem(key, label: title, isDisabled: isDisabled) }
}

extension Kit {
  /// A row of segments, one chosen.
  public func segmented(_ id: String, _ choices: [Segment], value: Control<String?>, label: String? = nil,
                        isDisabled: Bool = false, keepsState: Bool = false) -> KitBox {
    let control = keeper.segmented(id, choices.map(\.item), value, label: label, isDisabled: isDisabled, staysKept: keepsState)
    return box(segmentsSize(choices)) { [self] frame, layer in
      ui.part(control.part(\.root), frame: frame) { _ in
        drawSegments(id, choices, chosen: control.state.value, in: frame, layer: layer) { control.part(\.item, $0) }
      }
    }
  }

  func segmentsSize(_ choices: [Segment]) -> CGSize {
    let kind = theme.segments, text = kind.text
    let words = choices.reduce(0) { $0 + labelWidth($1.title, text) + 2 * kind.pillPadding }
    return CGSize(width: words + kind.gap * CGFloat(max(0, choices.count - 1)) + 2 * kind.padding, height: kind.height)
  }

  /// A tray of segments, with one pill that slides to the chosen one.
  func drawSegments(_ id: String, _ choices: [Segment], chosen: String?, in frame: CGRect, layer: RenderLayer, part: (String) -> AnyPart) {
    guard let ctx = ui.context else { return }
    let kind = theme.segments, text = kind.text, content = kind.content(finish, layer)
    var x = frame.minX + kind.padding
    let frames = choices.map { choice in
      let width = labelWidth(choice.title, text) + 2 * kind.pillPadding
      defer { x += width + kind.gap }
      return CGRect(x: x, y: frame.midY - kind.pillHeight / 2, width: width, height: kind.pillHeight)
    }
    kind.house(ctx, frame, finish, layer: layer)
    if let index = choices.firstIndex(where: { $0.key == chosen }) {
      let at = min(max(0, CGFloat(motion.eased(id, .slide, to: Double(index), theme.motions.slide))), CGFloat(choices.count - 1))
      let from = Int(at)
      kind.pills(ctx, [Tray.Pill(frame: mix(frames[from], frames[min(from + 1, choices.count - 1)], at - CGFloat(from)))], finish, layer: layer)
    }
    let ink = kind.ink(ctx), wash = kind.wash(ctx)
    for (choice, frame) in zip(choices, frames) {
      ui.part(part(choice.key), frame: frame) { visuals in
        var state = visuals.state
        state.isOn = choice.key == chosen
        let look = theme.segment.look(state)
        Surface.wash(ctx, frame, radius: frame.height / 2, look, wash, opacity: look.opacity, layer: content)
        drawRing(frame, amount: state.focus, radius: frame.height / 2, layer: content)
        var ink = ink
        ink.w *= look.ink
        ctx.withScale(look.size, pivotPt: CGPoint(x: frame.midX, y: frame.midY)) {
          write(ctx, choice.title, text, x: frame.minX + kind.pillPadding, midY: frame.midY, ink, opacity: look.opacity, layer: content)
        }
      }
    }
  }
}
