import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// A menu's or a list's rows as parts, scrolled by a scroll area when they don't all fit.
@MainActor struct KitPanelParts: PanelParts {
  let ui: ZeroKitRenderer
  let part: (PanelRow) -> AnyPart
  let scroll: ControlKeeper.ScrollAreaInstance?
  let contentHeight: CGFloat

  var includesHidden: Bool { scroll != nil }

  func list(frame: CGRect, _ draw: () -> Void) {
    guard let scroll else { return draw() }
    let content = scroll.api.layout(in: frame, content: CGSize(width: frame.width, height: contentHeight))
    ui.part(scroll.part(\.root), frame: frame) { _ in
      ui.part(scroll.part(\.viewport), frame: frame, clip: frame) { _ in
        ui.part(scroll.part(\.content), frame: content) { _ in draw() }
      }
    }
  }

  func row(_ row: PanelRow, frame: CGRect, clip: CGRect, z: Int) { ui.part(part(row), frame: frame, clip: clip, z: z) }

  func state(_ row: PanelRow, hover: Float) -> PartState {
    var state = ui.state(of: part(row).ref, isOn: false, isDisabled: !row.isEnabled)
    state.hover = hover
    return state
  }
}

extension Kit {
  func panelLook(empty: String = "No results") -> PanelLook {
    let kind = theme.segments, house = theme.house, finish = theme.finish
    return PanelLook(
      row: theme.row, glass: houseLayer, content: houseLayer, empty: empty, wash: { kind.wash($0) },
      inks: { ctx in
        let colors = ctx.palette
        return .init(row: kind.ink(ctx), destructive: colors.danger, detail: colors.textMuted, heading: colors.textMuted, empty: colors.textMuted,
                     line: colors.border)
      },
      house: { house($0, finish) },
      pill: { kind.pills($0.ctx, [Tray.Pill(frame: $0.frame)], finish, opacity: $0.opacity, glass: $0.glass, layer: $0.content) })
  }

  /// A list of rows on a floor of its own, growing out of `origin`, or shrinking back into it once it isn't open: a
  /// menu's, a select's, or that of any primitive with items. Closing, it has no parts. Call it every frame.
  ///
  /// - Parameters:
  ///   - position: Where one of a size goes. It's asked again, for less, if there isn't the room.
  ///   - content: The part it's all inside.
  /// - Returns: Whether any of it still shows.
  @discardableResult
  public func list(_ id: String, isOpen: Bool, rows: [PanelRow], highlighted: String?, minWidth: CGFloat = 0, origin: CGRect?,
                   position: (CGSize) -> PopupPosition?, content: AnyPart, row: @escaping (PanelRow) -> AnyPart) -> Bool {
    let style = theme.panel
    guard let ctx = ui.context, let panel = motion.panel(id, isOpen ? { PanelMotion(.none, style: style) } : nil) else { return false }
    var spot: PopupPosition?
    if isOpen {
      var layout = PanelLayout(rows, style: style, minWidth: minWidth, measurer: ctx.atlas)
      spot = position(CGSize(width: layout.width, height: layout.height))
      if let room = spot?.available.height, room < layout.height {
        layout = PanelLayout(rows, style: style, minWidth: minWidth, maxHeight: room, measurer: ctx.atlas)
        spot = position(CGSize(width: layout.width, height: layout.height))
      }
      if let spot {
        panel.topLeft = spot.frame.origin
        panel.origin = origin ?? spot.frame
      }
      motion.update(panel, open: spot != nil, rows: rows, highlighted: highlighted, layout: layout)
    } else {
      motion.update(panel, open: false, rows: [], highlighted: nil, layout: PanelLayout([], style: style, measurer: ctx.atlas))
    }
    guard !panel.motion.isAtRest, let layout = panel.motion.layout else { return false }

    var scroll: ControlKeeper.ScrollAreaInstance?
    if isOpen, layout.contentHeight > layout.listHeight + 0.5 {
      scroll = keeper.scrollArea("\(id)/scroll")
      panel.motion.setScroll(scroll!.state.offset.y)
    }
    var scene = PanelScene(panel.motion, layout: layout, look: panelLook(), origin: panel.origin, topLeft: panel.topLeft)
    scene.closedRadius = theme.fieldRadius
    let page = CGRect(origin: .zero, size: ctx.viewportPt)
    ui.floor(id) {
      if let spot {
        let parts = KitPanelParts(ui: ui, part: row, scroll: scroll, contentHeight: layout.contentHeight)
        if ui.part(content, frame: spot.frame, content: { _ in
          tree?.enter(ctx, .control("Menu"), nil, content, spot.frame)
          scene.draw(in: ctx, clip: page, parts: parts)
          tree?.leave()
        }) { return }
      }
      scene.draw(in: ctx, clip: page)
    }
    return true
  }
}
