import CoreGraphics
import ZeroKitCore

/// How long a box is along one axis.
public enum BoxLength: Equatable, Sendable {
  /// As long as what's in it, and its padding.
  case hug
  /// A share of the room its row or column has left. Where nothing sets that room, it hugs.
  case fill
  case fixed(CGFloat)
}

/// A box that sizes to what's in it, brings its own padding, and lays its children in a row, a column or a stack.
///
/// Whatever holds a box asks its `size` and never what it's made of, so one can be swapped for another
/// and everything round it moves over. `place` gives back what each box holds with its frame, holders
/// before what they hold: draw it there, or hand the frame to `ZeroKitRenderer.part`.
///
/// Text, and anything else whose height depends on its width, sits in one too. Ask for it `fitted` to
/// a width first; its size and its frames then agree:
///
///     let card = Box(.column, gap: 8, align: .start, [Box(title, atlas) { .text($0) }, Box(body, atlas) { .text($0) }])
///       .padding(x: 12, y: 10).fitted(to: 320)
///     card.place(in: CGRect(origin: origin, size: card.size)) { … }
///
/// A box is made for a frame and thrown away. For a list long enough to scroll, work rows out by index. It's `@inlinable`
/// throughout because a generic type that isn't runs several times slower in another module, and every app is one.
public struct Box<Content> {
  /// `stack`: one over another, each at its `anchor`.
  public enum Axis: Sendable { case row, column, stack }
  public enum Align: Sendable { case start, center, end }

  public var content: Content?
  public var width: BoxLength = .hug
  public var height: BoxLength = .hug
  /// Its size with nothing round it. Children are known when a box is made, so it's worked out once, then.
  @usableFromInline var bare: CGSize = .zero
  @usableFromInline var children: [Box] = []
  @usableFromInline var axis = Axis.row
  @usableFromInline var align = Align.center
  /// Where it is in a stack: 0 to 1 of the room round it, each way.
  @usableFromInline var anchor = CGPoint(x: 0.5, y: 0.5)
  /// Whether it, or something in it, is as tall as its width makes it.
  @usableFromInline var isFluid = false
  @usableFromInline var gap: CGFloat = 0
  @usableFromInline var leading: CGFloat = 0, trailing: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0
  @usableFromInline var minWidth: CGFloat = 0, maxWidth = CGFloat.infinity, minHeight: CGFloat = 0, maxHeight = CGFloat.infinity
  /// What it is in at most some width.
  @usableFromInline var fit: ((CGFloat) -> (CGSize, Content?))?

  /// One thing, `size` big.
  @inlinable public init(_ content: Content? = nil, size: CGSize = .zero) {
    self.content = content
    bare = size
  }

  /// One thing whose height depends on its width: `fit` gives its size in at most that width. `size` is what it takes
  /// with all the room it wants.
  @inlinable public init(_ content: Content?, size: CGSize, fit: @escaping (_ width: CGFloat) -> CGSize) {
    self.init(content, size: size)
    isFluid = true
    self.fit = { (fit($0), content) }
  }

  /// Text on as many lines as its width makes it, as wide as the widest of them. `content` is what it holds, given its
  /// lines. In a row, let it `fill`: one that hugs takes what's left before those after it.
  @inlinable public init(_ text: Paragraph, _ atlas: GlyphAtlas, _ content: @escaping (ParagraphLayout) -> Content) {
    let line = atlas.layout(text, widthPt: .greatestFiniteMagnitude)
    self.init(content(line), size: line.size)
    isFluid = true
    fit = {
      let lines = atlas.layout(text, widthPt: $0)
      return (lines.size, content(lines))
    }
  }

  /// `children` side by side, or one under another. `align` is across the row; `content` is what holds them.
  @inlinable public init(_ axis: Axis, gap: CGFloat = 0, align: Align = .center, _ children: [Box], in content: Content? = nil) {
    self.content = content
    self.children = children
    self.axis = axis
    self.gap = gap
    self.align = align
    measure()
  }

  /// Adds its children's sizes up.
  @inlinable mutating func measure() {
    guard !children.isEmpty else { return }
    if axis == .stack {
      bare = .zero
      for child in children {
        let size = child.size
        bare = CGSize(width: max(bare.width, size.width), height: max(bare.height, size.height))
        if child.isFluid { isFluid = true }
      }
      return
    }
    var along = gap * CGFloat(children.count - 1), across: CGFloat = 0
    let isRow = axis == .row
    for i in children.indices {
      let size = children[i].size
      along += isRow ? size.width : size.height
      across = max(across, isRow ? size.height : size.width)
      if children[i].isFluid { isFluid = true }
    }
    bare = isRow ? CGSize(width: along, height: across) : CGSize(width: across, height: along)
  }

  /// Whether it has neither content nor children.
  @inlinable public var isEmpty: Bool { content == nil && children.isEmpty }

  // MARK: Changing one

