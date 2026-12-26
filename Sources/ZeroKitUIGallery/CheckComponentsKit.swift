import AppKit
import CoreGraphics
import ZeroKitCore
import ZeroKitMac
import ZeroKitUI

/// The ready-made components, through the kit: every one by pointer, keys and VoiceOver.
extension CheckRun {
  func checkKitComponents() throws {
    let page = page.components
    let model = page.model
    try open("components")

    about("kit button")
    try click("c-save/root")
    equal("a button runs its newest action", model.saves, 1)
    try click("c-load/root")
    try wait(until: { model.loads == 1 })
    equal("an async button finishes", model.loads, 1)
    try click("c-delete/root")
    equal("a disabled button ignores a click", model.last, "nothing")
    try click("c-quiet/root")
    equal("a quiet button runs", model.last, "quiet")

    about("kit checkbox and switch")
    try click("c-sub/root")
    equal("a checkbox toggles", model.subscribe, true)
    try click("c-sync/root")
    equal("a switch toggles", model.sync, false)
    try click("c-align/item:right")
    equal("a segmented control chooses", model.align, "right")

    about("kit slider")
    try drag(center("c-volume/thumb"), by: [CGVector(dx: 40, dy: 0)])
    expect("dragging the thumb moves the value", model.volume > 40, model.volume)

    about("kit text field")
    try click("c-email/input/control")
    try type("a")
    equal("typing reaches the model", model.email, "a")
    try type("@b")
    equal("and the error clears", model.email, "a@b")
    equal("the field is named", element("c-email/input/control")?.accessibilityLabel(), "Email")
    equal("and read with its help, which is only drawn", element("c-email/input/control")?.accessibilityHelp(), "We only use this for receipts.")
    try click("c-search/input/control")
    try type("row")
    equal("a search field takes text", model.search, "row")

    about("kit select")
    try click("c-period/trigger")
    try click("c-period/item:month")
    equal("choosing an option sets the model", model.period, "month")

    about("kit menu")
    try click("c-menu/trigger")
    try click("c-menu/item:open")
    equal("a menu item runs", model.last, "open")

    about("kit popover")
    try click("c-filters/trigger")
    expect("the popover opens", element("c-filters/content") != nil)
    try frames(0.3)
    try click("c-pop-hidden/root")
    equal("a control inside it works", model.showHidden, true)
    try click("c-filters/trigger")
    try frames(0.2)
    expect("and closes", element("c-filters/content") == nil)

    about("kit tooltip")
    try move(center("c-tip/trigger"))
    try frames(0.6)
    expect("hovering shows the tip", element("c-tip/content") != nil)
    try move(CGPoint(x: 24, y: 24))
    try frames(0.4)

    about("kit dialog")
    try click("c-open-dialog/root")
    equal("the dialog opens, named by the title drawn in it", element("c-dialog/content")?.accessibilityLabel(), "Delete invoice?")
    try click("c-dialog/close:action-1")
    try wait(until: { model.dialogPresses == 1 && !model.dialogOpen })
    equal("its danger action runs and closes it", model.dialogPresses, 1)
    try frames(0.3)
    expect("and leaves the tree", element("c-dialog/content") == nil)

    about("kit confirm")
    try click("c-confirm/root")
    try wait(until: { all().contains { $0.regionID.hasPrefix("confirm-") && $0.accessibilityLabel() == "Delete" } })
    expect("the confirmation opens", all().contains { $0.regionID.hasPrefix("confirm-") && $0.accessibilityLabel() == "Delete" })
    if let confirm = all().first(where: { $0.regionID.hasPrefix("confirm-") && $0.accessibilityLabel() == "Delete" }) {
      try click(center(confirm.regionID))
    }
    try wait(until: { model.last == "confirmed" })
    try frames(0.3)
    expect("confirming closes the dialog", !all().contains { $0.regionID.hasPrefix("confirm-") && $0.accessibilityLabel() == "Delete" })
    equal("confirming answers true", model.last, "confirmed")

    about("kit toast")
    try click("c-toast/root")
    try frames(0.2)
    expect("the toast shows", element("kit/toasts/region") != nil)
    page.kit.toaster.dismissAll()
    try frames(0.2)

    about("kit scroll area")
    expect("the scroll area has content", element("c-scroll/viewport") != nil)
  }
}
