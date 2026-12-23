import CoreGraphics
import XCTest
@testable import ZeroKitUI

/// UI SDK's popup rules that would go wrong without anyone noticing at first. Expected values come
/// from its own tests at 8485a13.
@MainActor final class PopupTests: XCTestCase {
  /// Commits what `nodes` returns after anything that could change it, as an adapter would.
  @MainActor private final class Screen {
    let host = UIRuntime(viewport: CGRect(x: 0, y: 0, width: 1000, height: 800))
    var nodes: () -> [ComponentNode] = { [] }
    var said: [String] = []
    init() {
      host.onAnnounce = { [unowned self] text, _ in said.append(text) }
    }
    func render() {
      for _ in 0..<3 {
        host.commit(nodes())
        host.advance(by: 0)
      }
    }
    func advance(_ seconds: Double) {
      host.advance(by: seconds)
      render()
    }
    func pointer(_ phase: PointerInput.Phase, _ x: CGFloat, _ y: CGFloat) {
      let input = PointerInput(phase, at: CGPoint(x: x, y: y), time: host.now)
      host.pointer(input)
      render()
    }
    func click(_ x: CGFloat, _ y: CGFloat) {
      pointer(.down, x, y)
      pointer(.up, x, y)
    }
    func key(_ key: Key, _ modifiers: Modifiers = []) {
      host.key(KeyPress(key, modifiers: modifiers))
      render()
    }
    /// Lets an action's task run.
    func wait(until done: () -> Bool) async {
      for _ in 0..<1000 where !done() { await Task.yield() }
      render()
    }
  }

  private func node(_ part: AnyPart, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, z: Int = 0,
                    _ children: [ComponentNode] = []) -> ComponentNode {
    ComponentNode(part: part, frame: CGRect(x: x, y: y, width: width, height: height), z: z, children: children.filter(\.part.isPresent))
  }
  private func shown(_ nodes: [ComponentNode]) -> [ComponentNode] { nodes.filter(\.part.isPresent) }

  /// A plain button that counts its presses.
  private final class Presses { var count = 0 }
  private let button = definePrimitive(
    name: "button", state: { (_: Presses) in 0 }, api: { $0.options },
    slots: Slot<Int, Presses, Void>("root", role: { _ in .button }, focus: { _ in .tabStop }, press: { part, _ in part.api.count += 1 }))

  // MARK: Behaviors

  func testAPopupFlipsShiftsAndIsCutToFit() {
    let size = CGSize(width: 200, height: 300)
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    func place(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ side: PopupSide = .bottom, offset: CGFloat = 4,
               in viewport: CGRect? = nil, _ direction: LayoutDirection = .leftToRight) -> PopupPosition {
      PopupPlacement(side: side, align: .start, sideOffset: offset).position(
        size, beside: CGRect(x: x, y: y, width: width, height: height), in: viewport ?? screen, direction: direction)
    }
    let below = place(100, 100, 80, 30)
    XCTAssertEqual(below.frame, CGRect(x: 100, y: 134, width: 200, height: 300))
    XCTAssertEqual(below.available.height, 800 - 8 - 134)
    XCTAssertEqual(place(100, 700, 80, 30).frame.minY, 396)
    XCTAssertEqual(place(100, 700, 80, 30).side, .top)
    XCTAssertEqual(place(950, 100, 40, 30).frame.minX, 792)
    XCTAssertEqual(place(850, 100, 120, 30, .right, offset: 0).frame.minX, 650)
    XCTAssertEqual(place(500, 100, 80, 30, .bottom, .rightToLeft).frame.minX, 380)
    // It never lets go of an anchor that scrolled away.
    XCTAssertEqual(place(-600, 100, 80, 30).frame.minX, -520)
    XCTAssertEqual(place(0, -2000, 1000, 800).frame.minY, -1196)
    // Without room on either side of a big anchor, it goes inside.
    let inside = place(0, 0, 1000, 800)
    XCTAssertTrue(inside.isInside)
    XCTAssertEqual(inside.frame.origin, CGPoint(x: 8, y: 492))
    XCTAssertEqual(inside.available.height, 784)
    let zoomed = CGRect(x: 640, y: 200, width: 640, height: 400)
    XCTAssertEqual(place(1100, 300, 80, 30, in: zoomed).frame.minX, 1072)
    XCTAssertEqual(place(1100, 300, 80, 30, in: zoomed).available.height, 258)
    XCTAssertEqual(place(1100, 500, 80, 30, in: zoomed).side, .top)
  }

