import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUIAdapter

/// Draws a panel as its motion has it this frame: a house of rows with one pill in it, somewhere between what it
/// opened from and where it's going.
///
/// It floats over the whole page, so its `PanelLook` puts it on a layer above that: a layer draws its text over all
/// its shapes, and text it shared a layer with would show through.
@MainActor
public struct PanelScene {
  /// The header row's icon and name, for a panel that opens over its button.
  public struct Trigger {
    public var icon: Symbol
    /// The icon's centre from the panel's top left, closed.
    public var iconCentre: CGPoint
    public var iconColor: SIMD4<Float>
    public var iconOpacity: Float
    public var title: String
    public var color: SIMD4<Float>

    public init(icon: Symbol, iconCentre: CGPoint, iconColor: SIMD4<Float>, iconOpacity: Float = 1, title: String, color: SIMD4<Float>) {
      self.icon = icon
      self.iconCentre = iconCentre
      self.iconColor = iconColor
      self.iconOpacity = iconOpacity
      self.title = title
      self.color = color
    }
  }

  public let panel: PanelMotion
  public let layout: PanelLayout
  public let look: PanelLook
  /// What the house grows out of.
  public let origin: CGRect
  /// The open panel's top left.
  public let topLeft: CGPoint
  /// The pill's width while it's still the button's face.
  public var closedPill: CGFloat = 0
  /// Its corners there, if it's less than fully round.
  public var closedRadius: CGFloat = .infinity
  /// The house is on the page already, so it doesn't fade in.
  public var isHouseShown = false
  public var trigger: Trigger?
  /// Where its parts stand. Its rows are one above.
  public var z = 0

  private var style: PanelStyle { panel.style }

  public init(_ panel: PanelMotion, layout: PanelLayout, look: PanelLook, origin: CGRect, topLeft: CGPoint, z: Int = 0) {
    self.panel = panel
    self.layout = layout
    self.look = look
    self.origin = origin
    self.topLeft = topLeft
    self.z = z
  }

  /// The open panel, at the height it has now.
  public var target: CGRect { CGRect(x: topLeft.x, y: topLeft.y, width: layout.width, height: panel.height) }

  /// The house, where it is this frame.
  public var shell: CGRect {
    let t = panel.grow, to = target
    func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
    return CGRect(x: mix(origin.minX, to.minX), y: mix(origin.minY, to.minY),
                  width: max(1, mix(origin.width, to.width)), height: max(1, mix(origin.height, to.height)))
  }

  private var opacity: Float { isHouseShown ? 1 : panel.opacity }
  private var radius: CGFloat {
    let shell = shell, closed = min(closedRadius, origin.height / 2)
    return min(closed + (style.radius.cg - closed) * max(0, min(1, panel.grow)), shell.height / 2)
  }

  private func list(in shell: CGRect) -> CGRect {
    CGRect(x: shell.minX, y: shell.minY + layout.listTop, width: shell.width, height: layout.listHeight)
  }

  private func row(_ i: Int, in shell: CGRect) -> CGRect {
    let r = layout.rows[i]
    return CGRect(x: shell.minX + r.minX, y: shell.minY + layout.listTop + r.minY - panel.scroll,
                  width: max(0, shell.width - 2 * style.inset.cg), height: r.height)
  }