  /// Space inside its edges, on top of what it has.
  @inlinable public func padding(leading: CGFloat = 0, trailing: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0) -> Box {
    var box = self
    box.leading += leading
    box.trailing += trailing
    box.top += top
    box.bottom += bottom
    return box
  }

  @inlinable public func padding(x: CGFloat = 0, y: CGFloat = 0) -> Box { padding(leading: x, trailing: x, top: y, bottom: y) }

  /// `nil` leaves a length as it is.
  @inlinable public func sized(width: BoxLength? = nil, height: BoxLength? = nil) -> Box {
    var box = self
    if let width { box.width = width }
    if let height { box.height = height }
    return box
  }

  /// The least and the most it may be, padding included. `nil` leaves a limit as it is; the least wins over the most.
  @inlinable public func limited(minWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, maxHeight: CGFloat? = nil) -> Box {
    var box = self
    if let minWidth { box.minWidth = minWidth }
    if let maxWidth { box.maxWidth = maxWidth }
    if let minHeight { box.minHeight = minHeight }
    if let maxHeight { box.maxHeight = maxHeight }
    return box
  }

  /// Where it is in a `stack`, as shares of the room round it: 0 is the start and top, 0.5 the middle, 1 the end and bottom.
  @inlinable public func anchored(x: CGFloat = 0.5, y: CGFloat = 0.5) -> Box {
    var box = self
    box.anchor = CGPoint(x: x, y: y)
    return box
  }

  /// One box that holds this one as a single thing, laid out no further: `content` places this one itself, in the frame
  /// it's given. For what has to draw round its children, or do so later.
  @inlinable public func sealed(as content: Content) -> Box {
    var box = Box(content, size: size)
    if isFluid {
      let inside = self
      box.isFluid = true
      box.fit = { (inside.fitted(to: $0).size, content) }
    }
    if width == .fill { box.width = .fill }
    if height == .fill { box.height = .fill }
    (box.minWidth, box.maxWidth, box.minHeight, box.maxHeight, box.anchor) = (minWidth, maxWidth, minHeight, maxHeight, anchor)
    return box
  }

  /// The same box, holding something else in place of each thing it holds.
  @inlinable public func mapped<Other>(_ change: @escaping (Content) -> Other) -> Box<Other> {
    var box = Box<Other>(content.map(change), size: bare)
    box.children = children.map { $0.mapped(change) }
    box.width = width
    box.height = height
    box.axis = axis == .row ? .row : axis == .column ? .column : .stack
    box.anchor = anchor
    box.align = align == .start ? .start : align == .center ? .center : .end
    box.isFluid = isFluid
    box.gap = gap
    (box.leading, box.trailing, box.top, box.bottom) = (leading, trailing, top, bottom)
    (box.minWidth, box.maxWidth, box.minHeight, box.maxHeight) = (minWidth, maxWidth, minHeight, maxHeight)
    if let fit {
      box.fit = {
        let (size, content) = fit($0)
        return (size, content.map(change))
      }
    }
    return box
  }

  // MARK: Layout

  /// The size it asks for. Text asks for one line until it's `fitted`.
  @inlinable public var size: CGSize {
    var size = CGSize(width: bare.width + leading + trailing, height: bare.height + top + bottom)
    if case .fixed(let fixed) = width { size.width = fixed }
    if case .fixed(let fixed) = height { size.height = fixed }
    return CGSize(width: max(minWidth, min(maxWidth, size.width)), height: max(minHeight, min(maxHeight, size.height)))
  }

  /// The box as it is in at most `width`: text broken into lines and everything sized round it. One that hugs comes
  /// out as wide as its longest line, one that fills as wide as `width`.
  @inlinable public func fitted(to width: CGFloat) -> Box {
    if self.width == .fill { return resolved(limitedWidth(width), isExact: true).sized(width: .fixed(limitedWidth(width))) }
    return isFluid ? resolved(width, isExact: false) : self
  }

  @inlinable func limitedWidth(_ width: CGFloat) -> CGFloat { max(minWidth, min(maxWidth, width)) }
  @inlinable func limitedHeight(_ height: CGFloat) -> CGFloat { max(minHeight, min(maxHeight, height)) }

