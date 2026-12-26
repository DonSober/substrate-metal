import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// The design system's pages, from the last item in the rail: a sidebar of them, and the one that's open. All of it is
/// `Kit` elements in `DesignLook`'s styles, saying what's in `DesignPage`.
@MainActor final class DesignSystem: PanelPage {
  /// What's in the controls on the primitives' pages.
  private final class Demo {
    var name = "", notes = "", plan = "team", city = "", segment: String? = "day"
    var isTicked = true, isOn = true
    var tags = TokenText(tags: ["Design", "Metal", "Swift"]), code = ""
  }

  private let kit: Kit
  public var elements: Kit? { kit }
  private let demo = Demo()
  private(set) var page = DesignPage.overview
  /// Puts text on the clipboard.
  private let copy: (String) -> Void

  init(ui: ZeroKitRenderer, copy: @escaping (String) -> Void) {
    self.copy = copy
    kit = Kit(ui: ui)
    kit.theme.isLight = false
  }

  func open(_ page: DesignPage) { self.page = page }

  func draw(in ctx: RenderContext, area: CGRect) {
    ctx.addRect(area, radiusPt: Theme.panelRadius, fill: DesignLook.canvas.color(ctx))
    kit.render(ctx) {
      let pages = kit.keeper.tabs("design", DesignPage.allCases.map { NavigationItem($0.rawValue, label: $0.name) },
                                  Control(value: page.rawValue, onChange: { [weak self] key, _ in key.flatMap(DesignPage.init).map { self?.open($0) } }),
                                  label: "Design system", axis: .vertical)
      kit.draw(kit.row(.none, pages.part(\.root)) {
        sidebar(pages, height: area.height)
        kit.stack(.none, pages.part(\.panel, page.rawValue, .init())) { content(area.size) }
      }, in: area)
    }
  }

  // MARK: The sidebar

  private func sidebar(_ pages: Tabs.Instance, height: CGFloat) -> KitBox {
    kit.scrollArea("design/sidebar", height: height, width: DesignLook.sidebar) {
      kit.column(DesignLook.nav, pages.part(\.list)) {
        for (heading, group) in [("Foundations", DesignPage.foundations), ("Primitives", DesignPage.primitives)] {
          kit.row(DesignLook.navHeading) { kit.label(heading, DesignLook.note, ink: DesignLook.faint) }
          for page in group {
            kit.row(DesignLook.navItem, pages.part(\.tab, page.rawValue), isOn: page == self.page) { kit.label(page.name); kit.spacer() }
          }
        }
      }
    }
  }

  // MARK: The page

  /// The page in a column, in the middle of the panel unless the sidebar is in the way. Each page has a scroll area of its own, so it
  /// starts at its top.
  private func content(_ panel: CGSize) -> KitBox {
    let width = panel.width - DesignLook.sidebar, before = max(0, (panel.width - DesignLook.column) / 2 - DesignLook.sidebar)
    let column = min(DesignLook.column, width - before - DesignLook.margin)
    return kit.scrollArea("design/page/\(page.rawValue)", height: panel.height, width: width, label: page.title) {
      Box(.row, [body.sized(width: .fixed(column))])
        .padding(leading: before, trailing: width - before - column, top: DesignLook.top, bottom: DesignLook.bottom)
    }
  }

  private var body: KitBox {
    kit.column(DesignLook.page) {
      kit.column(DesignLook.heads) {
        kit.label(page.title, DesignLook.title, ink: DesignLook.ink, height: 32)
        if page == .overview { kit.label("The tokens and primitives behind every affectUI component.", DesignLook.subtitle, ink: DesignLook.muted, height: 20) }
      }
      kit.column(DesignLook.sections) {
        if page == .overview { overview }
        if page == .iconography { iconSet }
        if page.isPrimitive { preview }
        for section in page.sections { card(section) }
      }
      kit.row(DesignLook.turns) {
        if let page = page.previous { turn(page, isNext: false) }
        kit.spacer()
        if let page = page.next { turn(page, isNext: true) }
      }
    }
  }

