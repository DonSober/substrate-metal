/// One thing a view's canvas can bring in or take out. It never adds a control to the panel; its own
/// settings, if it has any, open from the toggle and aren't saved.
struct CanvasToggle {
  let id: String
  let name: String
  /// What it brings in.
  let help: String
  var startsOn = false
  var hasSettings = false
}

/// Which of a view's toggles are on, kept until the app quits and skipped by undo.
struct ToggleState {
  private(set) var on: Set<String>
  /// The toggle shown alone, and what to go back to.
  private var solo: (id: String, before: Set<String>)?
  /// The toggle whose number key is down, and for how long it has been.
  private(set) var held: (id: String, ms: Double)?
  /// A key held this long flips back when it's let go; a shorter press stays.
  static let holdMs = 300.0

  init(_ toggles: [CanvasToggle]) { on = Set(toggles.filter(\.startsOn).map(\.id)) }

  func isOn(_ id: String) -> Bool { on.contains(id) }

  mutating func set(_ ids: Set<String>) {
    on = ids
    solo = nil
  }

  mutating func flip(_ id: String) { set(on.symmetricDifference([id])) }

  /// Only `id` on; again, the others back.
  mutating func soloOrRestore(_ id: String) {
    if let solo, solo.id == id {
      on = solo.before
      self.solo = nil
    } else {
      let before = solo?.before ?? on
      on = [id]
      solo = (id, before)
    }
  }

  /// A number key went down: flips at once, to show the difference.
  mutating func press(_ id: String) {
    guard held == nil else { return }
    flip(id)
    held = (id, 0)
  }

  mutating func release() {
    guard let held else { return }
    self.held = nil
    if held.ms >= Self.holdMs { flip(held.id) }
  }

  /// Returns whether a key is being timed, so frames keep coming.
  mutating func advance(dtMs: Double) -> Bool {
    guard held != nil else { return false }
    held!.ms += dtMs
    return held!.ms < Self.holdMs
  }
}

/// A view of one family of values on a live canvas.
@MainActor
protocol SystemView: LaidOutStory {
  /// Six at most.
  var toggles: [CanvasToggle] { get }
  /// Every piece its toggles can bring on: eight at most.
  var pieces: [CanvasItem] { get }
}
