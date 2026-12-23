import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// Menus and pickers, with a select in a dialog. Lists and menus are drawn over the page, in the
/// layer above the dialog's.
@MainActor final class MenusPage {
  typealias SelectInstance = PrimitiveInstance<SelectOptions, SelectState, SelectApi, SelectSlots>
  private let ui: ZeroKitRenderer
  let actions: PrimitiveInstance<MenuOptions, MenuState, MenuApi, MenuSlots>
  let context: PrimitiveInstance<MenuOptions, MenuState, ContextMenuApi, ContextMenuSlots>
  let bar: PrimitiveInstance<MenubarOptions, MenuState, MenubarApi, MenubarSlots>
  /// `cities` is searchable and takes several. `size` is in the dialog.
  let fruit, cities, size: SelectInstance
  let languages: PrimitiveInstance<ComboboxOptions, ComboboxState, ComboboxApi, ComboboxSlots>
  let palette: PrimitiveInstance<CommandOptions, CommandState, CommandApi, CommandSlots>
  let order: PopupsPage.DialogInstance
  let note: PrimitiveInstance<InputOptions, InputState, InputApi, InputSlots>
  /// Every shortcut on the page, for the controller to offer the keys no part took.
  let shortcuts: ShortcutRegistry

  /// What was chosen, newest last.
  var log: [String] { events.log }
  private let events = Events()
  private final class Events {
    var log: [String] = []
    var fails = true
  }
  struct ExportFailed: Error {}

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    let host = ui.runtime
    let events = events, registry = ShortcutRegistry(host: host)
    shortcuts = registry
    let leaves = PopupOptions(animation: .init(exit: 0.1))

    actions = menu.make(id: "actions", host: host, options: MenuOptions([
      .item(MenuItem("new", label: "New File", shortcut: "mod+n")),
      .submenu(MenuSubmenu("share", label: "Share", [
        .item(MenuItem("email", label: "Email")),
        .item(MenuItem("messages", label: "Messages")),
        .submenu(MenuSubmenu("more", label: "More", [
          .item(MenuItem("link", label: "Copy Link", shortcut: "mod+shift+c")),
          .item(MenuItem("code", label: "QR Code")),
        ])),
      ])),
      .separator,
      .checkbox(MenuCheckbox("hidden", label: "Show Hidden Files")),
      .radioGroup(MenuRadioGroup("sort", label: "Sort by", value: Control(initial: "name"), items: [
        ListItem("name", label: "Name"), ListItem("date", label: "Date"),
      ])),
      .separator,
      // Fails the first time.
      .item(MenuItem("export", label: "Export") { selection in
        selection.run {
          await Task.yield()
          events.fails.toggle()
          if !events.fails { throw ExportFailed() }
        }
      }),
      .item(MenuItem("archive", label: "Archive", isDisabled: true)),
      .item(MenuItem("trash", label: "Move to Trash", shortcut: "mod+backspace", isDestructive: true)),
    ], popup: leaves) {
      $0.shortcuts = registry
      $0.onAction = { key, _ in events.log.append(key) }
    })

    context = contextMenu.make(id: "context", host: host, options: MenuOptions(entries: { payload in
      let name = payload as? String ?? "File"
      return [
        .item(MenuItem("open", label: "Open \(name)") { _ in events.log.append("open \(name)") }),
        .submenu(MenuSubmenu("tags", label: "Tags", [
          .checkbox(MenuCheckbox("red", label: "Red")), .checkbox(MenuCheckbox("green", label: "Green")),
        ])),
        .separator,
        .item(MenuItem("delete", label: "Delete", isDestructive: true) { _ in events.log.append("delete \(name)") }),
      ]
    }))

    bar = menubar.make(id: "bar", host: host, options: MenubarOptions([
      MenubarMenu("edit", label: "Edit", [
        .item(MenuItem("undo", label: "Undo", shortcut: "mod+z")), .item(MenuItem("cut", label: "Cut", shortcut: "mod+x")),
        .submenu(MenuSubmenu("find", label: "Find", [.item(MenuItem("find-next", label: "Find Next")), .item(MenuItem("find-all", label: "Find All"))])),
      ]),
      MenubarMenu("view", label: "View", [
        .checkbox(MenuCheckbox("sidebar", label: "Sidebar", checked: Control(initial: true))), .item(MenuItem("zoom", label: "Zoom In")),
      ]),
      MenubarMenu("help", label: "Help", [.item(MenuItem("guide", label: "Guide")), .item(MenuItem("about", label: "About"))]),
    ]) {
      $0.label = "Main menu"
      $0.onAction = { key, _ in events.log.append(key) }
    })

