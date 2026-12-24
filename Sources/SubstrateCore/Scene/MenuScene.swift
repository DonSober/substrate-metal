import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// Draws a menu (`MenuPanel`) as the period select is drawn: a glass house of rows with one pill
/// in it. It floats over the whole page, toolbar text included, so its glass goes on
/// `.promotedCard` and its text on `.overlay`.
@MainActor
struct MenuScene {
  typealias T = AppTokens.Menu

  let panel: MenuPanel
  let layout: MenuLayout
  /// What the house grows out of: the filter button, a row's "…", or the selection bar.
  let origin: CGRect
  /// The open panel's top left.
  let topLeft: CGPoint
  /// The pill's width while it's still the button's face.
  var closedPill: CGFloat = 0
  /// Its corners there, if it's less than fully round.
  var closedRadius: CGFloat = .infinity
  /// How dark the shadow is before it opens.
  var closedSurface: GlassSurface?
  /// The house is on the page already (the selection bar's), so it doesn't fade in.
  var isHouseShown = false
  let appearance: Appearance

  /// The header row's icon and name, for a menu that opens over its button.
  struct Trigger {
    let icon: Icon
    /// The icon's centre from the panel's top left, closed.
    let iconCentre: CGPoint
    let title: String
  }
  var trigger: Trigger?

  static let glass: RenderLayer = .promotedCard
  static let content: RenderLayer = .overlay
  /// Above the page's regions and the period select's.
  static let zOrder = 20
  /// Where the header row's text starts, from the row's left: past the filter button's icon.
  nonisolated static let triggerTextX: CGFloat = 36

  /// The open panel, at the height it has now.
  var target: CGRect { CGRect(x: topLeft.x, y: topLeft.y, width: layout.width, height: panel.height) }

  /// The house, where it is this frame.
  var shell: CGRect {
    let t = panel.grow, to = target
    func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
    return CGRect(x: mix(origin.minX, to.minX), y: mix(origin.minY, to.minY),
                  width: max(1, mix(origin.width, to.width)), height: max(1, mix(origin.height, to.height)))
  }

  private var opacity: Float { isHouseShown ? 1 : panel.opacity }
  private var radius: CGFloat {
    let shell = shell, closed = min(closedRadius, origin.height / 2)
    return min(closed + (T.radius.cg - closed) * max(0, min(1, panel.grow)), shell.height / 2)
  }

  private func list(in shell: CGRect) -> CGRect {
    CGRect(x: shell.minX, y: shell.minY + layout.listTop, width: shell.width, height: layout.listHeight)
  }

  private func row(_ i: Int, in shell: CGRect) -> CGRect {
    let r = layout.rows[i]
    return CGRect(x: shell.minX + r.minX, y: shell.minY + layout.listTop + r.minY - panel.scroll,
                  width: max(0, shell.width - 2 * MenuLayout.inset), height: r.height)
  }

