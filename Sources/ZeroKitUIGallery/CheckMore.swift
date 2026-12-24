import AppKit
import CoreGraphics
import ZeroKitCore
import ZeroKitMac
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
  }
}
