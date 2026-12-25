import AppKit
import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitMac
import ZeroKitStyle
import ZeroKitUI

/// Tabs, radio group, toggle and badges through the kit.
extension CheckRun {
  func checkKitLater() throws {
    let page = page.more
    let model = page.model
    try open("more")

    about("kit tabs")
    expect("the panel starts on the first tab", element("m-tabs/panel:overview") != nil)
    try click("m-tabs/tab:details")
    equal("a tab selects", model.tab, "details")
    expect("its panel shows", element("m-tabs/panel:details") != nil)
    expect("and the old one leaves", element("m-tabs/panel:overview") == nil)
    try press(.right)
    equal("arrows move the selection", model.tab, "activity")

    about("kit radio group")
    try click("m-size/item:large")
    equal("a radio chooses", model.size, "large")
    try press(.left)
    equal("arrows move it", model.size, "medium")

    about("kit toggle")
    try click("m-bold/root")
    equal("a toggle presses", model.bold, true)
    try press(.space)
    equal("and Space presses it again", model.bold, false)

    about("kit badge")
    equal("a badge reads its text", value("m-badge-draft/root"), "Draft")
    equal("and another too", value("m-badge-paid/root"), "Paid")

    try checkNewestValues(model)
    try checkNestedPopups(model)
    try checkOwn(model)
  }

  /// What an app makes itself from the kit's pieces works as the kit's own do.
  private func checkOwn(_ model: MoreComponentsPage.Model) throws {
    about("your own on the kit")
    try click("m-star/root")
    equal("a control of your own is pressed", model.isStarred, true)
    try checkStyle()
    try checkTree()
    try click("m-day/trigger")
    try frames(0.4)
    try click("m-day.calendar/day:2026-10-20")
    try frames(0.4)
    equal("a popup of your own chooses", model.days.map(\.description), ["2026-10-20"])
    expect("and closes", element("m-day/content") == nil)

    try move(CGPoint(x: 4, y: 4))
    try frames(0.6)
    let themed = frame("m-side/root"), plain = frame("m-day/trigger")
    let glass = try (pixels(in: themed), pixels(in: plain))
    model.isGlass = false
    try frames()
    let flat = try (pixels(in: themed), pixels(in: plain))
    model.isGlass = true
    expect("a theme for one part changes it", difference(glass.0, flat.0) > 2)
    expect("and nothing beside it", difference(glass.1, flat.1) == 0, difference(glass.1, flat.1))
  }

  /// What an inspector goes by: it would show the wrong element, or change one and see nothing.
  private func checkTree() throws {
    about("element tree")
    let kit = page.more.kit, tree = ElementTree(), library = StyleLibrary.shared, star = frame("m-star/root")
    try move(CGPoint(x: 4, y: 4))
    try frames(0.6)
    let before = try pixels(in: star)
    kit.tree = tree
    defer { kit.tree = nil }
    try frames()
    let path = tree.path(at: CGPoint(x: star.midX, y: star.midY))
    guard let node = path.first(where: { $0.id == "m-star/root" }), case .style(let style)? = node.look else {
      return expect("finds what's under a point", false, path.map(\.id))
    }
    equal("says where it is", node.frame, star)
    equal("and the name of its style", style.name, "MoreComponentsPage.star")
    expect("and has its words in it", node.children.contains { if case .text = $0.kind { true } else { false } }, node.children.map(\.kind))
    expect("drawing the same", try difference(before, pixels(in: star)) == 0)

    library.set(.paint(.danger), .fill, of: style)
    try frames(0.2)
    expect("a changed style shows in the next frame", try difference(before, pixels(in: star)) > 2)
    library.reset(style)
    try frames(0.2)
    expect("and goes back", try difference(before, pixels(in: star)) == 0)

    try click("m-nest/trigger")
    try frames(0.6)
    let menu = frame("m-nest-menu/trigger")
    equal("what floats lies over the page", tree.path(at: CGPoint(x: menu.midX, y: menu.midY)).map(\.id).suffix(2).last, "m-nest-menu/trigger")
    expect("in the popover it's in", tree.path(to: "m-nest-menu/trigger").contains { $0.kind == .control("Popover") })
    try press(.escape)
    try frames(0.6)
  }

