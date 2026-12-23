/// Every design value a component reads by name, grouped by the component that owns it. Each
/// falls back to the value the web reference uses (`styles.css`); `component-tokens.json`
/// (written by the component browser's Save) overrides it.
public enum AppTokens {
  /// The sizes several components share, or that belong to none, which Shape and space tunes.
  public enum Page {
    public static let controlHeight = Token("page.controlHeight", "Control height", 32, 24...48,
                                    help: "The height of the period bar's and the toolbar's controls. New invoice is 2 pt shorter.")
    public static let pillHeight = Token("page.pillHeight", "Pill height", 26, 16...42,
                                    help: "The height of the buttons inside those controls, and of the period list's rows.")
    /// Half a control's height is as round as one gets, so the range stops there.
    public static let controlRadius = Token("page.controlRadius", "Control radius", 16, 0...16, step: 0.5,
                                    help: "The corner radius of the controls round their buttons, up to a full round end.")
    public static let panelRadius = Token("page.panelRadius", "Panel radius", 19, 0...48, step: 0.5,
                                    help: "The corner radius of the panel the page is in.")
    public static let hairline = Token("page.hairlineWidth", "Hairline width", 0.5, 0.1...2, step: 0.1,
                                    help: "How thick the thin lines round things are.")
    /// The rail is no story of its own.
    public static let railRadius = Token("page.railRadius", "Rail item radius", 10, 0...18, step: 0.5,
                                    help: "The corner radius behind the rail's current section, and one under the pointer.")

    public static let all: [Token] = [controlHeight, pillHeight, controlRadius, panelRadius, hairline, railRadius]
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
    public static let statusIcon = Token("docRow.statusIcon", "Status icon", 16, 10...28,
                                    help: "The status icon's size.")
    public static let statusGap = Token("docRow.statusGap", "Status gap", 4, 0...16,
                                    help: "The space between the status icon and its text.")
    public static let checkbox = Token("docRow.checkbox", "Checkbox", 16, 10...24,
                                    help: "The checkbox's size.")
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
    public static let moreHoverInk = hoverInk("docRow.moreHoverInk", "Menu hover ink", 0.25, max: 0.5, "the “…”")

    public static let all: [Token] = [
      height, radius, primaryCentre, secondaryCentre, avatar, avatarGap, ring, ringGap, statusIcon, statusGap,
      checkbox, checkboxRadius, moreInset, menuRadius, moreHoverInk, statusScale, letterStagger, letterSpread,
    ]
    /// The row's own. The rest are its parts', each tuned in that part's story.
    static let own: [Token] = [
      height, radius, primaryCentre, secondaryCentre, avatarGap, ringGap, moreInset, menuRadius, moreHoverInk, letterStagger, letterSpread,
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
                                           help: "The buttons' height.")
    public static let actionsWidth = Token("selectionBar.actionsWidth", "Actions width", 88, 64...140,
                                           help: "The Actions button's width.")
    public static let iconButton = Token("selectionBar.iconButton", "Icon button width", 30, 20...56,
                                         help: "The width of the agent and clear buttons.")
    public static let bottomInset = Token("selectionBar.bottomInset", "Under the selection bar", 16, 0...48,
                                          help: "How far the bar floats above the page's bottom edge.")
    public static let hoverInk = Token("selectionBar.hoverInk", "Hover ink", 0, 0...0.2, step: 0.01, unit: "",
                                       help: "How much a button darkens under the pointer.")
    public static let travel = Token("selectionBar.travel", "Travel", 12, 0...48,
                                     help: "How far below its place the bar leaves to and comes back from.")
    public static let awayScale = Token("selectionBar.awayScale", "Away size", 0.96, 0.5...1, step: 0.01, unit: "×",
                                        help: "How small the bar is once it has left, and as it comes back.")

    public static let all: [Token] = [
      height, padding, countPadding, gap, buttonHeight, actionsWidth, iconButton, bottomInset, hoverInk, travel, awayScale,
    ]
  }

  /// The toolbar's search field (`.search-field`).
  public enum SearchField {
    public static let padding = Token("searchField.padding", "Padding", 10, 4...24,
                                      help: "The space before the magnifying glass.")
    public static let iconGap = Token("searchField.iconGap", "Icon gap", 8, 0...20,
                                      help: "The space between the magnifying glass and the text.")
    public static let textSize = Token("searchField.textSize", "Text size", 12, 10...18, step: 0.5,
                                       help: "The text's size.")

