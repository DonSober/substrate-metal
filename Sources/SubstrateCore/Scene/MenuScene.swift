import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle

/// What ZeroKit's panels are in this app: the menus' sizes, text and transitions, and a glass house of rows with one
/// pill in it, as the period select is drawn. A menu floats over the whole page, toolbar text included, so its glass goes
/// on `.promotedCard` and its text on `.overlay`.
enum MenuScene {
  static let glass: RenderLayer = .promotedCard
  static let content: RenderLayer = .overlay
  /// Above the page's regions and the period select's.
  static let zOrder = 20
  static var inset: CGFloat { PeriodBarMetrics.inset }

  static let style = PanelStyle {
    typealias T = AppTokens.Menu
    typealias C = AppTokens.Commands
    $0.inset = Size { PeriodBarMetrics.inset }
    $0.minWidth = Size(T.minWidth)
    $0.radius = Size(T.radius)
    $0.rowHeight = Size(AppTokens.Size.md)
    $0.rowGap = Size(T.rowGap)
    $0.rowPadding = Size(T.rowPadding)
    $0.detailGap = Size(T.detailGap)
    $0.drift = Size(AppTokens.Motion.distance)
    $0.stagger = Size(AppTokens.Motion.stagger)
    $0.headingHeight = Size(C.heading)
    $0.triggerHeight = Size { PeriodBarMetrics.pillHeight }
    // Past the filter button's icon.
    $0.triggerTextX = 36
    $0.triggerLead = Size { PeriodBarMetrics.pillLead }
    $0.fieldHeight = Size(C.field)
    $0.fieldWidth = Size(C.width)
    $0.rowsShown = Size(C.rows)
    $0.text = Lettering(AppTokens.Text.body)
    $0.detail = Lettering(AppTokens.Text.label.tabular)
    $0.heading = Lettering(AppTokens.Text.caption)
    $0.motions.morph = AppMotion.menuMorph
    $0.motions.follow = AppMotion.menuFollow
    $0.motions.pillFade = AppMotion.menuPillFade
    $0.motions.rowIn = AppMotion.menuRowIn
    $0.motions.fade = AppMotion.menuFade
    $0.motions.ink = AppMotion.selectInk
  }

  /// - Parameter closed: The glass it opens out of, which morphs into the menu's. Nil: the menu's shadows come in as it opens.
  @MainActor
  static func look(_ appearance: Appearance, outOf closed: GlassSurface? = nil) -> PanelLook {
    PanelLook(
      row: AppTokens.States.menuRow, glass: glass, content: content, empty: "No commands match.", lineWidth: Theme.hairlineLength,
      wash: { _ in Chrome.washColors },
      inks: { _ in
        .init(row: Theme.black, destructive: Theme.black, detail: Theme.color(.action.text.tertiary), heading: Theme.color(.action.text.tertiary),
              empty: Theme.color(.action.text.tertiary), line: Theme.color(.overlay.border.faint))
      },
      house: { shape in
        let ctx = shape.ctx, radius = Float(shape.radius), panel = GlassSurface.menuPanel.style
        Chrome.glass(ctx, shape.frame, radius: shape.radius, style: closed.map { .mix($0.style, panel, shape.open) } ?? panel,
                     opacity: shape.opacity, shadows: closed == nil ? shape.open : 1, layer: shape.glass)
        if appearance.buttons == .web {
          ctx.addRect(shape.frame, radiusPt: radius, fill: Theme.color(.overlay.background.base), border: Theme.color(.overlay.border.faint), borderWidthPt: Theme.hairlineWidth,
                      opacity: shape.opacity, layer: shape.glass)
        }
        let veil = Float(AppTokens.Menu.veil.value) * shape.open
        if veil > 0 { ctx.addRect(shape.frame, radiusPt: radius, fill: Theme.canvas, opacity: veil * shape.opacity, layer: shape.glass) }
      },
      pill: { shape in
        switch appearance.buttons {
        case .glass: Chrome.glassFaces(shape.ctx, [shape.frame], surface: .menuHighlight, onHouse: true, opacity: shape.opacity, layer: shape.glass)
        case .web: Chrome.pill(shape.ctx, shape.frame, opacity: shape.opacity, layer: shape.content)
        }
      })
  }
}

extension MenuItem {
  var row: PanelRow { PanelRow(id, title, detail: detail, section: section, isEnabled: isEnabled) }
}
