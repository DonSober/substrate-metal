import ZeroKitUIAdapter

extension AppTokens {
  /// Every control's look in each of its states. Each style is tuned in the story of the component it's
  /// part of (`ComponentStory.states`).
  public enum States {
    private static let button: [StateProperty] = [.white, .shade, .edge, .ink, .size]

    public static let rail = StateStyle(
      "rail.item", "Sections", ink: .use(Inks.railIcon), [.shade, .edge, .ink, .size], on: "Current",
      phases: [.on, .hover, .pressed, .focused],
      [.on: [.shade: 0.04, .ink: 1], .hover: [.shade: 0.04, .ink: 1], .pressed: [.shade: 0.08, .size: 0.94]])

    public static let selectionButton = StateStyle(
      "selectionBar.button", "Buttons", ink: .use(Inks.barButton), button,
      [.hover: [.white: 0.4], .pressed: [.shade: 0.06, .size: 0.97]])

    /// Everything on a pill (`ZeroKitStyle/Tray.swift`): the unit, the arrows, the layout picked, the filter button.
    public static let pill = StateStyle(
      "pill.raised", "Pill", ink: .use(Inks.pill), button, [.hover: [.ink: 1], .pressed: [.shade: 0.06, .size: 0.94]])
    /// An icon in a tray with no pill of its own.
    public static let quiet = StateStyle(
      "pill.quiet", "Quiet", ink: .use(Inks.quiet), [.ink, .size], [.hover: [.ink: 1], .pressed: [.size: 0.94]])

    public static let chipRemove = StateStyle(
      "filterChip.remove", "Remove", ink: .use(Inks.chipRemove), [.ink, .size],
      [.hover: [.ink: 0.8], .pressed: [.ink: 1, .size: 0.9]])
    public static let chipClear = StateStyle(
      "filterChip.clear", "Clear all", ink: .use(Inks.chipClear), [.ink, .tint, .size],
      [.hover: [.tint: 1], .pressed: [.size: 0.9], .focused: [.tint: 1]])

    /// One fill glides from row to row and one lies under each run of selected ones, on motion of their
    /// own (`RowHover`, `SelectionFills`). At rest a row has its stripe.
    public static let row = StateStyle(
      "docRow.row", "Row", [.shade], on: "Selected", phases: [.on, .hover], tunesRest: false, [.hover: [.shade: 0.04]])
    public static let rowMenu = StateStyle(
      "docRow.menu", "Menu button", ink: .use(Inks.rowMore), button, on: "Open", phases: [.on, .hover, .pressed, .focused],
      [.on: [.white: 0.251, .ink: 0.75], .hover: [.white: 0.251, .ink: 0.75], .pressed: [.shade: 0.06, .size: 0.94]])
    public static let more = StateStyle(
      "docTable.more", "Show more", ink: .use(Inks.tableMore), [.white, .shade, .ink],
      [.hover: [.white: 0.2], .pressed: [.shade: 0.04]])
    public static let checkbox = StateStyle(
      "checkbox.box", "Box", [.shade, .size], [.hover: [.shade: 0.06], .pressed: [.shade: 0.12, .size: 0.92]])
    /// Between them the ink moves as `HeaderMotion` has it.
    public static let headerLabel = StateStyle(
      "tableHeader.label", "Names", ink: .value(0.5), [.ink], on: "Sorted", phases: [.on, .hover],
      [.on: [.ink: 0.8], .hover: [.ink: 1]])

    /// Its hover is the highlight, which the arrow keys move too.
    public static let menuRow = StateStyle(
      "menu.row", "Rows", ink: .use(Inks.menuRow), [.shade, .ink, .opacity], phases: [.hover, .pressed, .disabled],
      [.hover: [.ink: 1], .pressed: [.shade: 0.04], .disabled: [.opacity: 0.4]])

    public static let periodRow = StateStyle(
      "periodSelect.row", "Rows", ink: .use(Inks.pill), [.shade, .ink], phases: [.hover, .pressed],
      [.hover: [.ink: 1], .pressed: [.shade: 0.04]])
    public static let newInvoice = StateStyle(
      "periodBar.new", "New invoice", [.white, .shade, .edge, .size],
      [.hover: [.white: 0.1], .pressed: [.white: 0.04, .size: 0.94]])
    /// Typing in it is its focus, however it got there.
    public static let searchField = StateStyle(
      "searchField.field", "Field", [.white, .shade, .edge], phases: [.hover, .focused],
      [.hover: [.edge: 0.1], .focused: [.edge: 0.24]])

    public static let all = [rail, selectionButton, pill, quiet, chipRemove, chipClear, row, rowMenu, more, checkbox,
                             headerLabel, menuRow, periodRow, newInvoice, searchField]
  }
}
