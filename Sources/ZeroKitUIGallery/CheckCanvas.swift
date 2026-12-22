import AppKit
import ZeroKitCore
import ZeroKitMac
import ZeroKitUI

/// The adapter and the canvas together, whatever the component.
extension CheckRun {
  func checkCanvas() throws {
    let page = page.controls
    about("projection")
    recordTree("controls")
    equal("the page's own region is exposed once", all().filter { $0.regionID == "plain" }.count, 1)
    equal("a button is named by its content", element("details/trigger")?.accessibilityLabel(), "Show details")
    expect("a button's text isn't repeated inside it", element("details/trigger")?.accessibilityChildren()?.isEmpty == true)
    expect("a part with no role or label is transparent",
           element("volumeField/root") == nil && element("volume/thumb")?.accessibilityParent() as? ZeroKitAXElement === element("volume/root"))

    about("pointer")
    let trigger = element("details/trigger")
    try click("details/trigger")
    equal("a click opens the panel, once", page.details.state.isOpen, true)
    equal("a click focuses the canvas and runtime alike", canvas.focusedElementID, focused)
    equal("a click shows no focus ring", runtime.showsFocus, false)
    equal("expanded follows", element("details/trigger")?.isAccessibilityExpanded(), true)
    expect("an element keeps its identity across frames", trigger != nil && element("details/trigger") === trigger)
    equal("it links to what's in the panel, which is nothing by itself",
          (trigger?.accessibilityLinkedUIElements() as? [ZeroKitAXElement])?.map(\.regionID), ["sync/root", "locked/root"])
    expect("a hidden part isn't exposed", element("sync/thumb") == nil)
    try click("plain")
    equal("a page's own region is clicked once", page.plainPresses, 1)
    equal("and takes focus from the parts", runtime.focused, nil)
    equal("in the canvas too", canvas.focusedElementID, "plain")

    about("keys")
    try press(.tab)
    equal("Tab goes from the page's region to the next part", focused, "details/trigger")
    equal("and shows a focus ring", runtime.showsFocus, true)
    try press(.space)
    equal("Space presses once", page.details.state.isOpen, false)
    try press(.enter)
    equal("Return presses once", page.details.state.isOpen, true)
    try press(.enter, .shift)
    equal("Shift-Return doesn't press", page.details.state.isOpen, true)
    try press(.tab, .shift)
    equal("Shift-Tab goes back to the page's region", canvas.focusedElementID, "plain")
    equal("and leaves the parts", runtime.focused, nil)
    try press(.space)
    equal("Space on the page's region still works", page.plainPresses, 2)
    var order: [String] = []
    for _ in 0..<16 {
      try press(.tab)
      order.append(canvas.focusedElementID ?? "")
      if order.last != "plain", order.last != focused { expect("focus agrees after Tab \(order.count)", false, "\(order.last!), \(focused ?? "none")") }
    }
    equal("Tab visits every control in order and wraps", order, [
      "details/trigger", "sync/root", "toppings/parent", "toppings/item:olives", "toppings/item:basil", "stars/radio:3",
      "volume/thumb", "price/thumb:0", "price/thumb:1", "quantity/control", "name/control", "pages/tab:controls", "dialog/trigger",
      "plain", "details/trigger", "sync/root",
    ])
    equal("focus shown by VoiceOver is the same", focusedID(), focused)
  }

  func checkModal() throws {
    about("modal layer")
    try open("controls")
    try click("dialog/trigger")
    trees["modal"] = (canvas.accessibilityChildren() as? [ZeroKitAXElement] ?? []).map(describe)
    equal("the dialog takes focus as it binds", focused, "dialog/panel")
    equal("only the dialog is exposed", (canvas.accessibilityChildren() as? [ZeroKitAXElement])?.map(\.regionID), ["dialog/panel"])
    equal("it's named by its title", element("dialog/panel")?.accessibilityLabel(), "A modal dialog")
    expect("it's modal", element("dialog/panel")?.isAccessibilityModal() == true)
    let diagnosis = canvas.lastScene!.diagnoseClick(at: center("dialog/panel"), intendedTargetID: "volume/control")
    equal("diagnoseClick sees it cover the page", diagnosis.interceptedBy, "dialog/panel")
    let presses = page.controls.plainPresses
    try click("plain")
    equal("a click outside reaches nothing under it", page.controls.plainPresses, presses)
    try press(.tab)
    equal("Tab stays inside", focused, "dialog/close")
    try press(.tab)
    equal("and wraps there", focused, "dialog/close")
    let screen = window.convertPoint(toScreen: canvas.convert(center("dialog/close"), to: nil))
    equal("accessibility hit testing finds the button", (canvas.accessibilityHitTest(screen) as? ZeroKitAXElement)?.regionID, "dialog/close")
    try press(.escape)
    equal("Escape closes it", page.dialog.state.open, false)
    equal("focus returns to what opened it", canvas.focusedElementID, "dialog/trigger")
    expect("the page is exposed again", element("plain") != nil)
  }

  /// A pending timer wakes the canvas when it's due, and nothing renders until then.
  func checkIdle() throws {
    about("idle")
    try frames(1)
    canvas.settleIdleIfInactive()
    var isDue = false
    let stop = runtime.after(0.3) { isDue = true }
    canvas.renderNowSynchronously(settleIdle: true)
    let rendered = canvas.renderedFrameCount
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
    expect("the canvas sleeps while a timer is pending", canvas.isIdleSuspended && canvas.renderedFrameCount == rendered)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
    expect("and is woken when it's due", !canvas.isIdleSuspended && !isDue)
    pass(0.45)
    expect("the next step runs it", isDue)
    stop()
  }
}
