import Foundation
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore

/// Every value the playground and the inspector tune and save, as one value: design tokens, transitions, glass
/// materials and named styles. Values equal to their built-in fallback are left out, so two tunings are equal when the app draws the
/// same with both. A transition set to just what its token is stays in: it no longer follows.
struct Tuning: Equatable {
  var tokens: [String: Double]
  var motion: [String: MotionSpec]
  var glass: GlassPresetLibrary.Snapshot
  var uses: [String: String]
  /// What's been changed in named styles.
  var styles: StyleLibrary.Changes

  init(tokens: [String: Double], motion: [String: MotionSpec], glass: GlassPresetLibrary.Snapshot,
       uses: [String: String] = [:], styles: StyleLibrary.Changes = [:]) {
    self.uses = uses
    self.styles = styles
    self.tokens = tokens.filter { Self.tokenFallbacks[$0.key] != $0.value }
    self.motion = motion.filter { Self.motionFallbacks[$0.key] != $0.value }
    self.glass = glass
  }

  @MainActor static var current: Tuning {
    Tuning(tokens: TokenLibrary.shared.values, motion: MotionLibrary.shared.overrides,
           glass: GlassPresetLibrary.shared.snapshot, uses: TokenLibrary.shared.uses, styles: StyleLibrary.shared.changes)
  }

  @MainActor static var saved: Tuning {
    Tuning(tokens: TokenLibrary.shared.saved, motion: MotionLibrary.shared.saved,
           glass: GlassPresetLibrary.shared.saved, uses: TokenLibrary.shared.savedUses, styles: StyleLibrary.shared.saved)
  }

  @MainActor func apply() {
    TokenLibrary.shared.restore(tokens)
    TokenLibrary.shared.restore(uses: uses)
    MotionLibrary.shared.restore(motion)
    GlassPresetLibrary.shared.restore(glass)
    StyleLibrary.shared.restore(styles)
  }

  // Of two with one name the first is kept, where `uniqueKeysWithValues` would stop the app the first time a value
  // is tuned. `StoryOwnershipTests` says which name it is.
  private static let tokenFallbacks = Dictionary(AppTokens.saved.map { ($0.name, $0.fallback) }, uniquingKeysWith: { first, _ in first })
  private static let motionFallbacks = Dictionary(
    AppMotion.all.filter { $0.follows == nil }.map { ($0.name, $0.fallback) }, uniquingKeysWith: { first, _ in first })
}

/// Undo for the values the playground saves. Each press, drag or typed value that changed any of
/// them is one step, remembering where it was made so undoing it can show it.
@MainActor
final class TuningHistory {
  private struct Step {
    let tuning: Tuning
    /// The `CatalogItem` it was made to, if one was open.
    let place: String?
  }

  private static let limit = 200
  private var undoSteps: [Step] = []
  private var redoSteps: [Step] = []
  private var start: Step?

  var canUndo: Bool { !undoSteps.isEmpty }
  var canRedo: Bool { !redoSteps.isEmpty }

  /// Something that may change a value starts.
  func begin(at place: String?) { start = Step(tuning: .current, place: place) }

  /// It ended: a step, if anything changed.
  func end() {
    guard let start else { return }
    self.start = nil
    guard start.tuning != .current else { return }
    undoSteps.append(start)
    if undoSteps.count > Self.limit { undoSteps.removeFirst() }
    redoSteps = []
  }

  /// Goes back (or forward) a step. Returns where the change was made.
  func undo() -> String? { Self.move(from: &undoSteps, to: &redoSteps) }
  func redo() -> String? { Self.move(from: &redoSteps, to: &undoSteps) }

  private static func move(from: inout [Step], to: inout [Step]) -> String? {
    guard let step = from.popLast() else { return nil }
    to.append(Step(tuning: .current, place: step.place))
    step.tuning.apply()
    return step.place
  }
}
