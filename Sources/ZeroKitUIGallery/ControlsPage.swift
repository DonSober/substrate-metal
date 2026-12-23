import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// Controls that hold a value, two of them named by a field, beside a region the page draws itself.
@MainActor final class ControlsPage {
  private let ui: ZeroKitRenderer
  let details: PrimitiveInstance<CollapsibleOptions, CollapsibleState, CollapsibleApi, CollapsibleSlots>
  let sync, locked: PrimitiveInstance<SwitchOptions, SwitchState, SwitchApi, SwitchSlots>
  let toppings: PrimitiveInstance<CheckboxGroupOptions, CheckboxGroupState, CheckboxGroupApi, CheckboxGroupSlots>
  let volume, price: PrimitiveInstance<SliderOptions, SliderState, SliderApi, SliderSlots>
  let quantity: PrimitiveInstance<NumberInputOptions, NumberInputState, NumberInputApi, NumberInputSlots>
  let name: PrimitiveInstance<InputOptions, InputState, InputApi, InputSlots>
  let upload, disk: PrimitiveInstance<GaugeOptions, GaugeState, GaugeApi, GaugeSlots>
  let stars, average: PrimitiveInstance<RatingOptions, RatingState, RatingApi, RatingSlots>
  private let volumeField, nameField: PrimitiveInstance<FieldOptions, FieldModel.State, FieldApi, FieldSlots>

