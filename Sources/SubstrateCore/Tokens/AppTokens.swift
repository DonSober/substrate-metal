import Foundation
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore

/// Every design value a component reads by name, grouped by the component that owns it. Each
/// falls back to the value the web reference uses (`styles.css`); `component-tokens.json`
/// (written by the inspector's Save) overrides it.
public enum AppTokens {
  /// `component-tokens.json`: the checked-in one when running from the source tree, which Save writes to,
  /// else the copy bundled with the build.
  public static let file = TokenFile(
    PresetFile.url(checkedIn: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Resources/component-tokens.json")),
    bundled: Bundle.module.url(forResource: "component-tokens", withExtension: "json"))

  /// The sizes components share. Every other size is its component's own, with no scale to fit: what's round it decides it.
  public enum Size {
    public static let sm = Token("size.sm", "Small control", 26, 16...42, help: "The height of the buttons inside a tray, and of the period list's rows.")
    public static let md = Token("size.md", "Medium control", 28, 20...44, help: "The height of menu rows and Show more.")
    public static let lg = Token("size.lg", "Large control", 32, 24...48,
                                 help: "The height of the period bar's and the toolbar's controls. New invoice is 2 pt shorter.")
    public static let icon = Token("size.icon", "Icon", 16, 10...28, help: "A status's icon, and a checkbox.")
    public static let hairline = Token("size.hairline", "Hairline", 0.5, 0.1...2, step: 0.1, help: "How thick the thin lines round things are.")
    public static let focusRing = Token("size.focusRing", "Focus ring", 1.5, 0.5...4, step: 0.5,
                                        help: "How thick the ring round the control the keyboard is on is.")

    public static let all: [Token] = [sm, md, lg, icon, hairline, focusRing]
  }

  /// How far, how small and how much later things move, beside the eight ways they do (`MotionToken`).
  public enum Motion {
    public static let stagger = Token("motion.stagger", "Stagger", 40, 0...200, step: 5, unit: "ms", help: "How long after one row the next starts to show.")
    public static let distance = Token("motion.distance", "Distance", 12, 0...48, help: "How far things travel as they fade in and out.")
    public static let enterScale = Token("motion.enterScale", "Enter size", 0.96, 0.5...1, step: 0.01, unit: "×",
                                         help: "How small things are as they start to come in, and once they've gone.")
    public static let pressScale = Token("motion.pressScale", "Press size", 0.94, 0.5...1, step: 0.01, unit: "×",
                                         help: "How small what's on a button gets while it's pressed.")

    public static let all: [Token] = [stagger, distance, enterScale, pressScale]
  }

  /// Text styles. `.tabular` is for figures that change in place, `.strong` for a title over its own text. A size or a weight that
  /// measures into a layout (a column's width) moves it.
  public enum Text {
    public static let caption = TextToken("text.caption", "Caption", TextStyle(.medium, 11), help: "Under or beside something else: a row's second line, days, months, years.")
    public static let label = TextToken("text.label", "Label", TextStyle(.medium, 12), help: "What names something: columns, headings, counts, keys.")
    public static let body = TextToken("text.body", "Body", TextStyle(.medium, 13), help: "What's read and pressed: rows, menus, buttons, dates.")
    public static let title = TextToken("text.title", "Title", TextStyle(.medium, 15), help: "Over a whole page or panel.")

    static let all = [caption, label, body, title]
  }

  /// What belongs to no one component.
  public enum Page {
    /// Half a control's height is as round as one gets, so the range stops there.
    public static let controlRadius = Token("page.controlRadius", "Control radius", 16, 0...16, step: 0.5,
                                    help: "The corner radius of the controls round their buttons, up to a full round end.")
    public static let panelRadius = Token("page.panelRadius", "Panel radius", 19, 0...48, step: 0.5,
                                    help: "The corner radius of the panel the page is in.")
    /// The rail's own story tunes this one.
    public static let railRadius = Token("page.railRadius", "Rail item radius", 10, 0...18, step: 0.5,
                                    help: "The corner radius behind the rail's current section, and one under the pointer.")


    public static let all: [Token] = [controlRadius, panelRadius, railRadius]
  }

  /// The house round a row of elements (`ZeroKitStyle/Tray.swift`). It has no space between them: each brings its own.
  public enum Tray {
    public static let padding = Token("tray.padding", "Tray padding", 3, 0...8,
                              help: "How near a tray's ends what it holds comes. Open lists keep their rows as far in.")
    public static let wordPadding = Token("tray.wordPadding", "Word padding", 6, 0...20,
                              help: "The space a word between pills, like “to”, brings on each side.")

    public static let all: [Token] = [padding, wordPadding]
  }

  /// The raised shape an element is on.
  public enum Pill {
    public static let padding = Token("pill.padding", "Pill padding", 10, 4...24,
                              help: "The space a pill brings on each side of its text or icon.")
    public static let gap = Token("pill.gap", "Pill gap", 3, 0...12,
                              help: "The space between pills that belong together: the pager's arrows, the filter chips. Under 2.5 their glass flows together.")

    public static let all: [Token] = [padding, gap]
  }

  /// `DocRow` (`.doc-row`, `.doc-cell-*`).
  public enum DocRow {
    public static let height = Token("docRow.height", "Height", 52, 32...96,
                                    help: "The row's height.")
    public static let radius = Token("docRow.radius", "Radius", 10, 0...26, step: 0.5,
                                    help: "The corner radius of the row's hover and selection fills.")
    public static let primaryCentre = Token("docRow.primaryCentre", "Primary line", 18, 6...60, step: 0.5,
                                    help: "How far down the row its first line of text is centred.")
    public static let secondaryCentre = Token("docRow.secondaryCentre", "Secondary line", 34, 6...80, step: 0.5,
                                    help: "How far down the row its second line of text is centred.")
    public static let avatar = Token("docRow.avatar", "Avatar", 28, 12...48,
                                    help: "The client avatar's size.")
    public static let avatarGap = Token("docRow.avatarGap", "Avatar gap", 8, 0...24,
                                    help: "The space between the avatar and the client's name.")
    public static let ring = Token("docRow.ring", "Ring", 14, 8...28,
                                    help: "The size of the ring showing the share paid.")
    public static let ringGap = Token("docRow.ringGap", "Ring gap", 7, 0...20,
                                    help: "The space between the ring and its text.")
    public static let statusGap = Token("docRow.statusGap", "Status gap", 4, 0...16,
                                    help: "The space between the status icon and its text.")
    public static let checkboxRadius = Token("docRow.checkboxRadius", "Checkbox radius", 5, 0...12, step: 0.5,
                                    help: "The checkbox's corner radius.")
    public static let moreInset = Token("docRow.moreInset", "Menu inset", 14, 0...32,
                                    help: "How far the row's menu button sits from its end.")
    public static let statusScale = Token("docRow.statusScale", "Swap size", 0.5, 0...1, step: 0.05, unit: "×",
                                    help: "How small the old status icon shrinks before the new one grows in from there.")
    public static let letterStagger = Token("docRow.letterStagger", "Letter stagger", 0.05, 0...0.3, step: 0.01, unit: "",
                                    help: "How long after one letter the next starts to rise when a text changes, as a share of the Letters transition. Headings use it too.")
    public static let letterSpread = Token("docRow.letterSpread", "Letter spread", 0.25, 0...1, step: 0.05, unit: "",
                                    help: "The longest a text's letters can take to all start, as a share of the Letters transition. Long texts stagger less to fit it.")

    /// Half the button's 26 pt is as round as it gets.
    public static let menuRadius = Token("docRow.menuRadius", "Menu button radius", 8, 0...13, step: 0.5,
                                    help: "The corner radius of the row's menu button under the pointer.")

    public static let all: [Token] = [
      height, radius, primaryCentre, secondaryCentre, avatar, avatarGap, ring, ringGap, statusGap,
      checkboxRadius, moreInset, menuRadius, statusScale, letterStagger, letterSpread,
    ]
    /// The row's own. The rest are its parts', each tuned in that part's story.
    static let own: [Token] = [
      height, radius, primaryCentre, secondaryCentre, avatarGap, ringGap, moreInset, menuRadius, letterStagger, letterSpread,
    ]
  }

  /// `SelectionBarLayout` (`.selection-bar*`).
  public enum SelectionBar {
    public static let height = Token("selectionBar.height", "Height", 46, 32...72, help: "The bar's height.")
    public static let padding = Token("selectionBar.padding", "End padding", 8, 0...24,
                                      help: "The space between the bar's ends and what's in it.")
    public static let countPadding = Token("selectionBar.countPadding", "Count padding", 10, 0...24,
                                           help: "The space either side of the count.")
    public static let gap = Token("selectionBar.gap", "Gap", 8, 0...24, help: "The space between the buttons.")
    public static let buttonHeight = Token("selectionBar.buttonHeight", "Button height", 30, 20...48,
                                           help: "The buttons' height, and how wide the round ones are.")
    public static let buttonPadding = Token("selectionBar.buttonPadding", "Button padding", 13, 0...24,
                                            help: "The space inside the Actions button's ends.")
    public static let bottomInset = Token("selectionBar.bottomInset", "Under the selection bar", 16, 0...48,
                                          help: "How far the bar floats above the page's bottom edge.")

    public static let all: [Token] = [
      height, padding, countPadding, gap, buttonHeight, buttonPadding, bottomInset,
    ]
  }

  /// `PeriodSelectMetrics` (`playground/glass-select.tsx`).
  public enum PeriodSelect {
    public static let openWidth = Token("periodSelect.openWidth", "Open width", 124, 96...240,
                                        help: "How wide the select opens.")
    public static let rowGap = Token("periodSelect.rowGap", "Row gap", 2, 0...12, help: "The space between rows.")
    public static let checkInset = Token("periodSelect.checkInset", "Check inset", 5, 0...20,
                                         help: "How far the check sits from the row's end.")

    public static let all: [Token] = [openWidth, rowGap, checkInset]
  }

  /// A menu's panel and rows (`MenuScene.style`): the filter menu, a row's menu and the ⌘ Actions palette.
  public enum Menu {
    public static let minWidth = Token("menu.minWidth", "Least width", 140, 80...280,
                              help: "The narrowest a menu opens. It widens to fit its longest row.")
    public static let radius = Token("menu.radius", "Radius", 16, 4...28, step: 0.5, help: "The open panel's corner radius.")
    public static let rowGap = Token("menu.rowGap", "Row gap", 2, 0...12, help: "The space between rows.")
    public static let rowPadding = Token("menu.rowPadding", "Row padding", 10, 4...24,
                              help: "The space between a row's ends and its text.")
    public static let detailGap = Token("menu.detailGap", "Detail gap", 16, 4...48,
                              help: "The least space between a row's name and what's at its end.")
    public static let offset = Token("menu.offset", "Offset", 6, 0...24,
                              help: "How far a row's menu opens from its button.")
    public static let veil = Token("menu.veil", "Veil", 0.6, 0...1, step: 0.05, unit: "",
                              help: "How much of the canvas colour lies behind the rows, so the page under the glass doesn't get in their way. 0 is the bare glass.")

    public static let all: [Token] = [minWidth, radius, rowGap, rowPadding, detailGap, offset, veil]
    /// Every menu's, tuned in FilterMenu; and the one that only a row's menu shows.
    static let shared: [Token] = [minWidth, radius, rowGap, rowPadding, detailGap, veil]
    static let rowOnly: [Token] = [offset]
  }

  /// What the ⌘ Actions palette adds to a menu.
  public enum Commands {
    public static let width = Token("commands.width", "Width", 360, 240...640, help: "The palette's width.")
    public static let field = Token("commands.field", "Field height", 38, 26...60, help: "The height of the field you type in.")
    public static let heading = Token("commands.heading", "Heading height", 24, 14...44, help: "The height of the names over groups of rows.")
    public static let rows = Token("commands.rows", "Rows shown", 9, 3...20, unit: "rows",
                              help: "How many rows show before the list scrolls.")

    public static let all: [Token] = [width, field, heading, rows]
  }

  /// The toolbar's filter chips (`.filter-chip*`).
  public enum FilterChip {
    public static let padding = Token("filterChip.padding", "Padding", 6, 2...16, help: "The space inside a chip's ends.")
    public static let remove = Token("filterChip.remove", "Remove width", 15, 10...28, help: "The width of the chip's ×.")
    public static let labelInset = Token("filterChip.labelInset", "Label inset", 3, 0...12, help: "The space either side of the chip's name.")

    public static let all: [Token] = [padding, remove, labelInset]
  }

  /// The period bar (`period-bar.tsx`), around the select.
  public enum PeriodBar {
    public static let groupGap = Token("periodBar.groupGap", "Group gap", 8, 0...24,
                              help: "The space between the select, the dates and the pager.")

    public static let all: [Token] = [groupGap]
  }

  /// A table's heading (`.section-header`).
  public enum SectionHeader {
    public static let height = Token("sectionHeader.height", "Height", 19, 12...40,
                              help: "The heading's height.")
    public static let inset = Token("sectionHeader.inset", "Inset", 8, 0...24,
                              help: "The space between the heading's ends and its text.")
    public static let titleGap = Token("sectionHeader.titleGap", "Text gap", 4, 0...16,
                              help: "The space between the title, the divider and the subtitle, and around “to”.")
    public static let gapBelow = Token("sectionHeader.gapBelow", "Gap under heading", 12, 0...32,
                              help: "The space between a table's heading and the table.")

    public static let all: [Token] = [height, inset, titleGap, gapBelow]
    /// The heading's own. The gap below it shows in a table, so DocTable tunes it.
    static let own: [Token] = [height, inset, titleGap]
  }

  /// A table's column header (`.doc-th`, `header-tab.ts`).
  public enum TableHeader {
    public static let height = Token("tableHeader.height", "Height", 30, 22...48,
                              help: "The column header's height.")
    public static let glyph = Token("tableHeader.glyph", "Sort glyph", 15, 10...24,
                              help: "The size of the box with the sort arrow.")
    /// Half the glyph's box is as round as it gets.
    public static let glyphRadius = Token("tableHeader.glyphRadius", "Glyph radius", 4, 0...7.5, step: 0.5,
                              help: "The corner radius of the box with the sort arrow.")
    public static let glyphGap = Token("tableHeader.glyphGap", "Glyph gap", 8, 0...20,
                              help: "The space between a column's name and its sort arrow.")
    public static let divider = Token("tableHeader.divider", "Divider", 15, 0...30,
                              help: "The height of the lines between columns.")
    public static let tabRadius = Token("tableHeader.tabRadius", "Tab radius", 8, 0...16, step: 0.5,
                              help: "The corner radius of the tab that marks a column.")
    public static let tabEdgeRadius = Token("tableHeader.tabEdgeRadius", "Tab end radius", 12, 0...20, step: 0.5,
                              help: "The tab's outer corner radius at either end of the row.")
    public static let dust = Token("tableHeader.dust", "Dust time", 1000, 100...3000, step: 50, unit: "ms",
                              help: "How long the line takes to blow away once a press clears the sort.")

    public static let all: [Token] = [height, glyph, glyphRadius, glyphGap, divider, tabRadius, tabEdgeRadius, dust]
  }

  /// A table around its rows (`.doc-table`, `.doc-more-bar`).
  public enum DocTable {
    public static let trayInset = Token("docTable.trayInset", "Tray inset", 3, 0...12,
                              help: "The space between the tray's edge and what it holds.")
    public static let trayRadius = Token("docTable.trayRadius", "Tray radius", 15, 0...28, step: 0.5,
                              help: "The tray's corner radius.")
    public static let cardRadius = Token("docTable.cardRadius", "Card radius", 12, 0...28, step: 0.5,
                              help: "The white card's corner radius.")
    public static let cardPadding = Token("docTable.cardPadding", "Card padding", 2, 0...12,
                              help: "The space between the card's edge and its rows.")
    public static let moreGap = Token("docTable.moreGap", "Show more gap", 3, 0...16,
                              help: "The space between the card and Show more.")
    public static let moreRadius = Token("docTable.moreRadius", "Show more radius", 12, 0...24, step: 0.5,
                              help: "The corner radius of Show more and Show less under the pointer.")
    public static let moreButtonGap = Token("docTable.moreButtonGap", "Button gap", 3, 0...16,
                              help: "The space between Show less and Show more.")
    public static let gapBelow = Token("docTable.gapBelow", "Between tables", 32, 0...64,
                              help: "The space between one table and the next.")
    public static let batch = Token("docTable.batch", "Batch", 5, 1...20, unit: "rows",
                              help: "How many rows Show more adds, and Show less takes away.")
    public static let stagger = Token("docTable.stagger", "Stagger", 200, 0...800, step: 10, unit: "ms",
                              help: "How long a full batch takes to start all its rows moving.")
    public static let foldScale = Token("docTable.foldScale", "Folded size", 0.98, 0.5...1, step: 0.01, unit: "×",
                              help: "How small the table gets as it folds away.")

    public static let all: [Token] = [trayInset, trayRadius, cardRadius, cardPadding, moreGap, moreRadius, moreButtonGap, gapBelow, batch, stagger, foldScale]
  }

  /// The heat map (`heatmap.tsx`).
  public enum Heatmap {
    public static let tile = Token("heatmap.tile", "Tile", 18, 10...28, step: 0.5,
                              help: "A day's size. Bigger days leave room for fewer weeks.")
    public static let gap = Token("heatmap.gap", "Gap", 4.17, 0...10, step: 0.01,
                              help: "The space between days, before it snaps to pixels. Weeks spread out to fill the width.")
    public static let radius = Token("heatmap.radius", "Radius", 4.17, 0...14, step: 0.01,
                              help: "A day's corner radius.")
    public static let futureWeeks = Token("heatmap.futureWeeks", "Weeks ahead", 4, 0...12, unit: "weeks",
                              help: "How many weeks still to come show at rest.")
    public static let hoverScale = Token("heatmap.hoverScale", "Hover size", 1.5, 1...2.5, step: 0.05, unit: "×",
                              help: "How much the day under the pointer grows.")
    public static let tipRadius = Token("heatmap.tipRadius", "Tooltip radius", 10, 0...24, step: 0.5,
                              help: "The tooltip's corner radius.")
    public static let tipWidth = Token("heatmap.tipWidth", "Tooltip width", 200, 120...320,
                              help: "The least the tooltip's width can be.")

    public static let all: [Token] = [tile, gap, radius, futureWeeks, hoverScale, tipRadius, tipWidth]
  }

  /// The heat map's timeline (`scrubber.tsx`).
  public enum Timeline {
    public static let radius = Token("timeline.radius", "Radius", 11, 0...24, step: 0.5,
                              help: "The timeline's corner radius.")
    public static let trackHeight = Token("timeline.trackHeight", "Track height", 32, 24...56,
                              help: "The height of the strip the brush moves along.")
    public static let trackRadius = Token("timeline.trackRadius", "Track radius", 8, 0...20, step: 0.5,
                              help: "The strip's corner radius.")
    public static let yearsHeight = Token("timeline.yearsHeight", "Years height", 20, 12...36,
                              help: "The height of the row of years.")
    public static let brushOutsetX = Token("timeline.brushOutsetX", "Brush outset", 7, 0...16,
                              help: "How far the brush reaches past the weeks it marks, either side.")
    public static let brushOutsetY = Token("timeline.brushOutsetY", "Brush rise", 5, 0...8,
                              help: "How far the brush reaches past the ticks, above and below.")
    public static let brushRadius = Token("timeline.brushRadius", "Brush radius", 6, 0...16, step: 0.5,
                              help: "The brush's corner radius.")
    public static let heldStretch = Token("timeline.heldStretch", "Held stretch", 1.05, 1...1.3, step: 0.01, unit: "×",
                              help: "How much taller the brush gets while you hold it.")
    public static let swipeSpeed = Token("timeline.swipeSpeed", "Swipe speed", 0.2, 0.05...1, step: 0.05, unit: "×",
                              help: "How far a sideways swipe moves the brush. 1 follows your fingers exactly; dragging always does.")

    public static let all: [Token] = [radius, trackHeight, trackRadius, yearsHeight, brushOutsetX, brushOutsetY, brushRadius, heldStretch, swipeSpeed]
  }

  /// What good wrapping (`TextWrap.pretty`) weighs when it breaks a paragraph into lines: how far its spacing may give, then
  /// what each thing worth avoiding costs. The built-in values are ZeroKit's (`RagSettings`).
  public enum Wrapping {
    static let all = settings.map(\.token)

    /// Hands them to ZeroKit, which breaks its paragraphs again if one has changed.
    static func apply() {
      RagSettings.standard = RagSettings { for (token, path) in settings { $0[keyPath: path] = token.value } }
    }

    private static let settings = [
      setting("tracking", "Letter spacing", \.trackingLimit, 0...0.03, step: 0.001, unit: "em",
              "The furthest a line's letters move apart or together for it to end in a better place."),
      setting("wordSpacing", "Word spacing", \.wordSpacingLimit, 0...0.3, step: 0.01, unit: "×",
              "The most its spaces grow or shrink, as a share of a space."),
      setting("spacing", "Natural spacing", \.spacing, 0...200, "How much to avoid changing the spacing at all."),
      setting("jump", "Even spacing", \.jump, 0...400, "How much to avoid spacing a line differently from the next."),
      setting("dent", "Full lines", \.dent, 0...40, "How much to avoid a line that ends well before the column does."),
      setting("narrow", "Full width", \.narrow, 0...16, step: 0.5, "How much to avoid setting the whole paragraph narrower than its column."),
      setting("article", "Articles", \.article, 0...1000, step: 10,
              "How much to avoid ending a line on “a”, “the” or “Dr.”, or on a number before what it counts."),
      setting("preposition", "Prepositions", \.preposition, 0...60, "How much to avoid ending a line on a word like “of” or “their”."),
      setting("medium", "Joining words", \.medium, 0...30, "How much to avoid ending a line on a word like “and” or “is”."),
      setting("name", "Names", \.name, 0...60, "How much to avoid splitting a name, like “Penn Avenue”, over two lines."),
    ]

    private typealias Path = WritableKeyPath<RagSettings, Double> & Sendable

    private static func setting(_ name: String, _ label: String, _ path: Path, _ range: ClosedRange<Double>, step: Double = 1,
                                unit: String = "", _ help: String) -> (token: Token, path: Path) {
      (Token("wrap.\(name)", label, RagSettings()[keyPath: path], range, step: step, unit: unit, help: help), path)
    }
  }

  /// What components share, each with a page of its own in the playground.
  static let shared = Size.all + Motion.all
  static let sizes: [Token] = shared + Page.all + DocRow.all + SelectionBar.all + PeriodSelect.all
    + Menu.all + Commands.all + FilterChip.all
    + PeriodBar.all + Tray.all + Pill.all + SectionHeader.all + TableHeader.all + DocTable.all + Heatmap.all + Timeline.all

  public static let all: [Token] = sizes + Palette.all.hues.flatMap(\.parts) + Text.all.flatMap(\.parts) + Wrapping.all + States.all.flatMap(\.tokens)

  /// Every value the app tunes and saves: its own, and those of the kit's components, which no story is the home of.
  static let saved: [Token] = all + KitTokens.all

  static func color(named name: String?) -> ColorToken? {
    guard let name else { return nil }
    return Palette.all.hues.first { $0.name == name }
  }
}
