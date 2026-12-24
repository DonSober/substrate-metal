import CoreGraphics
import SubstrateMotion
import ZeroKitUIAdapter

/// One table's column header in motion (`doc-table.tsx` "Sort headers", `SortHeader`): the tab,
/// each label's ink, the dividers the tab takes away, and each sortable column's glyph.
///
/// What it shows comes from `Input`: the column under the pointer, the sortable one focused from
/// the keyboard, the sort, and a column whose press just cleared the sort (no preview there until
/// the pointer or focus moves on). The label, divider and glyph changes are CSS transitions.
struct HeaderMotion {
  struct Input: Equatable {
    /// Any data column under the pointer, Status included.
    var hovered: DocColumn?
    /// A sortable header with keyboard focus (`:focus-visible`).
    var focused: SortKey?
    var sort: DocSort?
    /// A press here just turned the sort off.
    var cleared: SortKey?
    /// That press turned the clearing line to dust: the line is gone at once, rather than fading
    /// with its box (`data-cleared="dust"`).
    var clearedToDust = false

    /// Only a sortable column is pointed: its press sorts.
    var pointed: SortKey? { hovered?.sortKey }
    /// The column the pointer or keyboard focus is on, if any.
    var live: DocColumn? { hovered ?? focused.map(DocColumn.init) }
    func previewing(_ key: SortKey) -> Bool { (pointed == key || focused == key) && cleared != key }
    func dimmed(_ key: SortKey) -> Bool { sort?.key == key && live != nil && live != DocColumn(key) }
    /// Under the pointer or focus: full ink.
    func isLive(_ key: SortKey) -> Bool { pointed == key || focused == key }
    func direction(_ key: SortKey) -> DocSort.Direction? { sort?.key == key ? sort?.direction : nil }

    /// What the glyph's box shows: while previewing, what a press would do (an arrow, or the line
    /// that clears); otherwise the sort, or an arrow up ready for the next preview.
    func glyph(_ key: SortKey) -> Glyph {
      if previewing(key) {
        switch DocSort.next(after: sort, pressing: key)?.direction {
        case .ascending: return .ascending
        case .descending: return .descending
        case nil: return .clear
        }
      }
      return direction(key) == .descending ? .descending : .ascending
    }
  }

  enum Glyph { case ascending, descending, clear }

  /// CSS `ease`, 120 ms: the labels', dividers' and glyph box's transitions.
  static var quick: MotionTransition { AppMotion.sortQuick.transition }
  /// The arrow's turn and the glyphs' scale: 200 ms `cubic-bezier(0.25, 1, 0.5, 1)`.
  static var turn: MotionTransition { AppMotion.sortTurn.transition }
  /// The glyphs' fade: 150 ms CSS `ease`.
  static var glyphFade: MotionTransition { AppMotion.sortGlyphFade.transition }
  /// The glyph going out blurs this far (`filter: blur(2px)`, on the fade's curve).
  static let glyphBlur: CGFloat = 2
  /// A hidden box's glyph changes wait out its fade, then take no time (`all 0s 120ms`).
  static let held = MotionTransition.tween(durationMs: 120, ease: { $0 < 1 ? 0 : 1 })

  private(set) var input = Input()
  var tab = HeaderTab()
  private var started = false
  private var labelInk: [DocColumn: MotionValue] = [:]
  private var dividers: [DocColumn: MotionValue] = [:]
  private var glyphs: [SortKey: GlyphMotion] = [:]
  /// Clearing lines turned to dust, by the column they were in.
  private(set) var dust: [SortKey: Dust] = [:]
  private var dustCount: UInt64 = 0

  struct GlyphMotion {
    /// The box: 0 hidden … 1 shown.
    var shown = MotionValue(0)
    /// 0 pointing down … 1 turned up.
    var turn = MotionValue(1)
    /// 0 the arrow … 1 the clearing line: opacity and scale run on their own curves.
    var clearFade = MotionValue(0)
    var clearScale = MotionValue(0)
    var arrowInk = MotionValue(0.5)

    mutating func advance(dtMs: Double) -> Bool {
      var moving = shown.advance(dtMs: dtMs)
      moving = turn.advance(dtMs: dtMs) || moving
      moving = clearFade.advance(dtMs: dtMs) || moving
      moving = clearScale.advance(dtMs: dtMs) || moving
      return arrowInk.advance(dtMs: dtMs) || moving
    }
  }

  func labelInk(_ column: DocColumn) -> Float { Float(labelInk[column]?.value ?? Self.ink(.rest)) }
  private static func ink(_ phase: PartPhase) -> Double { AppTokens.States.headerLabel.settled(.ink, in: phase).value }
  func dividerOpacity(_ column: DocColumn) -> Float { Float(dividers[column]?.value ?? 1) }
  func glyph(_ key: SortKey) -> GlyphMotion { glyphs[key] ?? GlyphMotion() }
  /// The clearing line's opacity on top of its fade: none once it has turned to dust.
  func clearInk(_ key: SortKey) -> Float { input.cleared == key && input.clearedToDust ? 0 : 1 }