  /// `field`: draws the palette's text field into its rect, at an opacity. Its rows are parts of
  /// `menu` while it's open.
  func draw(in ctx: RenderContext, clip: CGRect, controls: MenuControls? = nil, menu: OpenMenu = .commands,
            field: ((CGRect, Float) -> Void)? = nil) {
    let shell = shell, opacity = opacity, radius = radius
    // Even before it can be seen: the menu closes if its button leaves the screen.
    if let controls { renderParts(controls, menu, shell) }
    guard opacity > 0.002 else {
      // The field is there from the first frame, to take focus.
      if panel.isOpen, let field, let rect = fieldRect(shell) { field(rect, 0) }
      return
    }
    let open = Float(max(0, min(1, panel.grow)))
    ctx.withClip(clip) {
      // Out of another piece of glass, that one's preset morphs into the menu's. Else the menu's
      // shadows come in as it opens.
      let panelStyle = GlassSurface.menuPanel.style
      let style = closedSurface.map { .mix($0.style, panelStyle, open) } ?? panelStyle
      Chrome.glass(ctx, shell, radius: radius, style: style, opacity: opacity,
                   shadows: closedSurface == nil ? open : 1, layer: Self.glass)
      if appearance.buttons == .web {
        ctx.addRect(shell, radiusPt: Float(radius), fill: Theme.groupFill, border: Theme.hairline,
                    borderWidthPt: Theme.hairlineWidth, opacity: opacity, layer: Self.glass)
      }
      let veil = Float(T.veil.value) * open
      if veil > 0 {
        ctx.addRect(shell, radiusPt: Float(radius), fill: Theme.canvas, opacity: veil * opacity, layer: Self.glass)
      }
      ctx.withClip(shell) {
        drawPill(ctx, shell, open: open, opacity: opacity)
        drawTrigger(ctx, shell, open: open, opacity: opacity)
        if let field, let rect = fieldRect(shell) {
          let shown = max(0, open * 2 - 1)
          field(rect, shown)
          ctx.addRect(CGRect(x: shell.minX, y: rect.maxY + 1, width: shell.width, height: Theme.hairlineLength), fill: Theme.hairline,
                      opacity: shown, layer: Self.content)
        }
        ctx.withClip(list(in: shell)) { drawRows(ctx, shell, opacity: opacity, controls, menu) }
      }
    }
  }

  private func fieldRect(_ shell: CGRect) -> CGRect? {
    layout.header.map {
      CGRect(x: shell.minX + $0.minX, y: shell.minY + $0.minY, width: max(1, target.width - 2 * $0.minX), height: $0.height)
    }
  }

  private func drawPill(_ ctx: RenderContext, _ shell: CGRect, open: Float, opacity: Float) {
    let shown = panel.pillOpacity * opacity
    guard shown > 0.002 else { return }
    let full = shell.width - 2 * MenuLayout.inset
    let width = trigger == nil ? full : min(full, closedPill + (target.width - 2 * MenuLayout.inset - closedPill) * CGFloat(open))
    let height = trigger == nil ? T.rowHeight.cg
      : PeriodBarMetrics.pillHeight + (panel.highlighted == nil ? 0 : T.rowHeight.cg - PeriodBarMetrics.pillHeight)
    // Closed it's centred down its button, and the open panel starts that much lower.
    let lead = trigger == nil ? 0 : PeriodBarMetrics.pillLead * (1 - panel.grow)
    let rect = CGRect(x: shell.minX + MenuLayout.inset, y: shell.minY + panel.pillOffsetY + lead, width: width, height: height)
    // The palette's pill scrolls with its list, and goes out of sight with it.
    ctx.withClip(layout.header != nil && trigger == nil ? list(in: shell) : shell) {
      switch appearance.buttons {
      case .glass: Chrome.glassFaces(ctx, [rect], surface: .menuHighlight, onHouse: true, opacity: shown, layer: Self.glass)
      case .web: Chrome.pill(ctx, rect, opacity: shown, layer: Self.content)
      }
    }
  }

