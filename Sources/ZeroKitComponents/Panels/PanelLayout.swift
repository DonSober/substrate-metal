import CoreGraphics
import ZeroKitCore

/// An open panel's rows and size (points, from its top left). `Header`: one that opened out of a button keeps
/// it as its first row, a palette starts with a text field, and others are rows alone.
public struct PanelLayout: Equatable {
  public enum Header: Sendable { case none, trigger, field }

  public let width: CGFloat
  /// The header row, if there is one.
  public let header: CGRect?
  /// Where the list starts, and how much of it shows.
  public let listTop: CGFloat
  public let listHeight: CGFloat
  /// The list's whole height; past `listHeight` it scrolls.
  public let contentHeight: CGFloat
  /// Rows and headings, from the list's top.
  public let rows: [CGRect]
  public let headings: [(title: String, rect: CGRect)]
  /// How far past its padding a row's text starts, to leave room for the marks of a list that has some.
  public let markRoom: CGFloat
  private let inset: CGFloat

  public var height: CGFloat { listTop + listHeight + inset }

  /// - Parameters:
  ///   - trigger: The header row's text.
  ///   - minWidth: The least it takes, if that's more than its style's.
  ///   - maxHeight: The room the whole panel has.
  public init(_ items: [PanelRow], header kind: Header = .none, style: PanelStyle, trigger: String? = nil, minWidth: CGFloat = 0,
              maxHeight: CGFloat = .infinity, measurer: TextMeasuring) {
    let inset = style.inset.cg, rowHeight = style.rowHeight.cg, gap = style.rowGap.cg, padding = style.rowPadding.cg
    let markRoom = items.contains { $0.mark != nil || $0.canBeMarked } ? style.markRoom.cg : 0
    let text = style.text.value
    self.inset = inset
    self.markRoom = markRoom
    switch kind {
    case .field:
      width = style.fieldWidth.cg
    case .none, .trigger:
      let detail = style.detail.value, detailGap = style.detailGap.cg
      let rows = items.map { item in
        text.width(item.title, measurer) + markRoom + (item.detail.map { detailGap + detail.width($0, measurer) } ?? 0)
          + (item.end == nil ? 0 : detailGap)
      }
      let heading = trigger.map { style.triggerTextX.cg + text.width($0, measurer) - padding } ?? 0
      // Up to a whole point, unless it's one but for rounding.
      let widest = (max(rows.max() ?? 0, heading) - 0.01).rounded(.up)
      width = max(style.minWidth.cg, minWidth, widest + 2 * (inset + padding))
    }
    let inner = width - 2 * inset
    let headerHeight: CGFloat? = switch kind {
    case .none: nil
    case .trigger: style.triggerHeight.cg
    case .field: style.fieldHeight.cg
    }
    header = headerHeight.map { CGRect(x: inset, y: inset, width: inner, height: $0) }
    listTop = inset + (headerHeight.map { $0 + (kind == .field ? inset : gap) } ?? 0)

    var y: CGFloat = 0
    var rects: [CGRect] = [], headings: [(String, CGRect)] = []
    var section: String?
    for item in items {
      if let next = item.section, next != section {
        let height = style.headingHeight.cg
        headings.append((next, CGRect(x: inset, y: y, width: inner, height: height)))
        y += height
        section = next
      }
      let height = item.isSeparator ? style.separatorHeight.cg : rowHeight
      rects.append(CGRect(x: inset, y: y, width: inner, height: height))
      y += height + gap
    }
    // With nothing to list, one row's room for the line that says so.
    contentHeight = rects.isEmpty ? rowHeight : y - gap
    rows = rects
    self.headings = headings
    var shown = contentHeight
    if kind == .field { shown = min(shown, style.rowsShown.cg * (rowHeight + gap) - gap) }
    listHeight = max(rowHeight, min(shown, maxHeight - listTop - inset))
  }

  public static func == (a: PanelLayout, b: PanelLayout) -> Bool {
    a.width == b.width && a.header == b.header && a.listHeight == b.listHeight && a.rows == b.rows
      && a.headings.map(\.title) == b.headings.map(\.title)
  }
}
