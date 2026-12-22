import CoreGraphics
import XCTest
@testable import ZeroKitUI

/// Upstream's numbers and rules that fail silently: a wrong one still moves something, to the wrong place.
/// Expected values come from UI SDK's own tests.
@MainActor final class ManipulationTests: XCTestCase {
  func testAFlicksVelocityIsTheSameAtEveryDisplayRate() {
    for rate in [60.0, 120, 240] {
      var tracker = VelocityTracker()
      for frame in 0...Int(0.15 * rate) {
        let time = Double(frame) / rate
        tracker.add(CGFloat(200 * pow(time / 0.15, 3)), at: time)
      }
      XCTAssertEqual(tracker.velocity(at: 0.15), 4000, accuracy: 400, "\(rate) Hz")
      XCTAssertEqual(tracker.velocity(at: 0.2), 0)
    }
    XCTAssertEqual(GestureMath.projectDistance(1000), 499, accuracy: 0.01)
    XCTAssertEqual(GestureMath.rubberBand(100, dimension: 800), 51.5, accuracy: 0.05)
    XCTAssertEqual(GestureMath.rubberBand(400, dimension: 800), 172.5, accuracy: 0.05)
    let settle = GestureSpring(response: 0.5, dampingRatio: 1, displacement: 500).settleTime()
    XCTAssertTrue((0.7...0.76).contains(settle), "\(settle)")
  }

  func testAReleaseGoesToTheSnapPointAndSectorItWasThrownAt() {
    let points: [CGFloat] = [0, 300, 600, 800]
    func target(_ extent: CGFloat, _ velocity: CGFloat, rate: CGFloat = 0.998, skips: Bool = true) -> Int? {
      GestureMath.snapTarget(extent: extent, velocity: velocity, candidates: points, rate: rate, minFlingVelocity: 300, skips: skips)
    }
    XCTAssertEqual([target(420, 100), target(480, -100), target(310, 1000), target(320, 310, rate: 0.9),
                    target(310, 2000, skips: false), target(290, -800)], [1, 2, 3, 2, 2, 0])
    let strokes = [(0, -40, 4), (40, 2, 4), (0, 40, 4), (-40, 0, 4), (30, -30, 8), (3, 4, 8)]
    XCTAssertEqual(strokes.map { GestureMath.sectorOf(CGVector(dx: $0.0, dy: $0.1), count: $0.2) }, [0, 1, 2, 3, 1, nil])
  }

  func testDropPlacesAndBlockMoves() {
    let row = [20, 60, 100].map { CGRect(x: 0, y: $0 - 20, width: 100, height: 40) as CGRect? }
    XCTAssertEqual(DropPlace.index(row, at: CGPoint(x: 0, y: 70), vertical: true), 2)
    // The ones on screen decide, so an unrendered start still counts.
    XCTAssertEqual(DropPlace.index([nil, nil] + row, at: CGPoint(x: 0, y: 0), vertical: true), 2)
    let grid = (0..<6).map { CGRect(x: $0 % 3 * 100, y: $0 / 3 * 40, width: 100, height: 40) as CGRect? }
    let spots = [(10, 10), (160, 10), (10, 50), (290, 70), (0, 200)].map { CGPoint(x: $0.0, y: $0.1) }
    XCTAssertEqual(spots.map { DropPlace.gridIndex(grid, at: $0) }, [0, 2, 3, 6, 6])
    let order = ["a", "b", "c", "d", "e"]
    XCTAssertEqual(Reorder.moved(order, ["d", "b"], to: 0), ["b", "d", "a", "c", "e"])
    XCTAssertEqual(Reorder.moved(order, ["a", "c"], to: 3), ["b", "d", "e", "a", "c"])
  }

