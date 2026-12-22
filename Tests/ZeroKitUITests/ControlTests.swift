import CoreGraphics
import Foundation
import XCTest
@testable import ZeroKitUI

/// Number math, key maps and timing that would be wrong without looking wrong. The expected values
/// are UI SDK's own tests'.
@MainActor final class ControlTests: XCTestCase {
  private let us = Locale(identifier: "en_US")

  func testStepsStayOnTheGridWithoutFloatingPointNoise() {
    let tenths = NumberRange(min: 0, max: 1, step: 0.1)
    XCTAssertEqual(tenths.snapped(0.30000000000000004), 0.3)
    XCTAssertEqual((0..<3).reduce(0.0) { value, _ in tenths.stepped(value, by: 1) }, 0.3)
    XCTAssertEqual(NumberRange(min: 1, max: 100, step: 5).snapped(7), 6)
    XCTAssertEqual(NumberRange(min: -10, max: 10, step: 0.5).snapped(-3.4), -3.5)
    XCTAssertEqual(NumberRange(min: 0, max: 100, step: 3).snapped(100), 99)
    let whole = NumberRange(min: 0, max: 10)
    XCTAssertEqual([1, -1].map { whole.stepped(1.5, by: $0) }, [2, 1])
    XCTAssertEqual(NumberRange(min: 0, max: 1, step: 1e-7).stepped(0, by: 1), 1e-7)
    XCTAssertEqual(NumberRange(step: 0.01).stepped(98765432101.23, by: 1), 98765432101.24)
    XCTAssertEqual(NumberScale.log.fraction(of: 200, min: 2, max: 2000), 2.0 / 3, accuracy: 1e-9)
    XCTAssertEqual(NumberScale.log.value(at: 0.5, min: 20, max: 20000), 400_000.0.squareRoot(), accuracy: 1e-6)
  }

  func testTypedNumbersReadInTheirLocale() {
    func read(_ text: String, _ locale: String, _ style: NumberFormat.Style = .decimal) -> Double? {
      NumberFormat(style, locale: Locale(identifier: locale)).number(text)
    }
    XCTAssertEqual(read("-.5", "en_US"), -0.5)
    for text in ["", "abc", "1.2.3", "1,234.98,7654"] { XCTAssertNil(read(text, "en_US"), text) }
    XCTAssertEqual(read("1.234,5", "de_DE"), 1234.5)
    XCTAssertNil(read("1,5.3", "de_DE"))
    XCTAssertEqual(read("1 234,5", "fr_FR"), 1234.5)
    XCTAssertEqual(read("12.5", "fr_FR"), 12.5)
    XCTAssertEqual(read("１２．５", "ja_JP"), 12.5)
    XCTAssertEqual(read("١٢٣", "ar_EG"), 123)
    XCTAssertEqual(read("($1,234.56)", "en_US", .accounting("USD")), -1234.56)
    XCTAssertEqual(read("12,5 %", "de_DE", .percent), 0.125)
    let format = NumberFormat(locale: us)
    XCTAssertEqual(["-", "1.", "1a", "1.5,"].map { format.isPartial($0, allowsNegative: true) }, [true, true, false, false])
    XCTAssertFalse(format.isPartial("-1", allowsNegative: false))
  }

  func testSliderKeysAndThumbs() {
    let one = SliderThumbs([50], range: NumberRange(min: 0, max: 100, largeStep: 10))
    func key(_ key: Key, _ modifiers: Modifiers = [], _ axis: Axis = .horizontal, rtl: Bool = false) -> Double? {
      one.target(of: KeyPress(key, modifiers: modifiers), index: 0, axis: axis, direction: rtl ? .rightToLeft : .leftToRight)
    }
    XCTAssertEqual([key(.right), key(.up), key(.left, .shift), key(.pageUp), key(.home)], [51, 51, 40, 60, 0])
    XCTAssertEqual([key(.right, rtl: true), key(.up, rtl: true), key(.right, [], .vertical, rtl: true)], [49, 51, 51])
    XCTAssertNil(key(.tab))

    let spaced = SliderThumbs([20, 80], range: NumberRange(min: 0, max: 100), minStepsBetween: 5)
    XCTAssertEqual([spaced.bounds(of: 0), spaced.bounds(of: 1)], [0...75, 25...100])
    XCTAssertEqual(spaced.moving(0, to: 90), [75, 80])
    XCTAssertEqual([40.0, 60, 50].map { SliderThumbs.pressed(at: $0, among: [50, 50]).index }, [0, 1, nil])
  }

