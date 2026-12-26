import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI

/// One of ZeroKit's ready-made controls, working, and the kit's values it's made of.
@MainActor
struct Primitive {
  /// What's in the controls.
  final class Demo {
    var name = "", notes = "", query = "", plan = "team", city = "", code = ""
    var segment: String? = "week", tab: String? = "details", choice: String? = "team"
    var isTicked = true, isOn = true, isPopoverOpen = false, isDialogOpen = false
    var amount = 40.0
    var tags = TokenText(tags: ["Design", "Metal", "Swift"])
  }

  let id: String, name: String, heading: String, about: String
  /// Its picture in the grid.
  let symbol: String
  /// What writes it, and the primitive under that.
  let madeOf: String
  var sizes: [Token] = []
  var texts: [TextToken] = []
  var states: [StateStyle] = []
  let make: @MainActor (Kit, Demo) -> KitBox

  private typealias T = KitTokens
  private static let row = Style("row") { $0.gap = 8 }
  private static let plans = [Segment("free", "Free"), Segment("team", "Team"), Segment("company", "Company")]
  private static let field = [T.fieldHeight, T.fieldPadding, T.fieldRadius], panel = [T.panelRadius, T.panelRow, T.popupOffset]

  static let all: [Primitive] = [
    Primitive(id: "button", name: "Button", heading: "Actions", about: "Runs an action, or waits for one.", symbol: "button.horizontal", madeOf: "kit.button",
              texts: [T.text], states: [T.States.button, T.States.primary, T.States.quiet]) { kit, _ in
      kit.row(row) {
        kit.button("pg/save", "Save", variant: .primary) { kit.toast("Saved") }
        kit.button("pg/cancel", "Cancel") { kit.toast("Cancelled") }
        kit.button("pg/skip", "Skip", variant: .quiet) { kit.toast("Skipped") }
        kit.button("pg/delete", "Delete", variant: .danger) { kit.toast("Deleted") }
      }
    },
    Primitive(id: "menu", name: "Menu", heading: "Actions", about: "Actions behind a button.", symbol: "filemenu.and.selection", madeOf: "kit.menu", sizes: panel, texts: [T.text], states: [T.States.row]) { kit, _ in
      kit.menu("pg/menu", "Actions", items: [ZeroKitUI.MenuItem("copy", label: "Copy link"), ZeroKitUI.MenuItem("move", label: "Move to…"), ZeroKitUI.MenuItem("delete", label: "Delete", isDestructive: true)]) {
        kit.toast("Picked \($0)")
      }
    },
    Primitive(id: "textField", name: "Text field", heading: "Text", about: "One line of text, with its name over it.", symbol: "character.cursor.ibeam", madeOf: "kit.textField", sizes: field,
              texts: [T.text, T.small], states: [T.States.field]) { kit, demo in
      kit.textField("pg/name", Control(demo, \.name), label: "Name", placeholder: "Ada Lovelace", width: 260)
    },
    Primitive(id: "textArea", name: "Text area", heading: "Text", about: "Text over several lines.", symbol: "text.alignleft", madeOf: "kit.textField(lines:)", sizes: [T.fieldPadding, T.fieldRadius],
              texts: [T.text, T.small], states: [T.States.field]) { kit, demo in
      kit.textField("pg/notes", Control(demo, \.notes), label: "Notes", placeholder: "Anything to add?", lines: 4, width: 320)
    },
    Primitive(id: "search", name: "Search field", heading: "Text", about: "Finds things as it's typed in.", symbol: "magnifyingglass", madeOf: "kit.textField(isSearch:)", sizes: [T.fieldHeight, T.fieldPadding],
              texts: [T.text], states: [T.States.field]) { kit, demo in
      kit.textField("pg/search", Control(demo, \.query), label: "Search", placeholder: "Search", isSearch: true, width: 240, showsLabel: false)
    },
    Primitive(id: "tagInput", name: "Tag input", heading: "Text", about: "A list of tags, typed.", symbol: "tag", madeOf: "kit.tagInput", sizes: [T.fieldPadding, T.fieldRadius],
              texts: [T.text, T.small], states: [T.States.field]) { kit, demo in
      kit.tagInput("pg/tags", Control(demo, \.tags), label: "Topics", placeholder: "Add a topic", help: "Press Return or type a comma to add one.", width: 320)
    },
    Primitive(id: "otpInput", name: "One-time code", heading: "Text", about: "A code of a few digits, typed or pasted.", symbol: "number", madeOf: "kit.otpInput", sizes: [T.fieldRadius],
              texts: [T.small], states: [T.States.field]) { kit, demo in
      kit.otpInput("pg/code", Control(demo, \.code), label: "Code", groups: [3, 3], help: "Type or paste the six digits.")
    },
    Primitive(id: "select", name: "Select", heading: "Choices", about: "One of a list, picked from a menu.", symbol: "chevron.up.chevron.down", madeOf: "kit.select", sizes: field + panel, texts: [T.text, T.small],
              states: [T.States.field, T.States.row]) { kit, demo in
      kit.select("pg/plan", Control(demo, \.plan), plans.map { SelectOption($0.key, $0.title) }, label: "Plan", width: 200)
    },
    Primitive(id: "combobox", name: "Combobox", heading: "Choices", about: "Typing narrows the list.", symbol: "text.magnifyingglass", madeOf: "kit.combobox", sizes: field + panel, texts: [T.text, T.small],
              states: [T.States.field, T.States.row]) { kit, demo in
      kit.combobox("pg/city", Control(demo, \.city), ["Amsterdam", "Berlin", "Copenhagen", "Lisbon", "London", "Madrid", "Oslo", "Paris"].map { SelectOption($0) }, label: "City",
                   placeholder: "Find a city", width: 220)
    },
    Primitive(id: "checkbox", name: "Checkbox", heading: "Choices", about: "Ticks one thing.", symbol: "checkmark.square", madeOf: "kit.checkbox", sizes: [T.checkbox, T.checkboxRadius, T.labelGap], texts: [T.text],
              states: [T.States.box]) { kit, demo in
      kit.checkbox("pg/tick", "Send me the receipt", isOn: Control(demo, \.isTicked))
    },
    Primitive(id: "radioGroup", name: "Radio group", heading: "Choices", about: "One of a few, all in view.", symbol: "circle.inset.filled", madeOf: "kit.radioGroup", sizes: [T.checkbox, T.optionHeight, T.labelGap],
              texts: [T.text], states: [T.States.box]) { kit, demo in
      kit.radioGroup("pg/radio", plans, value: Control(demo, \.choice), label: "Plan")
    },
    Primitive(id: "switch", name: "Switch", heading: "Choices", about: "Turns a setting on or off.", symbol: "switch.2", madeOf: "kit.switchControl", sizes: [T.switchWidth, T.switchHeight],
              states: [T.States.box]) { kit, demo in
      kit.switchControl("pg/switch", isOn: Control(demo, \.isOn), label: "Sync")
    },
    Primitive(id: "segmented", name: "Segmented control", heading: "Choices", about: "One of a few, in a row.", symbol: "rectangle.split.3x1", madeOf: "kit.segmented", texts: [T.text], states: [T.States.segment]) { kit, demo in
      kit.segmented("pg/segment", [Segment("day", "Day"), Segment("week", "Week"), Segment("month", "Month")], value: Control(demo, \.segment), label: "Range")
    },
    Primitive(id: "slider", name: "Slider", heading: "Choices", about: "Picks a number by dragging.", symbol: "slider.horizontal.below.rectangle", madeOf: "kit.slider", sizes: [T.sliderHandle, T.sliderTrack], states: [T.States.box]) { kit, demo in
      kit.slider("pg/slider", value: Control(demo, \.amount), label: "Amount", width: 240)
    },
    Primitive(id: "tabs", name: "Tabs", heading: "Layout", about: "Switches between panels.", symbol: "menubar.rectangle", madeOf: "kit.tabs", sizes: [T.labelGap], texts: [T.text], states: [T.States.segment]) { kit, demo in
      kit.tabs("pg/tabs", [Segment("details", "Details"), Segment("activity", "Activity")], value: Control(demo, \.tab), label: "Invoice") {
        kit.label($0 == "details" ? "What the invoice is for." : "What has happened to it.", ink: .secondary)
      }
    },
    Primitive(id: "badge", name: "Badge", heading: "Layout", about: "Labels a status or a count.", symbol: "capsule", madeOf: "kit.badge", texts: [T.small]) { kit, _ in
      kit.row(row) {
        kit.badge("pg/badge/draft", "Draft")
        kit.badge("pg/badge/sent", "Sent", tone: .accent)
        kit.badge("pg/badge/paid", "Paid", tone: .success)
        kit.badge("pg/badge/due", "Due", tone: .warning)
        kit.badge("pg/badge/overdue", "Overdue", tone: .danger)
      }
    },
    Primitive(id: "popover", name: "Popover", heading: "Popups", about: "Something to change beside its button.", symbol: "bubble.middle.bottom", madeOf: "kit.popover",
              sizes: [T.panelRadius, T.popoverPadding, T.popupOffset], texts: [T.text], states: [T.States.button]) { kit, demo in
      kit.popover("pg/popover", "Share", isOpen: Control(demo, \.isPopoverOpen)) {
        kit.column(Style { $0.gap = 8; $0.align = .start }) {
          kit.label("Anyone with the link can see it.", ink: .secondary)
          kit.button("pg/popover/copy", "Copy link") { demo.isPopoverOpen = false; kit.toast("Copied") }
        }
      }
    },
    Primitive(id: "tooltip", name: "Tooltip", heading: "Popups", about: "Names a control, or adds a hint.", symbol: "text.bubble", madeOf: "kit.tooltip", sizes: [T.tooltipWidth, T.popupOffset], texts: [T.small],
              states: [T.States.quiet]) { kit, _ in
      kit.tooltip("pg/tooltip", "A longer hint wraps where it reads best, and never gets wider than this.")
    },
    Primitive(id: "dialog", name: "Dialog", heading: "Popups", about: "Asks before something that matters.", symbol: "macwindow", madeOf: "kit.dialog", sizes: [T.dialogWidth, T.dialogPadding, T.dialogRadius],
              texts: [T.title, T.text]) { kit, demo in
      kit.dialog("pg/dialog", isOpen: Control(demo, \.isDialogOpen), title: "Delete invoice 1042?", message: "It can't be undone.",
                 actions: [.cancel, .danger("Delete") { kit.toast("Deleted") }])
      return kit.button("pg/dialog/open", "Delete…") { demo.isDialogOpen = true }
    },
    Primitive(id: "toast", name: "Toast", heading: "Popups", about: "Says that something happened.", symbol: "bell", madeOf: "kit.toast", texts: [T.text]) { kit, _ in
      kit.button("pg/toast", "Show one") { kit.toast("Invoice sent", description: "Maya will have it in a minute.") }
    },
  ]
}