    fruit = select.make(id: "fruit", host: host, options: SelectOptions([
      .item(ListItem("apple", label: "Apple")), .item(ListItem("banana", label: "Banana")),
      .item(ListItem("cherry", label: "Cherry", isDisabled: true)), .separator, .item(ListItem("plum", label: "Plum")),
    ], value: Control(initial: ["banana"])) { $0.label = "Fruit"; $0.popup = leaves })
    cities = select.make(id: "cities", host: host, options: SelectOptions([
      .group(ListGroup("europe", label: "Europe", items: ["Berlin", "Paris", "Rome"].map { ListItem($0) })),
      .group(ListGroup("asia", label: "Asia", items: ["Osaka", "Tokyo"].map { ListItem($0) })),
    ]) {
      $0.label = "Cities"
      $0.placeholder = "Choose cities"
      $0.isMultiple = true
      $0.selectAllLabel = "Select all"
    })
    size = select.make(id: "size", host: host, options: SelectOptions(
      [ListEntry](labels: ["Small", "Medium", "Large"]), value: Control(initial: ["Medium"])) { $0.label = "Size" })

    languages = combobox.make(id: "languages", host: host, options: ComboboxOptions(
      [ListEntry](labels: ["Go", "Metal", "Rust", "Swift", "TypeScript", "Zig"]), value: Control(initial: ["Swift"])) {
        $0.label = "Languages"
        $0.placeholder = "Add…"
        $0.isMultiple = true
        $0.autoHighlight = .typing
      })

    palette = command.make(id: "palette", host: host, options: CommandOptions([
      .group(CommandGroup("actions", label: "Actions", items: [
        CommandItem("reload", label: "Reload", shortcut: "mod+r"),
        CommandItem("theme", label: "Change Theme", keywords: ["color"], page: [
          .item(CommandItem("light", label: "Light")), .item(CommandItem("dark", label: "Dark")),
        ]),
      ])),
      .separator,
      .group(CommandGroup("places", label: "Go to", items: [
        CommandItem("home", label: "Home"), CommandItem("settings", label: "Settings", shortcut: "mod+,"),
        CommandItem("trash-bin", label: "Trash", isDisabled: true),
      ])),
    ]) {
      $0.label = "Commands"
      $0.placeholder = "Search commands"
      $0.shortcuts = registry
      $0.onAction = { key, _ in events.log.append(key) }
    })

    order = dialog.make(id: "order", host: host, options: .init())
    note = input.make(id: "note", host: host, options: .init(Control(initial: "", onCommit: { value, _ in events.log.append("note \(value)") })) {
      $0.label = "Note"
      $0.placeholder = "Note"
    })

