import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

// Drawing for any menu and any list of options, whichever primitive they're of: what they hold comes
// from the api, in order, and each entry is a line.

/// The slots every menu has.
@MainActor protocol MenuPartSlots {
  associatedtype Api: MenuTreeApi
  typealias MenuSlot = Slot<MenuState, Api, Void>
  var content: MenuSlot { get }
  var item: MenuSlot { get }
  var indicator: MenuSlot { get }
  var shortcut: MenuSlot { get }
  var group: MenuSlot { get }
  var groupLabel: MenuSlot { get }
  var separator: MenuSlot { get }
}
extension MenuSlots: MenuPartSlots {}
extension ContextMenuSlots: MenuPartSlots {}
extension MenubarSlots: MenuPartSlots {}

/// The slots every list of options has.
@MainActor protocol OptionSlots {
  associatedtype State: Equatable
  associatedtype Api: PickerApi
  typealias OptionSlot = Slot<State, Api, Void>
  var item: OptionSlot { get }
  var group: OptionSlot { get }
  var groupLabel: OptionSlot { get }
  var separator: OptionSlot { get }
  var empty: OptionSlot { get }
}
extension SelectSlots: OptionSlots {}
extension ComboboxSlots: OptionSlots {}
extension CommandSlots: OptionSlots {}

/// Hands out the lines of a list from the top.
final class Lines {
  static let row: CGFloat = 23, heading: CGFloat = 21, rule: CGFloat = 9
  /// Above the first line and under the last.
  static let inset: CGFloat = 6
  let x, width: CGFloat
  private(set) var y: CGFloat
  init(in frame: CGRect) { (x, y, width) = (frame.minX + Self.inset, frame.minY + Self.inset, frame.width - 2 * Self.inset) }
  func next(_ height: CGFloat) -> CGRect {
    defer { y += height }
    return CGRect(x, y, width, height)
  }

  static func height(_ entries: [MenuEntry]) -> CGFloat {
    entries.reduce(0) { height, entry in
      let line: CGFloat = switch entry {
      case .item, .checkbox, .submenu: row
      case .radioGroup(let group): (group.label == nil ? 0 : heading) + CGFloat(group.items.count) * row
      case .group(let group): (group.label == nil ? 0 : heading) + self.height(group.entries)
      case .separator: rule
      }
      return height + line
    }
  }
  static func height(_ entries: [ListEntry]) -> CGFloat {
    entries.reduce(0) { height, entry in
      let line: CGFloat = switch entry {
      case .item: row
      case .group(let group): (group.label == nil ? 0 : heading) + CGFloat(group.items.count) * row
      case .separator: rule
      }
      return height + line
    }
  }
}

extension Draw {
  // MARK: Menus

  /// Every menu that's open or leaving, each above the one it opened from.
  func menus<Options, Slots: MenuPartSlots>(_ menu: PrimitiveInstance<Options, MenuState, Slots.Api, Slots>, width: CGFloat = 180) {
    for key in menu.api.mounted {
      let entries = menu.api.entries(in: key)
      let size = CGSize(width: width, height: Lines.height(entries) + 2 * Lines.inset)
      guard let place = menu.api.position(of: key, for: size, inset: Lines.inset) else { continue }
      ctx.withOpacity(menu.state.menu(key)?.phase == .leaving ? 0.5 : 1) {
        ui.part(menu.part(\.content, key), frame: place.frame, z: 200) { look in
          panel(look.frame)
          let lines = Lines(in: look.frame)
          self.entries(entries, of: menu, name: key, lines)
        }
      }
    }
  }

  private func entries<Options, Slots: MenuPartSlots>(
    _ entries: [MenuEntry], of menu: PrimitiveInstance<Options, MenuState, Slots.Api, Slots>, name: String, _ lines: Lines
  ) {
    for (index, entry) in entries.enumerated() {
      switch entry {
      case .item(let item): row(item.key, item.label, of: menu, lines, shortcut: item.shortcut, isDestructive: item.isDestructive)
      case .checkbox(let box): row(box.key, box.label, of: menu, lines, mark: "✓")
      case .submenu(let submenu): row(submenu.key, submenu.label, of: menu, lines, detail: "›")
      case .separator: separator(menu.part(\.separator, "\(name)-\(index)"), lines)
      case .radioGroup(let group):
        section(menu.part(\.group, group.key), menu.part(\.groupLabel, group.key), group.label, Lines.height([entry]), lines) {
          for item in group.items { row(group.itemKey(item.key), item.label, of: menu, lines, mark: "•") }
        }
      case .group(let group):
        section(menu.part(\.group, group.key), menu.part(\.groupLabel, group.key), group.label, Lines.height([entry]), lines) {
          self.entries(group.entries, of: menu, name: group.key, lines)
        }
      }
    }
  }