  func testTheSafeAreaFollowsAPointerOnItsWay() {
    let host = UIRuntime()
    let area = SafeArea(host: host)
    let popup = CGRect(x: 200, y: 100, width: 160, height: 200)
    var rested = 0
    func contains(from start: CGPoint, _ point: CGPoint) -> Bool {
      area.start(from: start, toward: { popup })
      return area.contains(point) { rested += 1 }
    }
    XCTAssertTrue(contains(from: CGPoint(x: 190, y: 120), CGPoint(x: 195, y: 140)))
    XCTAssertFalse(contains(from: CGPoint(x: 190, y: 120), CGPoint(x: 150, y: 140)))
    XCTAssertFalse(contains(from: CGPoint(x: 190, y: 120), CGPoint(x: 195, y: 400)))
    XCTAssertTrue(contains(from: CGPoint(x: 190, y: 120), CGPoint(x: 195, y: 140)))
    host.advance(by: 0.1)
    XCTAssertEqual(rested, 1)
    XCTAssertFalse(area.contains(CGPoint(x: 196, y: 140)) {})
  }

  // MARK: Popover and dialog

  /// Nothing else fails when it doesn't: the popup is just there, without animating in.
  func testTheFirstOpenEntersLikeAnyOther() {
    let screen = Screen()
    let popover = popover.make(id: "p", host: screen.host, options: PopupOptions(animation: .init(enter: 0.2)))
    for _ in 0..<2 {
      _ = popover.api.popup.open(PopupOpenRequest())
      XCTAssertEqual(popover.state.phase, .entering)
      _ = popover.api.popup.close(PopupCloseRequest())
    }
  }

  func testAPopoverSharesTheTabOrderAndLetsPressesThrough() {
    let screen = Screen()
    var reasons: [ChangeReason] = []
    let popover = popover.make(id: "p", host: screen.host, options: PopupOptions(
      open: Control(initial: false, onChange: { _, details in reasons.append(details.reason) }), animation: .init(exit: 0.2)))
    let presses = Presses()
    let after = button.make(id: "after", host: screen.host, options: presses)
    screen.nodes = { [self] in
      shown([
        node(popover.part(\.trigger, "", PopupTriggerProps()), 0, 0, 80, 30),
        node(after.part(\.self), 500, 0, 80, 30),
        node(popover.part(\.content), 0, 40, 200, 100, z: 1, [node(popover.part(\.close), 0, 40, 50, 20, z: 1)]),
      ])
    }
    screen.render()
    let (trigger, close) = (PartRef("p", "trigger"), PartRef("p", "close"))
    screen.host.focus(trigger)
    screen.key(.enter)
    XCTAssertEqual(screen.host.focused, close)
    // It's rendered last, but Tab goes on from its trigger.
    screen.key(.tab, .shift)
    XCTAssertEqual(screen.host.focused, trigger)
    XCTAssertTrue(popover.api.isOpen)
    screen.key(.tab)
    XCTAssertEqual(screen.host.focused, close)
    screen.key(.tab)
    XCTAssertEqual(screen.host.focused, PartRef("after", "root"))
    XCTAssertEqual(reasons.last, .focusOut)

    // It stays rendered while it animates out.
    XCTAssertEqual(popover.state.phase, .leaving)
    XCTAssertTrue(popover.state.isMounted)
    screen.advance(0.2)
    XCTAssertFalse(popover.state.isMounted)

    screen.click(10, 10)
    XCTAssertTrue(popover.api.isOpen)
    screen.click(510, 10)
    XCTAssertEqual(reasons.last, .outsidePress)
    XCTAssertEqual(presses.count, 1)
    XCTAssertEqual(screen.host.focused, PartRef("after", "root"))
    screen.click(10, 10)
    screen.click(10, 10)
    XCTAssertEqual(reasons.suffix(2), [.triggerPress, .triggerPress])
    XCTAssertFalse(popover.api.isOpen)
  }