    public static let all: [Token] = [padding, iconGap, textSize]
  }

  /// `PeriodSelectMetrics` (`playground/glass-select.tsx`).
  public enum PeriodSelect {
    public static let openWidth = Token("periodSelect.openWidth", "Open width", 124, 96...240,
                                        help: "How wide the select opens.")
    public static let rowGap = Token("periodSelect.rowGap", "Row gap", 2, 0...12, help: "The space between rows.")
    public static let checkInset = Token("periodSelect.checkInset", "Check inset", 5, 0...20,
                                         help: "How far the check sits from the row's end.")
    public static let rowDrift = Token("periodSelect.rowDrift", "Row drift", 4, 0...24,
                                       help: "How far rows travel as they fade in and out.")
    public static let delay = Token("periodSelect.delay", "Row delay", 40, 0...300, step: 5, unit: "ms",
                                    help: "How long after the select opens its rows start to show.")
    public static let stagger = Token("periodSelect.stagger", "Stagger", 45, 0...200, step: 5, unit: "ms",
                                      help: "How much later each row shows for every row it is from the picked one.")

    public static let all: [Token] = [openWidth, rowGap, checkInset, rowDrift, delay, stagger]
  }

  /// A menu's panel and rows (`MenuLayout`): the filter menu, a row's menu and the ⌘ Actions palette.
  public enum Menu {
    public static let minWidth = Token("menu.minWidth", "Least width", 140, 80...280,
                              help: "The narrowest a menu opens. It widens to fit its longest row.")
    public static let radius = Token("menu.radius", "Radius", 16, 4...28, step: 0.5, help: "The open panel's corner radius.")
    public static let rowHeight = Token("menu.rowHeight", "Row height", 26, 20...44, help: "A row's height, and its pill's.")
    public static let rowGap = Token("menu.rowGap", "Row gap", 2, 0...12, help: "The space between rows.")
    public static let rowPadding = Token("menu.rowPadding", "Row padding", 10, 4...24,
                              help: "The space between a row's ends and its text.")
    public static let detailGap = Token("menu.detailGap", "Detail gap", 16, 4...48,
                              help: "The least space between a row's name and what's at its end.")
    public static let offset = Token("menu.offset", "Offset", 6, 0...24,
                              help: "How far a row's menu opens from its button.")
    public static let drift = Token("menu.drift", "Row drift", 4, 0...24, help: "How far rows travel as they fade in and out.")
    public static let stagger = Token("menu.stagger", "Stagger", 25, 0...120, unit: "ms",
                              help: "How long after one row the next starts to show.")
    public static let veil = Token("menu.veil", "Veil", 0.6, 0...1, step: 0.05, unit: "",
                              help: "How much of the canvas colour lies behind the rows, so the page under the glass doesn't get in their way. 0 is the bare glass.")
    public static let disabled = Token("menu.disabled", "Dimmed row", 0.4, 0.1...1, step: 0.05, unit: "",
                              help: "How strong a row you can't pick yet is, in a row's menu and in ⌘ Actions.")

    public static let all: [Token] = [minWidth, radius, rowHeight, rowGap, rowPadding, detailGap, offset, drift, stagger, veil, disabled]
    /// Every menu's, tuned in FilterMenu; and the two that only a row's menu shows.
    static let shared: [Token] = [minWidth, radius, rowHeight, rowGap, rowPadding, detailGap, drift, stagger, veil]
    static let rowOnly: [Token] = [offset, disabled]
  }

  /// What the filter menu's button adds to a menu.
  public enum FilterMenu {
    public static let buttonHoverInk = hoverInk("filterMenu.buttonHoverInk", "Button hover ink", 0.2, max: 0.6,
                                                "the filter button's icon")

    public static let all: [Token] = [buttonHoverInk]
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
    public static let gap = Token("filterChip.gap", "Gap", 3, 0...12,
                              help: "The space between chips. Under 2.5 their glass flows together.")
    public static let clear = Token("filterChip.clear", "Clear all width", 26, 18...44, help: "The width of the button that clears every filter.")
    public static let wash = Token("filterChip.wash", "Red wash", 0.06, 0...0.3, step: 0.01, unit: "",
                              help: "How strong the red behind Clear all is.")