  private func row<Options, Slots: MenuPartSlots>(
    _ key: String, _ label: String, of menu: PrimitiveInstance<Options, MenuState, Slots.Api, Slots>, _ lines: Lines,
    mark: String? = nil, detail: String? = nil, shortcut: String? = nil, isDestructive: Bool = false
  ) {
    ui.part(menu.part(\.item, key), frame: lines.next(Lines.row)) { look in
      let frame = look.frame, hasFailed = menu.api.failure(key) != nil
      if menu.api.isHighlighted(key) { fill(frame, colors.accentSoft, radius: 5) }
      if let mark {
        ui.part(menu.part(\.indicator, key), frame: CGRect(frame.minX + 6, frame.minY, 14, frame.height)) {
          string(mark, x: $0.frame.minX, y: frame.midY)
        }
      }
      string(label, x: frame.minX + 22, y: frame.midY, muted: look.isDisabled, color: isDestructive ? colors.danger : nil)
      if let state = menu.api.isPending(key) ? "…" : hasFailed ? "failed" : detail {
        string(state, x: frame.maxX - 8, y: frame.midY, muted: !hasFailed, color: hasFailed ? colors.danger : nil, isTrailing: true)
      } else if let shortcut {
        ui.part(menu.part(\.shortcut, key), frame: CGRect(frame.maxX - 60, frame.minY, 52, frame.height)) {
          string(formatShortcut(shortcut), x: $0.frame.maxX, y: frame.midY, muted: true, isTrailing: true)
        }
      }
    }
  }

  // MARK: Options

  /// A picker's options, with those it adds around the data.
  func options<Options, Slots: OptionSlots>(
    _ picker: PrimitiveInstance<Options, Slots.State, Slots.Api, Slots>, _ lines: Lines,
    detail: (_ key: String, _ row: CGRect) -> Void
  ) {
    let keys = picker.api.listbox.visibleKeys
    func option(_ key: String) {
      ui.part(picker.part(\.item, key), frame: lines.next(Lines.row)) { look in
        if picker.api.isHighlighted(key) { fill(look.frame, colors.accentSoft, radius: 5) }
        var x = look.frame.minX + 22
        for segment in picker.api.segments(for: key) {
          let font: FontRole = segment.isMatch ? .bold : .regular
          string(segment.text, x: x, y: look.frame.midY, muted: look.isDisabled, font: font)
          x += width(segment.text, font: font)
        }
        detail(key, look.frame)
      }
    }
    if keys.contains(PickerKey.selectAll) { option(PickerKey.selectAll) }
    for (index, entry) in picker.api.entries.enumerated() {
      switch entry {
      case .item(let item): option(item.key)
      case .separator: separator(picker.part(\.separator, "\(index)"), lines)
      case .group(let group):
        section(picker.part(\.group, group.key), picker.part(\.groupLabel, group.key), group.label, Lines.height([entry]), lines) {
          for item in group.items { option(item.key) }
        }
      }
    }
    if keys.contains(PickerKey.create) { option(PickerKey.create) }
    if picker.part(\.empty).isPresent {
      ui.part(picker.part(\.empty), frame: lines.next(Lines.row)) { text("No results", $0.ref.description, at: CGPoint(x: $0.frame.minX + 22, y: $0.frame.midY), width: 120, muted: true) }
    }
  }
  /// How much room `options` takes.
  func height(of picker: some PickerApi) -> CGFloat {
    let added = picker.listbox.visibleKeys.count { $0 == PickerKey.selectAll || $0 == PickerKey.create }
    return Lines.height(picker.entries) + CGFloat(added + (picker.isEmpty ? 1 : 0)) * Lines.row + 2 * Lines.inset
  }

  // MARK: Both

  private func separator(_ part: AnyPart, _ lines: Lines) {
    ui.part(part, frame: lines.next(Lines.rule)) { fill(CGRect($0.frame.minX + 4, $0.frame.midY, $0.frame.width - 8, 1), colors.border) }
  }
  private func section(_ group: AnyPart, _ heading: AnyPart, _ label: String?, _ height: CGFloat, _ lines: Lines, _ rows: () -> Void) {
    ui.part(group, frame: CGRect(lines.x, lines.y, lines.width, height)) { _ in
      if let label {
        ui.part(heading, frame: lines.next(Lines.heading)) { string(label, x: $0.frame.minX + 8, y: $0.frame.midY, muted: true, size: 11) }
      }
      rows()
    }
  }
}
