import AppKit
import ZeroKitCore
import ZeroKitComponents
import ZeroKitMac
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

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
    expect("a hidden part is drawn and isn't exposed", isDrawn(PartRef("sync", "thumb")) && element("sync/thumb") == nil)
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
      "volume/thumb", "price/thumb:0", "price/thumb:1", "quantity/control", "name/control", "pages/tab:controls",
      "plain", "details/trigger", "sync/root", "toppings/parent",
    ])
    equal("focus shown by VoiceOver is the same", focusedID(), focused)
  }

  /// The work this process has done: the instructions its CPU has run, which the same code runs as many of on a slow
  /// or a busy Mac. Where the CPU doesn't count them, the time it has spent running, which waiting for a turn isn't in.
  private func work() -> Double {
    var usage = rusage_info_v4()
    let found = withUnsafeMutablePointer(to: &usage) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    if found == 0, usage.ri_instructions > 0 { return Double(usage.ri_instructions) }
    return Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID))
  }

  /// A part costs the same however many are beside it. If it stops doing so nothing breaks, it's only slow.
  /// This compares growth in work and not time, so a slow or busy Mac passes: linear is 4, and
  /// copying the siblings for every part made it 11.
  func checkGrowth() {
    about("growth")
    let context = RenderContext(atlas: canvas.compositor.atlas)
    func frame(of count: Int) -> () -> Double {
      let ui = ZeroKitRenderer()
      let buttons = (0..<count).map { button.make(id: "b\($0)", host: ui.runtime, options: ButtonOptions(.run { _ in })) }
      return { [self] in
        context.beginFrame(viewportPt: GalleryPage.size, scale: 1, isLightMode: true, time: 0)
        let start = work()
        ui.begin(context)
        for button in buttons { ui.part(button.part(\.root), frame: CGRect(x: 0, y: 0, width: 10, height: 10)) }
        ui.end()
        return work() - start
      }
    }
    // The least of several, which leaves out what the process's other threads did meanwhile.
    let few = frame(of: 1000), many = frame(of: 4000)
    var best = (few: Double.infinity, many: Double.infinity)
    for _ in 0..<8 { best = (min(best.few, few()), min(best.many, many())) }
    let growth = best.many / best.few
    expect("4 times the parts take under 8 times the work", growth < 8, "\(growth) times")
  }

  /// What an element of the kit may cost, set against the same part and shapes drawn by hand, in work and not time, so
  /// a slow or busy Mac passes. It's there to catch a convenience that quietly copies or allocates.
  ///
  /// The limit is the build's own. A debug build reads about 3.8 for an element and 3.1 for a button, and a release
  /// build about 4.4 and 5.3: optimising shrinks drawing by hand more than it shrinks the kit.
  func checkCost() {
    about("cost")
    let context = RenderContext(atlas: canvas.compositor.atlas), count = 400
    let style = Style {
      $0.padding(x: 12, y: 0)
      $0.height = 26
      $0.radius = .round
      $0.fill = .elevated
      $0.border = .border
      $0.hover { $0.fill = .subtle }
      $0.pressed { $0.scale = 0.96 }
      $0.on { $0.fill = .accentSoft }
    }
    func time(_ ui: ZeroKitRenderer, _ body: () -> Void) -> Double {
      context.beginFrame(viewportPt: GalleryPage.size, scale: 1, isLightMode: true, time: 0)
      let start = work()
      ui.begin(context)
      body()
      ui.end()
      return work() - start
    }
    let kit = Kit(), bare = ZeroKitRenderer(), frame = CGRect(x: 0, y: 0, width: 66, height: 26), text = TextStyle(.medium, 13)
    let buttons = (0..<count).map { button.make(id: "b\($0)", host: bare.runtime, options: ButtonOptions(.run { _ in }) { $0.label = "Button" }) }
    var best = (hand: Double.infinity, element: Double.infinity, button: Double.infinity)
    for _ in 0..<12 {
      best.hand = min(best.hand, time(bare) {
        for button in buttons {
          bare.part(button.part(\.root), frame: frame) { _ in
            let colors = context.palette
            context.addRect(frame, radiusPt: 13, fill: colors.surfaceElevated, border: colors.border, borderWidthPt: 1)
            Surface.label(context, "Button", text, x: frame.minX + 12, in: frame, color: colors.textPrimary)
          }
        }
      })
      best.element = min(best.element, time(kit.ui) {
        kit.render(context) {
          for i in 0..<count {
            kit.draw(kit.row(style, kit.keeper.button("e\(i)", label: "Button") {}.part(\.root)) { kit.label("Button") }, in: frame)
          }
        }
      })
      best.button = min(best.button, time(kit.ui) {
        kit.render(context) { for i in 0..<count { kit.draw(kit.button("k\(i)", "Button") {}, in: frame) } }
      })
    }
    #if DEBUG
    let limit = 4.4
    #else
    let limit = 5.5
    #endif
    for (name, cost) in [("a styled element", best.element / best.hand), ("a kit button", best.button / best.hand)] {
      expect("\(name) costs under \(limit) times what it does by hand", cost < limit, "\(cost) times")
    }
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