    // What's made becomes an option, and is chosen.
    var options = languages.options
    options.onCreate = { [weak languages] name in
      guard let languages else { return }
      var options = languages.options
      options.items.append(.item(ListItem(name)))
      languages.setOptions(options)
      languages.api.setValue(languages.api.value + [name])
    }
    languages.setOptions(options)
  }

  // MARK: What can be open

  enum Shown: String, CaseIterable { case menu, context, menubar, select, search, combobox, dialog }

  func show(_ shown: Shown) {
    switch shown {
    case .menu:
      actions.api.open()
      actions.api.openSubmenu("share")
      actions.api.openSubmenu("more")
    case .context:
      context.api.open(payload: "Photo", anchor: .point(CGPoint(x: 120, y: 166)))
      context.api.openSubmenu("tags")
    case .menubar:
      bar.api.openMenu("edit")
      bar.api.openSubmenu("find")
    case .select: fruit.api.open()
    case .search:
      cities.api.setValue(["Berlin", "Rome"])
      cities.api.open()
      cities.api.setText("r")
    case .combobox:
      ui.runtime.focus(PartRef("languages", "input"))
      languages.api.setValue(["Swift", "TypeScript"])
      languages.api.setText("o")
    case .dialog:
      order.api.open()
      size.api.open()
    }
  }

  // MARK: The page

  func render(_ draw: Draw) {
    draw.string("Menu", x: 24, y: 68, muted: true)
    ui.part(actions.part(\.trigger, "", .init()), frame: CGRect(24, 80, 110, 28)) { draw.button($0, "Actions") }

    draw.string("Context menu", x: 24, y: 130, muted: true)
    for (index, name) in ["Photo", "Movie"].enumerated() {
      ui.part(context.part(\.area, name, .init(payload: name)), frame: CGRect(24, 142 + CGFloat(index) * 40, 200, 36)) { look in
        draw.well(look.frame)
        draw.string("\(name), or right-click", x: 34, y: look.frame.midY, muted: true)
        ui.part(draw.area.part(\.button, "preview-\(name)", .init(label: "Preview \(name)") { [events] in events.log.append("preview \(name)") }),
                frame: CGRect(188, look.frame.minY + 6, 30, 24)) { draw.box($0, "▸", inset: 10) }
      }
    }
    ui.part(order.part(\.trigger, "", .init()), frame: CGRect(24, 240, 150, 28)) { draw.button($0, "Choose a size") }
    draw.string("Last: \(log.last ?? "nothing")", x: 24, y: 500, muted: true)

    draw.string("Menubar", x: 250, y: 68, muted: true)
    ui.part(bar.part(\.root), frame: CGRect(250, 80, 192, 28)) { _ in
      for (index, menu) in bar.options.menus.enumerated() {
        ui.part(bar.part(\.trigger, menu.key), frame: CGRect(250 + CGFloat(index) * 64, 80, 60, 28)) {
          draw.box($0, menu.label, on: bar.api.openMenu == menu.key)
        }
      }
    }
    renderSelect(draw, fruit, "Fruit", y: 142)
    renderSelect(draw, cities, "Cities", y: 200)
    renderLanguages(draw)
    renderPalette(draw)
  }

  private func renderSelect(_ draw: Draw, _ select: SelectInstance, _ title: String, y: CGFloat) {
    draw.text(select.part(\.label), title, at: CGPoint(x: 250, y: y - 12), width: 100, muted: true)
    renderTrigger(draw, select, frame: CGRect(250, y, 200, 28))
  }
  private func renderTrigger(_ draw: Draw, _ select: SelectInstance, frame: CGRect) {
    ui.part(select.part(\.trigger, "", .init()), frame: frame) { look in
      draw.box(look, "")
      draw.string(select.api.text, x: frame.minX + 10, y: frame.midY, muted: select.api.showsPlaceholder || look.isDisabled, width: frame.width - 34)
      draw.string("⌄", x: frame.maxX - 20, y: frame.midY - 3, muted: true)
    }
  }

  private func renderLanguages(_ draw: Draw) {
    let api = languages.api, left: CGFloat = 250, right: CGFloat = 450, line: CGFloat = 28
    // Chips fill lines, and the editor gets what's left of the last one.
    var x = left + 4, y: CGFloat = 258
    let chips = api.value.map { key -> (String, CGRect) in
      let width = draw.width(api.valueLabel(key)) + 30
      if x + width > right { (x, y) = (left + 4, y + line) }
      defer { x += width + 4 }
      return (key, CGRect(x, y + 3, width, line - 6))
    }
    if right - x < 90 { (x, y) = (left + 4, y + line) }
    let box = CGRect(left, 258, right - left, y + line - 258)
    ui.part(languages.part(\.root), frame: CGRect(left, 236, right - left, box.maxY - 236)) { _ in
      draw.text(languages.part(\.label), "Languages", at: CGPoint(x: left, y: 246), width: 100, muted: true)
      ui.part(languages.part(\.chips), frame: box) { _ in
        draw.well(box)
        for (key, frame) in chips {
          ui.part(languages.part(\.chip, key), frame: frame) { look in
            draw.fill(frame, draw.colors.border, radius: 5)
            draw.string(api.valueLabel(key), x: frame.minX + 7, y: frame.midY)
            draw.ring(frame, look.showsFocus, radius: 7)
            ui.part(languages.part(\.chipRemove, key), frame: CGRect(frame.maxX - 20, frame.minY + 2, 18, 18)) {
              draw.string("x", x: $0.frame.minX + 5, y: $0.frame.midY - 1, muted: !$0.isHovered, size: 12)
            }
          }
        }
        ui.textEditor(languages.part(\.input), frame: CGRect(x, y, right - x - 24, line), text: api.text) { api.setText($0) }
      }
      ui.part(languages.part(\.trigger), frame: CGRect(right - 24, y + 2, 22, line - 4)) {
        draw.string("⌄", x: $0.frame.minX + 5, y: $0.frame.midY - 3, muted: !$0.isHovered)
      }
    }
  }

  private func renderPalette(_ draw: Draw) {
    let api = palette.api
    ui.part(palette.part(\.root), frame: CGRect(476, 56, 208, 300)) { _ in
      draw.string(api.page?.label ?? "Command", x: 480, y: 68, muted: true)
      ui.textEditor(palette.part(\.input), frame: CGRect(480, 80, 200, 30), text: api.text) { api.setText($0) }
      ui.part(palette.part(\.list), frame: CGRect(480, 116, 200, draw.height(of: api))) { look in
        draw.well(look.frame)
        let lines = Lines(in: look.frame)
        draw.options(palette, lines) { key, row in
          ui.part(palette.part(\.shortcut, key), frame: CGRect(row.maxX - 50, row.minY, 42, row.height)) {
            draw.string(api.shortcut(of: key) ?? "", x: $0.frame.maxX, y: row.midY, muted: true, isTrailing: true)
          }
        }
      }
    }
  }

  // MARK: What opens

  func renderPopups(_ draw: Draw, _ viewport: CGSize) {
    var draw = draw
    draw.layer = .glassChrome
    draw.dialog(order, viewport, title: "Your order", description: "Pick a size, and add a note.") { frame in
      renderTrigger(draw, size, frame: CGRect(frame.minX + 20, frame.minY + 72, 120, 28))
      let field = CGRect(frame.minX + 152, frame.minY + 71, 128, 30)
      ui.part(note.part(\.root), frame: field) { _ in
        ui.textEditor(note.part(\.control), frame: field, text: note.api.value, trailingInsetPt: 24, layer: draw.layer) { [note] in note.api.setText($0) }
        ui.part(note.part(\.clear), frame: CGRect(field.maxX - 24, field.minY + 5, 20, 20)) { draw.string("x", x: $0.frame.minX + 7, y: $0.frame.midY - 1, size: 12) }
      }
      ui.part(order.part(\.close, "", .init()), frame: CGRect(frame.maxX - 104, frame.maxY - 44, 84, 28)) { draw.button($0, "Done") }
    }

    draw.layer = .promotedCard
    draw.menus(actions)
    draw.menus(context)
    draw.menus(bar)
    for select in [fruit, size] { renderList(draw, select) }
    renderSearch(draw)
    if let place = languages.api.position(for: CGSize(width: 200, height: draw.height(of: languages.api))) {
      ui.part(languages.part(\.content), frame: place.frame, z: 200) { look in
        draw.panel(look.frame)
        let lines = Lines(in: look.frame)
        draw.options(languages, lines) { check(draw, languages.part(\.indicator, $0), $1) }
      }
    }
  }

  /// A list alone: its popup is the list box.
  private func renderList(_ draw: Draw, _ select: SelectInstance) {
    guard let anchor = select.api.popup.anchorFrame,
          let place = select.api.position(for: CGSize(width: anchor.width, height: draw.height(of: select.api))) else { return }
    draw.ctx.withOpacity(select.state.popup.phase == .leaving ? 0.5 : 1) {
      ui.part(select.part(\.content), frame: place.frame, z: 200) { look in
        draw.panel(look.frame)
        let lines = Lines(in: look.frame)
        draw.options(select, lines) { check(draw, select.part(\.indicator, $0), $1) }
      }
    }
  }

  /// With a search field above the list, that's a part of its own.
  private func renderSearch(_ draw: Draw) {
    let list = draw.height(of: cities.api)
    guard let place = cities.api.position(for: CGSize(width: 200, height: list + 38)) else { return }
    ui.part(cities.part(\.content), frame: place.frame, z: 200) { look in
      draw.panel(look.frame)
      let field = CGRect(look.frame.minX + 6, look.frame.minY + 6, look.frame.width - 12, 30)
      ui.textEditor(cities.part(\.input), frame: field, text: cities.api.query, layer: draw.layer) { [cities] in cities.api.setText($0) }
      ui.part(cities.part(\.list), frame: CGRect(look.frame.minX, look.frame.minY + 38, look.frame.width, list)) { look in
        let lines = Lines(in: look.frame)
        draw.options(cities, lines) { check(draw, cities.part(\.indicator, $0), $1) }
      }
    }
  }

  private func check(_ draw: Draw, _ part: AnyPart, _ row: CGRect) {
    ui.part(part, frame: CGRect(row.minX + 6, row.minY, 14, row.height)) { draw.string("✓", x: $0.frame.minX, y: row.midY) }
  }
}
