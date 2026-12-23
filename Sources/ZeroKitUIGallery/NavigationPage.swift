import CoreGraphics
import ZeroKitUI
import ZeroKitUIAdapter

/// Groups with one Tab stop, and sections that open.
@MainActor final class NavigationPage {
  private let ui: ZeroKitRenderer
  let views: Tabs.Instance
  let size, align: RadioGroup.Instance
  let bar: Toolbar.Instance
  let marks: ToggleGroup.Instance
  let questions: Accordion.Instance
  private(set) var barPresses: [String] = []

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    let host = ui.runtime
    views = Tabs.primitive.make(id: "views", host: host, options: with(.init(
      items: [.init("list", label: "List"), .init("board", label: "Board"), .init("chart", label: "Chart", isDisabled: true),
              .init("notes", label: "Notes")], activation: .manual)) { $0.label = "Views" })
    size = RadioGroup.primitive.make(id: "size", host: host, options: with(.init(
      items: [.init("small", label: "Small"), .init("medium", label: "Medium", isDisabled: true), .init("large", label: "Large")],
      value: Control(initial: "small"), axis: .vertical)) { $0.label = "Size" })
    align = SegmentedControl.primitive.make(id: "align", host: host, options: with(.init(
      items: [.init("left", label: "Left"), .init("center", label: "Center"), .init("right", label: "Right")],
      value: Control(initial: "center"))) { $0.label = "Alignment" })
    bar = Toolbar.primitive.make(id: "bar", host: host, options: with(.init()) { $0.label = "Editing" })
    marks = ToggleGroup.primitive.make(id: "marks", host: host, options: with(.init(
      items: [.init("bold", label: "Bold"), .init("italic", label: "Italic")], allowsMultiple: true, toolbar: bar.api.scope)) { $0.label = "Style" })
    questions = Accordion.primitive.make(id: "questions", host: host, options: .init(
      items: [.init("what", label: "What is it?"), .init("why", label: "Why this way?"), .init("when", label: "When?", isDisabled: true)],
      value: Control(initial: ["what"])))
  }

  func render(_ draw: Draw) {
    renderViews(draw)
    renderSize(draw)
    renderAlign(draw)
    renderBar(draw)
    renderQuestions(draw)
  }

  private func renderViews(_ draw: Draw) {
    ui.part(views.part(\.root), frame: CGRect(24, 64, 320, 120)) { _ in
      ui.part(views.part(\.list), frame: CGRect(24, 64, 320, 28)) { _ in
        for (index, item) in views.options.items.enumerated() {
          ui.part(views.part(\.tab, item.key), frame: CGRect(24 + CGFloat(index) * 80, 64, 76, 28)) {
            draw.box($0, item.label ?? "", on: views.state.value == item.key)
          }
        }
      }
      for item in views.options.items {
        ui.part(views.part(\.panel, item.key, .init()), frame: CGRect(24, 100, 316, 72)) { look in
          draw.well(look.frame)
          draw.text("The \(item.label ?? "") panel", "views", at: CGPoint(x: 36, y: 122))
          draw.ring(look.frame, look.showsFocus)
        }
      }
    }
  }

  private func renderSize(_ draw: Draw) {
    draw.string("Radio group", x: 24, y: 214, muted: true)
    ui.part(size.part(\.root), frame: CGRect(24, 230, 160, 84)) { _ in
      for (index, item) in size.options.items.enumerated() {
        let y = 230 + CGFloat(index) * 28
        ui.part(size.part(\.item, item.key), frame: CGRect(24, y, 160, 24)) { look in
          let box = CGRect(24, y + 4, 16, 16)
          draw.mark(box, .off, round: true)
          ui.part(size.part(\.indicator, item.key, .init()), frame: box) { _ in draw.mark(box, .on, round: true) }
          draw.string(item.label ?? "", x: box.maxX + 8, y: box.midY, muted: look.isDisabled)
          draw.ring(look.frame, look.showsFocus)
        }
      }
    }
  }

  private func renderAlign(_ draw: Draw) {
    draw.string("Segmented control", x: 24, y: 344, muted: true)
    ui.part(align.part(\.root), frame: CGRect(24, 360, 246, 32)) { look in
      draw.well(look.frame)
      for (index, item) in align.options.items.enumerated() {
        ui.part(align.part(\.item, item.key), frame: CGRect(26 + CGFloat(index) * 81, 362, 80, 28)) { look in
          ui.part(align.part(\.indicator, item.key, .init()), frame: look.frame) { draw.fill($0.frame, draw.colors.accentSoft, radius: 5) }
          draw.string(item.label ?? "", x: look.frame.minX + 14, y: look.frame.midY)
          draw.ring(look.frame, look.showsFocus)
        }
      }
    }
  }

  private func renderBar(_ draw: Draw) {
    func item(_ key: String, _ label: String, x: CGFloat, isDisabled: Bool = false) {
      let props = Toolbar.ItemProps(Semantics { $0.label = label }, isDisabled: isDisabled) { [unowned self] _ in barPresses.append(key) }
      ui.part(bar.part(\.item, key, props), frame: CGRect(x, 68, 60, 28)) { draw.box($0, label) }
    }
    ui.part(bar.part(\.root), frame: CGRect(376, 64, 304, 36)) { look in
      draw.well(look.frame)
      item("undo", "Undo", x: 380)
      item("redo", "Redo", x: 444, isDisabled: true)
      ui.part(bar.part(\.separator), frame: CGRect(512, 70, 1, 24)) { draw.fill($0.frame, draw.colors.borderStrong) }
      ui.part(marks.part(\.root), frame: CGRect(520, 68, 124, 28)) { _ in
        for (index, item) in marks.options.items.enumerated() {
          ui.part(marks.part(\.item, item.key), frame: CGRect(520 + CGFloat(index) * 64, 68, 60, 28)) {
            draw.box($0, item.label ?? "", on: marks.api.isPressed(item.key))
          }
        }
      }
    }
  }

  private func renderQuestions(_ draw: Draw) {
    ui.part(questions.part(\.root), frame: CGRect(376, 132, 304, 260)) { _ in
      var y: CGFloat = 132
      for item in questions.options.items {
        let isOpen = questions.api.isOpen(item.key)
        ui.part(questions.part(\.item, item.key), frame: CGRect(376, y, 304, isOpen ? 90 : 32)) { _ in
          ui.part(questions.part(\.header, item.key), frame: CGRect(376, y, 304, 32)) { _ in
            ui.part(questions.part(\.trigger, item.key), frame: CGRect(376, y, 304, 32)) {
              draw.box($0, (isOpen ? "v  " : ">  ") + (item.label ?? ""))
            }
          }
          ui.part(questions.part(\.panel, item.key, .init()), frame: CGRect(376, y + 36, 304, 54)) { look in
            draw.well(look.frame)
            draw.text("The answer to \"\(item.label ?? "")\"", "questions:\(item.key)", at: CGPoint(x: 388, y: look.frame.midY), width: 280)
          }
        }
        y += isOpen ? 98 : 36
      }
    }
  }
}
