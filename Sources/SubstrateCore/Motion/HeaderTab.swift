import CoreGraphics
import SubstrateMotion

/// A table's header tab (`header-tab.ts`): one shape for the whole header row that marks a column
/// the way a browser marks its tabs. At rest it sits on the sorted column, filled 10% white; while
/// the pointer (or keyboard focus) is on a header it springs over to that one, filled 2% ink, and
/// when the pointer leaves it springs back and settles. With no sort and nothing under the pointer
/// it fades out where it is.
///
/// All of it is Motion's `animate`, which moves on the first frame (`holdsFirstFrame: false`).
struct HeaderTab {
  /// Fast and without overshoot: it follows the pointer from column to column.
  static var follow: MotionTransition { AppMotion.headerFollow.transition }
  /// The fill rises quickly under the pointer and settles more slowly once it's gone (`easeOut`).
  static var fillIn: MotionTransition { AppMotion.headerFillIn.transition }
  static var fillOut: MotionTransition { AppMotion.headerFillOut.transition }
  /// Opacity runs as a WAAPI animation, whose default ease Motion sets to `easeOut`.
  static var fade: MotionTransition { AppMotion.headerFade.transition }
  static let easeOut = motionCubicBezier(0, 0, 0.58, 1)
  /// The tab's corners, and its outer ones at either end of the row: the tray's 15 pt corners
  /// less its 3 pt inset, so the two curves run side by side.
  static var radius: CGFloat { AppTokens.TableHeader.tabRadius.cg }
  static var edgeRadius: CGFloat { AppTokens.TableHeader.tabEdgeRadius.cg }
  /// Within this of the row's edge, a header reaches it.
  static let edge: CGFloat = 0.5

  /// Where a column's header is, from the row's start, and the tab's corners there.
  struct Spot: Equatable {
    var x: CGFloat
    var width: CGFloat
    var startRadius: CGFloat
    var endRadius: CGFloat

    /// The header box `x ..< x + width` in a row `rowWidth` wide: rounder on a side that meets
    /// the row's edge.
    init(x: CGFloat, width: CGFloat, rowWidth: CGFloat) {
      self.x = x
      self.width = width
      startRadius = x <= HeaderTab.edge ? HeaderTab.edgeRadius : HeaderTab.radius
      endRadius = x + width >= rowWidth - HeaderTab.edge ? HeaderTab.edgeRadius : HeaderTab.radius
    }
  }

  /// The column it marks, and whether the pointer or focus is on it.
  private(set) var key: DocColumn?
  private(set) var hot = false
  /// Placed on a column (the row's `data-tab`): its dividers step aside.
  private(set) var isPlaced = false
  private var shown = false
  private var lastHot: Bool?
  private var x = MotionValue(0), width = MotionValue(0)
  private var startRadius = MotionValue(radius), endRadius = MotionValue(radius)
  /// A spring is on its way: a relayout aims it rather than jumping.
  private var isMoving = false
  /// 0 at rest (10% white) … 1 hot (2% ink).
  private var heat = MotionValue(0)
  private var visibility = MotionValue(0)

  var opacity: Float { Float(visibility.value) }
  var fillProgress: Float { Float(heat.value) }
  /// The tab's box, from the row's start.
  var frame: (x: CGFloat, width: CGFloat, startRadius: CGFloat, endRadius: CGFloat) {
    (CGFloat(x.value), CGFloat(width.value), CGFloat(startRadius.value), CGFloat(endRadius.value))
  }

  /// Marks `key` (nil: nothing), `hot` while the pointer or focus is on it. `spot` is where its
  /// header is now (nil when it isn't laid out).
  mutating func set(_ key: DocColumn?, hot: Bool, spot: Spot?, reduceMotion: Bool) {
    guard key != self.key || hot != self.hot else { return }
    self.key = key
    self.hot = hot
    place(spot, glide: true, reduceMotion: reduceMotion)
  }

  /// The columns moved: keeps the tab on its column, aiming a running spring at the new spot.
  mutating func relayout(_ spot: Spot?, reduceMotion: Bool) {
    guard key != nil else { return }
    place(spot, glide: false, reduceMotion: reduceMotion)
  }

  private mutating func place(_ spot: Spot?, glide: Bool, reduceMotion: Bool) {
    guard key != nil, let spot else {
      hide(reduceMotion: reduceMotion)
      return
    }
    isPlaced = true
    paint()
    if !shown {
      // Arriving from nothing: it appears in place rather than flying in from where it last was.
      shown = true
      jump(spot)
      fadeTo(1, reduceMotion: reduceMotion)
      return
    }
    if (glide || isMoving) && !reduceMotion {
      for (value, target) in values(spot) { animate(value, to: target, with: Self.follow) }
      isMoving = true
      return
    }
    jump(spot)
  }

  private mutating func hide(reduceMotion: Bool) {
    isPlaced = false
    guard shown else { return }
    paint()
    shown = false
    if isMoving {
      // Stopped where it is.
      for path in [\HeaderTab.x, \.width, \.startRadius, \.endRadius] { self[keyPath: path].snap(to: self[keyPath: path].value) }
      isMoving = false
    }
    fadeTo(0, reduceMotion: reduceMotion)
  }

  private mutating func paint() {
    guard hot != lastHot else { return }
    lastHot = hot
    heat.animate(to: hot ? 1 : 0, with: hot ? Self.fillIn : Self.fillOut, holdsFirstFrame: false)
  }

  private mutating func fadeTo(_ target: Double, reduceMotion: Bool) {
    if reduceMotion {
      visibility.snap(to: target)
    } else {
      visibility.animate(to: target, with: Self.fade, holdsFirstFrame: false)
    }
  }

  private mutating func jump(_ spot: Spot) {
    isMoving = false
    for (path, target) in values(spot) { self[keyPath: path].snap(to: target) }
  }

  private func values(_ spot: Spot) -> [(WritableKeyPath<HeaderTab, MotionValue>, Double)] {
    [(\.x, Double(spot.x)), (\.width, Double(spot.width)), (\.startRadius, Double(spot.startRadius)),
     (\.endRadius, Double(spot.endRadius))]
  }

  private mutating func animate(_ path: WritableKeyPath<HeaderTab, MotionValue>, to target: Double,
                                with transition: MotionTransition) {
    self[keyPath: path].animate(to: target, with: transition, holdsFirstFrame: false)
  }

  /// Advances every value. Returns whether any still moves.
  mutating func advance(dtMs: Double) -> Bool {
    var moving = false
    for path in [\HeaderTab.x, \.width, \.startRadius, \.endRadius] {
      moving = self[keyPath: path].advance(dtMs: dtMs) || moving
    }
    if isMoving && !moving { isMoving = false }
    moving = heat.advance(dtMs: dtMs) || moving
    moving = visibility.advance(dtMs: dtMs) || moving
    return moving
  }
}
