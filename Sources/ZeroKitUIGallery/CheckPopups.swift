import AppKit
import ZeroKitCore
import ZeroKitMac
import ZeroKitUI

/// The popups: opened and closed every way there is, alone, over each other and under a toast.
extension CheckRun {
  func checkPopups() throws {
    try open("popups")
    try checkDialog()
    try checkPopupsInDialog()
    try checkAlert()
    try checkPopover()
    try checkTooltip()
    try checkHoverCard()
    try checkToasts()
    try checkWindow()
    try checkRest()
  }

  /// The parts right under the canvas, as VoiceOver finds them.
  private var exposed: [String] { (canvas.accessibilityChildren() as? [ZeroKitAXElement] ?? []).map(\.regionID) }
  private func voiceEscape(_ id: String) throws -> Bool {
    defer { try? frames() }
    return element(id)?.accessibilityPerformCancel() ?? false
  }
  private func open(_ popup: some PopupApi) throws {
    popup.open()
    try frames()
  }

  private func checkDialog() throws {
    let page = page.popups
    about("dialog")
    equal("its trigger is exported", says("dialog/trigger"), "AXButton \"Open dialog\" = none")
    try click("dialog/trigger")
    trees["dialog"] = (canvas.accessibilityChildren() as? [ZeroKitAXElement] ?? []).map(describe)
    equal("a click opens it, on its first control", focused, "rename/trigger")
    equal("only it is exposed", exposed, ["dialog/content"])
    equal("named by its title", element("dialog/content")?.accessibilityLabel(), "A modal dialog")
    equal("and described", element("dialog/content")?.accessibilityHelp(), "The page waits until it's closed.")
    expect("it's modal", element("dialog/content")?.isAccessibilityModal() == true)
    let diagnosis = canvas.lastScene!.diagnoseClick(at: center("filters/trigger"), intendedTargetID: "filters/trigger")
    equal("diagnoseClick sees it cover the page", diagnosis.interceptedBy, "dialog/backdrop")
    var order: [String] = []
    for _ in 0..<3 {
      try press(.tab)
      order.append(focused ?? "none")
    }
    equal("Tab stays inside and wraps", order, ["area/button:notify-dialog", "dialog/close", "rename/trigger"])
    try press(.tab, .shift)
    equal("backward too", focused, "dialog/close")
    let screen = window.convertPoint(toScreen: canvas.convert(center("dialog/close"), to: nil))
    equal("accessibility hit testing finds the button", (canvas.accessibilityHitTest(screen) as? ZeroKitAXElement)?.regionID, "dialog/close")
    try press(.escape)
    equal("Escape closes it", page.dialog.api.isOpen, false)
    equal("focus returns to its trigger, in the canvas too", [focused, canvas.focusedElementID], ["dialog/trigger", "dialog/trigger"])
    expect("the page is exposed again", element("plain") != nil && element("dialog/content") == nil)

    try press(.space)
    equal("Space opens it, on the same control", focused, "rename/trigger")
    let presses = self.page.controls.plainPresses
    try click("plain")
    equal("a press outside closes it", page.dialog.api.isOpen, false)
    equal("and reaches nothing under it", self.page.controls.plainPresses, presses)
    equal("focus returns", focused, "dialog/trigger")

    expect("VoiceOver opens it", try voicePress("dialog/trigger") && page.dialog.api.isOpen)
    equal("and is moved into it", focusedID(), "rename/trigger")
    expect("its own Escape closes it", try voiceEscape("dialog/close") && !page.dialog.api.isOpen)
    equal("and it goes back", focusedID(), "dialog/trigger")
    try open(page.dialog.api)
    expect("VoiceOver presses Done", try voicePress("dialog/close") && !page.dialog.api.isOpen)
    equal("focus returns to where it was", focused, "dialog/trigger")
  }