  /// What the controls reported when an interaction ended.
  var commits: [String] { log.commits }
  private let log = Log()
  private final class Log { var commits: [String] = [] }
  /// Presses of the button the page draws and handles itself, as a scene without ZeroKitUI does.
  var plainPresses = 0

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    let host = ui.runtime
    let volumeModel = FieldModel("volume"), nameModel = FieldModel("name", isRequired: true)
    let commit = { [log] in log.commits.append($0) }
    details = collapsible.make(id: "details", host: host, options: .init())
    sync = switchControl.make(id: "sync", host: host, options: .init { $0.label = "Sync" })
    locked = switchControl.make(id: "locked", host: host, options: .init { $0.label = "Locked"; $0.isDisabled = true })
    toppings = checkboxGroup.make(id: "toppings", host: host, options: .init(
      [.init("olives", label: "Olives"), .init("basil", label: "Basil"), .init("ham", label: "Ham", isDisabled: true)],
      value: Control(initial: ["olives"])) { $0.label = "Toppings"; $0.parentLabel = "All toppings" })
    volume = slider.make(id: "volume", host: host, options: .init(
      Control(initial: 40.0, onCommit: { value, _ in commit("volume \(Int(value))") })) {
        $0.valueLabel = { "\(Int($0)) percent" }
        $0.field = volumeModel
      })
    price = slider.make(id: "price", host: host, options: .init(Control(initial: [20, 60])) {
      $0.label = "Price"
      $0.thumbLabels = ["Lowest price", "Highest price"]
      $0.minStepsBetweenThumbs = 5
    })
    quantity = numberInput.make(id: "quantity", host: host, options: .init(
      Control(initial: 3, onCommit: { value, _ in commit("quantity \(value.map { "\(Int($0))" } ?? "empty")") })) {
        $0.min = 0
        $0.max = 20
        $0.label = "Quantity"
        $0.stepsOnScroll = true
        $0.onSelectText = { [unowned ui] in ui.selectText(in: PartRef("quantity", "control")) }
      })
    name = input.make(id: "name", host: host, options: .init(Control(initial: "", onCommit: { value, _ in commit("name \(value)") })) {
      $0.placeholder = "Type here"
      $0.field = nameModel
    })
    upload = progress.make(id: "upload", host: host, options: .init(30) { $0.label = "Upload" })
    disk = meter.make(id: "disk", host: host, options: .init(180) {
      $0.max = 256
      $0.label = "Disk"
      $0.spoken = { _, details in "\(details.formatted) full" }
    })
    stars = rating.make(id: "stars", host: host, options: .init(Control(initial: 3)) { $0.label = "Rating"; $0.isDeselectable = true })
    average = rating.make(id: "average", host: host, options: .init(Control(initial: 4.2)) {
      $0.label = "Average"
      $0.isReadOnly = true
    })
    volumeField = field.make(id: "volumeField", host: host, options: .init(volumeModel))
    nameField = field.make(id: "nameField", host: host, options: .init(nameModel))
  }

  /// Drawn on the Popups page as well, to be beneath them.
  func renderPlain(_ draw: Draw, isHovered: Bool, isFocused: Bool) {
    let plain = CGRect(24, 64, 150, 28)
    draw.ctx.registerHit(HitRegion(id: "plain", rectPt: plain, role: .button, label: "Plain region"))
    draw.box(plain, "Plain region: \(plainPresses)", hover: isHovered ? 1 : 0, ring: isFocused ? 1 : 0)
  }

  func render(_ draw: Draw) {
    renderDetails(draw)
    renderToppings(draw)
    renderRating(draw, stars, y: 412)
    renderRating(draw, average, y: 446)
    renderVolume(draw)
    renderSlider(draw, price, track: CGRect(376, 170, 300, 20), title: "Price")
    renderQuantity(draw)
    renderName(draw)
    renderGauge(draw, upload, "Upload", y: 412)
    renderGauge(draw, disk, "Disk", y: 446)
  }

  private func renderDetails(_ draw: Draw) {
    ui.part(details.part(\.trigger), frame: CGRect(24, 108, 150, 28)) { look in
      draw.box(look, "")
      draw.text(details.state.isOpen ? "Hide details" : "Show details", "details", at: CGPoint(x: 34, y: 122), width: 130)
    }
    ui.part(details.part(\.panel, "", .init()), frame: CGRect(24, 142, 320, 44)) { look in
      draw.well(look.frame)
      renderSwitch(draw, sync, "Sync", at: CGPoint(x: 36, y: 152))
      renderSwitch(draw, locked, "Locked", at: CGPoint(x: 190, y: 152))
    }
  }

  private func renderSwitch(_ draw: Draw, _ instance: PrimitiveInstance<SwitchOptions, SwitchState, SwitchApi, SwitchSlots>,
                            _ title: String, at point: CGPoint) {
    ui.part(instance.part(\.root), frame: CGRect(point.x, point.y, 120, 24)) { look in
      let track = CGRect(point.x, point.y + 2, 34, 20), isOn = instance.state.isOn
      draw.fill(track, isOn ? draw.colors.accent : draw.colors.borderStrong, radius: 10)
      ui.part(instance.part(\.thumb), frame: CGRect(track.minX + (isOn ? 16 : 2), track.minY + 2, 16, 16)) {
        draw.fill($0.frame, SIMD4(1, 1, 1, 1), radius: 8)
      }
      draw.string(title, x: track.maxX + 8, y: track.midY, muted: look.isDisabled)
      draw.ring(look.frame, look.showsFocus)
    }
  }

  private func renderToppings(_ draw: Draw) {
    func row(_ part: AnyPart, _ mark: AnyPart, _ title: String, _ checked: CheckedState, x: CGFloat, y: CGFloat) {
      ui.part(part, frame: CGRect(x, y, 160, 24)) { look in
        let box = CGRect(x, y + 4, 16, 16)
        draw.mark(box, .off)
        ui.part(mark, frame: box) { _ in draw.mark(box, checked, muted: look.isDisabled) }
        draw.string(title, x: box.maxX + 8, y: box.midY, muted: look.isDisabled)
        draw.ring(look.frame, look.showsFocus)
      }
    }
    let state = toppings.state
    ui.part(toppings.part(\.group), frame: CGRect(24, 206, 320, 136)) { _ in
      draw.string("Toppings", x: 24, y: 216, muted: true)
      row(toppings.part(\.parent), toppings.part(\.parentIndicator, "", .init()), "All toppings", state.parentChecked, x: 24, y: 232)
      for (index, item) in state.items.enumerated() {
        row(toppings.part(\.item, item.value), toppings.part(\.indicator, item.value, .init()), item.label ?? "",
            CheckedState(state.isChecked(item.value)), x: 48, y: 260 + CGFloat(index) * 26)
      }
    }
  }

  private func renderRating(_ draw: Draw, _ instance: PrimitiveInstance<RatingOptions, RatingState, RatingApi, RatingSlots>, y: CGFloat) {
    draw.string(instance.options.label ?? "", x: 24, y: y, muted: true)
    ui.part(instance.part(\.root), frame: CGRect(100, y - 12, 140, 24)) { _ in
      for star in 1...instance.state.max {
        let frame = CGRect(100 + CGFloat(star - 1) * 28, y - 12, 24, 24)
        ui.part(instance.part(\.star, "\(star)"), frame: frame) { _ in
          draw.fill(frame, draw.colors.border, radius: 5)
          let share = instance.state.fill(star: star)
          draw.fill(CGRect(frame.minX, frame.minY, frame.width * share, frame.height), draw.colors.warn, radius: 5)
          for score in instance.state.scores(star: star) {
            ui.part(instance.part(\.radio, RatingState.key(score)), frame: frame) { draw.ring($0.frame, $0.showsFocus) }
          }
        }
      }
    }
  }

  private func renderVolume(_ draw: Draw) {
    ui.part(volumeField.part(\.root), frame: CGRect(376, 64, 320, 74)) { _ in
      draw.text(volumeField.part(\.label), "Volume", at: CGPoint(x: 376, y: 74), width: 80, muted: true)
      renderSlider(draw, volume, track: CGRect(376, 88, 300, 20), title: nil)
      draw.text(volumeField.part(\.description), "Arrows change it by one", at: CGPoint(x: 376, y: 122), width: 220, muted: true, size: 11)
    }
  }

  private func renderSlider(_ draw: Draw, _ slider: PrimitiveInstance<SliderOptions, SliderState, SliderApi, SliderSlots>,
                            track: CGRect, title: String?) {
    let size = CGSize(width: 16, height: 16), rail = CGRect(track.minX + 8, track.midY - 2, track.width - 16, 4)
    ui.part(slider.part(\.root), frame: CGRect(track.minX, track.minY - 22, track.width, track.height + 22)) { _ in
      if let title { draw.string(title, x: track.minX, y: track.minY - 14, muted: true) }
      ui.part(slider.part(\.value), frame: CGRect(track.maxX - 100, track.minY - 22, 100, 18)) {
        draw.string(slider.api.text, x: $0.frame.minX, y: track.minY - 14)
      }
      ui.part(slider.part(\.control), frame: track) { _ in
        ui.part(slider.part(\.track), frame: rail) { _ in
          draw.fill(rail, draw.colors.borderStrong, radius: 2)
          ui.part(slider.part(\.indicator), frame: slider.api.fill(track: rail)) { draw.fill($0.frame, draw.colors.accent, radius: 2) }
        }
        for index in slider.state.values.indices {
          let center = slider.api.center(ofThumb: index, size: size, track: rail)
          let thumb = slider.part(\.thumb, slider.state.values.count > 1 ? "\(index)" : "")
          ui.part(thumb, frame: CGRect(center.x - 8, center.y - 8, 16, 16)) { look in
            draw.ctx.addRect(look.frame, radiusPt: 8, fill: look.isPressed ? draw.colors.accentSoft : draw.colors.surfaceElevated,
                             border: draw.colors.accent, borderWidthPt: 2, layer: draw.layer)
            draw.ring(look.frame, look.showsFocus, radius: 11)
          }
        }
      }
    }
  }

  private func renderQuantity(_ draw: Draw) {
    ui.part(quantity.part(\.root), frame: CGRect(376, 212, 220, 58)) { _ in
      ui.part(quantity.part(\.scrubArea, "", .init()), frame: CGRect(376, 212, 160, 18)) { look in
        draw.string("Quantity (drag me)", x: 376, y: 222, muted: !look.isHovered)
      }
      ui.part(quantity.part(\.group), frame: CGRect(376, 236, 220, 32)) { _ in
        ui.textEditor(quantity.part(\.control), frame: CGRect(376, 236, 140, 32), text: quantity.api.text) { [quantity] in
          quantity.api.setText($0)
        }
        ui.part(quantity.part(\.decrement, "", .init()), frame: CGRect(524, 238, 28, 28)) { draw.box($0, "-", inset: 11) }
        ui.part(quantity.part(\.increment, "", .init()), frame: CGRect(558, 238, 28, 28)) { draw.box($0, "+", inset: 10) }
      }
    }
  }

  private func renderName(_ draw: Draw) {
    ui.part(nameField.part(\.root), frame: CGRect(376, 290, 320, 60)) { _ in
      draw.text(nameField.part(\.label), "Name", at: CGPoint(x: 376, y: 300), width: 80, muted: true)
      let frame = CGRect(376, 314, 220, 32)
      ui.part(name.part(\.root), frame: frame) { _ in
        ui.textEditor(name.part(\.control), frame: frame, text: name.api.value, trailingInsetPt: 24) { [name] in name.api.setText($0) }
        ui.part(name.part(\.clear), frame: CGRect(568, 320, 20, 20)) { look in
          draw.fill(look.frame, look.isHovered ? draw.colors.borderStrong : draw.colors.border, radius: 10)
          draw.string("x", x: look.frame.minX + 7, y: look.frame.midY - 1, size: 12)
        }
      }
    }
  }

  private func renderGauge(_ draw: Draw, _ gauge: PrimitiveInstance<GaugeOptions, GaugeState, GaugeApi, GaugeSlots>,
                           _ title: String, y: CGFloat) {
    let track = CGRect(440, y - 4, 180, 8)
    ui.part(gauge.part(\.root), frame: CGRect(376, y - 12, 300, 24)) { _ in
      draw.string(title, x: 376, y: y, muted: true)
      ui.part(gauge.part(\.track), frame: track) { _ in
        draw.fill(track, draw.colors.border, radius: 4)
        if let fill = gauge.api.fill(track: track) {
          ui.part(gauge.part(\.indicator), frame: fill) { draw.fill($0.frame, draw.colors.accent, radius: 4) }
        }
      }
      ui.part(gauge.part(\.value), frame: CGRect(632, y - 9, 44, 18)) { _ in draw.string(gauge.api.text, x: 632, y: y) }
    }
  }
}
