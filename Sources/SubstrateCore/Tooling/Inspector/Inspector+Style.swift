import CoreGraphics
import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

// What the panel holds for a kit's element: all of it worked out from its `Style`, so no component has code for it here.

extension Inspector {
  /// A style being edited, which all that's drawn in it follows.
  @MainActor struct Editing {
    let style: Style, name: String
    let node: ElementTree.Node

    init?(_ node: ElementTree.Node) {
      guard let style = node.namedStyle, let name = style.name else { return nil }
      (self.style, self.name, self.node) = (style, name, node)
    }

    func covers(_ properties: [StyleProperty], in states: Style.States = []) -> [String] {
      properties.map { Change.id($0, in: states, of: name) }
    }
    func covers(_ property: StyleProperty, in states: Style.States = []) -> [String] { covers([property], in: states) }

    /// Set to what its code says, it isn't a change.
    func set(_ value: StyleValue, _ property: StyleProperty, in states: Style.States = []) {
      if value == style.written(property, in: states) ?? .unset {
        StyleLibrary.shared.reset(property, in: states, of: style)
      } else {
        StyleLibrary.shared.set(value, property, in: states, of: style)
      }
    }

    func size(_ property: StyleProperty, in states: Style.States = []) -> CGFloat? {
      if case .size(let size) = style.value(property, in: states) { return size.cg }
      return nil
    }
    func number(_ property: StyleProperty, in states: Style.States = []) -> Float? {
      if case .number(let number) = style.value(property, in: states) { return number }
      return nil
    }
    func flag(_ property: StyleProperty) -> Bool {
      if case .flag(let flag) = style.value(property) { return flag }
      return false
    }
    func paint(_ property: StyleProperty, in states: Style.States = []) -> Paint? {
      if case .paint(let paint) = style.value(property, in: states) { return paint }
      return nil
    }

    /// How far its slider goes: more than usual where its code has more, and the same all through a drag.
    func range(_ property: StyleProperty, to most: Double) -> ClosedRange<Double> {
      guard case .size(let size) = style.written(property), size.cg.isFinite else { return 0...most }
      return 0...max(most, (Double(size.cg) * 1.5).rounded(.up))
    }

    /// The token it follows, if it's not a number of its own.
    func token(_ property: StyleProperty) -> String? {
      if case .size(let size) = style.value(property), case .token(let token) = size.source { return token.label }
      return nil
    }
  }

  func sizeSlider(_ form: InspectorForm, _ edit: Editing, _ property: StyleProperty, to most: Double, label: String? = nil) {
    let value = edit.size(property)
    form.slider("style.\(property)", label ?? property.label, Double(value ?? 0), edit.range(property, to: most), help: property.help, covers: edit.covers(property),
                format: { value == nil ? "None" : String(format: "%g pt", ($0 * 10).rounded() / 10) }) { edit.set(.size(Size(CGFloat($0))), property) }
  }

  // MARK: Layout

  func layoutRows(_ form: InspectorForm, _ edit: Editing) {
    let isFilling = edit.flag(.fills), width = edit.size(.width)
    form.choice("style.sizing", "Width", ["Hug", "Fixed", "Fill"], isFilling ? 2 : width == nil ? 0 : 1, help: StyleProperty.width.help,
                covers: edit.covers([.width, .fills])) { choice in
      edit.set(.flag(choice == 2), .fills)
      edit.set(choice == 1 ? .size(Size(edit.node.frame.width.rounded())) : .unset, .width)
    }
    if !isFilling, width != nil { sizeSlider(form, edit, .width, to: 800, label: "Fixed at") }
    let height = edit.size(.height)
    form.choice("style.tallness", "Height", ["Hug", "Fixed"], height == nil ? 0 : 1, help: StyleProperty.height.help, covers: edit.covers(.height)) { choice in
      edit.set(choice == 1 ? .size(Size(edit.node.frame.height.rounded())) : .unset, .height)
    }
    if height != nil { sizeSlider(form, edit, .height, to: 400, label: "Fixed at") }

    paddingRows(form, edit)
    if edit.node.children.count > 1, edit.node.kind == .row || edit.node.kind == .column { sizeSlider(form, edit, .gap, to: 48) }
    if !edit.node.children.isEmpty, case .align(let align) = edit.style.value(.align) {
      let isRow = edit.node.kind == .row
      form.choice("style.align", "Align", isRow ? ["Top", "Middle", "Bottom"] : ["Left", "Center", "Right"], Style.Alignment.allCases.firstIndex(of: align) ?? 1,
                  help: StyleProperty.align.help, covers: edit.covers(.align)) { edit.set(.align(Style.Alignment.allCases[$0]), .align) }
    }
    let limits: [StyleProperty] = [.minWidth, .maxWidth, .minHeight, .maxHeight]
    let count = limits.filter { edit.size($0) != nil }.count
    group(form, "style.limits", "Limits", detail: count == 0 ? "None" : "\(count) set", help: "The least and the most it can be, however much is in it.",
          covers: edit.covers(limits)) {
      for limit in limits {
        let value = edit.size(limit)
        form.slider("style.\(limit)", limit.label, Double(value ?? 0), 0...800, help: "\(limit.help) At 0 there's no limit.", covers: edit.covers(limit),
                    format: { value == nil ? "None" : String(format: "%.0f pt", $0) }) { edit.set($0 < 1 ? .unset : .size(Size(CGFloat($0))), limit) }
      }
    }
  }