  func testNestedPopupsCloseOneAtATimeAndFocusReturnsThroughThem() {
    let screen = Screen()
    let outer = dialog.make(id: "outer", host: screen.host, options: DialogOptions())
    let inner = dialog.make(id: "inner", host: screen.host, options: DialogOptions())
    var closed: [String] = []
    let presses = Presses()
    let page = button.make(id: "page", host: screen.host, options: presses)
    screen.nodes = { [self] in
      shown([
        node(outer.part(\.trigger, "", PopupTriggerProps()), 0, 0, 80, 30),
        node(page.part(\.self), 0, 700, 80, 30),
        node(outer.part(\.content), 100, 100, 600, 500, z: 1, [
          node(inner.part(\.trigger, "", PopupTriggerProps()), 110, 110, 80, 30, z: 1),
          node(inner.part(\.content), 300, 300, 200, 100, z: 2, [
            node(inner.part(\.close, "a", DialogCloseProps()), 300, 300, 50, 20, z: 2),
            node(inner.part(\.close, "b", DialogCloseProps()), 360, 300, 50, 20, z: 2),
          ]),
        ]),
      ])
    }
    screen.render()
    screen.host.focus(PartRef("outer", "trigger"))
    func openBoth() {
      screen.key(.enter)
      screen.key(.enter)
      XCTAssertEqual(screen.host.focused, PartRef("inner", "close", "a"))
      outer.api.popup.onNextClose { closed.append("outer \($0.reason.rawValue)") }
      inner.api.popup.onNextClose { closed.append("inner \($0.reason.rawValue)") }
    }
    openBoth()
    XCTAssertEqual(outer.state.popup.stack, 1)
    XCTAssertTrue(inner.state.popup.isNested)
    // Tab stays inside the topmost.
    screen.key(.tab)
    screen.key(.tab)
    XCTAssertEqual(screen.host.focused, PartRef("inner", "close", "a"))
    screen.key(.escape)
    XCTAssertEqual(closed, ["inner escape-key"])
    XCTAssertEqual(screen.host.focused, PartRef("inner", "trigger"))
    screen.key(.escape)
    XCTAssertEqual(screen.host.focused, PartRef("outer", "trigger"))

    // A press on the page closes only the topmost, and reaches nothing.
    closed = []
    openBoth()
    screen.click(10, 710)
    XCTAssertEqual(closed, ["inner outside-press"])
    XCTAssertEqual(presses.count, 0)
    XCTAssertTrue(outer.api.isOpen)

    // The outer one takes the inner with it, and focus still ends on the outer's trigger.
    closed = []
    inner.api.popup.onNextClose { closed.append("inner \($0.reason.rawValue)") }
    screen.host.focus(PartRef("inner", "trigger"))
    screen.key(.enter)
    outer.api.close()
    screen.render()
    XCTAssertEqual(closed, ["inner parent-close", "outer imperative"])
    XCTAssertEqual(screen.host.focused, PartRef("outer", "trigger"))
  }

