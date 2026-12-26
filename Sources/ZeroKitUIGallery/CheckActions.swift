import AppKit
import ZeroKitCore
import ZeroKitUI

/// The five action controls: a button that runs and waits, a checkbox, a toggle, a stepper and a
/// pagination, by pointer, keys and VoiceOver.
extension CheckRun {
  func checkActions() throws {
    let page = page.actions
    try open("actions")

    about("button")
    equal("a button is named by its content", says("save/root"), "AXButton \"Save\" = none")
    try click("save/root")
    equal("a click runs its action", page.saves, 1)
    try press(.space)
    equal("Space runs it too", page.saves, 2)
    expect("VoiceOver presses it", try voicePress("save/root") && page.saves == 3)
    try click("delete/root")
    equal("a disabled button ignores a click", page.deletes, 0)
    expect("and VoiceOver", try !voicePress("delete/root") && page.deletes == 0)
    equal("it's exported as disabled", element("delete/root")?.isAccessibilityEnabled(), false)
    equal("and keeps focus so it can say why", focused, "delete/root")
    try click("load/root")
    equal("a waiting button shows pending", page.load.state.isPending, true)
    equal("and is busy to VoiceOver", extras("load/root"), ["Status busy"])
    equal("and disabled while it waits", element("load/root")?.isAccessibilityEnabled(), false)
    try click("load/root")
    equal("a second press while pending is ignored", page.loads, 0)
    try wait(until: { !page.load.state.isPending })
    equal("when it finishes, it ran once", page.loads, 1)
    equal("and is enabled again", element("load/root")?.isAccessibilityEnabled(), true)

    about("checkbox")
    equal("a checkbox is named by its label", says("subscribe/root"), "AXCheckBox \"Subscribe\" = 0")
    try click("subscribe/root")
    equal("a click checks it", page.subscribe.state.checked, .on)
    equal("its value follows", value("subscribe/root"), "1")
    try press(.space)
    equal("Space unchecks it", page.subscribe.state.checked, .off)
    expect("VoiceOver checks it", try voicePress("subscribe/root") && page.subscribe.state.checked == .on)
    try click("lockedBox/root")
    equal("a disabled one ignores a click", page.lockedBox.state.checked, .on)
    expect("and VoiceOver", try !voicePress("lockedBox/root") && page.lockedBox.state.checked == .on)
    equal("it's exported as disabled", element("lockedBox/root")?.isAccessibilityEnabled(), false)

    about("toggle")
    equal("a toggle is a pressed button", says("bold/root"), "AXCheckBox/AXToggle \"Bold\" = 0")
    try click("bold/root")
    equal("a click presses it", page.bold.state.pressed, .on)
    equal("its value follows", value("bold/root"), "1")
    try press(.space)
    equal("Space unpresses it", page.bold.state.pressed, .off)
    try press(.enter)
    equal("Return presses it", page.bold.state.pressed, .on)
    expect("VoiceOver toggles it", try voicePress("bold/root") && page.bold.state.pressed == .off)

    about("stepper")
    equal("the stepper is named", element("checkout/root")?.accessibilityLabel(), "Checkout")
    equal("its list is horizontal", element("checkout/list")?.accessibilityOrientation(), .horizontal)
    equal("a trigger is named by its title", says("checkout/trigger:account"), "AXButton \"Account\" = none")
    equal("the current one is selected", element("checkout/trigger:account")?.isAccessibilitySelected(), true)
    equal("the current panel is named by its step", element("checkout/panel:account")?.accessibilityLabel(), "Account")
    equal("the previous button is disabled at the start", element("checkout/previous")?.isAccessibilityEnabled(), false)
    try click("checkout/trigger:review")
    equal("a step out of reach ignores a click", page.checkout.api.value, "account")
    try click("checkout/next")
    equal("Next goes forward", page.checkout.api.value, "details")
    equal("and its panel shows", element("checkout/panel:details")?.accessibilityLabel(), "Details")
    equal("the previous button is enabled now", element("checkout/previous")?.isAccessibilityEnabled(), true)
    try click("checkout/trigger:review")
    equal("a reachable step is chosen", page.checkout.api.value, "review")
    equal("at the end Next is disabled", element("checkout/next")?.isAccessibilityEnabled(), false)
    try press(.left)
    equal("arrows move focus", focused, "checkout/trigger:details")
    try press(.space)
    equal("and Space selects the focused step", page.checkout.api.value, "details")
    try click("checkout/previous")
    equal("Previous goes back", page.checkout.api.value, "account")
    expect("VoiceOver chooses a step", try voicePress("checkout/trigger:details") && page.checkout.api.value == "details")

    about("pagination")
    equal("the pagination is a named navigation", says("pagination/root"), "AXGroup/AXLandmarkNavigation \"Pages\" = none")
    equal("a page is named", says("pagination/page:5"), "AXButton \"Page 5\" = none")
    equal("the current page is selected", element("pagination/page:5")?.isAccessibilitySelected(), true)
    try click("pagination/page:6")
    equal("a click turns to that page", page.pager.api.page, 6)
    try click("pagination/step:next")
    equal("Next turns one page", page.pager.api.page, 7)
    try click("pagination/step:last")
    equal("Last goes to the end", page.pager.api.page, 10)
    equal("Next is disabled at the end", element("pagination/step:next")?.isAccessibilityEnabled(), false)
    try click("pagination/step:next")
    equal("and ignores a click", page.pager.api.page, 10)
    try click("pagination/step:first")
    equal("First goes to the start", page.pager.api.page, 1)
    equal("Previous is disabled at the start", element("pagination/step:previous")?.isAccessibilityEnabled(), false)
    expect("VoiceOver turns to a page", try voicePress("pagination/page:3") && page.pager.api.page == 3)

    try checkScrollArea()
  }

