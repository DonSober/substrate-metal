import CoreGraphics

/// How long a box is along one axis.
public enum BoxLength: Equatable, Sendable {
  /// As long as what's in it, and its padding.
  case hug
  /// A share of the room its row or column has left. Where nothing sets that room, it hugs.
  case fill
  case fixed(CGFloat)
}

/// A box that sizes to what's in it, brings its own padding, and lays its children in a row or a column.
///
/// Whatever holds a box asks its `size` and never what it's made of, so one can be swapped for another
/// and everything round it moves over. `place` gives back what each box holds with its frame, holders
/// before what they hold: draw it there, or hand the frame to `ZeroKitRenderer.part`.
///
/// A box is made for a frame and thrown away. For a list long enough to scroll, work rows out by index.
public struct Box<Content> {
  public enum Axis: Sendable { case row, column }
  public enum Align: Sendable { case start, center, end }

  public var content: Content?
  public var width: BoxLength = .hug
  public var height: BoxLength = .hug
  /// Its size with nothing round it, if it has no children.
  private var bare: CGSize = .zero
  private var children: [Box] = []
  private var axis = Axis.row
  private var gap: CGFloat = 0
  private var align = Align.center
  private var leading: CGFloat = 0, trailing: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0

  /// One thing, `size` big.
  public init(_ content: Content? = nil, size: CGSize = .zero) {
    self.content = content
    bare = size
  }

  /// `children` side by side, or one under another. `align` is across the row; `content` is what holds them.
  public init(_ axis: Axis, gap: CGFloat = 0, align: Align = .center, _ children: [Box], in content: Content? = nil) {
    self.content = content
    self.children = children
    self.axis = axis
    self.gap = gap
    self.align = align
  }

  // MARK: Changing one

  /// Space inside its edges, on top of what it has.
  public func padding(leading: CGFloat = 0, trailing: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0) -> Box {
    var box = self
    box.leading += leading
    box.trailing += trailing
    box.top += top
    box.bottom += bottom
    return box
  }

  public func padding(x: CGFloat = 0, y: CGFloat = 0) -> Box { padding(leading: x, trailing: x, top: y, bottom: y) }

  /// `nil` leaves a length as it is.
  public func sized(width: BoxLength? = nil, height: BoxLength? = nil) -> Box {
    var box = self
    if let width { box.width = width }
    if let height { box.height = height }
    return box
  }

  // MARK: Layout

  /// The size it asks for.
  public var size: CGSize {
    func length(_ length: BoxLength, _ hugged: @autoclosure () -> CGFloat) -> CGFloat {
      if case .fixed(let fixed) = length { return fixed }
      return hugged()
    }
    var inner = bare
    if !children.isEmpty {
      let sizes = children.map(\.size), gaps = gap * CGFloat(children.count - 1)
      switch axis {
      case .row: inner = CGSize(width: sizes.reduce(gaps) { $0 + $1.width }, height: sizes.reduce(0) { max($0, $1.height) })
      case .column: inner = CGSize(width: sizes.reduce(0) { max($0, $1.width) }, height: sizes.reduce(gaps) { $0 + $1.height })
      }
    }
    return CGSize(width: length(width, inner.width + leading + trailing), height: length(height, inner.height + top + bottom))
  }

  /// Lays it out in `frame`, whatever size it asked for, and calls `visit` with what each box holds.
  public func place(in frame: CGRect, _ visit: (Content, CGRect) -> Void) {
    if let content { visit(content, frame) }
    guard !children.isEmpty else { return }
    let isRow = axis == .row
    let inner = CGRect(x: frame.minX + leading, y: frame.minY + top, width: max(0, frame.width - leading - trailing),
                       height: max(0, frame.height - top - bottom))
    let sizes = children.map(\.size), room = isRow ? inner.width : inner.height, across = isRow ? inner.height : inner.width
    func along(_ box: Box) -> BoxLength { isRow ? box.width : box.height }
    let fills = children.reduce(0) { $0 + (along($1) == .fill ? 1 : 0) }
    var left = room - gap * CGFloat(children.count - 1)
    for (child, size) in zip(children, sizes) where along(child) != .fill { left -= isRow ? size.width : size.height }
    let share = fills > 0 ? max(0, left / CGFloat(fills)) : 0

    var at = isRow ? inner.minX : inner.minY
    for (child, size) in zip(children, sizes) {
      let long = along(child) == .fill ? share : isRow ? size.width : size.height
      let wide = (isRow ? child.height : child.width) == .fill ? across : isRow ? size.height : size.width
      let offset: CGFloat = switch align {
      case .start: 0
      case .center: (across - wide) / 2
      case .end: across - wide
      }
      child.place(in: isRow ? CGRect(x: at, y: inner.minY + offset, width: long, height: wide)
                    : CGRect(x: inner.minX + offset, y: at, width: wide, height: long), visit)
      at += long + gap
    }
  }
}