  private func drawTrigger(_ ctx: RenderContext, _ shell: CGRect, open: Float, opacity: Float) {
    guard let trigger, let header = layout.header else { return }
    let row = header.offsetBy(dx: shell.minX, dy: shell.minY)
    // The icon stays on its pixel, or slides to where the filter button has it.
    let from = CGPoint(x: origin.minX + trigger.iconCentre.x, y: origin.minY + trigger.iconCentre.y)
    let to = CGPoint(x: topLeft.x + MenuLayout.inset + 19, y: topLeft.y + header.midY)
    let t = CGFloat(open)
    ctx.draw(trigger.icon, center: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), color: Theme.ink,
             opacity: AppTokens.Inks.pill.alpha * opacity, layer: Self.content)
    text(ctx, trigger.title, MenuLayout.text, x: row.minX + Self.triggerTextX, midY: row.midY, color: AppTokens.Inks.menuButton.color,
         opacity: max(0, open * 2 - 1))
  }

  private func drawRows(_ ctx: RenderContext, _ shell: CGRect, opacity: Float, _ controls: MenuControls?, _ menu: OpenMenu) {
    let area = list(in: shell)
    for heading in layout.headings {
      let rect = heading.rect.offsetBy(dx: shell.minX, dy: area.minY - panel.scroll)
      guard rect.maxY > area.minY, rect.minY < area.maxY else { continue }
      text(ctx, heading.title, MenuLayout.heading, x: rect.minX + T.rowPadding.cg, midY: rect.midY + 1, color: AppTokens.Inks.commandsHeading.color,
           opacity: opacity * panel.rowOpacity(0), maxWidth: rect.width - 2 * T.rowPadding.cg)
    }
    if panel.items.isEmpty {
      text(ctx, "No commands match.", MenuLayout.text, x: area.minX + MenuLayout.inset + T.rowPadding.cg,
           midY: area.minY + T.rowHeight.cg / 2, color: Theme.mutedInk, opacity: opacity)
    }
    for (i, item) in panel.items.enumerated() where layout.rows.indices.contains(i) {
      let rect = row(i, in: shell), shown = panel.rowOpacity(i)
      guard shown > 0.002, rect.maxY > area.minY, rect.minY < area.maxY else { continue }
      let y = rect.midY - T.drift.cg * CGFloat(1 - shown)
      let look = AppTokens.States.menuRow.look(
        controls?.state(menu, item.id, isEnabled: item.isEnabled, hover: panel.ink(item))
          ?? PartState(hover: panel.ink(item), isDisabled: !item.isEnabled))
      let strength = opacity * shown * look.opacity
      Chrome.wash(ctx, rect, radius: rect.height / 2, look, opacity: opacity * shown, layer: Self.content)
      text(ctx, item.title, MenuLayout.text, x: rect.minX + T.rowPadding.cg, midY: y,
           color: Theme.ink(look.ink), opacity: strength)
      if let detail = item.detail {
        let width = MenuLayout.detail.width(detail, ctx.atlas)
        // Where it ends up from the start: the growing panel uncovers it.
        let end = shell.minX + target.width - MenuLayout.inset - T.rowPadding.cg
        text(ctx, detail, MenuLayout.detail, x: end - width, midY: y, color: AppTokens.Inks.menuRowEnd.color, opacity: strength)
      }
    }
  }

  private func text(_ ctx: RenderContext, _ string: String, _ style: TextStyle, x: CGFloat, midY: CGFloat, color: SIMD4<Float>,
                    opacity: Float, maxWidth: CGFloat? = nil) {
    guard opacity > 0.002 else { return }
    ctx.drawText(string, xPt: Float(x), yPt: Float(style.top(centringCapsOn: midY, scale: CGFloat(ctx.scale))), role: style.role,
                 sizePt: style.size, color: color, opacity: opacity, maxWidthPt: maxWidth, layer: Self.content,
                 features: style.features)
  }

  private func renderParts(_ controls: MenuControls, _ menu: OpenMenu, _ shell: CGRect) {
    guard panel.isOpen else { return }
    if let trigger, let header = layout.header {
      controls.filterTrigger(frame: header.offsetBy(dx: shell.minX, dy: shell.minY), label: trigger.title, z: Self.zOrder + 1)
    }
    let area = list(in: shell)
    controls.inList(menu, frame: area) {
      for (i, item) in panel.items.enumerated() where layout.rows.indices.contains(i) {
        let rect = row(i, in: shell)
        guard rect.maxY > area.minY, rect.minY < area.maxY else { continue }
        controls.item(menu, item.id, frame: rect.insetBy(dx: 0, dy: -T.rowGap.cg / 2), clip: area, z: Self.zOrder + 1)
      }
    }
  }
}
