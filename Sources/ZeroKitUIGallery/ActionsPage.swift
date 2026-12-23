import CoreGraphics
import ZeroKitUI
import ZeroKitUIAdapter

/// Actions, steps and scrolling: a button, one checkbox, one toggle, a stepper, a pagination and two scroll areas.
@MainActor final class ActionsPage {
  typealias ButtonInstance = PrimitiveInstance<ButtonOptions, ButtonState, ButtonApi, ButtonSlots>
  typealias BoxInstance = PrimitiveInstance<CheckboxOptions, CheckboxState, CheckboxApi, CheckboxSlots>
  typealias ToggleInstance = PrimitiveInstance<ToggleOptions, ToggleState, ToggleApi, ToggleSlots>
  typealias StepperInstance = PrimitiveInstance<StepperOptions, StepperState, StepperApi, StepperSlots>
  typealias PaginationInstance = PrimitiveInstance<PaginationOptions, PaginationState, PaginationApi, PaginationSlots>

  private let ui: ZeroKitRenderer
  let save, load, deleteButton: ButtonInstance
  let subscribe, lockedBox: BoxInstance
  let bold: ToggleInstance
  let checkout: StepperInstance
  let pager: PaginationInstance
  let scrolling: ScrollExample

  private let log: Log
  private final class Log { var saves = 0; var loads = 0; var deletes = 0 }
  var saves: Int { log.saves }
  var loads: Int { log.loads }
  var deletes: Int { log.deletes }

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    scrolling = ScrollExample(ui: ui)
    let host = ui.runtime
    let log = Log()
    self.log = log
    save = button.make(id: "save", host: host, options: ButtonOptions(.run { [log] _ in log.saves += 1 }) {
      $0.label = "Save"
    })
    load = button.make(id: "load", host: host, options: ButtonOptions(.wait { [log] _ in
      try await Task.sleep(nanoseconds: 500_000_000)
      log.loads += 1
    }) {
      $0.label = "Load"
    })
    deleteButton = button.make(id: "delete", host: host, options: ButtonOptions(.run { [log] _ in log.deletes += 1 }) {
      $0.label = "Delete"
      $0.isDisabled = true
      $0.isFocusableWhenDisabled = true
    })
    subscribe = checkbox.make(id: "subscribe", host: host, options: CheckboxOptions(Control(initial: .off)) {
      $0.label = "Subscribe"
    })
    lockedBox = checkbox.make(id: "lockedBox", host: host, options: CheckboxOptions(Control(initial: .on)) {
      $0.label = "Locked"
      $0.isDisabled = true
    })
    bold = toggle.make(id: "bold", host: host, options: ToggleOptions(Control(initial: .off)) {
      $0.label = "Bold"
    })
    checkout = stepper.make(id: "checkout", host: host, options: StepperOptions(
      [StepperStep("account", label: "Account"), StepperStep("details", label: "Details"), StepperStep("review", label: "Review")],
      value: Control(initial: "account")) {
      $0.label = "Checkout"
    })
    pager = pagination.make(id: "pagination", host: host, options: PaginationOptions(Control(initial: 5), pageCount: 10) {
      $0.label = "Pages"
    })
  }

  func render(_ draw: Draw) {
    renderButtons(draw)
    renderCheckbox(draw)
    renderToggle(draw)
    renderStepper(draw)
    renderPagination(draw)
    scrolling.render(draw)
  }

  private func renderButtons(_ draw: Draw) {
    draw.string("Button", x: 24, y: 74, muted: true)
    ui.part(save.part(\.root), frame: CGRect(24, 88, 96, 32)) { draw.button($0, "Save") }
    ui.part(load.part(\.root), frame: CGRect(128, 88, 96, 32)) { look in
      draw.button(look, load.state.isPending ? "Loading…" : "Load")
    }
    ui.part(deleteButton.part(\.root), frame: CGRect(232, 88, 96, 32)) { draw.button($0, "Delete") }
    draw.text("Saved \(log.saves) times, loaded \(log.loads) times", "button-status",
              at: CGPoint(x: 24, y: 138), width: 300, muted: true, size: draw.ui.tokens.captionSize)
  }

  private func renderCheckbox(_ draw: Draw) {
    draw.string("Checkbox", x: 24, y: 172, muted: true)
    func row(_ instance: BoxInstance, _ title: String, x: CGFloat, y: CGFloat) {
      ui.part(instance.part(\.root), frame: CGRect(x, y, 150, 24)) { look in
        let box = CGRect(x, y + 4, 16, 16)
        draw.mark(box, .off)
        ui.part(instance.part(\.indicator, "", .init()), frame: box) { _ in
          draw.mark(box, instance.state.checked, muted: look.isDisabled)
        }
        draw.string(title, x: box.maxX + 8, y: box.midY, muted: look.isDisabled)
        draw.ring(look.frame, look.showsFocus)
      }
    }
    row(subscribe, "Subscribe", x: 24, y: 186)
    row(lockedBox, "Locked", x: 176, y: 186)
  }

  private func renderToggle(_ draw: Draw) {
    draw.string("Toggle", x: 24, y: 226, muted: true)
    ui.part(bold.part(\.root), frame: CGRect(24, 240, 96, 30)) { look in
      draw.box(look, "Bold", on: bold.state.pressed == .on)
    }
  }

  private func renderStepper(_ draw: Draw) {
    draw.string("Stepper", x: 376, y: 74, muted: true)
    ui.part(checkout.part(\.root), frame: CGRect(376, 88, 300, 188)) { _ in
      ui.part(checkout.part(\.list), frame: CGRect(376, 92, 300, 56)) { _ in
        let width: CGFloat = 92, gap: CGFloat = 8
        for (index, step) in checkout.options.steps.enumerated() {
          let x = 376 + CGFloat(index) * (width + gap)
          let itemFrame = CGRect(x, 92, width, 56)
          let status = checkout.state.status(step.value)
          ui.part(checkout.part(\.item, step.value), frame: itemFrame) { _ in
            ui.part(checkout.part(\.trigger, step.value), frame: itemFrame) { look in
              let circle = CGRect(x + 4, 98, 22, 22)
              draw.fill(circle, status == .upcoming ? draw.colors.border : draw.colors.accent, radius: 11)
              draw.string("\(index + 1)", x: circle.midX - 4, y: circle.midY, size: 11, color: SIMD4(1, 1, 1, 1))
              draw.text(checkout.part(\.title, step.value), step.label ?? "",
                        at: CGPoint(x: x + 32, y: 106), width: 58, size: 12)
              draw.text(checkout.part(\.description, step.value), "Step \(index + 1)",
                        at: CGPoint(x: x + 32, y: 122), width: 58, muted: true, size: 10)
              draw.ring(look.frame, look.showsFocus, radius: 8)
            }
            if index < checkout.options.steps.count - 1 {
              ui.part(checkout.part(\.separator, step.value), frame: CGRect(x + width + 2, 119, 4, 2)) {
                draw.fill($0.frame, draw.colors.borderStrong, radius: 1)
              }
            }
          }
        }
      }
      let current = checkout.state.current ?? ""
      ui.part(checkout.part(\.panel, current, .init()), frame: CGRect(376, 156, 300, 58)) { look in
        draw.well(look.frame)
        draw.text("The \(current.capitalized) panel", "stepper-panel-\(current)",
                  at: CGPoint(x: look.frame.minX + 12, y: look.frame.midY), width: 276)
      }
      ui.part(checkout.part(\.previous), frame: CGRect(376, 222, 88, 30)) { draw.button($0, "Previous") }
      ui.part(checkout.part(\.next), frame: CGRect(588, 222, 88, 30)) { draw.button($0, "Next") }
    }
  }

  private enum PagerSlot {
    case step(PaginationStep)
    case page(Int)
    case gap(String)
  }

  private func renderPagination(_ draw: Draw) {
    draw.string("Pagination", x: 24, y: 304, muted: true)
    ui.part(pager.part(\.root), frame: CGRect(24, 318, 644, 32)) { _ in
      ui.part(pager.part(\.list), frame: CGRect(24, 318, 644, 32)) { _ in
        let size: CGFloat = 36, gap: CGFloat = 4
        var slots: [PagerSlot] = [.step(.first), .step(.previous)]
        for item in pager.state.items {
          switch item {
          case .page(let page): slots.append(.page(page))
          case .gapStart: slots.append(.gap("start"))
          case .gapEnd: slots.append(.gap("end"))
          }
        }
        slots += [.step(.next), .step(.last)]
        let total = CGFloat(slots.count) * size + CGFloat(slots.count - 1) * gap
        let startX = 24 + (644 - total) / 2
        for (index, slot) in slots.enumerated() {
          let frame = CGRect(startX + CGFloat(index) * (size + gap), 318, size, 32)
          switch slot {
          case .step(let step):
            ui.part(pager.part(\.step, step.rawValue), frame: frame) { look in
              draw.box(look, symbol(for: step), inset: 12)
            }
          case .page(let page):
            ui.part(pager.part(\.page, "\(page)"), frame: frame) { look in
              draw.box(look, "\(page)", on: pager.state.page == page, inset: 10)
            }
          case .gap(let key):
            ui.part(pager.part(\.ellipsis, key), frame: frame) { _ in
              draw.string("…", x: frame.minX + 13, y: 334, muted: true)
            }
          }
        }
      }
    }
  }

  private func symbol(for step: PaginationStep) -> String {
    switch step {
    case .first: "«"
    case .previous: "‹"
    case .next: "›"
    case .last: "»"
    }
  }
}