  func testAKeyboardReorderCommitsOnceAndShowsTheDropUntilItsOwnerAnswers() {
    let host = UIRuntime()
    var owned = ["a", "b", "c", "d"], asked: [[String]] = [], accepts = true
    let list = Reorder(host: host, ref: { PartRef("list", "item", $0) }, value: { owned },
                       set: { order, change in
                         XCTAssertEqual(change.reason, .moveKey)
                         asked.append(order)
                         return accepts
                       })
    func press(_ keys: Key...) { for key in keys { XCTAssertTrue(list.key(KeyPress(key), on: "b")) } }
    press(.space, .down, .down)
    XCTAssertEqual(list.order, ["a", "c", "d", "b"])
    XCTAssertEqual(asked, [])
    press(.space)
    XCTAssertEqual(asked, [["a", "c", "d", "b"]])
    host.advance(by: 0.5)
    XCTAssertEqual(list.order, ["a", "c", "d", "b"])
    host.advance(by: 0.6)
    XCTAssertEqual(list.order, owned)

    press(.space, .home, .escape)
    XCTAssertEqual(list.order, owned)
    accepts = false
    press(.space, .home, .enter)
    XCTAssertEqual(asked.count, 2)
    XCTAssertEqual(list.order, owned)

    accepts = true
    host.layoutDirection = .rightToLeft
    list.options.layout = { .horizontal }
    press(.space, .left)
    XCTAssertEqual(list.order, ["a", "c", "b", "d"])
    owned = ["a", "b"]
    XCTAssertEqual(list.order.sorted(), ["a", "b"])
  }

  func testATreeMoveTakesTheSubtreeAndReportsItsParent() {
    let host = UIRuntime()
    typealias Row = TreeReorder.Row
    let rows = [Row("inbox", depth: 0), Row("projects", depth: 0), Row("site", depth: 1), Row("copy", depth: 2),
                Row("app", depth: 1), Row("archive", depth: 0)]
    XCTAssertEqual(TreeReorder.subtreeEnd(rows, 1), 5)
    XCTAssertEqual(TreeReorder.subtreeEnd(rows, 0), 1)
    XCTAssertEqual(TreeReorder.place(of: 4, in: rows).parent, 1)
    XCTAssertEqual(TreeReorder.place(of: 4, in: rows).position, 1)
    var changes: [TreeReorder.Change] = []
    let tree = TreeReorder(host: host, ref: { PartRef("tree", "row", $0) }, rows: { rows },
                           set: { changes.append($1); return true })
    XCTAssertTrue(tree.key(KeyPress(.space), on: "site"))
    XCTAssertTrue(tree.key(KeyPress(.down), on: "site"))
    XCTAssertEqual(tree.rows.map(\.key), ["inbox", "projects", "app", "site", "copy", "archive"])
    XCTAssertTrue(tree.key(KeyPress(.enter), on: "site"))
    XCTAssertEqual(changes.last?.parent, "projects")
    XCTAssertEqual(changes.last?.index, 1)
    host.advance(by: 2)

    // A drag's sideways travel picks the depth. Both land after what the pointer passed.
    func drag(to point: CGPoint) {
      tree.options.frame = { key in rows.firstIndex { $0.key == key }.map { CGRect(x: 0, y: $0 * 20, width: 200, height: 20) } }
      for (phase, at) in [(PointerInput.Phase.down, CGPoint(x: 10, y: 110)), (.move, point), (.up, point)] {
        _ = tree.pointer(PointerInput(phase, at: at), on: "archive")
      }
      host.advance(by: 2)
    }
    drag(to: CGPoint(x: 34, y: 85))
    XCTAssertEqual(changes.last?.parent, "projects")
    XCTAssertEqual(changes.last?.index, 1)
    drag(to: CGPoint(x: 58, y: 85))
    XCTAssertEqual(changes.last?.parent, "site")
    XCTAssertEqual(changes.last?.index, 1)
  }

  func testResizeKeysStopAtTheLimits() {
    let host = UIRuntime()
    var box = CGRect(x: 0, y: 100, width: 300, height: 80)
    let resize = Resize(host: host, boxes: { ["lane": box] }, set: { boxes, _ in box = boxes["lane"]!; return true })
    resize.options.limits = { _ in .init(min: CGSize(width: 100, height: 40), max: CGSize(width: 600, height: 200)) }
    func press(_ key: Key, _ handle: Resize.Handle) -> CGRect {
      XCTAssertTrue(resize.key(KeyPress(key), on: "lane", handle))
      return box
    }
    XCTAssertEqual(press(.home, .bottom).height, 40)
    XCTAssertEqual(press(.end, .bottom).height, 200)
    box.size.height = 80
    XCTAssertEqual(press(.end, .top), CGRect(x: 0, y: -20, width: 300, height: 200))
    XCTAssertEqual(press(.home, .left), CGRect(x: 200, y: -20, width: 100, height: 200))
  }

