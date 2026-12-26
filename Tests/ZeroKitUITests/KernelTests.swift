import CoreGraphics
import XCTest
@testable import ZeroKitUI

/// The smallest primitive there is. Copy its shape.
private struct DisclosureOptions { var open = Control(initial: false); var isDisabled = false }
private struct DisclosureState: Equatable { var open: Bool; var isDisabled = false }
@MainActor private final class DisclosureApi {
  private let context: PrimitiveContext<DisclosureOptions, DisclosureState>
  init(_ context: PrimitiveContext<DisclosureOptions, DisclosureState>) { self.context = context }
  @discardableResult func setOpen(_ open: Bool, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    context.change(\.open, \.open, to: open, reason: reason, event: event)
  }
}
@MainActor private struct DisclosureSlots {
  let trigger = Slot<DisclosureState, DisclosureApi, Void>(
    "trigger", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics { $0.isExpanded = part.state.open; $0.isDisabled = part.state.isDisabled; $0.controls = part.ref("panel") }
    },
    press: { part, event in part.api.setOpen(!part.state.open, reason: .triggerPress, event: event) })
  let panel = Slot<DisclosureState, DisclosureApi, Void>("panel", role: { _ in .region }, present: { $0.state.open })
}
@MainActor private let disclosure = definePrimitive(
  name: "disclosure",
  state: { DisclosureState(open: $0.open.start) },
  sync: { (options: DisclosureOptions, state: inout DisclosureState) in
    options.open.sync(&state.open)
    state.isDisabled = options.isDisabled
  },
  api: DisclosureApi.init, slots: DisclosureSlots())

/// Upstream's change rules, which fail silently: a component that ignores them still looks right.
@MainActor final class KernelTests: XCTestCase {
  /// A listener that writes: the listeners after it used to hear its write first and the write it answered last,
  /// so one that keeps what it's handed ended up on the older state.
  func testListenersHearWritesInTheOrderTheyWereMade() {
    let store = Store(0)
    var heard: [Int] = []
    _ = store.subscribe { _, new in if new == 1 { store.update { $0 = 2 } } }
    _ = store.subscribe { _, new in heard.append(new) }
    store.update { $0 = 1 }
    XCTAssertEqual(heard, [1, 2])
  }

  /// A listener holds a flag up around its own write, so that it knows the write when it hears of it. Told only
  /// after the listener had gone on, the write was taken for someone else's: a combobox's highlight stopped
  /// following its list.
  func testAListenersWriteIsHeardBeforeItGoesOn() {
    let store = Store(0)
    var isWriting = false
    var heardWhileWriting = false
    _ = store.subscribe { _, new in
      if new == 2 { heardWhileWriting = isWriting }
      guard new == 1 else { return }
      isWriting = true
      store.update { $0 = 2 }
      isWriting = false
    }
    store.update { $0 = 1 }
    XCTAssertTrue(heardWhileWriting)
  }

  /// A frame callback that another stopped earlier in the same frame used to run once more.
  func testAFrameCallbackStoppedThisFrameIsNotCalled() {
    let host = UIRuntime()
    var stopSecond: Cleanup = {}
    var ran = false
    _ = host.onFrame { _ in stopSecond(); return false }
    stopSecond = host.onFrame { _ in ran = true; return false }
    host.advance(by: 1.0 / 120)
    XCTAssertFalse(ran)
  }

  /// A part that's asked for and isn't present never binds, and unbinding is what forgets one: a list scrolled
  /// through kept a part for every row it had ever shown.
  func testPartsThatNeverBoundAreForgotten() {
    let host = UIRuntime()
    let instance = disclosure.make(id: "d", host: host, options: DisclosureOptions())
    for row in 0..<2_000 {
      host.advance(by: 1.0 / 120)
      XCTAssertNil(instance.part(\.panel, "\(row)").read(at: .zero))
    }
    XCTAssertLessThan(instance.context.partCount, 200)
  }

