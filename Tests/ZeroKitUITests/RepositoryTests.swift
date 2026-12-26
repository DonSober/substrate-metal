import Foundation
import XCTest

/// Rules about the repository itself, for people and agents alike. These read the sources as text, so
/// they need no window and no GPU. A failure says what to do.
final class RepositoryTests: XCTestCase {
  /// Primitives no gallery page draws yet. Only ever take names out.
  private let undrawn: Set<String> = []

  func testTheIndexNamesEveryPrimitive() throws {
    let index = try String(contentsOf: root.appendingPathComponent("AGENTS.md"), encoding: .utf8)
    let missing = try entries().filter { !index.contains("`\($0)`") }
    XCTAssertEqual(missing, [], "Add a row for each to the table in AGENTS.md")
  }

  func testTheGalleryDrawsEveryPrimitive() throws {
    let gallery = try sources("Sources/ZeroKitUIGallery").map(\.text).joined(separator: "\n")
    let missing = try entries().filter { entry in
      let name = NSRegularExpression.escapedPattern(for: entry)
      return try found("(?<![A-Za-z.])(\(name))\\.make\\(", in: gallery).isEmpty
    }
    XCTAssertEqual(Set(missing), undrawn, "Draw a new primitive in the gallery, and take one that's drawn out of `undrawn`")
  }

  /// Swift can't tell a style what it's declared as, so it's said twice. One with no name, or another's, can't be changed
  /// while the app runs, and nothing says so.
  func testAStyleIsNamedAfterWhatItIsDeclaredAs() throws {
    var seen: Set<String> = []
    for style in try declaredStyles() {
      XCTAssertTrue(style.call.contains("\"\(style.name)\""), "\(style.path): write \(style.name) = Style(\"\(style.name)\") { … }")
      XCTAssertTrue(seen.insert(style.saved).inserted, "\(style.path): another file of this name, or type in it, has a style \(style.name). Rename one")
    }
    XCTAssertGreaterThan(seen.count, 50, "it no longer finds them")
  }