  /// A style that's never applied, or never reaches what's in it, fails without a word. Looked at at a spot of its fill
  /// and over its words, as each state comes.
  private func checkStyle() throws {
    func look(_ x: CGFloat) throws -> (fill: [UInt8], words: [UInt8]) {
      try move(CGPoint(x: x, y: x == 4 ? 4 : frame("m-star/root").midY))
      try frames(0.6)
      let star = frame("m-star/root")
      return try (pixels(in: CGRect(x: star.minX + 2, y: star.midY - 5, width: 7, height: 10)),
                  pixels(in: CGRect(x: star.midX, y: star.minY + 4, width: star.width / 2 - 8, height: star.height - 8)))
    }
    let over = frame("m-star/root").midX
    let on = try look(4)
    try click("m-star/root")
    let hovered = try look(over), off = try look(4)
    expect("being on changes its fill", difference(on.fill, off.fill) > 8)
    expect("and the words in it", difference(on.words, off.words) > 30)
    expect("hover changes its fill", difference(hovered.fill, off.fill) > 1)
    expect("and the words in it", difference(hovered.words, off.words) > 10)
  }

  /// A control is asked for afresh each frame, so what it was told first must never be what it does.
  private func checkNewestValues(_ model: MoreComponentsPage.Model) throws {
    about("kit newest values")
    equal("a checkbox given a plain value starts with it", value("m-plain/root"), "0")
    model.plain = true
    try frames()
    equal("and follows it when the owner changes it", value("m-plain/root"), "1")
    try click("m-plain/root")
    equal("a click still reaches the owner", model.plain, false)
    model.version = 7
    try frames()
    try click("m-newest/trigger")
    try frames(0.3)
    try click("m-newest/item:run")
    equal("a menu runs the newest action", model.ran, 7)
    try frames(0.3)
    model.fine = 0.5
    try click("m-fine/thumb")
    model.fine = 0.5
    try frames()
    try press(.right)
    equal("a slider steps by its fraction", (model.fine * 100).rounded(), 55)
  }

  private func checkNestedPopups(_ model: MoreComponentsPage.Model) throws {
    about("kit nested popups")
    try click("m-nest/trigger")
    try frames(0.4)
    try checkNested("a menu in a popover", model, trigger: "m-nest-menu/trigger", item: "m-nest-menu/item:second")
    equal("and runs", model.nestedRan, "second")
    expect("the popover stays open", element("m-nest/content") != nil)
    try checkNested("a select in a popover", model, trigger: "m-nest-select/trigger", item: "m-nest-select/item:two")
    equal("and chooses", model.nested, "two")
    try press(.escape)
    try frames(0.4)
    expect("Escape closes the popover", element("m-nest/content") == nil)

    try click("m-ask/root")
    try frames(0.4)
    try checkNested("a select in a dialog", model, trigger: "m-ask-select/trigger", item: "m-ask-select/item:three")
    equal("and chooses", model.nested, "three")
    expect("the dialog stays open", element("m-ask-dialog/content") != nil)
    try press(.escape)
    try frames(0.4)
    expect("Escape closes the dialog", element("m-ask-dialog/content") == nil)
  }

  /// Opens a popup from inside another and presses an item. What's under it changes meanwhile, and mustn't show through.
  private func checkNested(_ name: String, _ model: MoreComponentsPage.Model, trigger: String, item: String) throws {
    try click(trigger)
    try frames(0.4)
    try move(CGPoint(x: 4, y: 4))
    try frames(0.3)
    let area = frame(item)
    expect("\(name) opens", !area.isEmpty)
    let before = try pixels(in: area)
    model.under = "WWWWWWWWWWWWWWWWWWWW"
    try frames()
    let change = try difference(before, pixels(in: area))
    expect("\(name) is drawn above it", !before.isEmpty && change <= 2, change)
    model.under = MoreComponentsPage.Model.under
    try frames()
    try click(item)
    try frames(0.4)
  }

  private func pixels(in area: CGRect) throws -> [UInt8] {
    let image = try canvas.captureHeadlessSnapshot(scaleOverride: 1).image, area = area.insetBy(dx: 2, dy: 2).integral
    let width = Int(area.width), height = Int(area.height)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    guard let part = image.cropping(to: area),
          let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
    context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
    return bytes
  }

  /// The most any one colour value differs.
  private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
    a.count == b.count ? zip(a, b).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) } : 255
  }
}