  func testASpanResizeHoldsTheEdgeThatDidntMove() {
    let host = UIRuntime()
    var spans = [Span(id: "a", track: "mon", start: 540, end: 570)], actions: [Spans.Action] = []
    let day = Spans(host: host, tracks: { ["mon"] }, trackFrame: { _ in CGRect(x: 0, y: 0, width: 100, height: 1440) },
                    spans: { spans }, set: { spans = $0; actions.append($1.action); return true })
    day.options.max = 1440
    day.options.step = 15
    day.options.minSize = 30
    day.options.maxSize = 120
    day.update("a", start: 540, end: 900)
    XCTAssertEqual([spans[0].start, spans[0].end], [540, 660])
    day.update("a", start: 600, end: 615)
    XCTAssertEqual([spans[0].start, spans[0].end], [600, 630])
    day.update("a", start: 630, end: 660)
    XCTAssertEqual(actions, [.resize, .resize, .move])
  }

  func testAViewportZoomsAtThePointerAndConnectPrefersStraightAhead() {
    let host = UIRuntime()
    let canvas = Viewport(host: host, surface: { CGRect(x: 50, y: 20, width: 400, height: 300) })
    let pointer = CGPoint(x: 130, y: 90), under = canvas.toCanvas(pointer)
    XCTAssertTrue(canvas.scroll(ScrollInput(delta: CGVector(dx: 0, dy: -50), at: pointer, modifiers: .command)))
    XCTAssertEqual(canvas.transform.zoom, exp(0.5), accuracy: 1e-9)
    XCTAssertEqual(canvas.toCanvas(pointer).x, under.x, accuracy: 1e-9)
    XCTAssertEqual(canvas.toCanvas(pointer).y, under.y, accuracy: 1e-9)
    canvas.fit(CGRect(x: 1000, y: 1000, width: 672, height: 100))
    XCTAssertEqual(canvas.transform.zoom, 0.5, accuracy: 1e-9)
    XCTAssertEqual(canvas.visible.midX, 1336, accuracy: 1e-9)

    func port(_ key: String, _ x: CGFloat, _ y: CGFloat) -> Connect.Port { .init(key, frame: CGRect(x: x, y: y, width: 10, height: 10)) }
    var made: [String] = []
    let wires = Connect(host: host, ports: { [port("a", 0, 0), port("aside", 30, 50), port("ahead", 100, 0)] },
                        connect: { from, to, _, _ in made.append("\(from)-\(to)"); return true })
    XCTAssertTrue(wires.start("a"))
    XCTAssertTrue(wires.key(KeyPress(.right)))
    XCTAssertEqual(wires.draft?.to, "ahead")
    XCTAssertTrue(wires.key(KeyPress(.enter)))
    XCTAssertNil(wires.draft)
    XCTAssertFalse(wires.key(KeyPress(.enter)))
    for (phase, x) in [(PointerInput.Phase.down, 5.0), (.move, 90), (.up, 90)] {
      XCTAssertTrue(wires.pointer(PointerInput(phase, at: CGPoint(x: x, y: 5)), from: "a"))
    }
    XCTAssertEqual(made, ["a-ahead", "a-ahead"])
  }

