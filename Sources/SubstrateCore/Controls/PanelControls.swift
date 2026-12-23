import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The controls of the component browser's panels, as ZeroKitUI primitives: `DialBuilder` draws them,
/// and these give each its press, drag, keys, focus and VoiceOver. Instances are made once, by the
/// row's id, and kept.
@MainActor
final class PanelControls {
  enum Event {
    case press(String)
    /// A segment of the row `id` was chosen.
    case choose(String, Int)
    /// A slider moved. `commit` follows when its drag or run of keys ends.
    case set(String, Double)
    case commit(String)
    /// A slider's number was pressed, to type a value.
    case type(String)
  }

  private typealias ButtonInstance = PrimitiveInstance<ButtonOptions, ButtonState, ButtonApi, ButtonSlots>
  private typealias SliderInstance = PrimitiveInstance<SliderOptions, SliderState, SliderApi, SliderSlots>
  private typealias FolderInstance = PrimitiveInstance<CollapsibleOptions, CollapsibleState, CollapsibleApi, CollapsibleSlots>

  private struct SliderShape: Equatable {
    var label: String
    var range: ClosedRange<Double>
    var step: Double
  }

  private struct RowShape: Equatable {
    var label: String
    var options: [String]
  }

  private typealias ScrollInstance = PrimitiveInstance<ScrollAreaOptions, ScrollAreaState, ScrollAreaApi, ScrollAreaSlots>

  private let ui: ZeroKitRenderer
  private var areas: [String: (height: CGFloat, instance: ScrollInstance)] = [:]
  var send: (Event) -> Void = { _ in }

  private var buttons: [String: (label: String, selected: Bool?, disabled: Bool, instance: ButtonInstance)] = [:]
  private var sliders: [String: (shape: SliderShape, instance: SliderInstance)] = [:]
  private var folders: [String: FolderInstance] = [:]
  private var rows: [String: (shape: RowShape, instance: RadioGroup.Instance)] = [:]
  /// What each control was last drawn showing.
  private var values: [String: Double] = [:]
  private var opens: [String: Bool] = [:]
  private var choices: [String: String] = [:]

  init(ui: ZeroKitRenderer) { self.ui = ui }

  /// Added to each control's `z`, and the layer its focus ring draws in: raised while a card that
  /// floats over the canvas is drawn.
  var baseZ = 0
  var layer = RenderLayer.baseChrome

  /// A panel's scrolling content. `body` draws it at the offset it's given from `box`'s top and
  /// returns how tall it is, which the next frame scrolls within.
  func scroll(_ ctx: RenderContext, _ id: String, box: CGRect, body: (_ offset: CGFloat) -> CGFloat) {
    let area = areas[id]?.instance ?? scrollArea.make(id: id, host: ui.runtime, options: ScrollAreaOptions())
    var height = areas[id]?.height ?? 0
    var measured = height
    // Under the controls, so only a wheel, a key or a press between them reaches it.
    ui.part(area.part(\.root), frame: box, z: baseZ + 1) { _ in
      ui.part(area.part(\.viewport), frame: box, clip: box) { _ in
        let content = area.api.layout(in: box, content: CGSize(width: box.width, height: height))
        ui.part(area.part(\.content), frame: content) { _ in measured = body(box.minY - content.minY) }
      }
    }
    if measured != height {
      height = measured
      _ = area.api.layout(in: box, content: CGSize(width: box.width, height: height))
      ui.runtime.onInvalidate()
    }
    areas[id] = (height, area)
  }

  /// How tall `id`'s content was when last drawn.
  func contentHeight(_ id: String) -> CGFloat { areas[id]?.height ?? 0 }

  /// How far `id` has scrolled.
  func offset(_ id: String) -> CGFloat { areas[id]?.instance.state.offset.y ?? 0 }

  /// Scrolls `id` to `y`, within its content.
  func scroll(_ id: String, to y: CGFloat) { areas[id]?.instance.api.scroll(to: CGPoint(x: 0, y: y)) }

  /// A button, or a row of a list, which says whether it's the `selected` one.
  func button(_ ctx: RenderContext, _ id: String, label: String, selected: Bool? = nil, disabled: Bool = false, frame: CGRect,
              clip: CGRect? = nil, z: Int = 10, radius: Float = DialStyle.radius) {
    if buttons[id]?.label != label || buttons[id]?.selected != selected || buttons[id]?.disabled != disabled {
      let options = ButtonOptions(.run { [weak self] _ in self?.send(.press(id)) }) {
        $0.label = label
        $0.isSelected = selected
        $0.isDisabled = disabled
      }
      if let made = buttons[id]?.instance {
        made.setOptions(options)
        buttons[id] = (label, selected, disabled, made)
      } else {
        buttons[id] = (label, selected, disabled, ZeroKitUI.button.make(id: id, host: ui.runtime, options: options))
      }
    }
    ui.part(buttons[id]!.instance.part(\.root), frame: frame, clip: clip, z: baseZ + z) { ring(ctx, $0, radius: radius) }
  }

