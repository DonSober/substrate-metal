import CoreGraphics
import ZeroKitUI
import ZeroKitUIAdapter

/// Two scroll areas: rows that scroll both ways, with a button in each, and a log that keeps its end
/// in view as it grows.
@MainActor final class ScrollExample {
  typealias Instance = PrimitiveInstance<ScrollAreaOptions, ScrollAreaState, ScrollAreaApi, ScrollAreaSlots>

  private let ui: ZeroKitRenderer
  let rows, log: Instance
  private(set) var lines = 12
  private(set) var chosen = 0

  private static let fade = Presence.Durations(enter: 0.12, exit: 0.2)
  private static let thickness: CGFloat = 10

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    rows = scrollArea.make(id: "rows", host: ui.runtime, options: ScrollAreaOptions {
      $0.label = "Releases"
      $0.fade = Self.fade
    })
    log = scrollArea.make(id: "log", host: ui.runtime, options: ScrollAreaOptions {
      $0.label = "Log"
      $0.type = .auto
      $0.stickToEnd = true
    })
  }

  func render(_ draw: Draw) {
    draw.string("Scroll area", x: 24, y: 364, muted: true)
    area(draw, rows, box: CGRect(24, 376, 300, 128), content: CGSize(width: 420, height: 20 * 30)) { [unowned self] origin in
      for index in 0..<20 {
        let frame = CGRect(origin.minX + 6, origin.minY + CGFloat(index) * 30 + 3, 140, 24)
        ui.part(draw.area.part(\.button, "row-\(index)", .init(label: "Release \(index + 1)", press: { [unowned self] in chosen = index + 1 })),
                frame: frame) { draw.button($0, "Release \(index + 1)") }
        draw.string("Notes that run on past the edge of the view", x: frame.maxX + 12, y: frame.midY, muted: true)
      }
    }
    ui.part(draw.area.part(\.button, "append", .init(label: "Add line", press: { [unowned self] in lines += 1 })),
            frame: CGRect(588, 352, 88, 22)) { draw.button($0, "Add line") }
    area(draw, log, box: CGRect(376, 376, 300, 128), content: CGSize(width: 300, height: CGFloat(lines) * 22)) { origin in
      for line in 0..<lines {
        draw.string("Line \(line + 1)", x: origin.minX + 12, y: origin.minY + CGFloat(line) * 22 + 11)
      }
    }
  }

  private func area(_ draw: Draw, _ instance: Instance, box: CGRect, content: CGSize, render: (CGRect) -> Void) {
    let api = instance.api
    let origin = api.layout(in: box, content: content)
    draw.well(box)
    ui.part(instance.part(\.root), frame: box) { _ in
      ui.part(instance.part(\.viewport), frame: box, clip: box) { look in
        ui.part(instance.part(\.content), frame: origin) { _ in render(origin) }
        draw.ring(look.frame.insetBy(dx: 3, dy: 3), look.showsFocus)
      }
      // ZeroKit draws a layer's text over all its shapes, so what lies over the content goes a layer up.
      var above = draw
      above.layer = .promotedCard
      for axis in [Axis.horizontal, .vertical] {
        let key = ScrollAreaState.key(axis), track = api.track(axis, in: box, thickness: Self.thickness)
        ui.part(instance.part(\.scrollbar, key), frame: track) { look in
          above.ctx.withOpacity(look.presence) {
            ui.part(instance.part(\.thumb, key), frame: api.thumb(axis, in: track)) {
              above.fill($0.frame.insetBy(dx: 2, dy: 2), above.colors.borderStrong, radius: 3)
            }
          }
        }
      }
      // Only a view that follows its end has a way back to it.
      guard instance === log else { return }
      ui.part(instance.part(\.scrollToEnd), frame: CGRect(box.midX - 45, box.maxY - 30, 90, 24), z: 1) { look in
        above.panel(look.frame)
        above.string("Latest ↓", x: look.frame.minX + 18, y: look.frame.midY)
        above.ring(look.frame, look.showsFocus)
      }
    }
  }
}