  /// Goes to a page. There's no link in ZeroKitUI, so it's a button.
  private func link(_ page: DesignPage, from place: String) -> AnyPart {
    kit.keeper.button("design/\(place)/\(page.rawValue)", label: page.name) { [weak self] in self?.open(page) }.part(\.root)
  }

  private func turn(_ page: DesignPage, isNext: Bool) -> KitBox {
    kit.row(DesignLook.turn, link(page, from: isNext ? "next" : "previous")) {
      if !isNext { kit.icon(Symbol(Icon.symbolPrefix + "HugeRight" + Icon.turnedSuffix, size: 14)) }
      kit.label(page.name)
      if isNext { kit.icon(Kit.hugeicon("Right", 14)) }
    }
  }

  private func section(_ title: String?, _ intro: String? = nil, card: () -> KitBox) -> KitBox {
    kit.column(intro == nil ? DesignLook.section : DesignLook.sectionWithIntro) {
      if let title {
        kit.column(DesignLook.sectionHead) {
          kit.label(title, DesignLook.heading, ink: DesignLook.muted, height: 19)
          if let intro { kit.paragraph(intro, DesignLook.body, ink: DesignLook.muted, lineHeight: 19) }
        }
      }
      card()
    }
  }

  private func card(_ section: DesignSection) -> KitBox {
    self.section(section.title, section.intro) {
      kit.column(DesignLook.card) {
        for (i, row) in section.rows.enumerated() { self.row(row, isStriped: section.isStriped && i % 2 == 1) }
      }
    }
  }

  private func row(_ row: DesignRow, isStriped: Bool) -> KitBox {
    let id = "design/\(page.rawValue)/\(row.title)", style = isStriped ? DesignLook.stripe : DesignLook.row
    // One that plays is a button, so the keyboard and VoiceOver can play it too.
    let part = row.preview?.plays == true ? kit.keeper.button(id, label: "Play \(row.title)") { [kit] in kit.replay(id) }.part(\.root) : nil
    @MainActor func line(_ opener: KitBox? = nil) -> KitBox {
      kit.row(style, part) {
        if let preview = row.preview { kit.picture(preview, id: id) }
        kit.column(DesignLook.words) {
          kit.label(row.title, DesignLook.name, ink: DesignLook.ink, height: 19)
          kit.paragraph(row.detail, DesignLook.note, ink: DesignLook.muted, lineHeight: 17)
        }
        if let value = row.value { kit.label(value, DesignLook.note, ink: DesignLook.muted).limited(maxWidth: 260) }
        if let opener { opener }
      }
    }
    guard case .card = row.preview, let value = row.value else { return line() }
    return kit.disclosure(id, label: "Show all of \(row.title)") { trigger, isOpen in
      line(kit.row(DesignLook.opener, trigger) {
        kit.spacer()
        kit.icon(Symbol(Icon.symbolPrefix + "HugeDown" + (isOpen ? Icon.turnedSuffix : ""), size: 14))
        kit.spacer()
      })
    } details: {
      kit.column(DesignLook.opened) { kit.paragraph(value, DesignLook.note, ink: DesignLook.ink, lineHeight: 17) }
    }
  }

  // MARK: Iconography's set

  private var iconSet: KitBox {
    let names = ["Search", "Add", "Copy", "Send", "Folder", "File", "Settings", "Delete", "More", "Done", "Warning", "Chevron"]
    return section("The set", "Hugeicons Free – rounded, a 1.5px stroke, MIT. Each icon is inlined into the component as a small SVG, so an item installs alone and needs no icon package.") {
      kit.grid(DesignLook.icons, columns: 6) {
        for name in names {
          kit.column(DesignLook.iconCell) {
            kit.icon(Kit.hugeicon(name, 16), ink: DesignLook.ink)
            kit.label(name, DesignLook.note, ink: DesignLook.muted)
          }
        }
      }
    }
  }

  // MARK: The overview