  func testASliderDragCommitsOnceAndEscapePutsTheValueBack() {
    let host = UIRuntime()
    var commits: [[Double]] = []
    let instance = slider.make(id: "s", host: host, options: SliderOptions(
      Control(initial: [50], onCommit: { value, _ in commits.append(value) })))
    let rail = CGRect(x: 0, y: 0, width: 100, height: 20)
    host.commit([ComponentNode(part: instance.part(\.control), frame: rail, children: [
      ComponentNode(part: instance.part(\.track), frame: rail),
    ])])
    host.pointer(PointerInput(.down, at: CGPoint(x: 20, y: 10)))
    host.pointer(PointerInput(.move, at: CGPoint(x: 30, y: 10)))
    host.pointer(PointerInput(.move, at: CGPoint(x: 40, y: 10)))
    XCTAssertEqual(commits, [])
    host.pointer(PointerInput(.up, at: CGPoint(x: 40, y: 10)))
    XCTAssertEqual(commits, [[40]])

    host.pointer(PointerInput(.down, at: CGPoint(x: 70, y: 10)))
    XCTAssertEqual(instance.api.values, [70])
    host.key(KeyPress(.escape))
    XCTAssertEqual(instance.api.values, [40])
    XCTAssertEqual(commits, [[40]])
  }

  func testTypingFollowsTheValueWithinTheBoundsAndACommitClampsIt() {
    let host = UIRuntime()
    var changes: [String] = []
    let input = numberInput.make(id: "n", host: host, options: NumberInputOptions(
      Control(initial: 5, onChange: { changes.append("\($0 ?? -1) \($1.reason.rawValue)") })) {
      $0.min = 1; $0.max = 10; $0.format = NumberFormat(locale: Locale(identifier: "en_US"))
    })
    input.api.setText("7")
    input.api.setText("70")
    XCTAssertEqual(input.api.value, 7)
    input.api.commitText()
    XCTAssertEqual(input.api.text, "10")
    XCTAssertFalse(input.api.setText("10x"))
    input.api.setText("")
    XCTAssertNil(input.api.value)
    XCTAssertEqual(changes, ["7.0 input-change", "10.0 input-commit", "-1.0 input-change"])

    let percent = numberInput.make(id: "p", host: host, options: NumberInputOptions {
      $0.format = NumberFormat(.percent, locale: Locale(identifier: "en_US"))
    })
    percent.api.setText("25%")
    percent.api.commitText()
    percent.api.increment()
    XCTAssertEqual(percent.api.value, 0.26)
    percent.api.increment(.large)
    XCTAssertEqual(percent.api.text, "36%")
    percent.api.increment(.small)
    XCTAssertEqual(percent.api.text, "36.1%")
  }

  func testAHeldStepButtonRepeatsAfterADelayAndCommitsOnRelease() {
    let host = UIRuntime()
    var commits: [Double?] = []
    let input = numberInput.make(id: "n", host: host, options: NumberInputOptions(
      Control(initial: 0, onCommit: { value, _ in commits.append(value) })))
    host.commit([
      ComponentNode(part: input.part(\.control), frame: CGRect(x: 0, y: 0, width: 80, height: 20)),
      ComponentNode(part: input.part(\.increment, "", NumberInputButtonProps()), frame: CGRect(x: 80, y: 0, width: 20, height: 20)),
    ])
    let place = CGPoint(x: 90, y: 10)
    host.pointer(PointerInput(.down, at: place))
    XCTAssertEqual(input.api.value, 1)
    host.advance(by: 0.39)
    XCTAssertEqual(input.api.value, 1)
    host.advance(by: 0.02)
    XCTAssertEqual(input.api.value, 2)
    host.advance(by: 0.061)
    XCTAssertEqual(input.api.value, 3)
    host.pointer(PointerInput(.up, at: place))
    host.advance(by: 1)
    XCTAssertEqual(input.api.value, 3)
    XCTAssertEqual(commits, [3])
  }

  /// The clear button takes no focus, and a dialog around it would.
  func testClearingAFieldInADialogDoesNotCommitItsTextFirst() {
    let host = UIRuntime()
    var commits: [String] = []
    let box = dialog.make(id: "d", host: host, options: DialogOptions(popup: PopupOptions(open: Control(initial: true))))
    let name = input.make(id: "name", host: host, options: InputOptions(
      Control(initial: "", onCommit: { value, _ in commits.append(value) })))
    func draw() {
      let field = CGRect(x: 0, y: 0, width: 100, height: 20), button = CGRect(x: 80, y: 0, width: 20, height: 20)
      let clear = name.part(\.clear).isPresent ? [ComponentNode(part: name.part(\.clear), frame: button)] : []
      host.commit([ComponentNode(part: box.part(\.content), frame: CGRect(x: 0, y: 0, width: 200, height: 200), children: [
        ComponentNode(part: name.part(\.root), frame: field, children: [ComponentNode(part: name.part(\.control), frame: field)] + clear),
      ])])
      host.advance(by: 0)
    }
    draw()
    name.api.setText("Ada")
    draw()
    XCTAssertEqual(host.focused, PartRef("name", "control"))
    for phase in [PointerInput.Phase.down, .up] { host.pointer(PointerInput(phase, at: CGPoint(x: 90, y: 10))) }
    XCTAssertEqual(name.api.value, "")
    XCTAssertEqual(host.focused, PartRef("name", "control"))
    XCTAssertEqual(commits, [])
  }