  /// - Parameters:
  ///   - parts: Its rows are these while it's open.
  ///   - field: Draws a palette's text field into its rect, at an opacity.
  public func draw(in ctx: RenderContext, clip: CGRect, parts: (any PanelParts)? = nil, field: ((CGRect, Float) -> Void)? = nil) {
    let shell = shell, opacity = opacity, radius = radius
    // Even before it can be seen: the menu closes if its button leaves the screen.
    if let parts { renderParts(parts, shell) }
    guard opacity > 0.002 else {
      // The field is there from the first frame, to take focus.
      if panel.isOpen, let field, let rect = fieldRect(shell) { field(rect, 0) }
      return
    }
    let open = Float(max(0, min(1, panel.grow)))
    ctx.withClip(clip) {
      look.house(PanelLook.Shape(ctx: ctx, frame: shell, radius: radius, open: open, opacity: opacity, glass: look.glass, content: look.content))
      ctx.withClip(shell) {
        drawPill(ctx, shell, open: open, opacity: opacity)
        drawTrigger(ctx, shell, open: open, opacity: opacity)
        if let field, let rect = fieldRect(shell) {
          let shown = max(0, open * 2 - 1)
          field(rect, shown)
          ctx.addRect(CGRect(x: shell.minX, y: rect.maxY + 1, width: shell.width, height: look.lineWidth), fill: look.inks(ctx).line,
                      opacity: shown, layer: look.content)
        }
        ctx.withClip(list(in: shell)) { drawRows(ctx, shell, opacity: opacity, parts) }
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
    let full = shell.width - 2 * style.inset.cg
    let width = trigger == nil ? full : min(full, closedPill + (target.width - 2 * style.inset.cg - closedPill) * CGFloat(open))
    let height = trigger == nil ? style.rowHeight.cg
      : style.triggerHeight.cg + (panel.highlighted == nil ? 0 : style.rowHeight.cg - style.triggerHeight.cg)
    // Closed it's centred down its button, and the open panel starts that much lower.
    let lead = trigger == nil ? 0 : style.triggerLead.cg * (1 - panel.grow)
    let rect = CGRect(x: shell.minX + style.inset.cg, y: shell.minY + panel.pillOffsetY + lead, width: width, height: height)
    // The palette's pill scrolls with its list, and goes out of sight with it.
    ctx.withClip(layout.header != nil && trigger == nil ? list(in: shell) : shell) {
      look.pill(PanelLook.Shape(ctx: ctx, frame: rect, radius: rect.height / 2, open: open, opacity: shown, glass: look.glass, content: look.content))
    }
  }

  private func drawTrigger(_ ctx: RenderContext, _ shell: CGRect, open: Float, opacity: Float) {
    guard let trigger, let header = layout.header else { return }
    let row = header.offsetBy(dx: shell.minX, dy: shell.minY)
    // The icon stays on its pixel, or slides to where the filter button has it.
    let from = CGPoint(x: origin.minX + trigger.iconCentre.x, y: origin.minY + trigger.iconCentre.y)
    let to = CGPoint(x: topLeft.x + style.inset.cg + 19, y: topLeft.y + header.midY)
    let t = CGFloat(open)
    ctx.draw(trigger.icon, center: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), color: trigger.iconColor,
             opacity: trigger.iconOpacity * opacity, layer: look.content)
    text(ctx, trigger.title, style.text.value, x: row.minX + style.triggerTextX.cg, midY: row.midY, color: trigger.color,
         opacity: max(0, open * 2 - 1))
  }

  private func drawRows(_ ctx: RenderContext, _ shell: CGRect, opacity: Float, _ parts: (any PanelParts)?) {
    let area = list(in: shell), inks = look.inks(ctx), wash = look.wash(ctx)
    let words = style.text.value, detailText = style.detail.value
    let padding = style.rowPadding.cg, drift = style.drift.cg, scale = CGFloat(ctx.scale)
    for heading in layout.headings {
      let rect = heading.rect.offsetBy(dx: shell.minX, dy: area.minY - panel.scroll)
      guard rect.maxY > area.minY, rect.minY < area.maxY else { continue }
      text(ctx, heading.title, style.heading.value, x: rect.minX + padding, midY: rect.midY + 1, color: inks.heading,
           opacity: opacity * panel.rowOpacity(0), maxWidth: rect.width - 2 * padding)
    }
    if panel.items.isEmpty {
      text(ctx, look.empty, words, x: area.minX + style.inset.cg + padding, midY: area.minY + style.rowHeight.cg / 2, color: inks.empty,
           opacity: opacity)
    }
    for (i, item) in panel.items.enumerated() where layout.rows.indices.contains(i) {
      let rect = row(i, in: shell), shown = panel.rowOpacity(i)
      guard shown > 0.002, rect.maxY > area.minY, rect.minY < area.maxY else { continue }
      if item.isSeparator {
        ctx.addRect(CGRect(x: rect.minX + padding, y: (rect.midY * scale).rounded() / scale, width: max(0, rect.width - 2 * padding),
                           height: look.lineWidth), fill: inks.line, opacity: opacity * shown, layer: look.content)
        continue
      }
      let y = rect.midY - drift * CGFloat(1 - shown)
      let hover = panel.ink(item)
      let state = look.row.look(parts?.state(item, hover: hover) ?? PartState(hover: hover, isDisabled: !item.isEnabled))
      let strength = opacity * shown * state.opacity
      Surface.wash(ctx, rect, radius: rect.height / 2, state, wash, opacity: opacity * shown, layer: look.content)
      var ink = item.isDestructive ? inks.destructive : inks.row
      ink.w = state.ink
      let start = rect.minX + padding
      if let mark = item.mark {
        ctx.draw(mark, center: CGPoint(x: start + mark.size / 2, y: y), color: ink, opacity: strength, layer: look.content)
      }
      text(ctx, item.title, words, x: start + layout.markRoom, midY: y, color: ink, opacity: strength)
      // Where it ends up from the start: the growing panel uncovers it.
      var end = shell.minX + target.width - style.inset.cg - padding
      if let symbol = item.end {
        ctx.draw(symbol, center: CGPoint(x: end - symbol.size / 2, y: y), color: inks.detail, opacity: strength, layer: look.content)
        end -= symbol.size
      }
      if let detail = item.detail {
        text(ctx, detail, detailText, x: end - detailText.width(detail, ctx.atlas), midY: y, color: inks.detail, opacity: strength)
      }
    }
  }

  private func text(_ ctx: RenderContext, _ string: String, _ style: TextStyle, x: CGFloat, midY: CGFloat, color: SIMD4<Float>,
                    opacity: Float, maxWidth: CGFloat? = nil) {
    guard opacity > 0.002 else { return }
    ctx.drawText(string, xPt: Float(x), yPt: Float(style.drawnTop(centringCapsOn: midY, scale: CGFloat(ctx.scale))), role: style.role,
                 sizePt: style.size, color: color, opacity: opacity, maxWidthPt: maxWidth, layer: look.content,
                 features: style.features)
  }

  private func renderParts(_ parts: any PanelParts, _ shell: CGRect) {
    guard panel.isOpen else { return }
    if let trigger, let header = layout.header {
      parts.trigger(frame: header.offsetBy(dx: shell.minX, dy: shell.minY), label: trigger.title, z: z + 1)
    }
    let area = list(in: shell), gap = style.rowGap.cg
    parts.list(frame: area) {
      for (i, item) in panel.items.enumerated() where layout.rows.indices.contains(i) {
        let rect = row(i, in: shell)
        guard parts.includesHidden || (rect.maxY > area.minY && rect.minY < area.maxY) else { continue }
        parts.row(item, frame: rect.insetBy(dx: 0, dy: -gap / 2), clip: area, z: z + 1)
      }
    }
  }
}
