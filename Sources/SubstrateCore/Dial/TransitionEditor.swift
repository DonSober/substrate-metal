import CoreGraphics
import Foundation
import ZeroKitMotion

/// DialKit's transition editor: Easing, Time or Physics, the curve and its sliders, and how it repeats. It draws a transition's
/// rows, and says what the transition is once one has changed. The Motion view and the inspector both have one.
@MainActor
struct TransitionEditor {
  /// Before each of its controls' ids: "mo.".
  let prefix: String

  private enum EditorType: Int { case easing, time, physics }

  private static func editorType(_ spec: MotionSpec) -> EditorType {
    switch spec.kind {
    case .tween, .instant, .inertia: .easing
    case .spring(let p): p.visualDuration != nil || (p.stiffness == nil && p.damping == nil) ? .time : .physics
    }
  }

  func rows(_ b: DialBuilder, _ spec: MotionSpec) {
    let type = Self.editorType(spec)
    switch spec.kind {
    case .tween(let duration, let ease):
      let bezier = MotionView.bezier(of: ease)
      let fn = ease.function
      b.easing("\(prefix)curve", ease: { fn($0) }, bezier: bezier, cornerRadii: DialStyle.topRadii)
      b.segmented("\(prefix)type", "Type", options: ["Easing", "Time", "Physics"], selected: type.rawValue,
                  cornerRadii: DialStyle.bottomRadii)
      b.readout("\(prefix)ease", "Ease", bezier.map { String(format: "%.2f, %.2f, %.2f, %.2f", $0.0, $0.1, $0.2, $0.3) } ?? (ease.name ?? "custom"),
                mono: bezier != nil)
      b.segmented("\(prefix)easeName", nil, options: ["In", "Out", "In out", "Linear"],
                  selected: Self.easeChoices.firstIndex(where: { MotionView.bezier(of: $0).map { $0 == (bezier ?? (-1, 0, 0, 0)) } ?? false }) ?? -1)
      b.slider("\(prefix)duration", "Duration", value: duration, range: 0...2000, step: 10) { "\(Int($0)) ms" }
    case .spring(let p):
      let durationMs = MotionView.springCurve(p).durationMs
      b.segmented("\(prefix)type", "Type", options: ["Easing", "Time", "Physics"], selected: type.rawValue)
      if type == .time {
        b.slider("\(prefix)visualDuration", "Duration", value: p.visualDuration ?? 0.3, range: 0.05...2, step: 0.01) {
          String(format: "%.2f s", $0)
        }
        b.slider("\(prefix)bounce", "Bounce", value: p.bounce ?? 0.25, range: 0...1, step: 0.01) { String(format: "%.2f", $0) }
      } else {
        b.slider("\(prefix)stiffness", "Stiffness", value: p.stiffness ?? 100, range: 1...1000, step: 1) { "\(Int($0))" }
        b.slider("\(prefix)damping", "Damping", value: p.damping ?? 10, range: 1...100, step: 0.5) { String(format: "%g", $0) }
        b.slider("\(prefix)mass", "Mass", value: p.mass ?? 1, range: 0.1...10, step: 0.1) { String(format: "%.1f", $0) }
      }
      b.note(durationMs.isFinite ? "Settles in \(Int(durationMs)) ms" : "Never settles")
    case .inertia, .instant:
      b.segmented("\(prefix)type", "Type", options: ["Easing", "Time", "Physics"], selected: -1)
      b.note("Inertia and instant aren't tunable here.")
    }
  }

  func playbackRows(_ b: DialBuilder, _ spec: MotionSpec) {
    let pb = spec.playback
    b.slider("\(prefix)delay", "Delay", value: pb.delayMs, range: 0...1000, step: 10) { "\(Int($0)) ms" }
    let repeatShown = pb.repeatCount == MotionPlayback.forever ? 11 : Double(pb.repeatCount)
    b.slider("\(prefix)repeat", "Repeat", value: repeatShown, range: 0...11, step: 1) { $0 >= 11 ? "∞" : "\(Int($0))" }
    if pb.repeatCount > 0 {
      b.segmented("\(prefix)repeatType", "Type", options: ["Loop", "Reverse", "Mirror"],
                  selected: [MotionRepeatType.loop, .reverse, .mirror].firstIndex(of: pb.repeatType) ?? 0)
      b.slider("\(prefix)repeatDelay", "Repeat delay", value: pb.repeatDelayMs, range: 0...1000, step: 10) { "\(Int($0)) ms" }
    }
  }

