import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitMotion
import ZeroKitUI

/// The inspector's rows, each drawn and answered in one place:
///
///     form.slider("gap", "Gap", 8, 0...48, help: "…", covers: [id]) { style.gap = $0 }
///
/// A section is a function that calls these. What a control does is kept until the next frame draws it again. `covers` are the
/// saved values a row sets, by `Change.id`: while one of them isn't what the files hold, the row has an arrow that puts it back.
@MainActor
final class InspectorForm {
  static let prefix = "in."

  let b: DialBuilder
  /// The `Change`s there are now.
  private let unsaved: Set<String>
  /// All that the section's rows set.
  private(set) var covered: [String] = []
  private let restore: ([String]) -> Void

  private(set) var presses: [String: () -> Void] = [:]
  private(set) var choices: [String: (Int) -> Void] = [:]
  private(set) var sets: [String: (Double) -> Void] = [:]
  private(set) var drags: [String: (DialHit, CGPoint) -> Void] = [:]
  private let words: Words

  /// What each control does, for Hold H and VoiceOver.
  final class Words { var help: [String: String] = [:] }

  init(_ words: Words, unsaved: Set<String>, restore: @escaping ([String]) -> Void, _ b: DialBuilder) {
    (self.words, self.unsaved, self.restore, self.b) = (words, unsaved, restore, b)
  }

  private func id(_ key: String, _ help: String?) -> String {
    let id = Self.prefix + key
    words.help[id] = help
    return id
  }

  func isUnsaved(_ ids: [String]) -> Bool { ids.contains(where: unsaved.contains) }

  /// Notes what a row sets. Returns whether any of it is unsaved.
  @discardableResult func cover(_ ids: [String]) -> Bool {
    covered += ids
    return isUnsaved(ids)
  }

  private func marked(_ label: String, _ ids: [String]) -> String { cover(ids) ? "\(label) •" : label }

  // MARK: Rows

  func slider(_ key: String, _ label: String, _ value: Double, _ range: ClosedRange<Double>, step: Double = 1, help: String, covers ids: [String] = [],
              source: String? = nil, clear: (() -> Void)? = nil, format: ((Double) -> String)? = nil, _ set: @escaping (Double) -> Void) {
    let id = id(key, help), back = "\(id).back"
    var reset: (id: String, label: String)?
    if cover(ids) {
      reset = (back, "Put back \(label)")
      words.help[back] = "Goes back to what's saved."
      presses[back] = { [restore] in restore(ids) }
    } else if let clear {
      reset = (back, "Stop setting \(label) here")
      words.help[back] = "Stops setting this here, so it's as it is at rest again."
      presses[back] = clear
    }
    b.slider(id, label, value: value, range: range, step: step, source: source, reset: reset, format: format ?? { v in
      String(format: step >= 1 ? "%.0f pt" : "%.1f pt", v)
    })
    sets[id] = set
  }

  /// A number with no unit, to two places.
  static func plain(_ v: Double) -> String { String(format: "%.2f", v) }

  func choice(_ key: String, _ label: String?, _ options: [String], _ selected: Int, help: String, covers ids: [String] = [],
              corners: SIMD4<Float>? = nil, joinsBelow: Bool = false, _ choose: @escaping (Int) -> Void) {
    let id = id(key, help), isUnsaved = cover(ids)
    b.segmented(id, label.map { isUnsaved ? "\($0) •" : $0 }, options: options, selected: selected, cornerRadii: corners, joinsBelow: joinsBelow)
    choices[id] = choose
  }

  func toggle(_ key: String, _ label: String, _ isOn: Bool, help: String, covers ids: [String] = [], _ set: @escaping (Bool) -> Void) {
    choice(key, label, ["Off", "On"], isOn ? 1 : 0, help: help, covers: ids) { set($0 == 1) }
  }

  func readout(_ key: String, _ label: String, _ value: String, help: String) { b.readout(id(key, help), label, value) }

  func note(_ s: String) { b.note(s) }

  /// A row that opens into more. `body` draws them.
  func group(_ key: String, _ label: String, detail: String, swatch: SIMD4<Float>? = nil, help: String, covers ids: [String] = [], isOpen: Bool,
             toggle: @escaping () -> Void, _ body: () -> Void) {
    let id = id(key, help)
    let isOpen = b.disclosure(id, marked(label, ids), detail: detail, swatch: swatch, open: isOpen)
    presses[id] = toggle
    if isOpen {
      body()
      if isUnsaved(ids) { buttons([("\(key).back", "Put back \(label.lowercased())", "Goes back to what's saved.", .plain, { [restore] in restore(ids) })]) }
      b.space(DialStyle.gap)
    }
  }

  typealias Button = (key: String, label: String, help: String, style: DialBuilder.ButtonStyle, press: () -> Void)

  func buttons(_ items: [Button]) {
    b.buttons(items.map { item in
      let id = id(item.key, item.help)
      presses[id] = item.press
      return (id: id, label: item.label, style: item.style)
    })
  }

  func listRow(_ key: String, _ label: String, detail: String = "", isSelected: Bool = false, help: String, covers ids: [String] = [], swatch: SIMD4<Float>? = nil,
               _ press: @escaping () -> Void) {
    let id = id(key, help)
    b.listRow(id, label, detail: detail, selected: isSelected, modified: cover(ids), swatch: swatch)
    presses[id] = press
  }

