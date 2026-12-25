import CoreGraphics
import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// Typing a value into a slider: a click on its number swaps the number for a text field. Return,
/// Tab and a click elsewhere take the value, Escape leaves it as it was. One is shared by every
/// story's panel; `ComponentBrowser` routes the keys.
@MainActor
final class DialEntry {
  /// The pointer, so a number under it can show it's clickable.
  var pointer: CGPoint?
  /// The slider being typed into.
  private(set) var id: String?
  private(set) var text = ""
  private(set) var rect: CGRect = .zero
  /// Focus left the field while it was still being typed in.
  var left: () -> Void = {}
  private let ui: ZeroKitRenderer, fieldID: String
  private lazy var field = FieldControl(
    ui: ui, id: fieldID, label: "Value",
    text: Control(get: { [unowned self] in text }, set: { [unowned self] new, _ in text = new }),
    isFocused: { [unowned self] in isEditing },
    focusChanged: { [unowned self] focused in if !focused, isEditing { left() } })
  private var range: ClosedRange<Double> = 0...1
  private var isPercent = false
  private var original = ""

  /// `id`: its field's, one for each panel that has one.
  init(ui: ZeroKitRenderer, id: String = "cb.value") { (self.ui, fieldID) = (ui, id) }

  var isEditing: Bool { id != nil }

  /// Whether the field is there to type into.
  var isReady: Bool { field.isFocused }

  func begin(_ hit: DialHit) {
    guard case .slider(let range, _) = hit.kind else { return }
    id = hit.id
    self.range = range
    isPercent = hit.shown.contains("%")
    original = Self.number(in: hit.shown).map { String(hit.shown[$0]) } ?? String(format: "%g", hit.value)
    text = original
    field.selectAllNext()
  }

  func cancel() {
    id = nil
  }

  /// Ends the typing. The value typed, brought into the slider's range, or nil when it's unchanged
  /// or isn't a number.
  func finish() -> (id: String, value: Double)? {
    defer { cancel() }
    guard let id, text != original else { return nil }
    let typed = text.replacingOccurrences(of: ",", with: ".")
    guard let found = Self.number(in: typed), let v = Double(typed[found]) else { return nil }
    return (id, min(range.upperBound, max(range.lowerBound, isPercent ? v / 100 : v)))
  }

  // MARK: Drawing

  /// Call before the panels draw. A field scrolled away or folded in stops being typed in.
  func beginFrame() { drawn = false }
  func endFrame() { if !drawn { cancel() } }
  private var drawn = false

  /// The field, over the number at the right of its slider's row.
  func draw(_ ctx: RenderContext, in row: CGRect, clip: CGRect) {
    guard isEditing else { return }
    drawn = true
    let w = max(72, ctx.atlas.measureWidth(text: text, role: .systemMedium, sizePt: 13) + 32)
    rect = CGRect(x: (row.maxX - 3 - min(w, 160)).rounded(), y: row.minY + 3, width: min(w, 160).rounded(), height: row.height - 6)
    let style = TextEditorStyle {
      $0.font = .systemMedium
      $0.fontSizePt = 13
      $0.focusBorder = (DialStyle.focus, 1)
    }
    field.selectsAll = true
    field.draw(frame: rect, style: style, clip: clip)
  }

  // MARK: Numbers

  /// The first number in `s`: "200" in "200 ms", "-0.35" in "-0.35".
  static func number(in s: String) -> Range<String.Index>? {
    s.range(of: #"-?(\d+\.?\d*|\.\d+)"#, options: .regularExpression)
  }

  /// Whether a slider's text is its value ("52 pt", "∞"), not a label that has digits in it (an
  /// invoice number), which can't be typed.
  static func isValue(_ shown: String) -> Bool {
    guard let found = number(in: shown) else { return true }
    return found.lowerBound == shown.startIndex && !shown[found.upperBound...].contains(where: \.isNumber)
  }

  /// `shown` with as many digits as `value` needs: a typed 13.25 reads "13.25 pt" on a slider that
  /// shows whole points, not "13 pt".
  static func exact(_ shown: String, _ value: Double) -> String {
    guard isValue(shown), let found = number(in: shown), let read = Double(shown[found]) else { return shown }
    let value = shown.contains("%") ? value * 100 : value
    guard abs(read - value) >= 0.0005 else { return shown }
    var digits = String(format: "%.3f", value)
    while digits.hasSuffix("0") { digits.removeLast() }
    if digits.hasSuffix(".") { digits.removeLast() }
    return shown.replacingCharacters(in: found, with: digits)
  }
}