  private func checkPopupsInDialog() throws {
    let page = page.popups
    about("popups over a dialog")
    try click("dialog/trigger")
    try click("rename/trigger")
    equal("a popover opens from inside it, and takes focus", focused, "rename/close")
    equal("both are exposed, and nothing under them", exposed, ["dialog/content", "rename/content"])
    try click(CGPoint(x: frame("rename/content").minX + 6, y: frame("rename/content").midY))
    expect("a press in it keeps both", page.rename.api.isOpen && page.dialog.api.isOpen)
    try press(.escape)
    expect("Escape closes only the popover", !page.rename.api.isOpen && page.dialog.api.isOpen)
    equal("focus returns to its trigger", focused, "rename/trigger")
    try press(.enter)
    expect("Return opens it again", page.rename.api.isOpen)
    try click(CGPoint(x: frame("dialog/content").maxX - 8, y: frame("dialog/content").minY + 8))
    expect("a press in the dialog closes only the popover", !page.rename.api.isOpen && page.dialog.api.isOpen)

    spoken = []
    try click("area/button:notify-dialog")
    let toast = page.toaster.toasts.first?.id ?? "none"
    try frames(0.2)
    equal("a toast over it is announced", spoken, ["File moved. It's in Archive now"])
    equal("and exposed beside it", exposed, ["dialog/content", "toasts/region"])
    try click("toasts/action:\(toast)")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    try frames(0.2)
    equal("its action runs", page.presses, ["undo"])
    expect("it closes, and the dialog doesn't", page.toaster.toasts.isEmpty && page.dialog.api.isOpen)
    expect("leaving nothing exposed", exposed == ["dialog/content"], exposed)
    try press(.escape)
    try press(.escape)
    expect("Escape still closes the dialog", !page.dialog.api.isOpen)
  }

  private func checkAlert() throws {
    let page = page.popups
    about("alert dialog")
    try click("alert/trigger")
    equal("it starts on what does no harm", focused, "alert/close:cancel")
    equal("exported", says("alert/content"), "AXGroup/AXApplicationAlertDialog \"Delete the file?\" = none")
    try click("plain")
    expect("a press outside doesn't close it", page.alert.api.isOpen)
    try press(.escape)
    expect("Escape does", !page.alert.api.isOpen)
    try press(.space)
    try click("alert/close:delete")
    equal("a button's action is pending", page.alert.state.pending, "delete")
    equal("and neither can be pressed", ["cancel", "delete"].map { element("alert/close:\($0)")?.isAccessibilityEnabled() }, [false, false])
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    try frames()
    expect("once it's done the dialog closes", page.isFileDeleted && !page.alert.api.isOpen)
    equal("focus returns", focused, "alert/trigger")
  }

  private func checkPopover() throws {
    let page = page.popups
    about("popover")
    try click("filters/trigger")
    equal("a click opens it, on its first control", focused, "filters/close")
    let trigger = frame("filters/trigger"), content = frame("filters/content")
    equal("beneath its trigger, centered", [content.midX, content.minY], [trigger.midX, trigger.maxY + 8])
    equal("the arrow between them", [frame("filters/arrow").midX, frame("filters/arrow").maxY], [trigger.midX, content.minY])
    equal("exported", says("filters/content"), "AXGroup/AXApplicationDialog \"Filters\" = none")
    equal("its trigger is expanded, and linked to it", element("filters/trigger")?.isAccessibilityExpanded(), true)
    equal("so linked", (element("filters/trigger")?.accessibilityLinkedUIElements() as? [ZeroKitAXElement])?.map(\.regionID), ["filters/content"])
    expect("the page stays exposed", element("plain") != nil)
    page.shift = 40
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 1)
    equal("it moves in the same frame as its trigger", frame("filters/content").midX, frame("filters/trigger").midX)
    page.shift = 0
    try frames()

    try press(.tab)
    equal("Tab goes on to what follows its trigger", focused, "tip/trigger:bold")
    expect("which closes it", !page.filters.api.isOpen)
    equal("it stays while it leaves", page.filters.state.phase, .leaving)
    try frames(0.2)
    equal("and is gone after", page.filters.state.phase, .hidden)
    try press(.tab, .shift)
    try press(.enter)
    try press(.tab, .shift)
    equal("Shift-Tab goes back to its trigger", focused, "filters/trigger")
    expect("which keeps it", page.filters.api.isOpen)
    try press(.tab)
    equal("Tab goes in again", focused, "filters/close")
    try press(.escape)
    equal("Escape closes it, and focus returns", focused, "filters/trigger")
    try frames(0.2)