    public static let removeHoverInk = hoverInk("filterChip.removeHoverInk", "× hover ink", 0.4, max: 0.6, "a chip's ×")
    public static let addHoverInk = hoverInk("filterChip.addHoverInk", "+ hover ink", 0.3, max: 0.5, "the +")

    public static let all: [Token] = [padding, remove, labelInset, gap, clear, wash, removeHoverInk, addHoverInk]
  }

  /// The period bar (`period-bar.tsx`), around the select.
  public enum PeriodBar {
    public static let groupGap = Token("periodBar.groupGap", "Group gap", 8, 0...24,
                              help: "The space between the select, the dates and the pager.")
    public static let dateInset = Token("periodBar.dateInset", "Date inset", 11, 4...24,
                              help: "The space either side of a date in its pill.")
    public static let toInset = Token("periodBar.toInset", "“to” inset", 6, 0...20,
                              help: "The space either side of “to”.")
    public static let pagerButton = Token("periodBar.pagerButton", "Pager button", 36, 24...56,
                              help: "The width of the previous and next buttons.")
    public static let pagerGap = Token("periodBar.pagerGap", "Pager gap", 3, 0...12,
                              help: "The space between the previous and next buttons.")
    public static let newInvoiceWidth = Token("periodBar.newInvoiceWidth", "New invoice", 40, 30...72,
                              help: "The New invoice button's width.")

    public static let all: [Token] = [groupGap, dateInset, toInset, pagerButton, pagerGap, newInvoiceWidth]
  }

  /// The toolbar's layout toggle (`.view-toggle`).
  public enum LayoutToggle {
    public static let item = Token("layoutToggle.item", "Item width", 38, 26...64,
                              help: "The width of each layout's button. The filter and search field move over to fit.")
    public static let ink = Token("layoutToggle.ink", "Icon ink", 0.5, 0.1...1, step: 0.05, unit: "",
                              help: "How dark the icons of the layouts not picked are.")
    public static let selectedInk = Token("layoutToggle.selectedInk", "Picked icon ink", 0.8, 0.1...1, step: 0.05, unit: "",
                              help: "How dark the picked layout's icon is.")

    public static let all: [Token] = [item, ink, selectedInk]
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
    public static let moreHeight = Token("docTable.moreHeight", "Show more height", 28, 20...48,
                              help: "The height of Show more and Show less.")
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
    public static let batchScale = Token("docTable.batchScale", "Hidden row size", 0.96, 0.5...1, step: 0.01, unit: "×",
                              help: "How small a row is as it starts to come in, and once it has gone.")
    public static let foldScale = Token("docTable.foldScale", "Folded size", 0.98, 0.5...1, step: 0.01, unit: "×",
                              help: "How small the table gets as it folds away.")

    public static let all: [Token] = [trayInset, trayRadius, cardRadius, cardPadding, moreGap, moreHeight, moreRadius, moreButtonGap, gapBelow, batch, stagger, batchScale, foldScale]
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

  /// Colours shared across the app. A change shows everywhere the colour is used.
  public enum Palette {
    public static let ink = ColorToken("color.ink", "Ink", 0.3092, 0, 0, exact: SIMD4(0.188, 0.188, 0.188, 1),
                              help: "Text, icons, lines and quiet fills, at different strengths, across the whole app.")
    public static let canvas = ColorToken("color.canvas", "Canvas", 0.9612, 0, 0, exact: SIMD4(0.949, 0.949, 0.949, 1),
                              help: "The window's background.")
    public static let overdue = ColorToken("color.overdue", "Overdue", 0.6667, 0.2243, 36.78,
                              help: "Overdue invoices: their status, and the ring's paid share.")
    public static let paid = ColorToken("color.paid", "Paid", 0.6446, 0.1994, 145.57, help: "The status of paid invoices.")
    public static let checked = ColorToken("color.checked", "Checked", 0.669, 0.1837, 248.81, help: "A ticked checkbox.")
    public static let selected = ColorToken("color.selected", "Selected row", 0.70945, 0.16712, 241.597, alpha: 0.05,
                              help: "The fill over selected rows.")