  private static let counts: [(DesignPage, Int)] = [
    (.colors, 28), (.typography, 2), (.radius, 3), (.shadows, 2), (.spacing, 7), (.motion, 5), (.iconography, 4), (.focus, 1), (.layers, 5),
  ]

  @KitContent private var overview: [KitBox] {
    kit.grid(DesignLook.tiles, columns: 3) {
      for (page, count) in Self.counts {
        kit.column(DesignLook.tile, link(page, from: "tile")) {
          kit.stack(DesignLook.tilePicture) { picture(of: page) }
          kit.row(DesignLook.tileFoot) {
            kit.label(page.name, ink: DesignLook.ink)
            kit.spacer()
            kit.label("\(count)", DesignLook.body, ink: DesignLook.faint)
          }
        }
      }
    }
    section("Make it yours") { banner }
    section("Primitives") {
      kit.grid(DesignLook.links, columns: 2) {
        for page in DesignPage.primitives {
          kit.row(DesignLook.link, link(page, from: "primitive")) {
            kit.label(page.name)
            kit.spacer()
            kit.icon(Kit.hugeicon("Right", 13), ink: DesignLook.faint)
          }
        }
      }
    }
  }

  private var banner: KitBox {
    let command = "/affectui theme"
    let part = kit.keeper.button("design/theme", label: "Copy \(command)") { [weak self] in
      self?.copy(command)
      self?.kit.toast("Copied \(command)")
    }.part(\.root)
    return kit.row(DesignLook.banner, part) {
      kit.column(DesignLook.bannerWords) {
        kit.row(DesignLook.bannerTitle) {
          kit.icon(Kit.hugeicon("Sparkles", 14))
          kit.label("Match your brand in one command", DesignLook.name)
          kit.spacer()
          kit.row(DesignLook.pill) { kit.label("Free") }
        }
        kit.paragraph("Install the agent skill and run /affectui theme – colors, font and radius follow your brand.", DesignLook.body,
                      ink: DesignLook.brand.opacity(0.8), lineHeight: 19)
      }
      kit.icon(Kit.hugeicon("Right", 14))
    }
  }

  @KitContent private func picture(of page: DesignPage) -> [KitBox] {
    switch page {
    case .colors:
      kit.row(DesignLook.pieces(4)) {
        for hex: UInt32 in [0x4fb0fe, 0x7dcf9f, 0xe6c24d, 0xf2a15c, 0xff6b5f, 0xb98af0] { kit.stack(DesignLook.shape(18, 18, .round) { $0.fill = Paint(hex) }) }
      }
    case .typography:
      kit.row(DesignLook.pieces(6)) {
        kit.label("Aa", TextStyle(.medium, 26, tracking: -0.52), ink: DesignLook.ink, height: 32)
        kit.label("Aa", TextStyle(.mono, 19), ink: DesignLook.muted, height: 32)
      }
    case .radius:
      kit.row(DesignLook.pieces(8)) {
        for radius: CGFloat in [14, 10, 20] { kit.stack(DesignLook.cornerCutSmall) { kit.stack(DesignLook.corner(radius)).anchored(x: 0, y: 0) } }
      }
    case .shadows:
      kit.row(DesignLook.pieces(10)) {
        for shadows in [DesignLook.cardShadow, DesignLook.popoverShadow] {
          kit.stack(DesignLook.shape(30, 22, 6) { $0.fill = DesignLook.lifted; $0.border = DesignLook.edge; $0.shadows = shadows })
        }
      }
    case .spacing:
      kit.row(DesignLook.pieces(5)) { for width: CGFloat in [6, 12, 18, 24] { kit.stack(DesignLook.bar.with { $0.width = Size(width); $0.height = 18 }) } }
    case .motion: kit.graph(.ease, size: 40, line: 2.5)
    case .iconography:
      kit.row(DesignLook.pieces(10)) {
        kit.icon(Kit.hugeicon("Search", 18), ink: DesignLook.muted)
        kit.icon(Kit.hugeicon("Folder", 18), ink: DesignLook.muted)
        kit.mark("design/overview/agent", .still)
      }
    case .focus: kit.stack(DesignLook.shape(48, 30, 9) { $0.fill = DesignLook.surface; $0.border = DesignLook.focus; $0.borderWidth = DesignLook.ringWidth })
    case .layers:
      kit.column(DesignLook.pieces(4)) {
        for i in 0..<3 { kit.stack((i == 1 ? DesignLook.layerLit : DesignLook.layer).with { $0.width = 52; $0.height = 10; $0.radius = 3 }) }
      }
    default: []
    }
  }