  func testPanelsCollapsePastHalfwayAndPassWhatTheyCantGive() {
    typealias Layout = ResizableLayout
    typealias Limits = ResizableLayout.Limits
    let any = Limits(), side = Limits(min: 20, isCollapsible: true)
    XCTAssertEqual([(11, 30), (9, 30), (9, 0), (11, 0)].map { side.settled($0.0, from: $0.1) }, [20, 0, 0, 20])
    XCTAssertEqual([side.settled(19, from: 20, 1), side.settled(1, from: 0, 1)], [0, 20])
    func check(_ actual: [Double], _ expected: [Double], line: UInt = #line) {
      XCTAssertEqual(actual.count, expected.count, line: line)
      for (a, b) in zip(actual, expected) { XCTAssertEqual(a, b, accuracy: 0.05, line: line) }
    }
    check(Layout.move([20, 30, 50], [any, Limits(min: 20), any], handle: 0, by: 30), [50, 20, 30])
    let four = [any, Limits(min: 20), any, Limits(min: 10)]
    check(Layout.move([20, 30, 30, 20], four, handle: 0, by: 30, locked: [1]), [30, 20, 30, 20])
    check(Layout.move([20, 30, 30, 20], four, handle: 2, by: -40, locked: [1]), [20, 30, 0, 50])
    check(Layout.move([30, 70], [side, any], handle: 0, by: -15), [20, 80])
    check(Layout.move([30, 70], [side, any], handle: 0, by: -21), [0, 100])
    check(Layout.move([30, 70], [side, Limits(max: 75)], handle: 0, by: -25), [25, 75])
    check(Layout.fit([1, 3], [any, any]), [25, 75])
    check(Layout.fit([100, 0], [Limits(max: 90), Limits(min: 35, isCollapsible: true)]), [100, 0])
    check(Layout.fit([100, 0], [Limits(max: 66.7), Limits(min: 20, isCollapsible: true)]), [66.7, 33.3])
    check(Layout.initial([Limits(initial: 40), any, any]), [40, 30, 30])
    check(Layout.carried([25, 75], ["a", "b"], to: ["a", "b", "c"], [any, any, Limits(initial: 20)]), [20, 60, 20])
  }

  func testAResizableHandleDragsRestoresOnEscapeAndCommitsKeysOnce() {
    let host = UIRuntime()
    var committed: [[Double]] = [], saved: [String: String] = [:]
    let options = ResizableOptions(
      panels: [ResizablePanel("side", defaultSize: .points(200), minSize: .percent(20), isCollapsible: true), ResizablePanel("main")],
      layout: Control(initial: [], onCommit: { layout, _ in committed.append(layout) }), autosaveID: "app",
      storage: ResizableStorage(read: { saved[$0] }, write: { saved[$0] = $1 }))
    let split = resizable.make(id: "split", host: host, options: options)
    let handle = split.part(\.handle, "side")
    func render() {
      let frames = split.api.frames(in: CGRect(x: 0, y: 0, width: 801, height: 100), handleSize: 1)
      host.commit([ComponentNode(part: handle, frame: frames.hits[0])])
    }
    split.api.setSpace(800)
    XCTAssertTrue(split.api.setLayout([25, 75]))
    committed = []
    render()
    func pointer(_ phase: PointerInput.Phase, _ x: CGFloat, clicks: Int = 1) {
      host.pointer(PointerInput(phase, at: CGPoint(x: x, y: 50), clickCount: clicks))
    }
    pointer(.down, 200)
    pointer(.move, 280)
    XCTAssertEqual(split.state.layout, [35, 65])
    XCTAssertEqual(split.state.dragging, "side")
    XCTAssertEqual(committed, [])
    pointer(.up, 280)
    XCTAssertEqual(committed, [[35, 65]])
    XCTAssertEqual(saved.values.first, #"{"side,main":[35,65]}"#)

    render()
    pointer(.down, 280)
    pointer(.move, 400)
    host.key(KeyPress(.escape))
    XCTAssertEqual(split.state.layout, [35, 65])
    XCTAssertNil(split.state.dragging)

    XCTAssertEqual(host.focused, handle.ref)
    host.key(KeyPress(.right))
    host.key(KeyPress(.right, modifiers: .shift))
    XCTAssertEqual(split.state.layout, [46, 54])
    XCTAssertEqual(committed.count, 1)
    host.advance(by: 0.6)
    XCTAssertEqual(committed.last, [46, 54])

    render()
    pointer(.down, 368, clicks: 2)
    pointer(.up, 368, clicks: 2)
    XCTAssertTrue(split.api.isCollapsed("side"))
    XCTAssertFalse(split.part(\.panel, "side").isPresent)
    host.key(KeyPress(.enter))
    XCTAssertEqual(split.state.layout, [46, 54])
  }
}