  /// A bound value is read once a render, which is what keeps a long list quick. Read too seldom, a control shows
  /// an old value and nothing says so.
  func testABoundValueIsReadOnceARenderAndAgainWhenItMayBeNew() {
    let host = UIRuntime()
    var open = false, reads = 0
    let bound = Control(get: { reads += 1; return open }, set: { (value: Bool, _) in open = value })
    let one = disclosure.make(id: "a", host: host, options: DisclosureOptions(open: bound))
    let other = disclosure.make(id: "b", host: host, options: DisclosureOptions(open: bound))

    host.beginRender()
    reads = 0
    for _ in 0..<10 { one.part(\.trigger); one.part(\.panel) }
    XCTAssertEqual(reads, 1, "A render should read a bound value once, however many parts are asked for")
    XCTAssertFalse(other.state.open)
    // The kernel tells the owner, as a control that settles itself while it's drawn does.
    one.api.setOpen(true)
    XCTAssertTrue(one.state.open, "A change the kernel asked for should show in the same render")
    XCTAssertTrue(other.state.open, "Another control bound to the same value should show it too")
    host.commit([])

    open = false
    XCTAssertFalse(one.state.open, "Between renders an owner's change should be seen at once")
    host.beginRender()
    XCTAssertFalse(one.state.open)
    host.advance(by: 1.0 / 120)
    open = true
    XCTAssertTrue(one.state.open, "A render that never committed shouldn't leave old values behind")
  }

  func testACanceledOrControlledChangeLeavesStateAlone() {
    let host = UIRuntime()
    var asked: [Bool] = []
    let controlled = disclosure.make(id: "a", host: host, options: DisclosureOptions(
      open: Control(value: false, onChange: { open, _ in asked.append(open) })))
    XCTAssertTrue(controlled.api.setOpen(true))
    XCTAssertEqual(asked, [true])
    XCTAssertFalse(controlled.state.open)
    controlled.setOptions(DisclosureOptions(open: Control(value: true, onChange: { _, _ in })))
    XCTAssertTrue(controlled.state.open)

    let canceled = disclosure.make(id: "b", host: host, options: DisclosureOptions(
      open: Control(initial: false, onChange: { _, details in details.cancel() })))
    XCTAssertFalse(canceled.api.setOpen(true))
    XCTAssertFalse(canceled.state.open)
  }

  func testAnOptionalValueCanChangeToNil() {
    struct Options { var value = Control<String?>(initial: "a") }
    struct State: Equatable { var value: String? }
    let picker = definePrimitive(name: "picker", state: { (o: Options) in State(value: o.value.start) },
                                 api: { $0 }, slots: ())
    let host = UIRuntime()
    let instance = picker.make(id: "p", host: host, options: Options())
    XCTAssertTrue(instance.api.change(\.value, \.value, to: nil, reason: .clearPress))
    XCTAssertNil(instance.state.value)
    XCTAssertFalse(instance.api.change(\.value, \.value, to: nil, reason: .clearPress))
  }

  func testALayerAboveAModalCanBeUsedAndTheRestCannot() {
    let host = UIRuntime()
    func button(_ id: String, _ x: CGFloat) -> ComponentNode {
      let instance = disclosure.make(id: id, host: host, options: DisclosureOptions())
      return ComponentNode(part: instance.part(\.trigger), frame: CGRect(x: x, y: 0, width: 20, height: 20))
    }
    let page = button("page", 0), dialog = button("dialog", 50), list = button("list", 100)
    host.commit([page, dialog, list])
    _ = host.layers.push(.init(content: dialog.ref, isModal: true))
    let close = host.layers.push(.init(content: list.ref))
    XCTAssertFalse(host.focus(page.ref))
    XCTAssertTrue(host.focus(dialog.ref))
    host.key(KeyPress(.tab))
    XCTAssertEqual(host.focused, list.ref)
    close()
    XCTAssertFalse(host.accessibility(.press, on: list.ref))
  }

  func testAPressReachesThePartFromThePointerKeysAndVoiceOver() {
    let host = UIRuntime()
    var sources: [ChangeSource] = []
    let instance = disclosure.make(id: "a", host: host, options: DisclosureOptions(
      open: Control(initial: false, onChange: { _, details in sources.append(details.source) })))
    let trigger = instance.part(\.trigger)
    host.commit([ComponentNode(part: trigger, frame: CGRect(x: 0, y: 0, width: 80, height: 20))])
    host.pointer(PointerInput(.down, at: CGPoint(x: 5, y: 5)))
    host.pointer(PointerInput(.up, at: CGPoint(x: 5, y: 5)))
    XCTAssertEqual(host.focused, trigger.ref)
    host.key(KeyPress(.space))
    host.accessibility(.press, on: trigger.ref)
    XCTAssertEqual(sources, [.mouse, .keyboard, .virtual])
    XCTAssertTrue(instance.state.open)
    host.commit([])
    XCTAssertNil(host.focused)
  }
}