  private func checkScrollArea() throws {
    let scrolling = page.actions.scrolling, rows = scrolling.rows, log = scrolling.log
    about("scroll area")
    equal("the viewport is a named region", element("rows/viewport")?.accessibilityLabel(), "Releases")
    equal("content in view is as far as it starts", rows.state.offset, .zero)
    try wheel(3, at: center("rows/viewport"))
    try frames(0.5)
    expect("the wheel scrolls it", rows.state.offset.y > 0, rows.state.offset)
    try press(.tab)
    let before = rows.state.offset.y
    for _ in 0..<12 { try press(.tab) }
    let row = frame(focused ?? ""), box = frame("rows/viewport")
    expect("Tab brings what it reaches into view", rows.state.offset.y > before && box.contains(CGPoint(x: row.midX, y: row.midY)), "\(focused ?? "none") \(row) \(box)")
    try press(.down)
    let arrowed = rows.state.offset.y
    try press(.up)
    expect("arrows scroll from inside", rows.state.offset.y < arrowed, rows.state.offset)
    try press(.right)
    expect("sideways too", rows.state.offset.x > 0, rows.state.offset)
    try press(.left)
    let across = center("rows/viewport")
    try move(across)
    swipe(across, dx: 40, dy: 0)
    try frames(0.3)
    expect("a sideways swipe reaches it", rows.state.offset.x > 0, rows.state.offset)

    runtime.reveal(PartRef("area", "button", "row-18"))
    try frames()
    expect("what's asked to be revealed comes into view, as for VoiceOver",
           frame("rows/viewport").contains(center("area/button:row-18")), rows.state.offset)

    try move(center("rows/viewport"))
    try frames(0.3)
    let thumb = frame("rows/thumb:vertical")
    let start = rows.state.offset.y
    try drag(CGPoint(x: thumb.midX, y: thumb.midY), by: [CGVector(dx: 0, dy: -12)])
    expect("dragging the thumb scrolls", rows.state.offset.y < start, "\(start) \(rows.state.offset.y) \(thumb)")
    let dragged = rows.state.offset.y
    var escaped: CGFloat = -1
    let held = frame("rows/thumb:vertical")
    try drag(CGPoint(x: held.midX, y: held.midY), by: [CGVector(dx: 0, dy: 20)], during: { [unowned self] in
      try? press(.escape)
      escaped = rows.state.offset.y
    })
    equal("Escape puts it back", escaped, dragged)
    let track = frame("rows/scrollbar:vertical")
    try click(CGPoint(x: track.midX, y: track.maxY - 2))
    expect("a press below the thumb pages down", rows.state.offset.y > dragged, rows.state.offset)

    equal("a log starts at its end", log.state.offset.y, log.state.maxOffset(.vertical))
    let end = log.state.maxOffset(.vertical)
    try click("area/button:append")
    expect("and follows as it grows", log.state.maxOffset(.vertical) > end && log.state.offset.y == log.state.maxOffset(.vertical),
           "\(log.state.offset.y) of \(log.state.maxOffset(.vertical)), which was \(end)")
    try wheel(-3, at: center("log/viewport"))
    try frames(0.5)
    expect("scrolling up lets go", !log.state.isSticking && !log.state.isAtEnd, log.state.offset)
    let read = log.state.offset.y, length = log.state.maxOffset(.vertical)
    try click("area/button:append")
    expect("so what's read stays put as it grows", log.state.maxOffset(.vertical) > length && log.state.offset.y == read,
           "\(log.state.offset.y), which was \(read), of \(log.state.maxOffset(.vertical)), which was \(length)")
    expect("which offers the way back", element("log/scrollToEnd") != nil)
    try click("log/scrollToEnd")
    try frames(1)
    expect("and it takes it", log.state.isAtEnd && log.state.isSticking, log.state.offset)
  }
}