    let presses = self.page.controls.plainPresses
    try click("filters/trigger")
    try click("filters/trigger")
    expect("its trigger closes it", !page.filters.api.isOpen)
    try click("filters/trigger")
    try click("plain")
    expect("so does a press outside", !page.filters.api.isOpen)
    equal("which reaches what's there", self.page.controls.plainPresses, presses + 1)
    // The runtime only knows its own parts have no focus, and gives it back to the trigger.
    known("and focus stays with that", canvas.focusedElementID == "plain")
    expect("VoiceOver opens it", try voicePress("filters/trigger") && page.filters.api.isOpen)
    expect("and closes it", try voicePress("filters/close") && !page.filters.api.isOpen)
    try frames(0.2)
  }

  private func checkTooltip() throws {
    let page = page.popups
    let away = CGPoint(x: 500, y: 400)
    about("tooltip")
    equal("it names a trigger without a label", element("tip/trigger:bold")?.accessibilityLabel(), "Bold")
    equal("and describes one that has one", element("tip/trigger:italic")?.accessibilityHelp(), "Slants the text")
    try move(center("tip/trigger:bold"))
    try frames(0.5)
    expect("resting the pointer opens nothing at first", !page.tip.api.isOpen)
    try frames(0.15)
    equal("then it opens", page.tip.api.text, "Bold")
    expect("above its trigger", page.tip.api.isOpen && frame("tip/content").maxY < frame("tip/trigger:bold").minY)
    try move(center("tip/trigger:italic"))
    equal("the next opens at once while one is warm", page.tip.state.trigger, "italic")
    expect("which its state says", page.tip.api.isOpen)
    try move(away)
    expect("leaving closes it", !page.tip.api.isOpen)
    try frames(0.1)
    try move(center("tip/trigger:bold"))
    expect("a moment later it's still warm", page.tip.api.isOpen && page.tip.state.isInstant)
    try move(away)
    try frames(0.6)
    try move(center("tip/trigger:bold"))
    expect("and then no longer", !page.tip.api.isOpen)
    try frames(0.7)
    try press(.escape)
    expect("Escape closes it under the pointer", !page.tip.api.isOpen)
    try move(away)
    try frames(0.6)
    try move(center("tip/trigger:bold"))
    try frames(0.7)
    try click("tip/trigger:bold")
    expect("a press closes it, and presses", !page.tip.api.isOpen && page.presses.last == "bold")
    try move(away)
    try frames(0.6)
    try click("plain")
    try press(.tab)
    element("filters/trigger")?.setAccessibilityFocused(true)
    try press(.tab)
    equal("keyboard focus opens it", [focused, page.tip.api.isOpen ? page.tip.state.trigger : nil], ["tip/trigger:bold", "bold"])
    try press(.tab)
    equal("and takes it along", page.tip.api.isOpen ? page.tip.state.trigger : nil, "italic")
    try press(.escape)
    equal("Escape closes it, and focus stays", [focused, "\(page.tip.api.isOpen)"], ["tip/trigger:italic", "false"])
  }

  private func checkHoverCard() throws {
    let page = page.popups
    let away = CGPoint(x: 600, y: 480)
    about("hover card")
    equal("its trigger is a link", says("card/trigger"), "AXLink \"@ada\" = none")
    try move(center("card/trigger"))
    try frames(0.5)
    expect("it waits", !page.card.api.isOpen)
    try frames(0.2)
    expect("then opens", page.card.api.isOpen)
    try move(CGPoint(x: frame("card/trigger").midX, y: frame("card/trigger").maxY + 4))
    try frames(0.5)
    expect("it stays while the pointer crosses the gap", page.card.api.isOpen)
    try move(center("card/content"))
    try frames(0.5)
    expect("and while it's on the card", page.card.api.isOpen)
    try move(away)
    try frames(0.2)
    expect("leaving closes it, not at once", page.card.api.isOpen)
    try frames(0.2)
    expect("but soon", !page.card.api.isOpen)
    element("tip/trigger:italic")?.setAccessibilityFocused(true)
    try press(.tab)
    try frames(0.7)
    expect("keyboard focus opens it", page.card.api.isOpen)
    // Upstream, content that hover opens never takes focus by itself.
    known("focus stays on the link", focused == "card/trigger")
    try press(.escape)
    expect("Escape closes it", !page.card.api.isOpen)
  }

  private func checkToasts() throws {
    let page = page.popups
    let away = CGPoint(x: 20, y: 480)
    about("toasts")
    spoken = []
    expect("without any there's no region", element("toasts/region") == nil)
    try click("area/button:notify")
    try click("area/button:fail")
    let shown = page.toaster.toasts.map(\.id)
    try frames(0.2)
    equal("those shown together are announced, errors first", spoken, ["Upload failed. The file is too large", "File moved. It's in Archive now"])
    equal("the region is exported", says("toasts/region"), "AXGroup/AXLandmarkRegion \"Notifications\" = none")
    equal("with the newest first", (element("toasts/region")?.accessibilityChildren() as? [ZeroKitAXElement])?.map(\.regionID), shown.map { "toasts/toast:\($0)" })
    equal("each named and described", [element("toasts/toast:\(shown[0])")?.accessibilityLabel(), element("toasts/toast:\(shown[0])")?.accessibilityHelp()],
          ["Upload failed", "The file is too large"])
    try move(center("toasts/region"))
    let left = page.toasts.api.remaining(shown[0])
    try frames(6)
    equal("time stands still while the pointer is on them", page.toasts.api.remaining(shown[0]), left)
    try move(away)
    try frames(5)
    expect("and then runs out", page.toaster.toasts.isEmpty && page.toasts.state.items.isEmpty)

    try click("area/button:notify")
    try click("area/button:notify")
    let pair = page.toaster.toasts.map(\.id)
    try press(97, "\u{F709}")
    equal("F6 goes to the newest", focused, "toasts/toast:\(pair[0])")
    try press(.escape)
    equal("Escape closes it, on to the next", [page.toaster.toasts.first?.id, focused], [pair[1], "toasts/toast:\(pair[1])"])
    try press(97, "\u{F709}")
    equal("F6 goes back", focused, "area/button:notify")
    try frames(0.2)
    expect("VoiceOver dismisses", try voicePress("toasts/close:\(pair[1])") && page.toaster.toasts.isEmpty)
    try frames(0.2)

    try click("area/button:notify")
    let last = page.toaster.toasts[0].id, from = CGPoint(x: frame("toasts/toast:\(last)").minX + 40, y: frame("toasts/toast:\(last)").midY)
    try drag(from, by: [CGVector(dx: 6, dy: 0), CGVector(dx: 30, dy: 0)]) {
      equal("a toast follows a drag", frame("toasts/toast:\(last)").minX, from.x - 40 + 30)
    }
    try frames(0.3)
    let isBack = page.toaster.toasts.isEmpty || frame("toasts/toast:\(last)").minX == from.x - 40
    expect("a short slow one lets it back or throws it", isBack)
    if !page.toaster.toasts.isEmpty { try drag(from, by: [CGVector(dx: 40, dy: 0), CGVector(dx: 160, dy: 0)]) }
    try frames(0.3)
    expect("a long one dismisses it", page.toaster.toasts.isEmpty && page.toasts.state.items.isEmpty)
  }

  private func checkWindow() throws {
    let page = page.popups
    about("window")
    func window(isKey: Bool) throws {
      NotificationCenter.default.post(name: isKey ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification, object: self.window)
      try frames()
    }
    try click("area/button:notify")
    try click("filters/trigger")
    try move(center("tip/trigger:bold"))
    try frames(0.7)
    expect("a tooltip and a popover are open", page.tip.api.isOpen && page.filters.api.isOpen)
    try window(isKey: false)
    expect("losing the window closes the tooltip, not the popover", !page.tip.api.isOpen && page.filters.api.isOpen)
    let toast = page.toaster.toasts[0].id, left = page.toasts.api.remaining(toast)
    try frames(6)
    equal("toasts wait", page.toasts.api.remaining(toast), left)
    try window(isKey: true)
    try move(CGPoint(x: 20, y: 480))
    try frames(6)
    expect("and go once it's back", page.toaster.toasts.isEmpty)
    try press(.escape)
    try frames(0.2)
  }

  /// Nothing open leaves no timer or frame callback behind, and the canvas stops.
  private func checkRest() throws {
    let page = page.popups
    about("at rest")
    try frames(1)
    let open = [page.dialog.api.isOpen, page.alert.api.isOpen, page.filters.api.isOpen, page.rename.api.isOpen, page.tip.api.isOpen, page.card.api.isOpen]
    expect("everything is closed", !open.contains(true) && page.toasts.state.items.isEmpty, open)
    equal("no layer is left", runtime.layers.layers.map(\.content.description), [])
    equal("nor a timer", runtime.nextTimer, nil)
    expect("nor a frame callback", !runtime.needsFrames)
    canvas.renderNowSynchronously(settleIdle: true)
    let rendered = canvas.renderedFrameCount
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
    expect("the canvas renders nothing more", canvas.isIdleSuspended && canvas.renderedFrameCount == rendered,
           "\(canvas.renderedFrameCount - rendered) frames")
  }
}