    public static let clear = ColorToken("color.clear", "Clear filters", 0.6322, 0.2542, 20.85,
                              help: "Clear all filters under the pointer, and the wash behind it.")

    public static let checkBorder = ColorToken("color.checkBorder", "Checkbox border", 0.64, 0, 0,
                              exact: SIMD4(0.5489, 0.5489, 0.5489, 1), help: "The line round an unticked checkbox.")
    public static let checkedBorder = ColorToken("color.checkedBorder", "Ticked border", 0.145, 0, 0,
                              exact: SIMD4(0.0394, 0.0394, 0.0394, 1), help: "The line round a ticked checkbox.")
    public static let tick = ColorToken("color.tick", "Tick", 1, 0, 0, exact: SIMD4(1, 1, 1, 1),
                              help: "The mark in a ticked checkbox.")
    public static let avatarStart = ColorToken("color.avatarStart", "Your avatar, low", 0.6341, 0.2016, 281.22,
                              help: "The bottom-left of your avatar's gradient, at the rail's foot.")
    public static let avatarEnd = ColorToken("color.avatarEnd", "Your avatar, high", 0.70942, 0.15754, 284.099,
                              help: "The top-right of your avatar's gradient.")
    public static let avatarFill = ColorToken("color.avatarFill", "Avatar backing", 0.9702, 0, 0,
                              exact: SIMD4(0.9608, 0.9608, 0.9608, 1),
                              help: "What a client's avatar shows while its picture isn't painted.")

    public static let label = strength("color.label", "Label ink", 0.8, "How dark labels and titles are.")
    public static let secondary = strength("color.secondary", "Secondary ink", 0.6, "How dark quieter text is: a row's second line, dates, counts.")
    public static let muted = strength("color.muted", "Muted ink", 0.5, "How dark the quietest labels are: days, months, “to”.")
    public static let faint = strength("color.faint", "Faint ink", 0.4, "How dark a heading's subtitle is.")
    public static let hairline = strength("color.hairline", "Hairline", 0.12, max: 0.5, "How dark the thin lines round things are.")
    public static let group = strength("color.group", "Group fill", 0.02, max: 0.2, "How dark the tray behind a group of buttons is.")
    public static let tray = strength("color.tray", "Tray", 0.02, max: 0.2, "How dark the tray round a table is.")
    public static let card = strength("color.card", "Card white", 0.2, "How white the card in a tray is.")
    public static let stripe = strength("color.stripe", "Stripe", 0.02, max: 0.2, "How dark every second row is.")
    public static let rowHover = strength("color.rowHover", "Row hover", 0.04, max: 0.3, "How dark a row gets under the pointer.")
    public static let divider = strength("color.divider", "Divider", 0.1, max: 0.5, "How dark the lines between columns are.")
    public static let unchecked = strength("color.unchecked", "Unticked fill", 0.06, max: 0.3, "How dark the inside of an unticked checkbox is.")
    public static let avatarEdge = strength("color.avatarEdge", "Your avatar's edge", 0.2, max: 0.6, "How dark the line round your avatar is.")
    public static let avatarRing = strength("color.avatarRing", "Avatar ring", 0.16, max: 0.6, "How dark the line round a client's avatar is.")
    public static let buttonHover = strength("color.buttonHover", "Button hover white", 0.4, "How white a selection bar button gets under the pointer.")
    public static let rowButton = strength("color.rowButton", "Row button white", 0.251, "How white a row's menu button is, under the pointer or with its menu open.")
    public static let moreHover = strength("color.moreHover", "Show more white", 0.2, "How white Show more gets under the pointer.")

    public static let ringTrack = strength("color.ringTrack", "Ring track", 0.1, max: 0.5, "How dark the ring behind the paid share is.")
    public static let headingDivider = strength("color.headingDivider", "Heading divider", 0.2, "How dark the line between a heading's title and subtitle is.")
    public static let searchEdge = strength("color.searchEdge", "Search focus edge", 0.24, "How dark the line round the search field is while you type in it.")
    public static let railHover = strength("color.railHover", "Rail hover", 0.04, max: 0.3, "How dark the rail's current section is, and one under the pointer.")
    public static let railIconHover = strength("color.railIconHover", "Rail icon hover", 0.5, max: 0.5, "How much darker a section's icon gets when it's current or under the pointer. Full ink is the darkest.")