  private func paddingRows(_ form: InspectorForm, _ edit: Editing) {
    let sides: [StyleProperty] = [.leading, .trailing, .top, .bottom], values = sides.map { edit.size($0) ?? 0 }
    // What it has says how many sliders it needs at least.
    let needed = values[0] != values[1] || values[2] != values[3] ? 2 : values[0] != values[2] ? 1 : 0
    let shown = max(needed, paddingChoice[edit.name] ?? 0)
    form.choice("style.padding", "Padding", ["Same", "Pairs", "Each"], shown, help: "One value for every side, one for each pair, or each side's own.", covers: edit.covers(sides)) { choice in
      self.paddingChoice[edit.name] = choice
      @MainActor func set(_ value: CGFloat, _ sides: [StyleProperty]) { for side in sides where edit.size(side) != value { edit.set(.size(Size(value)), side) } }
      if choice == 0 { set(values[0], sides) }
      if choice == 1 {
        set(values[0], [.trailing])
        set(values[2], [.bottom])
      }
    }
    func slider(_ key: String, _ label: String, _ sides: [StyleProperty], _ help: String) {
      form.slider("style.padding.\(key)", label, Double(edit.size(sides[0]) ?? 0), edit.range(sides[0], to: 64), help: help, covers: edit.covers(sides),
                  format: { String(format: "%g pt", ($0 * 10).rounded() / 10) }) { value in
        for side in sides { edit.set(.size(Size(CGFloat(value))), side) }
      }
    }
    switch shown {
    case 0: slider("all", "All sides", sides, "The space inside every edge.")
    case 1:
      form.b.pair({ slider("x", "Sides", [.leading, .trailing], "The space inside its left and right edges.") },
                  { slider("y", "Ends", [.top, .bottom], "The space inside its top and bottom edges.") })
    default:
      form.b.pair({ slider("leading", "Left", [.leading], StyleProperty.leading.help) }, { slider("trailing", "Right", [.trailing], StyleProperty.trailing.help) })
      form.b.pair({ slider("top", "Top", [.top], StyleProperty.top.help) }, { slider("bottom", "Bottom", [.bottom], StyleProperty.bottom.help) })
    }
  }

  // MARK: Shape

