import CoreGraphics
import SubstrateMotion

/// One menu in motion: its house grows out of whatever opened it into a panel of rows, and shrinks
/// back (`grow`, 0 to 1). One pill follows the highlight (`menu-pill.ts`): from the button it opened
/// from if it has one, else fading in on the first row highlighted and out when there is none.
///
/// Closing, it keeps the rows it had: picking one changes the list under it.
struct MenuPanel {
  typealias T = AppTokens.Menu

  let header: MenuLayout.Header
  private(set) var isOpen = false
  private(set) var items: [MenuItem] = []
  private(set) var layout: MenuLayout?
  private(set) var highlighted: String?
  /// The panel's full height as it opened: the palette keeps its top there as its list shortens.
  private(set) var openHeight: CGFloat = 0

  private var growValue = MotionValue(0)
  /// Only under reduced motion does the panel fade rather than grow.
  private var fadeValue = MotionValue(1)
  private var heightValue = MotionValue(0)
  private var pillY = MotionValue(0)
  private var pillFade = MotionValue(0)
  private var rowFade: [MotionValue] = []
  private var ink = Fades(AppMotion.selectInk.transition)
  private var scrollValue = MotionValue(0)

  init(_ header: MenuLayout.Header) { self.header = header }

  var grow: CGFloat { CGFloat(growValue.value) }
  var height: CGFloat { CGFloat(heightValue.value) }
  /// How solid the panel is: it fades over the start of its growth, where it's still its button.
  var opacity: Float { Float(max(0, min(1, growValue.value * 5)) * fadeValue.value) }
  /// The pill's top, from the panel's.
  var pillOffsetY: CGFloat { CGFloat(pillY.value) - (isPillOnHeader ? 0 : scroll) }
  var pillOpacity: Float { Float(pillFade.value) }
  var scroll: CGFloat { CGFloat(scrollValue.value) }
  func rowOpacity(_ i: Int) -> Float { rowFade.indices.contains(i) ? Float(rowFade[i].value) : Float(isOpen ? 1 : 0) }
  func ink(_ item: MenuItem) -> Float { ink.progress(item.id) }

  private var isPillOnHeader: Bool { header == .trigger }
  /// Closed and still: nothing of it to draw.
  var isAtRest: Bool { !isOpen && !growValue.isAnimating && !fadeValue.isAnimating }

  mutating func update(open: Bool, items next: [MenuItem], highlighted id: String?, layout nextLayout: @autoclosure () -> MenuLayout,
                       reduceMotion: Bool) {
    guard open || isOpen else { return }
    let still = MotionTransition.instant
    let toggled = open != isOpen
    let fresh = isAtRest
    isOpen = open
    if open {
      let layout = nextLayout()
      let resized = layout != self.layout
      self.layout = layout
      items = next
      if toggled {
        openHeight = layout.height
        scrollValue.snap(to: 0)
        if fresh {
          heightValue.snap(to: Double(layout.height))
          pillY.snap(to: Double(MenuLayout.inset))
          pillFade.snap(to: header == .trigger ? 1 : 0)
          highlighted = nil
        }
      }
      if resized || toggled {
        heightValue.animate(to: Double(layout.height), with: reduceMotion || fresh ? still : AppMotion.menuMorph.transition,
                            holdsFirstFrame: false)
        // A shorter list can't stay scrolled past its end.
        if Double(maxScroll) < scrollValue.target { scrollValue.snap(to: Double(maxScroll)) }
      }
    }
    if toggled {
      if reduceMotion {
        growValue.snap(to: 1)
        if open, fresh { fadeValue.snap(to: 0) }
        fadeValue.animate(to: open ? 1 : 0, with: AppMotion.menuFade.transition, holdsFirstFrame: false)
      } else {
        if open { fadeValue.snap(to: 1) }
        growValue.animate(to: open ? 1 : 0, with: AppMotion.menuMorph.transition, holdsFirstFrame: false)
      }
      playRows(open: open, reduceMotion: reduceMotion)
    }
    movePill(to: open ? id : nil, toggled: toggled, reduceMotion: reduceMotion)
  }

  private var maxScroll: CGFloat { layout.map { max(0, $0.contentHeight - $0.listHeight) } ?? 0 }