  // MARK: Changes. Each gives back the transition as changed, or nil if the control isn't one of these.

  func set(_ id: String, to v: Double, _ spec: MotionSpec) -> MotionSpec? {
    var spec = spec
    switch id {
    case "\(prefix)duration":
      if case .tween(_, let ease) = spec.kind { spec.kind = .tween(durationMs: v, ease: ease) }
    case "\(prefix)visualDuration", "\(prefix)bounce", "\(prefix)stiffness", "\(prefix)damping", "\(prefix)mass":
      guard case .spring(var p) = spec.kind else { return nil }
      switch id.dropFirst(prefix.count) {
      case "visualDuration": p.visualDuration = v
      case "bounce": p.bounce = v
      case "stiffness": p.stiffness = v
      case "damping": p.damping = v
      default: p.mass = v
      }
      spec.kind = .spring(p)
    case "\(prefix)delay": spec.playback.delayMs = v
    case "\(prefix)repeat": spec.playback.repeatCount = v >= 11 ? MotionPlayback.forever : Int(v)
    case "\(prefix)repeatDelay": spec.playback.repeatDelayMs = v
    default: return nil
    }
    return spec
  }

  func choose(_ i: Int, of id: String, _ spec: MotionSpec) -> MotionSpec? {
    var spec = spec
    switch id {
    case "\(prefix)type": spec.kind = Self.converted(spec.kind, to: EditorType(rawValue: i) ?? .easing)
    case "\(prefix)easeName":
      guard case .tween(let duration, _) = spec.kind, let b = MotionView.bezier(of: Self.easeChoices[i]) else { return nil }
      spec.kind = .tween(durationMs: duration, ease: .cubicBezier(b.0, b.1, b.2, b.3))
    case "\(prefix)repeatType": spec.playback.repeatType = [MotionRepeatType.loop, .reverse, .mirror][i]
    default: return nil
    }
    return spec
  }

  /// One of the curve's handles, dragged to `point`.
  func drag(_ hit: DialHit, to point: CGPoint, _ spec: MotionSpec) -> MotionSpec? {
    guard case .handle(let which, let unit) = hit.kind, case .tween(let duration, let ease) = spec.kind, var b = MotionView.bezier(of: ease) else { return nil }
    let px = Double(max(0, min(1, (point.x - unit.minX) / unit.width)))
    let py = Double(max(-1, min(2, (unit.maxY - point.y) / unit.height)))
    let rx = (px * 100).rounded() / 100, ry = (py * 100).rounded() / 100
    if which == 1 { b.0 = rx; b.1 = ry } else { b.2 = rx; b.3 = ry }
    var spec = spec
    spec.kind = .tween(durationMs: duration, ease: .cubicBezier(b.0, b.1, b.2, b.3))
    return spec
  }

  private static let easeChoices: [MotionEase] = [.easeIn, .easeOut, .easeInOut, .linear]

  /// The transition as another editor type, keeping what carries over.
  private static func converted(_ kind: MotionSpec.Kind, to type: EditorType) -> MotionSpec.Kind {
    switch type {
    case .easing:
      if case .tween = kind { return kind }
      var duration = 300.0
      if case .spring(let p) = kind, let vd = p.visualDuration { duration = (vd * 1000).rounded() }
      return .tween(durationMs: duration, ease: .cubicBezier(0.25, 0.1, 0.25, 1))
    case .time:
      if case .spring(let p) = kind, p.visualDuration != nil { return kind }
      var vd = 0.3
      if case .tween(let d, _) = kind { vd = max(0.05, d / 1000) }
      return .spring(MotionSpringParameters(bounce: 0.2, visualDuration: vd))
    case .physics:
      if case .spring(let p) = kind, p.visualDuration == nil, p.stiffness != nil { return kind }
      return .spring(MotionSpringParameters(stiffness: 300, damping: 30, mass: 1))
    }
  }

}
