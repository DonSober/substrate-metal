// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/canvas/connect.ts and foundation/focus/spatial.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Ports come from data, in points on screen.

import CoreGraphics
import Foundation

/// Draws a connection from one port to another: wiring nodes, linking cards. A pointer drags a loose
/// line out of a port and it snaps to the nearest port that can take it. The keyboard starts from a
/// port, arrows go to the nearest one their way, Enter connects and Escape lets go. Draw the line from
/// the `from` port to `draft.end`.
@MainActor public final class Connect {
  public struct Port: Equatable, Sendable {
    public var key: String
    /// In points on screen.
    public var frame: CGRect
    public init(_ key: String, frame: CGRect) {
      self.key = key
      self.frame = frame
    }
    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
  }

  /// The connection being drawn.
  public struct Draft: Equatable, Sendable {
    public var from: String
    /// The port it would land on.
    public var to: String?
    /// The loose end, in the units `Options.point` makes.
    public var end: CGPoint
    public var isKeyboard: Bool
  }

  /// A port's part in the connection being drawn. `candidate` could take it.
  public enum PortRole: Sendable { case source, target, candidate }

  public enum Message: Equatable, Sendable {
    case start(from: String)
    case target(from: String, to: String)
    case connect(from: String, to: String)
    case cancel(from: String)
  }

  public struct Options {
    /// Whether one port can connect to another. A port never connects to itself.
    public var canConnect: (_ from: String, _ to: String) -> Bool = { _, _ in true }
    /// Turns a point on screen into your units, like a viewport's `toCanvas`.
    public var point: (CGPoint) -> CGPoint = { $0 }
    /// How near the pointer must come to a port to snap to it, in points on screen.
    public var radius: CGFloat = 28
    public var label: (String) -> String = { $0 }
    /// What screen readers hear, from the step and what names a port.
    public var message: (Message, _ label: (String) -> String) -> String = Connect.connectMessage
    public init() {}
  }

  public var options: Options
  public private(set) var draft: Draft?
  private unowned let host: any UIHost
  private let ports: () -> [Port]
  private let connect: (String, String, ChangeReason, InputEvent?) -> Bool
  private let drag = Drag()

  /// - Parameters:
  ///   - ports: Every port and where it is. A drag reads them once, as it starts.
  ///   - connect: Makes the connection, for `.drag`, `.connectKey` or `.imperative`, and returns whether it went through.
  public init(host: any UIHost, ports: @escaping () -> [Port],
              connect: @escaping (_ from: String, _ to: String, ChangeReason, InputEvent?) -> Bool, options: Options = Options()) {
    self.host = host
    self.ports = ports
    self.connect = connect
    self.options = options
  }

  public nonisolated static func connectMessage(_ message: Message, _ label: (String) -> String) -> String {
    switch message {
    case .start(let from): "Connecting from \(label(from)). Arrows choose a port, Enter connects, Escape cancels."
    case .target(_, let to): "To \(label(to))."
    case .connect(let from, let to): "Connected \(label(from)) to \(label(to))."
    case .cancel: "Canceled."
    }
  }

  public func role(_ key: String) -> PortRole? {
    guard let draft else { return nil }
    return draft.from == key ? .source : draft.to == key ? .target : canConnect(draft.from, key) ? .candidate : nil
  }

  /// Starts a connection from the keyboard. Returns false when no port could take it.
  @discardableResult public func start(_ from: String) -> Bool {
    let ports = ports()
    guard let port = ports.first(where: { $0.key == from }), ports.contains(where: { canConnect(from, $0.key) }) else { return false }
    setDraft(Draft(from: from, end: options.point(port.center), isKeyboard: true))
    say(.start(from: from))
    return true
  }

  /// Points the connection at a port, or at none.
  @discardableResult public func target(_ to: String?) -> Bool {
    guard var next = draft, to.map({ canConnect(next.from, $0) }) ?? true else { return false }
    next.to = to
    if let port = ports().first(where: { $0.key == to }) { next.end = options.point(port.center) }
    setDraft(next)
    if let to { say(.target(from: next.from, to: to)) }
    return true
  }

  /// Makes the connection the draft points at, and ends it.
  @discardableResult public func commit(_ reason: ChangeReason = .imperative, _ event: InputEvent? = nil) -> Bool {
    let ended = draft
    setDraft(nil)
    guard let ended, let to = ended.to, connect(ended.from, to, reason, event) else { return false }
    say(.connect(from: ended.from, to: to))
    return true
  }

  /// Lets go of the connection without making it.
  public func cancel() {
    drag.stop()
    let ended = draft
    setDraft(nil)
    if let ended, ended.isKeyboard { say(.cancel(from: ended.from)) }
  }

  /// While connecting from the keyboard: arrows go to the nearest port their way that can take it, Enter
  /// or Space connects, Escape and Tab let go.
  public func key(_ input: KeyPress) -> Bool {
    guard let current = draft else { return false }
    if let arrow = input.arrow {
      let ports = ports()
      if let from = ports.first(where: { $0.key == current.to ?? current.from }),
         let next = Self.nearest(from.frame, ports.filter { $0.key != current.to && canConnect(current.from, $0.key) }, arrow) {
        target(next)
      }
      return true
    }
    switch input.key {
    case .enter, .space:
      if current.to != nil, !input.isRepeat { commit(.connectKey, .key(input)) }
      return true
    case .escape:
      cancel()
      return true
    case .tab: cancel()
    default: break
    }
    return false
  }

  /// Drags a loose line out of a port.
  public func pointer(_ input: PointerInput, from key: String) -> Bool {
    drag.pointer(input) {
      guard input.button == 0 else { return nil }
      let targets = ports().filter { canConnect(key, $0.key) }
      setDraft(Draft(from: key, end: options.point(input.location), isKeyboard: false))
      return DragGesture(
        onMove: { [unowned self] sample in
          let at = sample.location, radius = options.radius
          let near = targets.map { (port: $0, distance: hypot($0.center.x - at.x, $0.center.y - at.y)) }
            .filter { $0.distance <= radius }.min { $0.distance < $1.distance }?.port
          setDraft(Draft(from: key, to: near?.key, end: options.point(near?.center ?? at), isKeyboard: false))
        },
        onEnd: { [unowned self] sample, isCanceled in
          if isCanceled { cancel() } else { commit(.drag, sample.event) }
        })
    }
  }

  /// The port nearest a box in a direction. Ones inside a 45° cone come first, and distance to the side
  /// counts double, so one straight ahead beats a closer one off to the side.
  nonisolated static func nearest(_ from: CGRect, _ ports: [Port], _ direction: CGVector) -> String? {
    var best: (key: String, score: CGFloat, inCone: Bool)?
    for port in ports {
      let x = port.frame.midX - from.midX, y = port.frame.midY - from.midY
      let ahead = x * direction.dx + y * direction.dy, aside = abs(direction.dx != 0 ? y : x)
      guard ahead > 0 else { continue }
      let inCone = aside <= ahead, score = ahead + aside * 2
      if best.map({ inCone == $0.inCone ? score < $0.score : inCone }) ?? true { best = (port.key, score, inCone) }
    }
    return best?.key
  }

  private func canConnect(_ from: String, _ to: String) -> Bool { from != to && options.canConnect(from, to) }
  private func say(_ message: Message) { host.announce(options.message(message, options.label), priority: .assertive) }
  private func setDraft(_ next: Draft?) {
    guard next != draft else { return }
    draft = next
    host.invalidate()
  }
}

extension ChangeReason { public static let connectKey: Self = "connect-key" }
