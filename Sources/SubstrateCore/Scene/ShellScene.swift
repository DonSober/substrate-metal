import CoreGraphics
import ZeroKitCore

/// The shell (`app.tsx` `.shell`): the rail of sections with the account avatar at its foot, and
/// the panel's hairline frame. The panel's content is drawn by the other scenes.
@MainActor
struct ShellScene {
  let layout: PageLayout
  let activeNav: NavItem
  let controls: PageControls

  func draw(in ctx: RenderContext) {
    Self.rail(ctx, NavItem.allCases.map { (item: $0, frame: layout.railItem($0)) }, active: activeNav, controls)

    let avatar = layout.avatar
    Self.account(ctx, in: avatar)
    ctx.registerHit(HitRegion(id: HitID.account, rectPt: avatar, role: .button, label: "Account", isInteractive: false))

    // `.panel`: a hairline inside its rounded edge.
    ctx.addRect(layout.panel, radiusPt: Theme.panelRadius, fill: .zero, border: Theme.hairline,
                borderWidthPt: Theme.hairlineWidth)
  }

  /// The sections, and the toolbar they are.
  static func rail(_ ctx: RenderContext, _ items: [(item: NavItem, frame: CGRect)], active: NavItem, _ controls: PageControls) {
    for (item, rect) in items {
      Self.item(ctx, item, in: rect, AppTokens.States.rail.look(controls, HitID.nav(item), isOn: item == active))
    }
    let bounds = items.dropFirst().reduce(items[0].frame) { $0.union($1.frame) }
    controls.rail(ctx, bounds: bounds, items: items, active: active)
  }

  /// `.rail-item`: transparent and ink at 50%; hovered or current, `--wash` and full ink.
  static func item(_ ctx: RenderContext, _ item: NavItem, in rect: CGRect, _ look: StateLook) {
    Chrome.wash(ctx, rect, radius: AppTokens.Page.railRadius.cg, look)
    Chrome.icon(ctx, .nav(item), in: rect, look)
  }

  /// Your avatar. `linear-gradient(45deg, …)`: the deeper violet at the bottom-left, the lighter at
  /// the top-right.
  static func account(_ ctx: RenderContext, in rect: CGRect) {
    ctx.addRect(rect, radiusPt: Float(rect.height / 2), fill: Theme.avatarStart, fillBottom: Theme.avatarEnd,
                gradientAxis: 4, border: Theme.avatarEdge, borderWidthPt: Theme.hairlineWidth)
  }
}
