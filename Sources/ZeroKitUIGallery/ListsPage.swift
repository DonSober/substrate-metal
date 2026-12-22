import CoreGraphics
import ZeroKitUI
import ZeroKitUIAdapter

/// Lists: one of hundreds of rows that draws those in view, one that keeps focus while its current
/// option moves, a tree, and one whose rows can be reordered.
@MainActor final class ListsPage {
  typealias List = PrimitiveInstance<ListboxOptions, ListboxState, ListboxApi, ListboxSlots>
  private let ui: ZeroKitRenderer
  private(set) var words: List!
  let country: List
  let files: PrimitiveInstance<TreeOptions, TreeState, TreeApi, TreeSlots>
  private var rows: Virtualizer!
  private(set) var offset: CGFloat = 0
  private(set) var tasks = ["Sketch", "Build", "Test", "Ship"]
  private(set) var taskChanges: [String] = []
  private(set) var reorder: Reorder!

  private static let wordsFrame = CGRect(24, 86, 200, 260)
  private static let rowHeight: CGFloat = 26

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    let host = ui.runtime
    country = listbox.make(id: "country", host: host, options: {
      var options = ListboxOptions(items: .init(labels: ["Austria", "Brazil", "Canada", "Denmark"]), selection: Control(initial: ["Austria"]))
      options.usesVirtualFocus = true
      options.activation = .manual
      options.label = "Country"
      return options
    }())
    files = tree.make(id: "files", host: host, options: {
      var options = TreeOptions(items: treeFromPaths(["Sources/Kernel/Store.swift", "Sources/Kernel/Slot.swift", "Sources/main.swift",
                                                       "Tests/KernelTests.swift", "README.md"]),
                                expanded: Control(initial: ["Sources"]))
      options.label = "Files"
      options.isCheckable = true
      return options
    }())
    let names = ["Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf", "Hotel", "India", "Juliett", "Kilo", "Lima"]
    let entries = (0..<360).map { ListEntry.item(ListItem("\($0)", label: "\(names[$0 % names.count]) \($0 + 1)")) }
    words = listbox.make(id: "words", host: host, options: {
      var options = ListboxOptions(items: entries, selection: Control(initial: ["2"]))
      options.isMultiple = true
      options.activation = .automatic
      options.label = "Words"
      options.onHighlight = { [unowned self] _, details in if details.index >= 0 { rows.scroll(to: details.index) } }
      return options
    }())
    let listbox = words.api.listbox
    rows = Virtualizer(host: host, .init(
      count: { listbox.count }, estimate: { _ in Self.rowHeight }, key: { listbox.matches[$0].key },
      // The row with focus stays, however far the list scrolls.
      keep: { listbox.highlighted.flatMap(listbox.index).map { [$0] } ?? [] },
      scroll: { [unowned self] offset, _ in scrollWords(to: offset) }))
    rows.scrolled(to: 0, viewport: Self.wordsFrame.height)