  /// Corners, border, opacity and size, at rest or in a state.
  func lookSliders(_ form: InspectorForm, _ edit: Editing, in states: Style.States = []) {
    let key = states.isEmpty ? "style" : "state"
    /// What it is where nothing sets it: as at rest, or plain.
    func slider(_ property: StyleProperty, _ value: Double?, _ rest: Double, _ range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String,
                _ set: @escaping (Double) -> StyleValue) {
      let isSet = value != nil, isState = !states.isEmpty
      form.slider("\(key).\(property)", property.label, value ?? rest, range, step: step, help: property.help, covers: edit.covers(property, in: states),
                  source: isState && !isSet ? "From Rest" : nil, clear: isState && isSet ? { edit.set(.unset, property, in: states) } : nil, format: format) {
        edit.set(set($0), property, in: states)
      }
    }
    func corners(_ size: CGFloat?) -> Double? { size.map { $0 == .infinity ? Double.infinity : Double($0) } }
    let most = edit.range(.radius, to: 40).upperBound, round = most + 1
    let rest = corners(edit.size(.radius)) ?? 0
    slider(.radius, corners(edit.size(.radius, in: states)).map { min($0, round) }, min(rest, round), 0...round, step: 0.5,
           format: { $0 >= round ? "Round" : String(format: "%g pt", ($0 * 10).rounded() / 10) }) { .size($0 >= round ? .round : Size(CGFloat($0))) }
    slider(.borderWidth, edit.number(.borderWidth, in: states).map(Double.init), Double(edit.number(.borderWidth) ?? 1), 0...8, step: 0.5,
           format: { String(format: "%g pt", $0) }) { .number(Float($0)) }
    slider(.opacity, edit.number(.opacity, in: states).map(Double.init), Double(edit.number(.opacity) ?? 1), 0...1, step: 0.01,
           format: { "\(Int(($0 * 100).rounded()))%" }) { .number(Float($0)) }
    slider(.scale, edit.number(.scale, in: states).map(Double.init), Double(edit.number(.scale) ?? 1), 0.5...1.5, step: 0.01,
           format: { String(format: "%.2f×", $0) }) { .number(Float($0)) }
  }

  func shapeRows(_ form: InspectorForm, _ edit: Editing) {
    lookSliders(form, edit)
    form.toggle("style.clips", "Cut off at edges", edit.flag(.clips), help: StyleProperty.clips.help, covers: edit.covers(.clips)) { edit.set(.flag($0), .clips) }
    var shadows: [Surface.Shadow] = []
    if case .shadows(let set) = edit.style.value(.shadows) { shadows = set }
    group(form, "style.shadows", "Shadows", detail: shadows.isEmpty ? "None" : "\(shadows.count)", help: StyleProperty.shadows.help, covers: edit.covers(.shadows)) {
      for (i, shadow) in shadows.enumerated() {
        @MainActor func set(_ change: (inout Surface.Shadow) -> Void) {
          var shadows = shadows
          change(&shadows[i])
          edit.set(.shadows(shadows), .shadows)
        }
        let key = "style.shadow.\(i)"
        func points(_ v: Double) -> String { String(format: "%g pt", v) }
        form.b.pair({ form.slider("\(key).x", "X", Double(shadow.x), -24...24, help: "How far right it falls.", format: points) { v in set { $0.x = Float(v) } } },
                    { form.slider("\(key).y", "Y", Double(shadow.y), -24...24, help: "How far down it falls.", format: points) { v in set { $0.y = Float(v) } } })
        form.b.pair({ form.slider("\(key).blur", "Blur", Double(shadow.sigma), 0...32, step: 0.5, help: "How soft it is.", format: points) { v in set { $0.sigma = Float(v) } } },
                    { form.slider("\(key).dark", "Dark", Double(shadow.color.w), 0...1, step: 0.01, help: "How dark it is.", format: { "\(Int(($0 * 100).rounded()))%" }) { v in
                      set { $0.color.w = Float(v) }
                    } })
        form.buttons([("\(key).remove", shadows.count == 1 ? "Remove" : "Remove shadow \(i + 1)", "Takes this shadow away.", .plain, {
          var shadows = shadows
          shadows.remove(at: i)
          edit.set(.shadows(shadows), .shadows)
        })])
      }
      form.buttons([("style.shadow.add", "Add shadow", "Adds a soft shadow under the others.", .plain, {
        edit.set(.shadows(shadows + [Surface.Shadow(SIMD4(0, 0, 0, 0.16), y: 4, sigma: 8)]), .shadows)
      })])
    }
  }

  // MARK: Color

  func colorRows(_ form: InspectorForm, _ edit: Editing) {
    for property in [StyleProperty.fill, .border, .ink] { paintRow(form, edit, property) }
  }