  /// A saved change goes by its style's file and name. Rename either, and the change stays in the file and does nothing.
  /// The app can't say so: a style is made when it's first drawn, so one that's gone looks like one not drawn yet.
  func testEverySavedStyleChangeHasItsStyle() throws {
    let path = "Sources/SubstrateCore/Resources/styles.json"
    let file = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent(path))) as? [String: Any]
    let saved = try XCTUnwrap(file, "\(path) has to hold changes by the style's name")
    let styles = Set(try declaredStyles().map(\.saved))
    for name in saved.keys.sorted() where !styles.contains(name) {
      XCTFail("\(path): no style is named \(name), so what's saved for it does nothing. Rename it there to the style's new name, "
        + "which is its file and then its own (\"DesignLook.card\"), or delete it")
    }
  }

  /// What a page that renders parts has to pass on, and the call that passes each on.
  private let forwards: [(method: String, call: String)] = [
    ("var componentRuntime", "ui.runtime"), ("func handlePointerDown", "ui.pointerDown("),
    ("func handlePointerDrag", "ui.pointerDragged("), ("func handlePointerUp", "ui.pointerUp("),
    ("func handleHover", "ui.pointerMoved("), ("func handleVerticalScroll", "ui.scroll("),
    ("func handleHorizontalScroll", "ui.scroll("), ("func handleKeyDown", "ui.key("),
    ("func contextMenu", "ui.secondaryDown("), ("func cancelActiveGestures", "ui.runtime.cancelInput("),
    ("var activeTextInputContext", "ui.activeEditor"), ("func readActiveTextEditor", "ui.activeEditor"),
    ("func mutateActiveTextEditor", "ui.editText("),
  ]
  /// Forwarded by `ZeroKitUIPage`, though a page on its own may do without them.
  private let alsoForwards: [(method: String, call: String)] = [("func step", "ui.step("), ("func handleAction", "ui.press(")]

  /// The compiler sees that a page has each input method, and not that the method tells the parts. One that
  /// doesn't compiles, and that input never reaches them. `componentRuntime` and `contextMenu` have defaults
  /// still, so those two are looked for by name as well.
  func testAPageThatRendersPartsForwardsItsInput() throws {
    for file in try sources("Sources") {
      let controllers = try found("class (\\w+)\\s*:[^{]*ZeroKitPageController", in: file.text)
      // One that holds its renderer elsewhere still says it has parts, by handing the canvas their runtime.
      guard !controllers.isEmpty, file.text.contains("ZeroKitRenderer") || file.text.contains("var componentRuntime") else { continue }
      let optional = ["var componentRuntime", "func contextMenu"]
      let missing = forwards.filter { !file.text.contains($0.call) || (optional.contains($0.method) && !file.text.contains($0.method)) }
      XCTAssertEqual(missing.map(\.method), [], "\(file.path): call ui in these, as ZeroKitUIPage does")
    }
  }

  /// A harness that tells the controller of a press, a key, a scroll or a pinch itself goes round the canvas, and
  /// then a canvas that drops one still passes.
  func testTheAppsHarnessSendsInputThroughTheCanvas() throws {
    let direct = ["handlePointerDown(", "handlePointerDrag(", "handlePointerUp(", "handleKeyDown(", "handleKeyUp(", "handleAction(", "handleHover(",
                  "handleVerticalScroll(", "handleHorizontalScroll(", "handlePinch(", "mutateActiveTextEditor", "page.editSearch"]
    for file in try sources("Sources") where file.path.hasPrefix("Sources/Substrate/App/") {
      let used = direct.filter { file.text.contains("controller." + $0) }
      XCTAssertEqual(used, [], "\(file.path): press, type and scroll on the canvas (pointerMoved, pointerDown, keyPressed, insertTyped, processScrollEvent), not on its controller")
    }
  }

  func testZeroKitUIPageForwardsEverything() throws {
    let text = try String(contentsOf: root.appendingPathComponent("Sources/ZeroKitMac/ZeroKitUIPage.swift"), encoding: .utf8)
    let missing = (forwards + alsoForwards).filter { !text.contains($0.method) || !text.contains($0.call) }.map(\.method)
    XCTAssertEqual(missing, [], "ZeroKitUIPage has to forward each of these")
  }

  /// Writing one of them again replaces the forwarding, so it has to forward too.
  func testAZeroKitUIPageKeepsForwardingWhatItReplaces() throws {
    for file in try sources("Sources") where file.path != "Sources/ZeroKitMac/ZeroKitUIPage.swift" {
      let pages = try found("(?:class|extension) (\\w+)\\s*:[^{]*ZeroKitUIPage", in: file.text)
      guard !pages.isEmpty else { continue }
      let dropped = (forwards + alsoForwards).filter { file.text.contains($0.method + ($0.method.hasPrefix("func") ? "(" : ":")) && !file.text.contains($0.call) }
      XCTAssertEqual(dropped.map(\.method), [], "\(file.path): call ui in these, as ZeroKitUIPage does")
    }
  }

  func testLayersImportOnlyWhatTheyMay() throws {
    let kinds = "(?:struct |class |enum |protocol |func |let |var |typealias )?"
    let imports = "(?m)^\\s*(?:@\\w+ |public )*import \(kinds)(\\w+)"
    for file in try sources("Sources/ZeroKitUI") {
      let extra = Set(try found(imports, in: file.text)).subtracting(["CoreGraphics", "Foundation"])
      XCTAssertEqual(extra, [], "\(file.path): ZeroKitUI draws nothing and knows no platform. Put this in the adapter or ZeroKitMac")
    }
    for file in try sources("Sources/ZeroKitCore") {
      let platform = Set(try found(imports, in: file.text)).intersection(["AppKit", "Cocoa", "SwiftUI", "UIKit"])
      XCTAssertEqual(platform, [], "\(file.path): AppKit stays in ZeroKitMac")
    }
  }

  /// The one-call controls in ZeroKitCore came before ZeroKitUI.
  func testNewUIStartsFromZeroKitUI() throws {
    let call = "\\b(?:ctx|context)\\.(button|mac[A-Z]\\w*)\\("
    for file in try sources("Sources") where !file.path.hasPrefix("Sources/ZeroKitCore/") {
      XCTAssertEqual(try found(call, in: file.text), [], "\(file.path): use the primitive that AGENTS.md lists for the job")
    }
  }

  /// The local and server-side guardrails that keep the rules above from being skipped.
  func testTheGuardrailsAreInPlace() throws {
    let hook = root.appendingPathComponent(".githooks/pre-push")
    XCTAssertTrue(FileManager.default.isExecutableFile(atPath: hook.path), "Make .githooks/pre-push executable")
    let hookText = try String(contentsOf: hook, encoding: .utf8)
    XCTAssertTrue(hookText.contains("tools/check.sh"), "The pre-push hook must run tools/check.sh")

    let setup = try String(contentsOf: root.appendingPathComponent("tools/setup.sh"), encoding: .utf8)
    XCTAssertTrue(setup.contains("core.hooksPath .githooks"), "tools/setup.sh must turn on the pre-push hook")

    let wrapper = root.appendingPathComponent("tools/bin/git")
    XCTAssertTrue(FileManager.default.isExecutableFile(atPath: wrapper.path), "Make tools/bin/git executable")
    let wrapperText = try String(contentsOf: wrapper, encoding: .utf8)
    XCTAssertTrue(wrapperText.contains("--no-veri "), "The git wrapper must refuse --no-verify, cut short as well")
    XCTAssertTrue(wrapperText.contains("hookspath"), "The git wrapper must refuse core.hooksPath changes")
    // What they do is tested by the script. This only sees that it's still run.
    let check = try String(contentsOf: root.appendingPathComponent("tools/check.sh"), encoding: .utf8)
    XCTAssertTrue(check.contains("tools/test-guardrails.sh"), "tools/check.sh must run tools/test-guardrails.sh")

    let agents = try String(contentsOf: root.appendingPathComponent("AGENTS.md"), encoding: .utf8)
    XCTAssertTrue(agents.contains("Never skip the hook"), "AGENTS.md must forbid skipping the hook")
    XCTAssertTrue(agents.contains("That hook is the gate"), "AGENTS.md must say that the local check decides, not GitHub's")

    let settings = try String(contentsOf: root.appendingPathComponent(".claude/settings.json"), encoding: .utf8)
    XCTAssertTrue(settings.contains("--no-veri*"), "The Claude settings must deny --no-verify, cut short as well")
    XCTAssertTrue(settings.contains("core.hooksPath"), "The Claude settings must deny core.hooksPath changes")

    let workflow = try String(contentsOf: root.appendingPathComponent(".github/workflows/check.yml"), encoding: .utf8)
    XCTAssertTrue(workflow.contains("pull_request"), "CI must run on pull requests")
    XCTAssertTrue(workflow.contains("macos-"), "CI must run on a Mac runner")
    XCTAssertTrue(workflow.contains("tools/check.sh"), "CI must run tools/check.sh")

    let owners = try String(contentsOf: root.appendingPathComponent(".github/CODEOWNERS"), encoding: .utf8)
    for path in [".github/", "tools/check.sh", "tools/test-guardrails.sh", "tools/setup.sh", ".githooks/", "AGENTS.md", "Tests/ZeroKitUITests/RepositoryTests.swift"] {
      XCTAssertTrue(owners.contains(path), "CODEOWNERS must protect \(path)")
    }

    let githubSetup = try String(contentsOf: root.appendingPathComponent("tools/setup-github.sh"), encoding: .utf8)
    for rule in ["deletion", "non_fast_forward", "pull_request"] {
      XCTAssertTrue(githubSetup.contains("\"type\": \"\(rule)\""), "tools/setup-github.sh must keep the rule \(rule) on main")
    }
    XCTAssertFalse(githubSetup.contains("required_status_checks"), "GitHub's check is a backup, so no merge may wait for its queue")
  }

  // MARK: Reading the sources

  private struct Source {
    var path: String
    var text: String
  }

  private var root: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  }

  /// The Swift files in a folder, by their path from the root.
  private func sources(_ folder: String) throws -> [Source] {
    let start = root.appendingPathComponent(folder)
    let paths = try FileManager.default.subpathsOfDirectory(atPath: start.path).filter { $0.hasSuffix(".swift") }.sorted()
    XCTAssertFalse(paths.isEmpty, "No Swift files in \(folder)")
    return try paths.map { path in
      Source(path: "\(folder)/\(path)", text: try String(contentsOf: start.appendingPathComponent(path), encoding: .utf8))
    }
  }

  /// Each `static let` that makes a style. `saved` is the name its changes are saved under, and `call` what follows the `=`.
  private func declaredStyles() throws -> [(path: String, name: String, saved: String, call: String)] {
    try sources("Sources").filter { $0.text.contains("Style(") || $0.text.contains("Style {") }.flatMap { file in
      let stem = URL(fileURLWithPath: file.path).deletingPathExtension().lastPathComponent
      return file.text.split(separator: "\n").filter { !$0.contains("//") && $0.contains("{") }.compactMap { line in
        line.firstMatch(of: /static let (\w+)(?:: Style)? = (?:Style|\w+\.with|shape)\b(.*)/).map {
          (file.path, String($0.1), "\(stem).\($0.1)", String($0.2))
        }
      }
    }
  }

  /// What the pattern's first group matched, each time.
  private func found(_ pattern: String, in text: String) throws -> [String] {
    let expression = try NSRegularExpression(pattern: pattern)
    return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
      Range(match.range(at: 1), in: text).map { String(text[$0]) }
    }
  }

  /// `button` for `public let button = definePrimitive(…)`, and `Tabs.primitive` for one in an enum.
  private func entries() throws -> [String] {
    var entries: [String] = []
    for file in try sources("Sources/ZeroKitUI/Primitives") {
      entries += try found("public let (\\w+) = definePrimitive", in: file.text)
      if file.text.contains("public static let primitive") {
        let names = try found("(?m)^@MainActor public enum (\\w+)", in: file.text)
        XCTAssertEqual(names.count, 1, "\(file.path): a primitive's enum has a file of its own")
        entries += names.map { "\($0).primitive" }
      }
    }
    XCTAssertFalse(entries.isEmpty, "No primitives found")
    return entries.sorted()
  }
}