    var options = Reorder.Options()
    options.label = { $0 }
    reorder = Reorder(
      host: host, ref: { PartRef("area", "surface", "task-\($0)") }, value: { [unowned self] in tasks },
      set: { [unowned self] order, change in
        tasks = order
        taskChanges.append(change.reason.rawValue)
        return true
      }, options: options)
  }

  private func scrollWords(to offset: CGFloat) {
    self.offset = min(rows.maxOffset, max(0, offset))
    rows.scrolled(to: self.offset, viewport: Self.wordsFrame.height)
    ui.runtime.invalidate()
  }

  /// Scrolls to a row the runtime asks to show.
  func reveal(_ id: String) -> Bool {
    guard let ref = words.api.listbox.matches.firstIndex(where: { "words/item:\($0.key)" == id }) else { return false }
    rows.scroll(to: ref)
    return true
  }

  func render(_ draw: Draw) {
    renderWords(draw)
    renderCountry(draw)
    renderFiles(draw)
    renderTasks(draw)
  }

  private func renderWords(_ draw: Draw) {
    let frame = Self.wordsFrame
    draw.string("Listbox, \(words.api.listbox.count) rows", x: 24, y: 74, muted: true)
    draw.well(frame)
    ui.part(draw.area.part(\.scroller, "words", { [unowned self] input in
      scrollWords(to: offset + input.delta.dy)
      return true
    }), frame: frame, clip: frame) { _ in
      ui.part(words.part(\.root), frame: frame) { _ in
        draw.ctx.withClip(frame) {
          for row in rows.items {
            option(draw, words, row.key, frame: CGRect(frame.minX, frame.minY + row.start - offset, frame.width, row.size))
          }
        }
      }
    }
    let thumb = frame.height * frame.height / rows.contentSize
    draw.fill(CGRect(frame.maxX - 6, frame.minY + (frame.height - thumb) * offset / max(1, rows.maxOffset), 4, thumb), draw.colors.borderStrong, radius: 2)
  }

  private func option(_ draw: Draw, _ list: List, _ key: String, frame: CGRect) {
    ui.part(list.part(\.item, key), frame: frame) { look in
      let box = frame.insetBy(dx: 3, dy: 1)
      if look.semantics.isSelected == true { draw.fill(box, draw.colors.accentSoft, radius: 4) }
      else if look.isHovered { draw.fill(box, draw.colors.border, radius: 4) }
      draw.string(look.semantics.label ?? "", x: frame.minX + 12, y: frame.midY)
      ui.part(list.part(\.indicator, key), frame: CGRect(frame.maxX - 26, frame.midY - 3, 6, 6)) { draw.fill($0.frame, draw.colors.accent, radius: 3) }
      let isCurrent = list.options.usesVirtualFocus && list.state.highlighted == key && ui.runtime.showsFocus
      draw.ring(box.insetBy(dx: 3, dy: 3), look.showsFocus || isCurrent, radius: 5)
    }
  }

  private func renderCountry(_ draw: Draw) {
    draw.string("Listbox that keeps focus", x: 24, y: 366, muted: true)
    let frame = CGRect(24, 378, 200, 112)
    ui.part(country.part(\.root), frame: frame) { look in
      draw.well(frame)
      for (index, item) in country.api.listbox.matches.enumerated() {
        option(draw, country, item.key, frame: CGRect(24, 380 + CGFloat(index) * 27, 200, 27))
      }
    }
  }

  private func renderFiles(_ draw: Draw) {
    draw.string("Tree", x: 252, y: 74, muted: true)
    let frame = CGRect(252, 86, 212, 260)
    ui.part(files.part(\.root), frame: frame) { _ in
      draw.well(frame)
      for row in files.api.rows {
        let y = frame.minY + 4 + CGFloat(row.index) * 28, x = frame.minX + 4 + CGFloat(row.level - 1) * 18
        let key = row.item.key, state = files.api.itemState(key)
        ui.part(files.part(\.item, key), frame: CGRect(frame.minX + 4, y, frame.width - 8, 26)) { look in
          if state.isSelected { draw.fill(look.frame, draw.colors.accentSoft, radius: 4) }
          else if look.isHovered { draw.fill(look.frame, draw.colors.border, radius: 4) }
          ui.part(files.part(\.indicator, key), frame: CGRect(x, y + 4, 18, 18)) {
            draw.string(state.isExpanded ? "v" : ">", x: $0.frame.minX + 5, y: $0.frame.midY)
          }
          ui.part(files.part(\.checkbox, key), frame: CGRect(x + 20, y + 5, 16, 16)) { draw.mark($0.frame, state.checked) }
          draw.string(row.item.label, x: x + 44, y: look.frame.midY)
          draw.ring(look.frame.insetBy(dx: 3, dy: 3), look.showsFocus, radius: 5)
        }
      }
    }
  }

  private func renderTasks(_ draw: Draw) {
    draw.string("Reorder", x: 492, y: 74, muted: true)
    func frame(_ index: Int) -> CGRect { CGRect(492, 86 + CGFloat(index) * 40, 180, 34) }
    for (index, key) in reorder.order.enumerated() {
      let props = SurfaceProps(
        role: .button, semantics: Semantics { $0.label = key; $0.customActions = ["Move to top"] }, focus: .tabStop,
        onKey: { [reorder] in reorder!.key($0, on: key) }, onPointer: { [reorder] in reorder!.pointer($0, on: key) },
        onFocus: { [reorder] in reorder!.focus($0, on: key) },
        onAction: { [reorder] in $0 == .custom("Move to top") && reorder!.move(key, to: 0) })
      ui.part(draw.area.part(\.surface, "task-\(key)", props), frame: frame(index)) { look in
        guard !reorder.isDragging(key) else { return draw.well(look.frame) }
        draw.box(look, key, on: reorder.isMoving(key))
      }
    }
    if let preview = reorder.preview { draw.box(preview.frame, preview.key, hovered: true, on: true, ring: false) }
  }
}