  /// A colour, opening into the picker, the app's named colours, and None.
  func paintRow(_ form: InspectorForm, _ edit: Editing, _ property: StyleProperty, in states: Style.States = []) {
    let own = edit.paint(property, in: states), rest = edit.paint(property), paint = own ?? rest, isState = !states.isEmpty
    let key = "\(isState ? "state" : "style").\(property)"
    let color = paint.map { painted($0, form.b.ctx) }
    let detail = own?.summary ?? (isState ? "From Rest" : property == .ink ? "From outside" : "None")
    group(form, key, property.label, detail: detail, swatch: color ?? .zero, help: property.help, covers: edit.covers(property, in: states)) {
      let memory = "\(edit.name)/\(states.name)/\(property)"
      // The picker's own numbers while they still make the colour that's drawn: a grey keeps the hue it was given.
      let shown = colorMemory[memory].flatMap { kept in color.map { simd_distance_max(kept.value, $0) < 0.004 } == true ? kept : nil }
        ?? InspectorForm.Color(color ?? SIMD4(0.5, 0.5, 0.5, 1))
      form.color(key, property.label, shown) { [self] color, isAlphaOnly in
        colorMemory[memory] = color
        // A named colour stays one as it's made fainter.
        if isAlphaOnly, let paint, let name = named(paint) {
          let full = Double(painted(name, form.b.ctx).w)
          return edit.set(.paint(name.opacity(Float(full > 0 ? color.alpha / full : color.alpha))), property, in: states)
        }
        edit.set(.paint(Paint(color.value)), property, in: states)
      }
      var items: [(id: String, label: String, color: SIMD4<Float>?)] = [("none", "None", nil)]
      items += Paint.Name.allCases.map { ($0.rawValue, $0.label, painted(Paint($0), form.b.ctx)) }
      items += AppTokens.Palette.all.hues.map { ($0.name, $0.label, $0.value) }
      var selected: String? = own == nil ? "none" : nil
      switch own?.source {
      case .palette(let name)?: selected = name.rawValue
      case .token(let token)?: selected = token.name
      default: break
      }
      form.swatches("\(key).named", items, selected: selected, help: "A named colour goes on following its name.") { [self] id in
        colorMemory[memory] = nil
        let paint = Paint.Name(rawValue: id).map { Paint($0) } ?? AppTokens.color(named: id).map { Paint($0) }
        edit.set(paint.map { .paint($0) } ?? .unset, property, in: states)
      }
    }
  }

  /// As the element's own light or dark shows it: the panel is always dark.
  private func painted(_ paint: Paint, _ ctx: RenderContext) -> SIMD4<Float> {
    var color = SIMD4<Float>.zero
    ctx.withAppearance(isLight: host.elements()?.theme.isLight ?? true) { color = paint.color(ctx) }
    return color
  }

  /// The colour it names, at full strength.
  private func named(_ paint: Paint) -> Paint? {
    switch paint.source {
    case .palette(let name): Paint(name)
    case .token(let token): Paint(token)
    default: nil
    }
  }