  func testWhichClosesADialogRefuses() {
    func refusal(_ reason: ChangeReason, dismissible: Bool = true, outside: Bool = true, pending: Bool = false,
                 beside: Bool = false) -> PopupRules.Refusal? {
      DialogApi.refusal(of: reason, isDismissible: dismissible, closesOnOutsidePress: outside, isPending: pending, isBeside: beside)
    }
    XCTAssertNil(refusal(.escapeKey))
    XCTAssertEqual(refusal(.escapeKey, dismissible: false), .attempt)
    XCTAssertNil(refusal(.closePress, dismissible: false))
    XCTAssertEqual(refusal(.outsidePress, outside: false), .attempt)
    XCTAssertEqual(refusal(.outsidePress, outside: false, beside: true), .silent)
    XCTAssertEqual(refusal(.escapeKey, pending: true), .attempt)
    XCTAssertEqual(refusal(.triggerPress, pending: true), .silent)
    for reason in [.imperative, Popup.action, .parentClose] as [ChangeReason] { XCTAssertNil(refusal(reason, pending: true)) }
  }

  func testAnActionHoldsTheDialogAndConfirmAsksOneQuestionAtATime() async {
    struct Failed: Error {}
    let screen = Screen()
    let alert = alertDialog.make(id: "a", host: screen.host, options: DialogOptions())
    var resume: CheckedContinuation<Void, any Error>?
    let action: PopupAction = { try await withCheckedThrowingContinuation { resume = $0 } }
    screen.nodes = { [self] in
      shown([node(alert.part(\.content), 0, 0, 200, 100, [
        node(alert.part(\.close, "no", DialogCloseProps()), 0, 0, 50, 20),
        node(alert.part(\.close, "yes", DialogCloseProps(value: DialogApi.confirmed, action: action)), 60, 0, 50, 20),
      ])])
    }
    screen.render()
    var answers: [Bool] = []
    let first = Task { answers.append(await alert.api.confirm("one")) }
    await screen.wait { alert.api.isOpen }
    let second = Task { answers.append(await alert.api.confirm("two")) }
    await screen.wait { false }
    XCTAssertEqual(alert.api.payload, AnyHashable("one"))
    XCTAssertEqual(screen.host.focused, PartRef("a", "close", "no"))

    screen.click(70, 10)
    await screen.wait { resume != nil }
    screen.key(.escape)
    screen.click(10, 10)
    XCTAssertTrue(alert.api.isOpen)
    screen.advance(1)
    XCTAssertEqual(screen.said, ["Loading"])
    resume?.resume(throwing: Failed())
    await screen.wait { alert.state.pending == nil }
    XCTAssertTrue(alert.state.failures["yes"]?.error is Failed)
    XCTAssertTrue(alert.api.isOpen)

    resume = nil
    screen.click(70, 10)
    await screen.wait { resume != nil }
    resume?.resume()
    await first.value
    await screen.wait { alert.api.payload == AnyHashable("two") }
    XCTAssertTrue(alert.api.isOpen)
    XCTAssertTrue(alert.state.failures.isEmpty)
    // An alert dialog's outside press closes nothing.
    screen.click(900, 700)
    XCTAssertTrue(alert.api.isOpen)
    screen.key(.escape)
    await second.value
    XCTAssertEqual(answers, [true, false])
  }

  // MARK: Tooltip

  func testTooltipsShareTheirWarmthAndOneShowsAtATime() {
    let screen = Screen()
    let tips = ["outer", "inner", "far"].map { tooltip.make(id: $0, host: screen.host, options: TooltipOptions()) }
    let (outer, inner, far) = (tips[0], tips[1], tips[2])
    screen.nodes = { [self] in
      shown([
        node(outer.part(\.trigger, "", TooltipTriggerProps("Outer")), 0, 300, 200, 60, [
          node(inner.part(\.trigger, "", TooltipTriggerProps("Inner")), 150, 310, 40, 40),
        ]),
        node(far.part(\.trigger, "", TooltipTriggerProps("Far")), 500, 300, 40, 40),
      ] + tips.map { node($0.part(\.content), 0, 0, 40, 20, z: 1) })
    }
    screen.render()
    func open() -> [Bool] { tips.map(\.state.open) }
    screen.pointer(.move, 10, 310)
    screen.advance(0.59)
    XCTAssertEqual(open(), [false, false, false])
    screen.advance(0.01)
    XCTAssertEqual(open(), [true, false, false])
    XCTAssertFalse(outer.state.isInstant)

    // Into a trigger inside its own, and back out.
    screen.pointer(.move, 160, 320)
    XCTAssertEqual(open(), [false, true, false])
    XCTAssertTrue(inner.state.isInstant)
    screen.pointer(.move, 100, 355)
    screen.advance(0)
    XCTAssertEqual(open(), [true, false, false])

    screen.pointer(.move, 510, 310)
    XCTAssertEqual(open(), [false, false, true])
    // A press closes it until the pointer comes back.
    screen.click(510, 310)
    screen.advance(1)
    XCTAssertEqual(open(), [false, false, false])
    screen.pointer(.move, 700, 700)
    screen.pointer(.move, 510, 310)
    XCTAssertEqual(open(), [false, false, false], "Cold after 0.4 seconds")

    // Focus opens it at once, but only from the keyboard.
    screen.pointer(.move, 700, 700)
    screen.key(.tab)
    XCTAssertEqual(open().filter { $0 }.count, 1)
    screen.key(.escape)
    XCTAssertEqual(open(), [false, false, false])
  }

