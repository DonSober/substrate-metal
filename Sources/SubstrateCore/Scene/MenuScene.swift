import CoreGraphics
import ZeroKitCore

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
  /// How dark the shadow is before it opens.
  var closedShadow: Double = 0
  /// The house is on the page already (the selection bar's), so it doesn't fade in.
  var isHouseShown = false
  let appearance: Appearance

  /// The header row's icon and name, for a menu that opens over its button.
  struct Trigger {
    let id: String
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

  static func hitID(_ item: String) -> String { HitID.menuItem(item) }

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
    let shell = shell, closed = origin.height / 2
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

  /// The row under `point`, once open.
  func item(at point: CGPoint) -> MenuItem? {
    guard panel.isOpen, list(in: shell).contains(point) else { return nil }
    let gap = T.rowGap.cg / 2
    return panel.items.indices.first { row($0, in: shell).insetBy(dx: 0, dy: -gap).contains(point) }.map { panel.items[$0] }
  }

  func isOnTrigger(_ point: CGPoint) -> Bool {
    guard let trigger, let header = layout.header, !trigger.id.isEmpty else { return false }
    return header.offsetBy(dx: shell.minX, dy: shell.minY).contains(point)
  }

  /// `field`: draws the palette's text field into its rect, at an opacity.
  func draw(in ctx: RenderContext, clip: CGRect, field: ((CGRect, Float) -> Void)? = nil) {
    let shell = shell, opacity = opacity, radius = radius
    guard opacity > 0.002 else { return }
    let open = Float(max(0, min(1, panel.grow)))
    ctx.withClip(clip) {
      let shadow = Float(closedShadow) + (Float(T.shadow.value) - Float(closedShadow)) * open
      if shadow > 0 {
        ctx.addSoftShadow(shell, radiusPt: Float(radius), sigmaPt: 12, offsetYPt: 8, color: Theme.ink(shadow), opacity: opacity,
                          clipsToShape: true, layer: .cardOverlays)
      }
      switch appearance.buttons {
      case .glass:
        Chrome.glassHouse(ctx, shell, radius: radius, opacity: opacity, layer: Self.glass)
      case .web:
        Chrome.glassHouse(ctx, shell, radius: radius, opacity: opacity, layer: Self.glass)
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
        if let field, let header = layout.header {
          let rect = CGRect(x: shell.minX + header.minX, y: shell.minY + header.minY, width: max(1, target.width - 2 * header.minX),
                            height: header.height)
          let shown = max(0, open * 2 - 1)
          field(rect, shown)
          ctx.addRect(CGRect(x: shell.minX, y: rect.maxY + 1, width: shell.width, height: 0.5), fill: Theme.hairline,
                      opacity: shown, layer: Self.content)
        }
        ctx.withClip(list(in: shell)) { drawRows(ctx, shell, opacity: opacity) }
      }
      registerHits(ctx, shell)
    }
  }

  private func drawPill(_ ctx: RenderContext, _ shell: CGRect, open: Float, opacity: Float) {
    let shown = panel.pillOpacity * opacity
    guard shown > 0.002 else { return }
    let full = shell.width - 2 * MenuLayout.inset
    let width = trigger == nil ? full : min(full, closedPill + (target.width - 2 * MenuLayout.inset - closedPill) * CGFloat(open))
    let height = trigger == nil ? T.rowHeight.cg
      : PeriodBarMetrics.pillHeight + (panel.highlighted == nil ? 0 : T.rowHeight.cg - PeriodBarMetrics.pillHeight)
    let rect = CGRect(x: shell.minX + MenuLayout.inset, y: shell.minY + panel.pillOffsetY, width: width, height: height)
    // The palette's pill scrolls with its list, and goes out of sight with it.
    ctx.withClip(layout.header != nil && trigger == nil ? list(in: shell) : shell) {
      switch appearance.buttons {
      case .glass: Chrome.glassFaces(ctx, [rect], onHouse: true, opacity: shown, layer: Self.glass)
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
             opacity: 0.8 * opacity, layer: Self.content)
    text(ctx, trigger.title, MenuLayout.text, x: row.minX + Self.triggerTextX, midY: row.midY, color: Theme.mutedInk,
         opacity: max(0, open * 2 - 1))
  }

  private func drawRows(_ ctx: RenderContext, _ shell: CGRect, opacity: Float) {
    let area = list(in: shell)
    for heading in layout.headings {
      let rect = heading.rect.offsetBy(dx: shell.minX, dy: area.minY - panel.scroll)
      guard rect.maxY > area.minY, rect.minY < area.maxY else { continue }
      text(ctx, heading.title, MenuLayout.heading, x: rect.minX + T.rowPadding.cg, midY: rect.midY + 1, color: Theme.mutedInk,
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
      let strength = opacity * shown * (item.isEnabled ? 1 : Float(T.disabled.value))
      text(ctx, item.title, MenuLayout.text, x: rect.minX + T.rowPadding.cg, midY: y,
           color: Theme.mix(Theme.labelInk, Theme.ink, panel.ink(item)), opacity: strength)
      if let detail = item.detail {
        let width = MenuLayout.detail.width(detail, ctx.atlas)
        // Where it ends up from the start: the growing panel uncovers it.
        let end = shell.minX + target.width - MenuLayout.inset - T.rowPadding.cg
        text(ctx, detail, MenuLayout.detail, x: end - width, midY: y, color: Theme.mutedInk, opacity: strength)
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

  private func registerHits(_ ctx: RenderContext, _ shell: CGRect) {
    guard panel.isOpen else { return }
    ctx.registerHit(HitRegion(id: HitID.menu, rectPt: shell, zOrder: Self.zOrder, role: .menu, label: "Menu"))
    if let trigger, let header = layout.header {
      ctx.registerHit(HitRegion(id: trigger.id, rectPt: header.offsetBy(dx: shell.minX, dy: shell.minY), zOrder: Self.zOrder + 1,
                                role: .popUpButton, label: trigger.title))
    }
    let area = list(in: shell)
    for (i, item) in panel.items.enumerated() where layout.rows.indices.contains(i) {
      let rect = row(i, in: shell)
      guard rect.maxY > area.minY, rect.minY < area.maxY else { continue }
      ctx.registerHit(HitRegion(id: HitID.menuItem(item.id), rectPt: rect.insetBy(dx: 0, dy: -T.rowGap.cg / 2), clipRectPt: area,
                                zOrder: Self.zOrder + 1, role: .menuItem, label: item.title, value: item.detail,
                                isSelected: item.id == panel.highlighted, isEnabled: item.isEnabled))
    }
  }
}
