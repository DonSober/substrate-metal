import CoreGraphics
import ZeroKitCore

/// An open menu's rows and size (points, from its panel's top left). The rows match the pills the
/// panel holds: the filter button's panel keeps the button as its first row, the ⌘ Actions
/// palette starts with a text field, and a row's menu is rows alone.
struct MenuLayout: Equatable {
  typealias T = AppTokens.Menu

  enum Header { case none, trigger, field }

  static var text: TextStyle { AppTokens.Text.menu.value }
  static var detail: TextStyle { AppTokens.Text.menuDetail.value }
  static var heading: TextStyle { AppTokens.Text.menuHeading.value }
  static let inset = PeriodBarMetrics.inset

  let width: CGFloat
  /// The header row, if there is one.
  let header: CGRect?
  /// Where the list starts, and how much of it shows.
  let listTop: CGFloat
  let listHeight: CGFloat
  /// The list's whole height; past `listHeight` it scrolls.
  let contentHeight: CGFloat
  /// Rows and headings, from the list's top.
  let rows: [CGRect]
  let headings: [(title: String, rect: CGRect)]

  var height: CGFloat { listTop + listHeight + Self.inset }

  /// `maxHeight`: the room the whole panel has. `trigger`: the header row's text.
  init(_ items: [MenuItem], header kind: Header, trigger: String? = nil, maxHeight: CGFloat = .infinity,
       measurer: TextMeasuring) {
    let inset = Self.inset, rowHeight = T.rowHeight.cg, gap = T.rowGap.cg
    switch kind {
    case .field:
      width = AppTokens.Commands.width.cg
    case .none, .trigger:
      let rows = items.map { item in
        Self.text.width(item.title, measurer)
          + (item.detail.map { T.detailGap.cg + Self.detail.width($0, measurer) } ?? 0)
      }
      let heading = trigger.map { MenuScene.triggerTextX + Self.text.width($0, measurer) - T.rowPadding.cg } ?? 0
      width = max(T.minWidth.cg, snapWidth(max(rows.max() ?? 0, heading)) + 2 * (inset + T.rowPadding.cg))
    }
    let inner = width - 2 * inset
    let headerHeight: CGFloat? = switch kind {
    case .none: nil
    case .trigger: PeriodBarMetrics.pillHeight
    case .field: AppTokens.Commands.field.cg
    }
    header = headerHeight.map { CGRect(x: inset, y: inset, width: inner, height: $0) }
    listTop = inset + (headerHeight.map { $0 + (kind == .field ? inset : gap) } ?? 0)

    var y: CGFloat = 0
    var rects: [CGRect] = [], headings: [(String, CGRect)] = []
    var section: String?
    for item in items {
      if let next = item.section, next != section {
        let height = AppTokens.Commands.heading.cg
        headings.append((next, CGRect(x: inset, y: y, width: inner, height: height)))
        y += height
        section = next
      }
      rects.append(CGRect(x: inset, y: y, width: inner, height: rowHeight))
      y += rowHeight + gap
    }
    // With nothing to list, one row's room for the line that says so.
    contentHeight = rects.isEmpty ? rowHeight : y - gap
    rows = rects
    self.headings = headings
    var shown = contentHeight
    if kind == .field { shown = min(shown, AppTokens.Commands.rows.cg * (rowHeight + gap) - gap) }
    listHeight = max(rowHeight, min(shown, maxHeight - listTop - inset))
  }

  static func == (a: MenuLayout, b: MenuLayout) -> Bool {
    a.width == b.width && a.header == b.header && a.listHeight == b.listHeight && a.rows == b.rows
      && a.headings.map(\.title) == b.headings.map(\.title)
  }
}