  // MARK: Toasts

  func testAToastKeepsTheTimeItHasLeft() {
    let host = UIRuntime()
    var expired: [String] = []
    let allowed = Presses()
    let timers = ToastTimers(host: host) { id in
      expired.append(id)
      return allowed.count > 0
    }
    timers.update([.init(id: "a", version: 1, duration: 4)], queued: ["a"])
    host.advance(by: 1)
    timers.pause(.hover)
    timers.pause(.window)
    host.advance(by: 10)
    timers.resume(.window)
    host.advance(by: 10)
    XCTAssertEqual(timers.remaining("a"), 3)
    timers.resume(.hover)
    host.advance(by: 3)
    // The close was canceled, so it starts over.
    XCTAssertEqual(expired, ["a"])
    XCTAssertEqual(timers.remaining("a"), 4)
    allowed.count = 1
    // Pushed off screen it waits, and an update restarts it.
    host.advance(by: 1)
    timers.update([], queued: ["a"])
    host.advance(by: 10)
    XCTAssertEqual(timers.remaining("a"), 3)
    timers.update([.init(id: "a", version: 2, duration: 5)], queued: ["a"])
    host.advance(by: 5)
    XCTAssertEqual(expired, ["a", "a"])
  }

  func testWhichSwipesDismiss() {
    XCTAssertEqual(ToastSwipe.directions(side: .bottom, align: .end, in: .leftToRight), [.down, .right])
    XCTAssertEqual(ToastSwipe.directions(side: .bottom, align: .end, in: .rightToLeft), [.down, .left])
    XCTAssertEqual(ToastSwipe.start(CGVector(dx: 3, dy: 2), toward: [.down]), .undecided)
    XCTAssertEqual(ToastSwipe.start(CGVector(dx: 0, dy: 20), toward: [.down]), .swipe(.vertical))
    XCTAssertEqual(ToastSwipe.start(CGVector(dx: 20, dy: 2), toward: [.down]), .refused)
    func outcome(_ x: CGFloat, _ y: CGFloat, _ speedX: CGFloat = 0, _ speedY: CGFloat = 0) -> ToastSwipe.Direction? {
      ToastSwipe.outcome(CGVector(dx: x, dy: y), velocity: CGVector(dx: speedX, dy: speedY), toward: [.down, .right])
    }
    XCTAssertEqual(outcome(0, 45), .down)
    XCTAssertNil(outcome(0, 20))
    XCTAssertEqual(outcome(0, 20, 0, 500), .down)
    XCTAssertNil(outcome(-80, 0, -2000))
  }