  /// Turns `key`'s clearing line to dust (`scale`: device pixels per point).
  mutating func turnToDust(_ key: SortKey, scale: CGFloat) {
    dustCount += 1
    let line = Dust.clearLine
    dust[key] = Dust(strokes: line.strokes, width: line.width, scale: scale, duration: Dust.clearDuration,
                     seed: dustCount)
  }

  /// Points everything at `input`. `columns` are the columns laid out, in order, and `spot` where
  /// a column's header is now. The first update snaps: the page opens at rest.
  mutating func update(_ input: Input, columns: [DocColumn], spot: (DocColumn) -> HeaderTab.Spot?,
                       reduceMotion: Bool) {
    let snap = !started
    started = true
    self.input = input
    let key = input.live ?? input.sort.map { DocColumn($0.key) }
    tab.set(key, hot: input.live != nil, spot: key.flatMap(spot), reduceMotion: reduceMotion)

    for column in columns {
      let ink: Double
      if let sortKey = column.sortKey {
        ink = Self.ink(input.isLive(sortKey) ? .hover : input.sort?.key == sortKey ? .on : .rest)
      } else {
        // Status doesn't sort, but its label darkens under the tab like a pointed one.
        ink = Self.ink(tab.isPlaced && tab.key == column ? .hover : .rest)
      }
      Self.set(&labelInk[column, default: MotionValue(ink)], ink, Self.quick, snap: snap || reduceMotion)
    }

    // The tab takes the dividers on either side of its column away: its own, and the next one's.
    var hidden = Set<DocColumn>()
    if tab.isPlaced, let key = tab.key, let i = columns.firstIndex(of: key) {
      hidden.insert(key)
      if i + 1 < columns.count { hidden.insert(columns[i + 1]) }
    }
    for column in columns where column != .client {
      let target: Double = hidden.contains(column) ? 0 : 1
      Self.set(&dividers[column, default: MotionValue(target)], target, Self.quick, snap: snap || reduceMotion)
    }

    for column in columns {
      guard let key = column.sortKey else { continue }
      var g = glyphs[key] ?? GlyphMotion()
      let shown = input.previewing(key) || input.direction(key) != nil
      let glyph = input.glyph(key)
      let still = snap || reduceMotion
      Self.set(&g.shown, shown ? 1 : 0, Self.quick, snap: still)
      let arrowInk = shown && input.isLive(key) ? 1 : shown && input.dimmed(key) ? 0.25 : 0.5
      if shown {
        // Only an ascending glyph is turned: the line's arrow points down as it fades.
        Self.set(&g.turn, glyph == .ascending ? 1 : 0, Self.turn, snap: still)
        Self.set(&g.clearFade, glyph == .clear ? 1 : 0, Self.glyphFade, snap: still)
        Self.set(&g.clearScale, glyph == .clear ? 1 : 0, Self.turn, snap: still)
        Self.set(&g.arrowInk, arrowInk, Self.quick, snap: still)
      } else {
        Self.set(&g.turn, glyph == .ascending ? 1 : 0, Self.held, snap: still)
        Self.set(&g.clearFade, 0, Self.held, snap: still)
        Self.set(&g.clearScale, 0, Self.held, snap: still)
        Self.set(&g.arrowInk, arrowInk, Self.held, snap: still)
      }
      glyphs[key] = g
    }
  }

  /// The columns moved under the tab.
  mutating func relayout(spot: HeaderTab.Spot?, reduceMotion: Bool) {
    tab.relayout(spot, reduceMotion: reduceMotion)
  }

  /// Starts a transition only when the target changes, as CSS does.
  private static func set(_ value: inout MotionValue, _ target: Double, _ transition: MotionTransition, snap: Bool) {
    if snap {
      value.snap(to: target)
    } else if value.target != target {
      value.animate(to: target, with: transition)
    }
  }

  mutating func advance(dtMs: Double) -> Bool {
    var moving = tab.advance(dtMs: dtMs)
    for key in Array(labelInk.keys) { moving = labelInk[key]!.advance(dtMs: dtMs) || moving }
    for key in Array(dividers.keys) { moving = dividers[key]!.advance(dtMs: dtMs) || moving }
    for key in Array(glyphs.keys) { moving = glyphs[key]!.advance(dtMs: dtMs) || moving }
    for key in Array(dust.keys) {
      if dust[key]!.advance(dtMs: dtMs) {
        moving = true
      } else {
        dust[key] = nil
      }
    }
    return moving
  }
}

extension DocColumn {
  init(_ key: SortKey) {
    switch key {
    case .client: self = .client
    case .amount: self = .amount
    case .paid: self = .paid
    case .issued: self = .issued
    }
  }
}