  // MARK: The primitives

  @KitContent private var preview: [KitBox] {
    section("Preview") { kit.stack(DesignLook.card) { kit.stack(DesignLook.demo) { control } } }
    if let made = madeOf {
      card(DesignSection("Made of", [DesignRow("Kit", "The ready-made control", made.kit), DesignRow("Primitive", "What it does, without a look", made.primitive)]))
    }
  }

  private var madeOf: (kit: String, primitive: String)? {
    switch page {
    case .button: ("kit.button", "button")
    case .textField: ("kit.textField", "input")
    case .textArea: ("kit.textField(lines:)", "input")
    case .select: ("kit.select", "select")
    case .combobox: ("kit.combobox", "combobox")
    case .checkbox: ("kit.checkbox", "checkbox")
    case .switch: ("kit.switchControl", "switchControl")
    case .segmentedControl: ("kit.segmented", "SegmentedControl.primitive")
    case .tagInput: ("kit.tagInput", "tokenInput")
    case .otpInput: ("kit.otpInput", "otpInput")
    default: nil
    }
  }

  @KitContent private var control: [KitBox] {
    switch page {
    case .button:
      kit.row(DesignLook.demoRow) {
        kit.button("design/demo/save", "Save", variant: .primary) { [kit] in kit.toast("Saved") }
        kit.button("design/demo/cancel", "Cancel") { [kit] in kit.toast("Cancelled") }
        kit.button("design/demo/delete", "Delete", variant: .danger) { [kit] in kit.toast("Deleted") }
      }
    case .textField: kit.textField("design/demo/name", Control(demo, \.name), label: "Name", placeholder: "Ada Lovelace", width: 260)
    case .textArea: kit.textField("design/demo/notes", Control(demo, \.notes), label: "Notes", placeholder: "Anything to add?", lines: 4, width: 320)
    case .select:
      kit.select("design/demo/plan", Control(demo, \.plan), [SelectOption("free", "Free"), SelectOption("team", "Team"), SelectOption("company", "Company")],
                 label: "Plan", width: 200)
    case .combobox:
      kit.combobox("design/demo/city", Control(demo, \.city), ["Amsterdam", "Berlin", "Copenhagen", "Lisbon", "London", "Madrid", "Oslo", "Paris"].map { SelectOption($0) },
                   label: "City", placeholder: "Find a city", width: 220)
    case .checkbox: kit.checkbox("design/demo/tick", "Send me the receipt", isOn: Control(demo, \.isTicked))
    case .switch: kit.switchControl("design/demo/switch", isOn: Control(demo, \.isOn), label: "Sync")
    case .segmentedControl:
      kit.segmented("design/demo/segment", [Segment("day", "Day"), Segment("week", "Week"), Segment("month", "Month")], value: Control(demo, \.segment), label: "Range")
    case .tagInput:
      kit.tagInput("design/demo/tags", Control(demo, \.tags), label: "Topics", placeholder: "Add a topic", help: "Press Return or type a comma to add one.", width: 320)
    case .otpInput:
      kit.otpInput("design/demo/code", Control(get: { [demo] in demo.code }, set: { [demo] code, _ in demo.code = code },
                                               onCommit: { [kit] _, _ in kit.toast("Code entered") }),
                   label: "Code", groups: [3, 3], help: "Type or paste the six digits.")
    default: []
    }
  }
}