  func testARegionReadsHoldsAndSwipesItsToasts() {
    let screen = Screen()
    let toaster = Toaster()
    let region = toastRegion.make(id: "t", host: screen.host, options: ToastRegionOptions(toaster: toaster, exit: 0.2))
    screen.nodes = { [self] in
      [node(region.part(\.region), 700, 500, 300, 300, z: 9, region.state.items.map { item in
        node(region.part(\.toast, item.id), 700, 700 - 60 * CGFloat(item.index), 300, 50, z: 9, [
          node(region.part(\.close, item.id, ToastButton("Close")), 960, 700 - 60 * CGFloat(item.index), 30, 20, z: 9),
        ])
      })]
    }
    screen.render()
    func ids() -> [String] { toaster.toasts.map(\.id) }
    for name in ["a", "b", "c", "d"] { toaster.show(.init(name.uppercased(), id: name)) }
    screen.render()
    XCTAssertEqual(region.state.items.filter { !$0.isLeaving }.map(\.id), ["d", "c", "b"])
    screen.advance(0.1)
    // Read together, and the one that never fit isn't.
    XCTAssertEqual(screen.said, ["D. C. B"])

    // The pointer holds every toast.
    screen.pointer(.move, 710, 710)
    screen.advance(10)
    XCTAssertEqual(ids().count, 4)
    // One swiped to the edge leaves the way it went, and the oldest gets its place.
    screen.pointer(.down, 710, 710)
    screen.pointer(.move, 710, 730)
    screen.pointer(.move, 710, 760)
    XCTAssertEqual(region.state.swipes["d"]?.offset, CGVector(dx: 0, dy: 50))
    screen.pointer(.up, 710, 760)
    XCTAssertEqual(ids(), ["c", "b", "a"])
    XCTAssertEqual(region.state.swipes["d"]?.direction, .down)
    XCTAssertEqual(region.state.items.map(\.isLeaving), [true, false, false, false])
    XCTAssertEqual(ToastStack(region.state.items, heights: ["d": 50, "c": 60, "b": 50, "a": 50]).offsets, ["c": 0, "b": 60, "a": 110])
    screen.advance(0.2)
    XCTAssertEqual(region.state.items.map(\.id), ["c", "b", "a"])

    // Focus goes to the next toast as one closes, and back out after the last.
    XCTAssertEqual(screen.host.focused, PartRef("t", "toast", "c"))
    screen.host.focus(nil)
    XCTAssertTrue(region.api.focus())
    screen.render()
    XCTAssertEqual(screen.host.focused, PartRef("t", "toast", "c"))
    for next in ["b", "a"] {
      screen.key(.escape)
      XCTAssertEqual(screen.host.focused, PartRef("t", "toast", next))
    }
    screen.key(.escape)
    XCTAssertNil(screen.host.focused)
    XCTAssertEqual(ids(), [])
  }

  func testPressingAToastLeavesPopupsOpen() async {
    let screen = Screen()
    let toaster = Toaster()
    let region = toastRegion.make(id: "t", host: screen.host, options: ToastRegionOptions(toaster: toaster))
    let popover = popover.make(id: "p", host: screen.host, options: PopupOptions())
    screen.nodes = { [self] in
      shown([
        node(popover.part(\.trigger, "", PopupTriggerProps()), 0, 0, 80, 30),
        node(popover.part(\.content), 0, 60, 80, 30, z: 1),
        node(region.part(\.region), 700, 500, 300, 300, z: 9, region.state.items.map {
          node(region.part(\.toast, $0.id), 700, 700, 300, 50, z: 9, [node(region.part(\.action, $0.id), 960, 700, 30, 20, z: 9)])
        }),
      ])
    }
    screen.render()
    let undone = Presses()
    toaster.show("Deleted", action: ToastButton("Undo") { undone.count += 1 })
    screen.render()
    screen.click(10, 10)
    screen.click(970, 705)
    // The press focuses the button, which isn't focus leaving the popover.
    XCTAssertEqual(screen.host.focused, PartRef("t", "action", toaster.toasts[0].id))
    XCTAssertTrue(popover.api.isOpen)
    await screen.wait { toaster.toasts.isEmpty }
    XCTAssertEqual(undone.count, 1)
    XCTAssertTrue(toaster.toasts.isEmpty)
  }
}
