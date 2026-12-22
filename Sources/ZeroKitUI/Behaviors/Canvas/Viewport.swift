// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/canvas/viewport.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A trackpad pinch has its own entry, since the Mac doesn't send it as Control with the wheel.

import CoreGraphics
import Foundation

/// A window onto a canvas larger than the screen: a node editor, a whiteboard. Items keep plain canvas
/// positions; the renderer applies `transform` to all of them at once. A wheel or trackpad pans, with
/// Command or Control it zooms at the pointer, a pinch zooms, a drag on empty space pans, and `+`, `-`
/// and `0` zoom from the keyboard.
@MainActor public final class Viewport {
  /// Where the canvas sits: its origin from the surface's top left, in points, and its scale.
  public struct Transform: Equatable, Sendable {
    public var x: CGFloat
    public var y: CGFloat
    public var zoom: CGFloat
    public init(x: CGFloat = 0, y: CGFloat = 0, zoom: CGFloat = 1) {
      self.x = x
      self.y = y
      self.zoom = zoom
    }
  }

  /// Points on screen to keep clear around what `fit` and `reveal` show.
  public struct Padding: Equatable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat
    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
      self.top = top
      self.left = left
      self.bottom = bottom
      self.right = right
    }
    public init(_ all: CGFloat) { self.init(top: all, left: all, bottom: all, right: all) }
  }

  public struct Options {
    public var minZoom: CGFloat = 0.1
    public var maxZoom: CGFloat = 4
    /// Hears each move before it happens, with `.wheel`, `.pinch`, `.drag`, `.zoomKey`, `.focusIn` or
    /// `.imperative`. Return false to refuse it. An owner that keeps the transform itself refuses, then
    /// calls `sync` with its own.
    public var onChange: (Transform, ChangeReason, InputEvent?) -> Bool = { _, _, _ in true }
    /// A press on empty space that didn't move, like to clear a selection.
    public var onTap: ((PointerInput) -> Void)?
    /// What screen readers hear after a zoom key.
    public var message: (_ zoom: CGFloat) -> String = Viewport.message
    public init() {}
  }

  public var options: Options
  public private(set) var transform: Transform
  /// Space is down, so a press anywhere pans, on an item too. Whoever hears key-ups sets it.
  public var isPanKeyHeld = false { didSet { if isPanKeyHeld != oldValue { host.invalidate() } } }
  private unowned let host: any UIHost
  private let surface: () -> CGRect
  private let drag = Drag()
  private var hasPanned = false

  /// `surface` is where the canvas shows on screen.
  public init(host: any UIHost, surface: @escaping () -> CGRect, transform: Transform = Transform(), options: Options = Options()) {
    self.host = host
    self.surface = surface
    self.transform = transform
    self.options = options
  }

  public nonisolated static func message(_ zoom: CGFloat) -> String { "Zoom \(Int((zoom * 100).rounded()))%" }

  /// A drag is panning it now, or Space is down so one would: show a grab cursor.
  public var isPanning: Bool { isPanKeyHeld || hasPanned }

  // MARK: Coordinates

  /// A point on screen in canvas units.
  public func toCanvas(_ point: CGPoint) -> CGPoint {
    let box = surface()
    return CGPoint(x: (point.x - box.minX - transform.x) / transform.zoom, y: (point.y - box.minY - transform.y) / transform.zoom)
  }

  public func toScreen(_ point: CGPoint) -> CGPoint {
    let box = surface()
    return CGPoint(x: point.x * transform.zoom + transform.x + box.minX, y: point.y * transform.zoom + transform.y + box.minY)
  }

  public func toCanvas(_ frame: CGRect) -> CGRect {
    CGRect(origin: toCanvas(frame.origin), size: CGSize(width: frame.width / transform.zoom, height: frame.height / transform.zoom))
  }

  public func toScreen(_ rect: CGRect) -> CGRect {
    CGRect(origin: toScreen(rect.origin), size: CGSize(width: rect.width * transform.zoom, height: rect.height * transform.zoom))
  }

  /// The part of the canvas on screen now.
  public var visible: CGRect { toCanvas(surface()) }

  // MARK: Moving

  /// Takes an owner's transform as it is, without asking.
  public func sync(_ transform: Transform) {
    guard transform != self.transform else { return }
    self.transform = transform
    host.invalidate()
  }

  /// Moves to a transform, with the zoom kept in bounds. Returns whether it went through, as each of these does.
  @discardableResult public func move(to next: Transform, _ reason: ChangeReason = .imperative, _ event: InputEvent? = nil) -> Bool {
    let next = Transform(x: next.x, y: next.y, zoom: clamped(next.zoom))
    guard next != transform, options.onChange(next, reason, event) else { return false }
    sync(next)
    return true
  }

  /// Pans by points on screen.
  @discardableResult public func pan(by offset: CGVector, _ reason: ChangeReason = .imperative, _ event: InputEvent? = nil) -> Bool {
    move(to: Transform(x: transform.x + offset.dx, y: transform.y + offset.dy, zoom: transform.zoom), reason, event)
  }

  /// Zooms to a scale, keeping the canvas point under a point on screen still: the surface's center by default.
  @discardableResult public func zoom(to zoom: CGFloat, at point: CGPoint? = nil, _ reason: ChangeReason = .imperative, _ event: InputEvent? = nil) -> Bool {
    let box = surface(), next = clamped(zoom), k = next / transform.zoom
    let x = (point?.x ?? box.midX) - box.minX, y = (point?.y ?? box.midY) - box.minY
    return move(to: Transform(x: x - (x - transform.x) * k, y: y - (y - transform.y) * k, zoom: next), reason, event)
  }

  /// Zooms by a factor, like 1.2 in and 1 / 1.2 out.
  @discardableResult public func zoom(by factor: CGFloat, at point: CGPoint? = nil, _ reason: ChangeReason = .imperative, _ event: InputEvent? = nil) -> Bool {
    zoom(to: transform.zoom * factor, at: point, reason, event)
  }

  /// Shows a canvas box whole, centered in the room `padding` leaves, zooming in no further than `maxZoom`.
  @discardableResult public func fit(_ rect: CGRect, padding: Padding = Padding(32), maxZoom: CGFloat = 1, _ reason: ChangeReason = .imperative) -> Bool {
    let box = surface()
    let roomX = box.width - padding.left - padding.right, roomY = box.height - padding.top - padding.bottom
    let width = max(rect.width, 1), height = max(rect.height, 1)
    let zoom = clamped(min(roomX / width, roomY / height, maxZoom))
    return move(to: Transform(
      x: padding.left + roomX / 2 - (rect.minX + width / 2) * zoom,
      y: padding.top + roomY / 2 - (rect.minY + height / 2) * zoom, zoom: zoom), reason)
  }

  /// Pans the least that brings a canvas box into view, like the one that just took focus.
  @discardableResult public func reveal(_ rect: CGRect, padding: Padding = Padding(24), _ reason: ChangeReason = .focusIn) -> Bool {
    let zoom = transform.zoom, seen = visible
    func shift(_ low: CGFloat, _ high: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
      if high - low > to - from { return (from + to) / 2 - (low + high) / 2 }
      return low < from ? from - low : high > to ? to - high : 0
    }
    let dx = shift(rect.minX, rect.maxX, seen.minX + padding.left / zoom, seen.maxX - padding.right / zoom)
    let dy = shift(rect.minY, rect.maxY, seen.minY + padding.top / zoom, seen.maxY - padding.bottom / zoom)
    return (dx != 0 || dy != 0) && pan(by: CGVector(dx: dx * zoom, dy: dy * zoom), reason)
  }

  // MARK: Input

  /// Pans, or zooms at the pointer with Command or Control.
  public func scroll(_ input: ScrollInput) -> Bool {
    if input.modifiers.isDisjoint(with: [.command, .control]) {
      pan(by: CGVector(dx: -input.delta.dx, dy: -input.delta.dy), .wheel, .scroll(input))
    } else {
      zoom(by: exp(-min(50, max(-50, input.delta.dy)) * 0.01), at: input.location, .wheel, .scroll(input))
    }
    return true
  }

  /// A trackpad pinch: `factor` is how much larger the fingers ask for since the last event, like 1.02.
  public func pinch(_ factor: CGFloat, at point: CGPoint) { zoom(by: factor, at: point, .pinch) }

  /// Whether a press should pan even on an item: with the middle button, or while Space is down. Items
  /// ask before they take one.
  public func isPanPress(_ input: PointerInput) -> Bool { input.button == 2 || (isPanKeyHeld && input.button == 0) }

  /// Pans while a pointer drags the surface. For presses on empty space, which reach the surface when no
  /// item takes them.
  public func pointer(_ input: PointerInput) -> Bool {
    drag.pointer(input) {
      let start = transform
      return DragGesture(
        buttons: [0, 2],
        onMove: { [unowned self] sample in
          let by = sample.translation
          if !hasPanned { hasPanned = max(abs(by.dx), abs(by.dy)) >= Drag.threshold }
          move(to: Transform(x: start.x + by.dx, y: start.y + by.dy, zoom: start.zoom), .drag, sample.event)
        },
        onEnd: { [unowned self] sample, isCanceled in
          let wasTap = !hasPanned && !isCanceled
          hasPanned = false
          host.invalidate()
          if wasTap { options.onTap?(sample.input) }
        })
    }
  }

  /// `+` and `-` zoom at the center, or at `point`, and `0` goes back to 100%.
  public func key(_ input: KeyPress, at point: CGPoint? = nil) -> Bool {
    guard !input.isShortcut else { return false }
    let done: Bool
    switch input.characters {
    case "+", "=": done = zoom(by: 1.25, at: point, .zoomKey, .key(input))
    case "-", "_": done = zoom(by: 0.8, at: point, .zoomKey, .key(input))
    case "0": done = zoom(to: 1, at: point, .zoomKey, .key(input))
    default: return false
    }
    if done { host.announce(options.message(transform.zoom)) }
    return true
  }

  /// Ends a pan where it is.
  public func cancel() { drag.cancel() }

  private func clamped(_ zoom: CGFloat) -> CGFloat { min(options.maxZoom, max(options.minZoom, zoom)) }
}

extension ChangeReason {
  public static let zoomKey: Self = "zoom-key"
  public static let pinch: Self = "pinch"
}
