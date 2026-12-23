import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// A view's setups, in a menu at the end of its toggle strip. It adds nothing to the panel.
@MainActor
final class SetupMenu {
  private static let width: CGFloat = 230
  private static let row: CGFloat = 28
  private static let rule: CGFloat = 9
  /// The button's, with "Setups" on it and some to spare.
  private static let leastWidth: CGFloat = 90

  private unowned let strip: ToggleStrip
  private let view: String
  private let library = SetupLibrary.shared
  private weak var canvas: CanvasStage?
  /// Takes off a component a link brought on, which no setup has.
  var willApply: () -> Void = {}
  /// The setup last chosen or made, which names a duplicate of what's been changed since.
  private var last: String?
  /// What the menu's entries were last made from.
  private var shown: (revision: Int, current: String?)?
  private lazy var menu = ZeroKitUI.menu.make(id: "\(view).setups", host: strip.ui.runtime, options: MenuOptions([]))
  /// The button and the open menu, as last drawn.
  private var frames: [CGRect] = []

  init(strip: ToggleStrip, view: String) {
    self.strip = strip
    self.view = view
  }

  func covers(_ point: CGPoint) -> Bool { menu.api.popup.isOpen && frames.contains { $0.contains(point) } }

  func close() {
    if menu.api.popup.isOpen { menu.api.popup.close() }
  }

  /// The setup the canvas matches now.
  private func current(_ canvas: CanvasStage) -> CanvasSetup? {
    let now = canvas.setup(toggles: strip.state.on)
    let matching = library.setups(for: view).filter { $0.matches(now) }
    return matching.first { $0.name == last } ?? matching.first
  }

  private func apply(_ name: String) {
    guard let canvas, let setup = library.setups(for: view).first(where: { $0.name == name }) else { return }
    last = name
    willApply()
    strip.state.set(Set(setup.toggles))
    canvas.apply(setup)
  }

  private func entries(current: CanvasSetup?) -> [MenuEntry] {
    var entries: [MenuEntry] = library.setups(for: view).map { setup in
      let name = setup.name
      return .item(ZeroKitUI.MenuItem("setup.\(name)", label: name) { [unowned self] _ in apply(name) })
    }
    if !entries.isEmpty { entries.append(.separator) }
    entries.append(.item(ZeroKitUI.MenuItem("duplicate", label: "Duplicate") { [unowned self] _ in
      guard let canvas else { return }
      last = library.duplicate(canvas.setup(toggles: strip.state.on), named: self.current(canvas)?.name ?? last, in: view)
    }))
    let own = current.flatMap { $0.own == true ? $0.name : nil }
    entries.append(.item(ZeroKitUI.MenuItem("delete", label: own.map { "Delete “\($0)”" } ?? "Delete",
                                  isDisabled: own == nil) { [unowned self] _ in
      if let own { library.delete(own, in: view) }
    }))
    if let failure = library.failure { entries.append(.item(ZeroKitUI.MenuItem("failure", label: failure, isDisabled: true))) }
    return entries
  }

  private static func height(_ entry: MenuEntry) -> CGFloat {
    if case .separator = entry { return rule }
    return row
  }

  /// The button, at the right end of the strip's `bar`, and the menu while it's open. Where the
  /// toggles leave no room for it, it goes on the canvas's top-left corner.
  func draw(_ ctx: RenderContext, in bar: CGRect, canvas: CanvasStage) {
    self.canvas = canvas
    let current = current(canvas)
    if shown?.revision != library.revision || shown?.current != current?.name {
      shown = (library.revision, current?.name)
      // Its right edge under the button's, so it stays off the panel.
      menu.setOptions(MenuOptions(entries(current: current),
                                  popup: PopupOptions(placement: PopupPlacement(side: .bottom, align: .end, sideOffset: 4))))
    }
    let ui = strip.ui, scale = CGFloat(ctx.scale)
    func text(_ s: String, x: CGFloat, midY: CGFloat, color: SIMD4<Float>, layer: RenderLayer) {
      _ = ctx.drawText(s, xPt: Float(x), yPt: DialStyle.top(centringCapsOn: midY, size: 13, scale: scale),
                       role: .systemMedium, sizePt: 13, color: color, layer: layer)
    }
    func measure(_ s: String) -> CGFloat { ctx.atlas.measureWidth(text: s, role: .systemMedium, sizePt: 13) }
    func fitted(_ s: String, to width: CGFloat) -> String {
      guard measure(s) > width else { return s }
      var cut = s
      while !cut.isEmpty, measure(cut + "…") > width { cut.removeLast() }
      return cut + "…"
    }
    let room = bar.maxX - strip.end
    let fits = room >= Self.leastWidth
    let title = fitted(current?.name ?? "Setups", to: (fits ? room : Self.width) - 36)
    let width = (measure(title) + 36).rounded(.up)
    let button = CGRect(x: fits ? bar.maxX - width : bar.minX + 8, y: fits ? bar.minY : bar.maxY + 16, width: width,
                        height: ToggleStrip.height)
    frames = [button]
    ui.part(menu.part(\.trigger, "", .init(label: current.map { "Setups, \($0.name)" } ?? "Setups")), frame: button,
            z: 10) { look in
      ctx.addRect(button, radiusPt: 8, fill: look.isHovered || menu.api.popup.isOpen ? DialStyle.surfaceHover
                    : DialStyle.surface)
      if look.showsFocus {
        ctx.addRect(button.insetBy(dx: -2, dy: -2), radiusPt: 10, fill: .zero, border: DialStyle.focus, borderWidthPt: 2)
      }
      text(title, x: button.minX + 12, midY: button.midY, color: DialStyle.textLabel, layer: .baseChrome)
      _ = ctx.drawSymbol("chevron.down", centerXPt: Float(button.maxX - 13), centerYPt: Float(button.midY), pointSize: 10,
                         role: .semibold, color: DialStyle.textSecondary)
    }
    let entries = menu.api.entries(in: "")
    let size = CGSize(width: Self.width, height: entries.reduce(10) { $0 + Self.height($1) })
    guard let place = menu.api.position(of: "", for: size, inset: 5) else { return }
    ui.part(menu.part(\.content, ""), frame: place.frame, z: 200) { look in
      let box = look.frame
      if menu.api.popup.isOpen { frames.append(box) }
      ctx.withOpacity(look.presence) {
        DialBuilder.card(ctx, box, layer: .popover)
        var y = box.minY + 5
        for (i, entry) in entries.enumerated() {
          let frame = CGRect(x: box.minX + 5, y: y, width: box.width - 10, height: Self.height(entry))
          y = frame.maxY
          guard case .item(let item) = entry else {
            ui.part(menu.part(\.separator, "\(i)"), frame: frame) { _ in
              ctx.addRect(CGRect(x: frame.minX + 4, y: frame.midY, width: frame.width - 8, height: 1),
                          fill: DialStyle.border, layer: .popover)
            }
            continue
          }
          ui.part(menu.part(\.item, item.key), frame: frame) { look in
            if menu.api.isHighlighted(item.key) {
              ctx.addRect(frame, radiusPt: 6, fill: DialStyle.surfaceHover, layer: .popover)
            }
            if item.key == current.map({ "setup.\($0.name)" }) {
              text("✓", x: frame.minX + 8, midY: frame.midY, color: DialStyle.textPrimary, layer: .popover)
            }
            text(fitted(item.label, to: frame.width - 32), x: frame.minX + 24, midY: frame.midY,
                 color: look.isDisabled ? DialStyle.textTertiary : DialStyle.textPrimary, layer: .popover)
          }
        }
      }
    }
  }
}