    static let colors = [ink, canvas, overdue, paid, checked, selected, clear, checkBorder, checkedBorder, tick,
                         avatarStart, avatarEnd, avatarFill]
    static let strengths = [label, secondary, muted, faint, hairline, group, tray, card, stripe, rowHover, divider,
                            unchecked, avatarEdge, avatarRing, buttonHover, rowButton, moreHover, ringTrack,
                            headingDivider, searchEdge, railHover, railIconHover]
    /// The strengths of white; the rest are ink's.
    static let whites = [card, buttonHover, rowButton, moreHover]
  }

  /// Colours only the heat map and its timeline use.
  public enum HeatPalette {
    public static let quiet = ColorToken("heatmap.quiet", "Quietest day", 0.88226, 0.06206, 228.403,
                              help: "The day with the least activity. Days between take a colour in between.")
    public static let busy = ColorToken("heatmap.busy", "Busiest day", 0.7392, 0.1576, 235.34,
                              help: "The day with the most activity.")
    public static let empty = strength("heatmap.empty", "Empty day", 0.04, max: 0.3, "How dark a day with no activity is.")
    public static let edge = strength("heatmap.edge", "Day edge", 0.12, max: 0.5, "How dark the thin line round each day is.")
    public static let outline = strength("heatmap.outline", "Hover outline", 0.31, "How dark the line round the day under the pointer is.")
    public static let hatch = strength("heatmap.hatch", "Future hatch", 0.12, max: 0.5, "How dark the stripes over days still to come are.")

    public static let brush = ColorToken("timeline.brush", "Brush", 0.9769, 0.0153, 222.68,
                              help: "The brush's fill. It darkens what's under it.")
    public static let brushEdge = ColorToken("timeline.brushEdge", "Brush edge", 0.73689, 0.15821, 235.851,
                              help: "The brush's edge and its stripes.")
    public static let brushHatch = strength("timeline.brushHatch", "Brush stripes", 0.12, max: 0.6, "How strong the brush's stripes are.")
    public static let tick = strength("timeline.tick", "Ticks", 0.12, max: 0.5, "How dark the lines marking quarters are.")
    public static let year = strength("timeline.year", "Year ink", 0.5, "How dark the years are.")
    public static let currentYear = strength("timeline.currentYear", "Shown year ink", 0.75, "How dark the years the map shows are.")

    static let colors = [quiet, busy, brush, brushEdge]
    static let strengths = [empty, edge, outline, hatch, brushHatch, tick, year, currentYear]
  }

  /// How strongly the ink (or white) shows.
  private static func strength(_ name: String, _ label: String, _ fallback: Double, max: Double = 1, _ help: String) -> Token {
    Token(name, label, fallback, 0...max, step: 0.01, unit: "", help: help)
  }

  /// How much darker an icon gets under the pointer, on top of the ink it rests in.
  private static func hoverInk(_ name: String, _ label: String, _ fallback: Double, max: Double, _ what: String) -> Token {
    Token(name, label, fallback, 0...max, step: 0.05, unit: "",
          help: "How much darker \(what) gets under the pointer. Full ink is the darkest.")
  }

