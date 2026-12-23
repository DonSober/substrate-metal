import CoreGraphics
import ZeroKitCore

/// The shell (`app.tsx` `.shell`): the rail of sections with the account avatar at its foot, and
/// the panel's hairline frame. The panel's content is drawn by the other scenes.
@MainActor
struct ShellScene {
  let layout: PageLayout
  let activeNav: NavItem
  let hover: HoverFades
  let controls: PageControls

  func draw(in ctx: RenderContext) {
    for item in NavItem.allCases {
      let rect = layout.railItem(item)
      let id = HitID.nav(item)
      Self.item(ctx, item, in: rect, lit: item == activeNav ? 1 : hover.progress(id))
    }
    let items = NavItem.allCases.map { (item: $0, frame: layout.railItem($0)) }
    let bounds = items.dropFirst().reduce(items[0].frame) { $0.union($1.frame) }
    controls.rail(ctx, bounds: bounds, items: items, active: activeNav)

    let avatar = layout.avatar
    Self.account(ctx, in: avatar)
    ctx.registerHit(HitRegion(id: HitID.account, rectPt: avatar, role: .button, label: "Account", isInteractive: false))

    // `.panel`: a hairline inside its rounded edge.
    ctx.addRect(layout.panel, radiusPt: Theme.panelRadius, fill: .zero, border: Theme.hairline,
                borderWidthPt: Theme.hairlineWidth)
  }

  /// `.rail-item`: transparent and ink at 50%; hovered or current (`lit`), `--wash` and full ink.
  static func item(_ ctx: RenderContext, _ item: NavItem, in rect: CGRect, lit: Float) {
    if lit > 0.002 {
      ctx.addRect(rect, radiusPt: Float(AppTokens.Page.railRadius.value), fill: Theme.wash, opacity: lit)
    }
    ctx.draw(.nav(item), center: CGPoint(x: rect.midX, y: rect.midY), color: Theme.ink,
             opacity: AppTokens.Inks.railIcon.alpha(hover: lit, by: AppTokens.Palette.railIconHover))
  }

  /// Your avatar. `linear-gradient(45deg, …)`: the deeper violet at the bottom-left, the lighter at
  /// the top-right.
  static func account(_ ctx: RenderContext, in rect: CGRect) {
    ctx.addRect(rect, radiusPt: Float(rect.height / 2), fill: Theme.avatarStart, fillBottom: Theme.avatarEnd,
                gradientAxis: 4, border: Theme.avatarEdge, borderWidthPt: Theme.hairlineWidth)
  }
}