  func testAParentCheckboxKeepsDisabledOnesAndDropsStrangers() {
    let items = ["b", "c"].map { CheckboxGroupItem($0) } + [CheckboxGroupItem("locked", isDisabled: true)]
    let group = checkboxGroup.make(id: "g", host: UIRuntime(), options: CheckboxGroupOptions(
      items, value: Control(initial: ["a", "locked"])) { $0.allValues = ["b", "c"] })
    group.api.toggleAll()
    XCTAssertEqual(group.state.value, ["b", "c", "locked"])
    group.api.toggleAll()
    XCTAssertEqual(group.state.value, ["locked"])
  }

  func testPaginationKeepsOneLengthAndNeverHidesASinglePage() {
    func show(_ page: Int, of count: Int, _ siblings: Int = 1, _ boundaries: Int = 1) -> String {
      PaginationItem.range(page: page, pageCount: count, siblings: siblings, boundaries: boundaries).map {
        if case .page(let page) = $0 { "\(page)" } else { "…" }
      }.joined(separator: " ")
    }
    XCTAssertEqual(show(4, of: 7), "1 2 3 4 5 6 7")
    XCTAssertEqual((1...8).map { show($0, of: 8) },
                   Array(repeating: "1 2 3 4 5 … 8", count: 4) + Array(repeating: "1 … 4 5 6 7 8", count: 4))
    XCTAssertEqual(show(5, of: 10), "1 … 4 5 6 … 10")
    XCTAssertEqual(show(10, of: 20, 0), "1 … 10 … 20")
    XCTAssertEqual(show(20, of: 20, 1, 0), "… 17 18 19 20")
    XCTAssertEqual(show(99, of: 10), show(10, of: 10))
  }

  func testRatingsAndSteppersRefuseWhatCantBeChosen() {
    let host = UIRuntime()
    let halves = rating.make(id: "r", host: host, options: RatingOptions(Control(initial: 3)) { $0.step = 0.5 })
    XCTAssertEqual(halves.state.scores(star: 3), [2.5, 3])
    for score in [4.3, -1, 6, .nan] { XCTAssertFalse(halves.api.setValue(score)) }
    XCTAssertTrue(halves.api.setValue(2.5))
    XCTAssertEqual((1...4).map(halves.state.fill), [1, 1, 0.5, 0])

    let steps = [StepperStep("a"), StepperStep("b"), StepperStep("c", isDisabled: true), StepperStep("d"), StepperStep("e")]
    let wizard = stepper.make(id: "s", host: host, options: StepperOptions(steps, value: Control(initial: "b")))
    XCTAssertEqual(["a", "b", "c", "d", "e"].map(wizard.state.isReachable), [true, true, false, true, false])
    XCTAssertFalse(wizard.api.setValue("e"))
    XCTAssertTrue(wizard.api.next())
    XCTAssertEqual(wizard.api.value, "d")
    // The step before the removed one that can be chosen takes over.
    wizard.setOptions(StepperOptions(steps.filter { $0.value != "d" }, value: Control(initial: "b")))
    XCTAssertEqual(wizard.api.value, "b")
  }

  func testASubmitShowsProblemsAndFocusesTheFirstInvalidFieldOnScreen() {
    let host = UIRuntime()
    let (name, terms) = (FieldModel("name", isRequired: true), FieldModel("terms", isRequired: true))
    let form = FormModel(fields: [terms, name]) { _ in }
    var announced: [String] = []
    host.onAnnounce = { message, _ in announced.append(message) }
    let box = checkbox.make(id: "terms", host: host, options: CheckboxOptions { $0.field = terms })
    let text = input.make(id: "name", host: host, options: InputOptions { $0.field = name })
    let label = field.make(id: "field", host: host, options: FieldOptions(name))
    func draw() {
      let parts: [AnyPart] = [label.part(\.label), text.part(\.control), label.part(\.error, "", FieldErrorProps()), box.part(\.root)]
      host.commit(parts.enumerated().map {
        ComponentNode(part: $1, frame: CGRect(x: 0, y: Double($0) * 20, width: 100, height: 20))
      })
    }
    draw()
    XCTAssertFalse(label.part(\.error, "", FieldErrorProps()).isPresent)
    XCTAssertFalse(form.submit())
    XCTAssertEqual(host.focused, PartRef("name", "control", ""))
    XCTAssertTrue(label.part(\.error, "", FieldErrorProps(.kind(.valueMissing))).isPresent)
    XCTAssertEqual(announced, [])
    draw()
    let semantics = text.part(\.control).semantics
    XCTAssertEqual(semantics.labelledBy, PartRef("field", "label", ""))
    XCTAssertEqual(semantics.describedBy, PartRef("field", "error", ""))
    XCTAssertTrue(semantics.isInvalid)

    text.api.setText("Ada")
    XCTAssertFalse(label.part(\.error, "", FieldErrorProps()).isPresent)
    box.api.toggle()
    XCTAssertTrue(form.submit())
    XCTAssertEqual(form.values, ["name": .text("Ada"), "terms": .flag(true)])
  }
}