  /// Text styles. Sizes and weights that measure into a layout (a column's width) move it.
  public enum Text {
    public static let primary = TextToken("text.primary", "Row text", TextStyle(.medium, 13),
                              help: "A row's first line: the client, the amount and the date.")
    public static let secondary = TextToken("text.secondary", "Row second line", TextStyle(.medium, 11),
                              help: "The items under the amount.")
    public static let number = TextToken("text.number", "Row number and note", TextStyle(.medium, 11, tracking: 0.12),
                              help: "The invoice number under the client, and the note under the date.")
    public static let inline = TextToken("text.inline", "Row status", TextStyle(.medium, 13, tabular: true),
                              help: "The paid share and the status, on one line.")
    public static let header = TextToken("text.header", "Column name", TextStyle(.medium, 12, tracking: 0.24),
                              help: "The names over the columns.")
    public static let section = TextToken("text.section", "Heading", TextStyle(.medium, 12, tracking: 0.24),
                              help: "A table's title and subtitle.")
    public static let range = TextToken("text.range", "Heading dates", TextStyle(.medium, 12, tracking: 0.24, tabular: true),
                              help: "The dates at a heading's right.")
    public static let more = TextToken("text.more", "Show more", TextStyle(.medium, 13, tracking: 0.12),
                              help: "Show more and Show less.")
    public static let bar = TextToken("text.bar", "Period bar", TextStyle(.medium, 13, tracking: 0.12, tabular: true),
                              help: "The unit, its list and the dates.")
    public static let count = TextToken("text.count", "Selected count", TextStyle(.medium, 12, tracking: 0.12, tabular: true),
                              help: "“3 selected” in the selection bar.")
    public static let action = TextToken("text.action", "Selection button", TextStyle(.medium, 12, tracking: 0.12),
                              help: "The selection bar's Actions button.")
    public static let menu = TextToken("text.menu", "Menu row", TextStyle(.medium, 13, tracking: 0.12),
                              help: "The rows of the filter menu, a row's menu and the ⌘ Actions palette.")
    public static let menuDetail = TextToken("text.menuDetail", "Menu row's end", TextStyle(.medium, 12, tracking: 0.12, tabular: true),
                              help: "The count or key at a menu row's end.")
    public static let menuHeading = TextToken("text.menuHeading", "Menu heading", TextStyle(.medium, 11, tracking: 0.12),
                              help: "The names over groups of rows in the ⌘ Actions palette.")
    public static let chip = TextToken("text.chip", "Filter chip", TextStyle(.medium, 13, tracking: 0.12),
                              help: "The name on a filter chip.")
    public static let mapLabel = TextToken("text.mapLabel", "Days and months", TextStyle(.medium, 11, tracking: 11 * 0.022),
                              help: "The letters beside the heat map and the months above it.")
    public static let year = TextToken("text.year", "Years", TextStyle(.medium, 11, tracking: 0.24),
                              help: "The years under the timeline.")
    public static let tipTitle = TextToken("text.tipTitle", "Tooltip title", TextStyle(.semibold, 12), help: "The day in the tooltip.")
    public static let tipLabel = TextToken("text.tipLabel", "Tooltip label", TextStyle(.book, 12), help: "What happened that day.")
    public static let tipValue = TextToken("text.tipValue", "Tooltip value", TextStyle(.medium, 12, tabular: true),
                              help: "The amounts in the tooltip.")

    static let all = [primary, secondary, number, inline, header, section, range, more, bar, count, action, menu, menuDetail, menuHeading, chip, mapLabel, year,
                      tipTitle, tipLabel, tipValue]
  }

  /// The inks a piece of text or an icon can be drawn in, and which each takes. A swap stores the
  /// strength's name.
  public enum Inks {
    public static let choices: [InkChoice] = [
      InkChoice(token: "color.ink", label: "Ink", strength: nil),
      InkChoice(token: Palette.label.name, label: "Label", strength: Palette.label),
      InkChoice(token: Palette.secondary.name, label: "Secondary", strength: Palette.secondary),
      InkChoice(token: Palette.muted.name, label: "Muted", strength: Palette.muted),
      InkChoice(token: Palette.faint.name, label: "Faint", strength: Palette.faint),
    ]