  func swatches(_ key: String, _ items: [(id: String, label: String, color: SIMD4<Float>?)], selected: String?, help: String, _ pick: @escaping (String) -> Void) {
    for item in items {
      let id = id("\(key).\(item.id)", "\(item.label). \(help)")
      presses[id] = { pick(item.id) }
    }
    b.swatches(Self.prefix + key, items, selected: selected)
  }

  func change(_ change: Change, _ back: @escaping () -> Void) {
    let id = id("change.\(change.id)", "Goes back to what's saved.")
    presses[id] = back
    b.change(id, change.title, change.from, change.to)
  }

  /// A saved token, as the slider or the choices it is.
  func token(_ token: Token, label: String? = nil, source: String? = nil, value: Double? = nil, clear: (() -> Void)? = nil) {
    let key = "token.\(token.name)", ids = ["token.\(token.name)"], library = TokenLibrary.shared
    if token.choices.isEmpty {
      slider(key, label ?? token.label, value ?? token.value, token.range, step: token.step, help: token.help, covers: ids, source: source, clear: clear,
             format: token.formatted) { library.set(token.usable($0), for: token) }
    } else {
      choice(key, label ?? token.label, token.choices.map { String(format: "%g", $0) }, token.choices.firstIndex(of: token.value) ?? -1, help: token.help,
             covers: ids) { library.set(token.choices[$0], for: token) }
    }
  }

  // MARK: Colours

  /// A colour's lightness, chroma and hue, and how solid it is.
  struct Color: Equatable {
    var l: Double, c: Double, h: Double, alpha: Double
    static let chroma = 0.37

    init(l: Double, c: Double, h: Double, alpha: Double) { (self.l, self.c, self.h, self.alpha) = (l, c, h, alpha) }

    init(_ color: SIMD4<Float>) {
      let linear = SIMD3(DisplayColor.decode(Double(color.x)), DisplayColor.decode(Double(color.y)), DisplayColor.decode(Double(color.z)))
      let lab = DisplayColor.oklab(linear)
      l = max(0, min(1, lab.x))
      let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
      // A grey's hue is only noise.
      c = chroma < 0.002 ? 0 : min(Self.chroma, chroma)
      h = c == 0 ? 0 : (atan2(lab.z, lab.y) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
      alpha = Double(color.w)
    }

    var value: SIMD4<Float> { DisplayColor.oklch(l, c, h, alpha: Float(alpha)) }
  }

  /// DialKit's colour picker: a field, a hue and, if it can be seen through, how solid it is.
  func color(_ key: String, _ label: String, _ color: Color, hasAlpha: Bool = true, _ set: @escaping (Color, _ isAlphaOnly: Bool) -> Void) {
    let field = id("\(key).field", "More vivid to the right, lighter to the top. Drag the ring, or press anywhere.")
    b.colorField(field, label, l: color.l, c: color.c, h: color.h, chroma: Color.chroma)
    drags[field] = { hit, point in
      guard case .handle(_, let unit) = hit.kind else { return }
      var color = color
      color.c = Double(max(0, min(1, (point.x - unit.minX) / unit.width))) * Color.chroma
      color.l = 1 - Double(max(0, min(1, (point.y - unit.minY) / unit.height)))
      set(color, false)
    }
    slider("\(key).hue", "Hue", color.h.rounded(), 0...360, help: "Which colour it is, in degrees round the wheel. A grey shows none of it.", format: { "\(Int($0.rounded()))°" }) {
      var color = color
      color.h = $0
      set(color, false)
    }
    b.strip(Self.wheel)
    guard hasAlpha else { return }
    slider("\(key).alpha", "Opacity", color.alpha, 0...1, step: 0.01, help: "How solid it is. 0 can't be seen.", format: { "\(Int(($0 * 100).rounded()))%" }) {
      var color = color
      color.alpha = $0
      set(color, true)
    }
  }

  private static let wheel = stride(from: 0.0, through: 360, by: 30).map { DisplayColor.oklch(0.72, 0.15, $0) }

  // MARK: Transitions

  func transition(_ preset: MotionPreset) {
    let editor = TransitionEditor(prefix: Self.prefix + "mo."), spec = preset.spec, library = MotionLibrary.shared
    let names = ["curve", "type", "ease", "easeName", "duration", "visualDuration", "bounce", "stiffness", "damping", "mass", "delay", "repeat", "repeatType", "repeatDelay"]
    for name in names {
      let id = id("mo.\(name)", PanelHelp.motion("mo.\(name)"))
      sets[id] = { value in editor.set(id, to: value, preset.spec).map { library.set($0, for: preset) } }
      choices[id] = { i in editor.choose(i, of: id, preset.spec).map { library.set($0, for: preset) } }
    }
    for handle in 1...2 {
      drags["\(Self.prefix)mo.curve.\(handle)"] = { hit, point in editor.drag(hit, to: point, preset.spec).map { library.set($0, for: preset) } }
    }
    editor.rows(b, spec)
    editor.playbackRows(b, spec)
  }
}