  private func simd_distance_max(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> Float {
    let d = a - b
    return max(abs(d.x), abs(d.y), abs(d.z), abs(d.w))
  }

  // MARK: Text

  func textRows(_ form: InspectorForm, _ edit: Editing) {
    var lettering: Lettering?
    if case .text(let text) = edit.style.value(.text) { lettering = text }
    guard let style = lettering?.value ?? edit.node.firstText else { return form.note("There's no text in it.") }
    let tokens = KitTokens.texts, ids = edit.covers(.text)
    let picked = lettering?.token.map { token in tokens.firstIndex { $0.name == token.name } ?? -1 } ?? (lettering == nil ? -1 : tokens.count)
    form.choice("style.text.token", nil, tokens.map(\.label) + ["Its own"], picked, help: "A named text style, which it follows, or one of its own.", covers: ids) { i in
      edit.set(.text(tokens.indices.contains(i) ? Lettering(tokens[i]) : Lettering(style)), .text)
    }
    @MainActor func set(weight: Double? = nil, size: Double? = nil, tracking: Double? = nil, tabular: Bool? = nil) {
      let role = weight.map(TextToken.role) ?? style.role
      edit.set(.text(Lettering(TextStyle(role, CGFloat(size ?? Double(style.size)), tracking: CGFloat(tracking ?? Double(style.features.trackingPt)),
                                         tabular: tabular ?? style.features.tabularFigures))), .text)
    }
    let weights = TextToken.weights.map(\.number)
    form.choice("style.text.weight", nil, weights.map { String(format: "%.0f", $0) }, weights.firstIndex(of: style.weightNumber) ?? -1, help: "How heavy the letters are.") {
      set(weight: weights[$0])
    }
    form.slider("style.text.size", "Size", Double(style.size), 7...48, step: 0.5, help: "The text's size.", covers: ids, source: lettering == nil ? "From outside" : nil,
                format: { String(format: "%g pt", $0) }) { set(size: $0) }
    form.slider("style.text.tracking", "Tracking", Double(style.features.trackingPt), -1...2, step: 0.01, help: "The extra space after each letter.",
                format: { String(format: "%.2f pt", $0) }) { set(tracking: $0) }
    form.toggle("style.text.tabular", "Even figures", style.features.tabularFigures, help: "Every figure is as wide, so numbers line up in a column.") { set(tabular: $0) }
    if edit.node.children.contains(where: { $0.firstText != nil }), lettering == nil {
      form.note("Words with a style of their own keep it.")
    }
  }

  // MARK: States

  private static let stateChoices: [[(Style.States, PartPhase?)]] = [
    [(.hover, .hover), (.pressed, .pressed), (.focused, .focused)], [(.on, nil), (.invalid, nil), (.disabled, nil), (.away, nil)],
  ]

  func stateRows(_ form: InspectorForm, _ edit: Editing) {
    if let tuned = edit.style.tunedStates { return tunedRows(form, tuned, part: edit.node.part) }
    let own = edit.style.states
    for (i, row) in Self.stateChoices.enumerated() {
      let labels = row.map { state, _ in (state == .away ? "Away" : state.title) + (own.contains(state) ? " ·" : "") }
      form.choice("state.pick\(i)", nil, labels, row.firstIndex { $0.0 == styleState } ?? -1,
                  help: "The state to change. Hover, Pressed and Focused are also held on what you picked, to see them. A dot marks those it already looks different in.",
                  corners: i == 0 ? DialStyle.topRadii : DialStyle.bottomRadii, joinsBelow: i == 0) { [self] in
        styleState = styleState == row[$0].0 ? nil : row[$0].0
      }
    }
    // Several at once are only set in code, and can be changed here once they are.
    for states in own where states.rawValue.nonzeroBitCount > 1 {
      form.listRow("state.both.\(states.name)", states.title, isSelected: styleState == states, help: "What it looks like in both at once.") { [self] in styleState = states }
    }
    guard let state = styleState else { return form.note("Pick a state to see it and change it.") }
    if let part = edit.node.part, let phase = Self.stateChoices[0].first(where: { $0.0 == state })?.1 { hold(phase, on: part) }
    for property in [StyleProperty.fill, .border, .ink] { paintRow(form, edit, property, in: state) }
    lookSliders(form, edit, in: state)
  }

  /// A state's values that are tokens of their own: a button's, and those of the app's hand-drawn controls.
  func tunedRows(_ form: InspectorForm, _ style: StateStyle, part: PartRef? = nil) {
    let phases = [.rest] + style.phases.filter { $0 == .on || $0 == .disabled }, input = style.phases.filter { $0 != .on && $0 != .disabled }
    for (i, row) in [phases, input].enumerated() where !row.isEmpty {
      form.choice("tuned.pick\(i)", nil, row.map(style.label), row.firstIndex { $0 == tunedPhase } ?? -1, help: "The state to change. It's held while it's picked, to see it.",
                  corners: input.isEmpty ? nil : i == 0 ? DialStyle.topRadii : DialStyle.bottomRadii, joinsBelow: i == 0 && !input.isEmpty) { [self] in
        tunedPhase = tunedPhase == row[$0] ? nil : row[$0]
        // One that's somewhere that opens comes into view.
        if tunedPhase != nil { target?.story?.prepare(for: style) }
      }
    }
    guard let phase = tunedPhase, phase == .rest || style.phases.contains(phase) else { return form.note("Pick a state to see it and change it.") }
    if let part { hold(phase, on: part) } else { hold(phase, style) }
    var hasRows = false
    for property in style.properties {
      guard let token = style.token(property, phase) else { continue }
      hasRows = true
      let settled = style.settled(property, in: phase), isSet = settled.from == phase
      form.token(token, source: isSet ? nil : "From \(style.label(settled.from))", value: settled.value,
                 clear: isSet && phase != .rest ? { TokenLibrary.shared.set(Token.unset, for: token) } : nil)
    }
    if !hasRows { form.note("At rest it's as Color and Shape have it.") }
  }
}