    public static let statusQuiet = use("statusIcon.quiet", "Quiet statuses", Palette.secondary,
      "The icon and label of a status that isn't overdue or paid.")
    public static let rowFirst = use("docRow.first", "First line", nil, "A row's first line: client, amount and date.")
    public static let rowSecond = use("docRow.second", "Second line", Palette.secondary, "A row's second line.")
    public static let rowPaid = use("docRow.paid", "Paid share", Palette.secondary, "The share paid, beside its ring.")
    public static let barCount = use("selectionBar.count", "Count", Palette.secondary, "“3 selected”.")
    public static let barButton = use("selectionBar.button", "Buttons", Palette.label, "The bar's buttons and their icons.")
    public static let periodRow = use("periodSelect.row", "Rows", Palette.label, "The units in the list and on the trigger.")
    public static let periodDates = use("periodBar.dates", "Dates", Palette.label, "The dates in their pills.")
    public static let periodTo = use("periodBar.to", "“to”", Palette.muted, "The word between the dates.")
    public static let periodArrows = use("periodBar.arrows", "Arrows", Palette.label, "The previous and next arrows.")
    public static let headingTitle = use("sectionHeader.title", "Title", Palette.label, "A table's title.")
    public static let headingSubtitle = use("sectionHeader.subtitle", "Subtitle", Palette.faint, "The heading's subtitle.")
    public static let headingDates = use("sectionHeader.dates", "Dates", Palette.secondary, "The dates at the heading's right.")
    public static let menuRow = use("filterMenu.row", "Rows", Palette.label, "A menu row's name.")
    public static let menuRowEnd = use("filterMenu.rowEnd", "Row ends", Palette.muted, "The count or key at a menu row's end.")
    public static let menuButton = use("filterMenu.button", "Button name", Palette.muted, "The filter button's name in the open menu.")
    public static let chipName = use("filterChip.name", "Name", Palette.secondary, "The name on a filter chip.")
    public static let chipClear = use("filterChip.clear", "Clear all", Palette.muted, "The Clear all button's ×, at rest.")
    public static let commandsHeading = use("commands.heading", "Headings", Palette.muted, "The names over groups of rows.")
    public static let mapLabels = use("heatmap.labels", "Days and months", Palette.muted, "The letters beside the map and the months above it.")
    public static let tipNames = use("heatmap.tipNames", "Tooltip names", Palette.secondary, "What happened, in the tooltip.")
    public static let tipAmounts = use("heatmap.tipAmounts", "Tooltip amounts", nil, "The amounts in the tooltip.")
    public static let tableMore = use("docTable.more", "Show more", Palette.secondary, "Show more and Show less.")

    // Icons at rest. Under the pointer each adds its own hover ink (`InkUse.alpha(hover:by:)`).
    public static let railIcon = use("rail.icon", "Rail icons", Palette.muted, "The rail's sections, but for the current one.")
    public static let rowMore = use("docRow.more", "Menu button", Palette.muted, "The “…” at a row's end.")
    public static let menuButtonIcon = use("filterMenu.buttonIcon", "Button icon", Palette.label, "The filter button's icon, on the toolbar and in the open menu.")
    public static let chipRemove = use("filterChip.remove", "×", Palette.faint, "The × on a filter chip.")
    public static let chipAdd = use("filterChip.add", "+", Palette.muted, "The + after the chips.")
    public static let searchIcon = use("searchField.icon", "Icon", Palette.muted, "The magnifying glass.")
    public static let moreChevron = use("docTable.moreChevron", "Show more arrow", Palette.muted, "The arrow beside Show more and Show less.")

    static let all = [statusQuiet, rowFirst, rowSecond, rowPaid, barCount, barButton, periodRow, periodDates, periodTo,
                      periodArrows, headingTitle, headingSubtitle, headingDates, menuRow, menuRowEnd, menuButton,
                      chipName, chipClear, commandsHeading, mapLabels, tipNames, tipAmounts, tableMore,
                      railIcon, rowMore, menuButtonIcon, chipRemove, chipAdd, searchIcon, moreChevron]

    private static func use(_ name: String, _ label: String, _ strength: Token?, _ help: String) -> InkUse {
      InkUse(name: name, label: label, fallback: strength?.name ?? "color.ink", help: help)
    }
  }

  static let sizes: [Token] = Page.all + DocRow.all + SelectionBar.all + SearchField.all + PeriodSelect.all
    + Menu.all + FilterMenu.all + Commands.all + FilterChip.all
    + PeriodBar.all + LayoutToggle.all + SectionHeader.all + TableHeader.all + DocTable.all + Heatmap.all + Timeline.all
  private static let colors: [Token] = (Palette.colors + HeatPalette.colors).flatMap(\.parts)
    + Palette.strengths + HeatPalette.strengths

  public static let all: [Token] = sizes + colors + Text.all.flatMap(\.parts)

  /// The named colours and the strengths of ink and white, which Color edits.
  static let namedColors = Palette.colors + HeatPalette.colors
  static let strengths = Palette.strengths + HeatPalette.strengths

  static func color(named name: String?) -> ColorToken? {
    guard let name else { return nil }
    return namedColors.first { $0.name == name }
  }
}