  /// Every fluid box in it with its size settled. `isExact`: it will be `width` wide, not at most that.
  @inlinable func resolved(_ width: CGFloat, isExact: Bool) -> Box {
    guard isFluid else { return self }
    var box = self, outer = isExact ? width : limitedWidth(width), isExact = isExact
    if !isExact, case .fixed = self.width {
      outer = size.width
      isExact = true
    }
    let room = max(0, outer - leading - trailing)
    if let fit {
      let (size, content) = fit(room)
      box.bare = size
      box.content = content
      box.fit = nil
      box.isFluid = false
      return box
    }
    box.isFluid = false
    // Once the widest is known, what fills is set again at that width, and may then need less of it.
    var settled: CGFloat?
    if axis != .row {
      for i in children.indices where !(isExact && children[i].width == .fill) {
        box.children[i] = children[i].resolved(room, isExact: false)
      }
      if !isExact {
        box.measure()
        settled = box.bare.width
      }
      // Those that fill are as wide as the widest, which is known now.
      let across = isExact ? room : max(0, box.size.width - leading - trailing)
      for i in children.indices where children[i].width == .fill && children[i].isFluid {
        box.children[i] = children[i].resolved(children[i].limitedWidth(across), isExact: true)
      }
    } else {
      // What doesn't fill goes first, each fluid one in what's left when its turn comes.
      var left = room - gap * CGFloat(children.count - 1)
      for child in children where !child.isFluid && (child.width != .fill || !isExact) { left -= child.size.width }
      for i in children.indices where children[i].isFluid && (children[i].width != .fill || !isExact) {
        box.children[i] = children[i].resolved(max(0, left), isExact: false)
        left -= box.children[i].size.width
      }
      if children.contains(where: { $0.width == .fill && $0.isFluid }) {
        if !isExact {
          box.measure()
          settled = box.bare.width
          left = max(0, box.size.width - leading - trailing) - gap * CGFloat(children.count - 1)
          for child in box.children where child.width != .fill { left -= child.size.width }
        }
        let widths = box.shares(of: left)
        for i in children.indices where children[i].width == .fill { box.children[i] = children[i].resolved(widths[i], isExact: true) }
      }
    }
    box.measure()
    if let settled { box.bare.width = settled }
    box.isFluid = false
    return box
  }

  /// How long each child that fills is, when they share `room`. Those that reach a limit leave the rest to the others.
  @inlinable func shares(of room: CGFloat) -> [CGFloat] {
    let isRow = axis == .row
    var lengths = [CGFloat](repeating: 0, count: children.count), left = room
    var open = children.indices.filter { (isRow ? children[$0].width : children[$0].height) == .fill }
    while !open.isEmpty {
      let share = max(0, left / CGFloat(open.count))
      var missed: CGFloat = 0
      for i in open {
        lengths[i] = isRow ? children[i].limitedWidth(share) : children[i].limitedHeight(share)
        missed += lengths[i] - share
      }
      if missed == 0 { break }
      // As in CSS: settle those held up if together they took too much, or those held back if too little.
      let settled = open.filter { missed > 0 ? lengths[$0] > share : lengths[$0] < share }
      for i in settled { left -= lengths[i] }
      open.removeAll { settled.contains($0) }
    }
    return lengths
  }

  /// Lays it out in `frame`, whatever size it asked for, and calls `visit` with what each box holds.
  @inlinable public func place(in frame: CGRect, _ visit: (Content, CGRect) -> Void) {
    if isFluid { return resolved(frame.width, isExact: true).place(in: frame, visit) }
    if let content { visit(content, frame) }
    guard !children.isEmpty else { return }
    let isRow = axis == .row
    let inner = CGRect(x: frame.minX + leading, y: frame.minY + top, width: max(0, frame.width - leading - trailing),
                       height: max(0, frame.height - top - bottom))
    let across = isRow ? inner.height : inner.width
    if axis == .stack {
      for child in children {
        let size = CGSize(width: child.width == .fill ? child.limitedWidth(inner.width) : child.size.width,
                          height: child.height == .fill ? child.limitedHeight(inner.height) : child.size.height)
        child.place(in: CGRect(x: inner.minX + (inner.width - size.width) * child.anchor.x, y: inner.minY + (inner.height - size.height) * child.anchor.y,
                               width: size.width, height: size.height), visit)
      }
      return
    }
    // Only something that fills needs to know what's left.
    var fills = 0, isLimited = false, left = (isRow ? inner.width : inner.height) - gap * CGFloat(children.count - 1)
    for i in children.indices {
      if (isRow ? children[i].width : children[i].height) == .fill {
        fills += 1
        if isRow ? children[i].minWidth > 0 || children[i].maxWidth < .infinity : children[i].minHeight > 0 || children[i].maxHeight < .infinity { isLimited = true }
      } else {
        left -= isRow ? children[i].size.width : children[i].size.height
      }
    }
    let share = fills > 0 ? max(0, left / CGFloat(fills)) : 0, shares = isLimited ? shares(of: left) : []

    var at = isRow ? inner.minX : inner.minY
    for i in children.indices {
      let size = children[i].size
      let long = (isRow ? children[i].width : children[i].height) == .fill ? (isLimited ? shares[i] : share) : isRow ? size.width : size.height
      let wide = (isRow ? children[i].height : children[i].width) == .fill
        ? (isRow ? children[i].limitedHeight(across) : children[i].limitedWidth(across)) : isRow ? size.height : size.width
      let offset: CGFloat = switch align {
      case .start: 0
      case .center: (across - wide) / 2
      case .end: across - wide
      }
      children[i].place(in: isRow ? CGRect(x: at, y: inner.minY + offset, width: long, height: wide)
                          : CGRect(x: inner.minX + offset, y: at, width: wide, height: long), visit)
      at += long + gap
    }
  }
}