  /// A folder's or disclosure's header.
  func folder(_ ctx: RenderContext, _ id: String, open: Bool, frame: CGRect, clip: CGRect) {
    opens[id] = open
    let instance = folders[id] ?? collapsible.make(id: id, host: ui.runtime, options: CollapsibleOptions(
      Control(get: { [unowned self] in opens[id] ?? false }, set: { [unowned self] open, _ in
        opens[id] = open
        send(.press(id))
      })))
    folders[id] = instance
    ui.part(instance.part(\.trigger), frame: frame, clip: clip, z: baseZ + 10) { ring(ctx, $0, radius: DialStyle.radius) }
  }

  /// A segmented row: one radio group, its `frames` in the order of `options`.
  func segments(_ ctx: RenderContext, _ id: String, label: String, options: [String], selected: Int,
                frames: [CGRect], clip: CGRect) {
    choices[id] = options.indices.contains(selected) ? "\(selected)" : nil
    let shape = RowShape(label: label, options: options)
    if rows[id]?.shape != shape {
      var group = RadioGroup.Options(
        items: options.enumerated().map { NavigationItem("\($0.offset)", label: $0.element) },
        value: Control(get: { [unowned self] in choices[id] }, set: { [unowned self] key, _ in
          guard let i = key.flatMap(Int.init) else { return }
          choices[id] = key
          send(.choose(id, i))
        }), axis: .horizontal)
      group.label = label
      if let made = rows[id]?.instance {
        made.setOptions(group)
        rows[id] = (shape, made)
      } else {
        rows[id] = (shape, RadioGroup.primitive.make(id: id, host: ui.runtime, options: group))
      }
    }
    let instance = rows[id]!.instance
    for (i, frame) in frames.enumerated() where frame.intersects(clip) {
      ui.part(instance.part(\.item, "\(i)"), frame: frame, clip: clip, z: baseZ + 10) { ring(ctx, $0, radius: 6) }
    }
  }

  /// A slider across `row`, with its handle at `handle`. `number`, where its value is shown, is a
  /// button that types one.
  func slider(_ ctx: RenderContext, _ id: String, label: String, value: Double, range: ClosedRange<Double>,
              step: Double, row: CGRect, handle: CGRect, number: CGRect?, clip: CGRect) {
    values[id] = value
    let shape = SliderShape(label: label, range: range, step: step)
    if sliders[id]?.shape != shape {
      let options = SliderOptions(
        Control(get: { [unowned self] in values[id] ?? range.lowerBound }, set: { [unowned self] value, _ in
          values[id] = value
          send(.set(id, value))
        }, onCommit: { [unowned self] _, _ in send(.commit(id)) }),
        in: NumberRange(min: range.lowerBound, max: range.upperBound,
                        step: step > 0 ? step : (range.upperBound - range.lowerBound) / 1000)
      ) { $0.label = label }
      if let made = sliders[id]?.instance {
        made.setOptions(options)
        sliders[id] = (shape, made)
      } else {
        sliders[id] = (shape, ZeroKitUI.slider.make(id: id, host: ui.runtime, options: options))
      }
    }
    let instance = sliders[id]!.instance
    ui.part(instance.part(\.control), frame: row, clip: clip, z: baseZ + 10)
    ui.part(instance.part(\.thumb), frame: handle, clip: clip, z: baseZ + 11) { _ in }
    // The ring goes round the whole row, not the 3 pt handle.
    if ui.runtime.showsFocus, ui.runtime.focused == instance.part(\.thumb).ref { Self.outline(ctx, row, DialStyle.radius, layer: layer) }
    if let number, number.intersects(clip) { button(ctx, "\(id).type", label: "Type \(label)", frame: number, clip: clip, z: 12) }
  }

  /// Puts the keyboard on a slider, so its ring marks it and the arrow keys move it. Returns false for
  /// one drawn for the first time in this frame, which can take it from the next.
  func focusSlider(_ id: String) -> Bool {
    guard let slider = sliders[id]?.instance, !slider.api.focus() else { return true }
    ui.runtime.onInvalidate()
    return false
  }

  /// Whether a control is being pressed or dragged.
  func isActive(_ id: String) -> Bool {
    if let slider = sliders[id]?.instance, slider.state.active != nil { return true }
    return buttons[id].map { ui.runtime.captured == $0.instance.part(\.root).ref } ?? false
  }

  var isDragging: Bool { ui.runtime.captured != nil }

  private func ring(_ ctx: RenderContext, _ look: PartVisuals, radius: Float) {
    if look.showsFocus { Self.outline(ctx, look.frame, radius, layer: layer) }
  }

  private static func outline(_ ctx: RenderContext, _ frame: CGRect, _ radius: Float, layer: RenderLayer) {
    ctx.addRect(frame, radiusPt: radius, fill: .zero, border: DialStyle.focus, borderWidthPt: 2, layer: layer)
  }
}