  private mutating func movePill(to id: String?, toggled: Bool, reduceMotion: Bool) {
    guard let layout else { return }
    let changed = id != highlighted
    highlighted = id
    let follow = reduceMotion ? MotionTransition.instant : toggled ? AppMotion.menuMorph.transition : AppMotion.menuFollow.transition
    let fade = reduceMotion ? MotionTransition.instant : AppMotion.menuPillFade.transition
    for item in items { ink.set(item.id, on: item.id == id, reduceMotion: reduceMotion) }
    guard let row = items.firstIndex(where: { $0.id == id }).map({ layout.rows[$0] }) else {
      if header == .trigger {
        pillY.animate(to: Double(MenuLayout.inset), with: follow, holdsFirstFrame: false)
      } else if pillFade.target != 0 {
        pillFade.animate(to: 0, with: fade, holdsFirstFrame: false)
      }
      return
    }
    let y = Double(layout.listTop + row.minY)
    // Out of sight it goes straight to its row, then fades in there.
    let visible = pillFade.value > 0.01
    if pillY.target != y || changed { pillY.animate(to: y, with: visible ? follow : .instant, holdsFirstFrame: false) }
    if pillFade.target != 1 { pillFade.animate(to: 1, with: fade, holdsFirstFrame: false) }
  }

  /// Scrolls the list so the highlighted row shows, with the heading above the first (the arrow keys).
  mutating func reveal(reduceMotion: Bool) {
    guard let layout, maxScroll > 0, let i = items.firstIndex(where: { $0.id == highlighted }) else { return }
    let row = layout.rows[i]
    let top = i == 0 ? 0 : row.minY, now = CGFloat(scrollValue.target)
    let to = top < now ? top : max(now, row.maxY - layout.listHeight)
    guard to != now else { return }
    scrollValue.animate(to: Double(to), with: reduceMotion ? .instant : AppMotion.menuFollow.transition, holdsFirstFrame: false)
  }

  /// Scrolls the list by hand. Returns whether it moved.
  mutating func scroll(by dy: CGFloat) -> Bool {
    let to = min(max(0, scroll + dy), maxScroll)
    guard to != scroll else { return false }
    scrollValue.snap(to: Double(to))
    return true
  }

  /// Opening, the rows fade in one after another; closing, they go together, before the panel has
  /// shrunk past them.
  private mutating func playRows(open: Bool, reduceMotion: Bool) {
    if open {
      rowFade = items.indices.map { i in
        var v = rowFade.indices.contains(i) ? rowFade[i] : MotionValue(0)
        if reduceMotion {
          v.snap(to: 1)
        } else {
          v.animate(to: 1, spec: AppMotion.menuRowIn.spec.delayed(by: 40 + Double(min(i, 12)) * T.stagger.value), holdsFirstFrame: false)
        }
        return v
      }
    } else if !reduceMotion {
      for i in rowFade.indices { rowFade[i].animate(to: 0, with: AppMotion.menuFade.transition, holdsFirstFrame: false) }
    }
  }

  /// A design value it's laid out from changed: open, it takes its new shape without motion.
  mutating func relayout(_ next: MenuLayout) {
    guard isOpen else { return }
    layout = next
    openHeight = next.height
    heightValue.snap(to: Double(next.height))
    let row = items.firstIndex { $0.id == highlighted }.map { next.rows[$0] }
    pillY.snap(to: Double(row.map { next.listTop + $0.minY } ?? MenuLayout.inset))
    scrollValue.snap(to: Double(min(scroll, maxScroll)))
  }

  /// Returns whether anything still moves.
  mutating func advance(dtMs: Double) -> Bool {
    guard !isAtRest else { return false }
    var moving = growValue.advance(dtMs: dtMs)
    moving = fadeValue.advance(dtMs: dtMs) || moving
    moving = heightValue.advance(dtMs: dtMs) || moving
    moving = pillY.advance(dtMs: dtMs) || moving
    moving = pillFade.advance(dtMs: dtMs) || moving
    moving = scrollValue.advance(dtMs: dtMs) || moving
    moving = ink.advance(dtMs: dtMs) || moving
    for i in rowFade.indices { moving = rowFade[i].advance(dtMs: dtMs) || moving }
    if isAtRest {
      growValue.snap(to: 0)
      rowFade = []
    }
    return moving
  }
}
