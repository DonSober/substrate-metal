import XCTest
import ZeroKitUI
@testable import ZeroKitUIAdapter

/// Guards a keeper with `room` against growing without a sound, and against losing what a control was told to keep.
@MainActor
final class ControlKeeperTests: XCTestCase {
  func testAKeeperWithRoomLetsGoOfWhatIsGoneAndKeepsWhatStays() {
    let ui = ZeroKitRenderer(), keeper = ControlKeeper(ui)
    keeper.room = 3
    func frame(_ ids: [String]) {
      for id in ids { _ = keeper.button(id, label: id) {} }
      // What `end` does to the count, without a canvas to draw on.
      ui.frame += 1
    }
    func button(_ id: String) -> ControlKeeper.ButtonInstance? { keeper.kept(id) }
    let area = keeper.scrollArea("area", staysKept: true)
    frame(["a", "b"])
    // Full, but everything was asked for in the last frame: nothing goes, and there's room for twice as many.
    frame(["c", "d"])
    frame(["d", "e"])
    XCTAssertEqual(keeper.count, 6)
    // Full again, and "a", "b" and "c" were last asked for two frames ago or more.
    frame(["f"])
    for gone in ["a", "b", "c"] { XCTAssertNil(button(gone), "\(gone) is gone, so it should be let go of once there's no room") }
    for here in ["d", "e", "f"] { XCTAssertNotNil(button(here), "\(here) was asked for in the last frame, so it should stay") }
    XCTAssertTrue(keeper.kept("area", as: ControlKeeper.ScrollAreaInstance.self) === area, "One that stays kept should outlive the sweep")
  }
}
