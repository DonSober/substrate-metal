import CoreGraphics
import XCTest
@testable import ZeroKitUI

/// Controlled values, where a stale read looks like nothing happened.
@MainActor final class ControlledValueTests: XCTestCase {
  private final class Owner<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
  }

  func testABindingIsReadWhereverItChanged() {
    let host = UIRuntime()
    let owner = Owner(false)
    let instance = switchControl.make(id: "s", host: host, options: SwitchOptions(
      Control(get: { owner.value }, set: { value, _ in owner.value = value })))
    owner.value = true
    XCTAssertTrue(instance.state.isOn, "Changed by the owner, with nothing told")
    owner.value = false
    instance.api.toggle()
    XCTAssertTrue(owner.value)
    XCTAssertTrue(instance.state.isOn)
  }

  func testAPressBuildsOnTheOwnersValueNotTheLastDrawnOne() {
    let host = UIRuntime()
    let owner = Owner(false)
    let instance = switchControl.make(id: "s", host: host, options: SwitchOptions(
      Control(get: { owner.value }, set: { value, _ in owner.value = value })))
    let part = instance.part(\.root)
    owner.value = true
    part.press()
    XCTAssertFalse(owner.value)
  }

  func testABindingThatRefusesKeepsItsValue() {
    let host = UIRuntime()
    let instance = switchControl.make(id: "s", host: host, options: SwitchOptions(
      Control(get: { false }, set: { _, _ in })))
    instance.api.toggle()
    XCTAssertFalse(instance.state.isOn)
  }

  func testASliderWithOneThumbStaysBound() {
    let host = UIRuntime()
    let owner = Owner(20.0)
    let instance = slider.make(id: "s", host: host, options: SliderOptions(
      Control(get: { owner.value }, set: { value, _ in owner.value = value })))
    owner.value = 60
    XCTAssertEqual(instance.api.values, [60])
    instance.api.setValue(30)
    XCTAssertEqual(owner.value, 30)
  }

  /// An owner that answers on its next render: both commands have to count.
  func testCommandsBeforeTheOwnerAnswersBuildOnEachOther() {
    let host = UIRuntime()
    var asked: [[String]] = []
    let instance = Accordion.primitive.make(id: "a", host: host, options: .init(
      items: [.init("one"), .init("two")], value: Control(value: [], onChange: { value, _ in asked.append(value) }),
      allowsMultiple: true))
    instance.api.open("one")
    instance.api.open("two")
    instance.api.toggle("one")
    XCTAssertEqual(asked, [["one"], ["one", "two"], ["two"]])
    XCTAssertEqual(instance.state.value, [], "Nothing shows until the owner says so")
  }

  /// An owner that never answers has refused, and the next turn starts from what's on screen.
  func testAnUnansweredRequestIsForgottenAtTheNextStep() {
    let host = UIRuntime()
    var asked: [Bool] = []
    let instance = switchControl.make(id: "s", host: host, options: SwitchOptions(
      Control(value: false, onChange: { value, _ in asked.append(value) })))
    instance.api.toggle()
    host.advance(by: 0.016)
    instance.api.toggle()
    XCTAssertEqual(asked, [true, true])
  }
}
