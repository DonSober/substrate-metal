// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/direct-manipulation/preview.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import CoreGraphics
import Foundation

/// Trying an option before choosing it: a theme, a font, a layout. Render `current ?? value`. A pointer
/// can press an option and slide across the others, each previewing in turn; letting go on one chooses
/// it, and off them puts things back. From the keyboard, call `show` with `.listNavigation` as focus
/// moves through the options; Enter or Space keeps one and Escape puts things back.
@MainActor public final class Preview {
  public struct Options {
    /// Hears each new preview, and nil as it ends, with `.itemHover`, `.listNavigation`, `.escapeKey`,
    /// `.focusOut`, `.itemPress` or `.imperative`. Return false to refuse it.
    public var onChange: (String?, ChangeReason, InputEvent?) -> Bool = { _, _, _ in true }
    /// Whether an option can't be previewed or chosen.
    public var isDisabled: (String) -> Bool = { _ in false }
    public var label: (String) -> String = { $0 }
    /// What screen readers hear when the keyboard previews one, from its label.
    public var message: (String) -> String = Preview.message
    public init() {}
  }

  public var options: Options
  /// The previewed option. The chosen one previews as nothing.
  public private(set) var current: String?
  private unowned let host: any UIHost
  private let items: () -> [(key: String, frame: CGRect)]
  private let value: () -> String?
  private let choice: (String, InputEvent?) -> Bool
  private let drag = Drag()

  /// - Parameters:
  ///   - items: The options on screen and where. Read once per press.
  ///   - value: The chosen option now.
  ///   - choose: Chooses one, and returns whether it went through.
  public init(host: any UIHost, items: @escaping () -> [(key: String, frame: CGRect)], value: @escaping () -> String?,
              choose: @escaping (String, InputEvent?) -> Bool, options: Options = Options()) {
    self.host = host
    self.items = items
    self.value = value
    choice = choose
    self.options = options
  }

  public nonisolated static func message(_ label: String) -> String { "Previewing \(label). Enter to keep it." }

  /// A pointer is pressed and sliding across the options.
  public var isSliding: Bool { drag.isDragging }

  /// Shows an option without choosing it. The chosen option and disabled ones show as nothing.
  @discardableResult public func show(_ key: String?, _ reason: ChangeReason = .imperative, _ event: InputEvent? = nil) -> Bool {
    let next = key.flatMap { options.isDisabled($0) || $0 == value() ? nil : $0 }
    guard next != current, options.onChange(next, reason, event) else { return false }
    current = next
    host.invalidate()
    if let next, reason == .listNavigation { host.announce(options.message(options.label(next))) }
    return true
  }

  /// Puts things back.
  @discardableResult public func clear(_ reason: ChangeReason = .imperative, _ event: InputEvent? = nil) -> Bool {
    current != nil && show(nil, reason, event)
  }

  /// Chooses the previewed option, or `key`, and ends the preview.
  @discardableResult public func choose(_ key: String? = nil, _ event: InputEvent? = nil) -> Bool {
    guard let target = key ?? current, !options.isDisabled(target) else { return false }
    let done = choice(target, event)
    clear(.itemPress, event)
    return done
  }

  /// Starts a press and slide from an option.
  public func pointer(_ input: PointerInput, on key: String) -> Bool {
    drag.pointer(input) {
      guard input.button == 0 else { return nil }
      let items = items()
      func under(_ point: CGPoint) -> String? { items.first { $0.frame.contains(point) }?.key }
      show(key, .itemHover, .pointer(input))
      return DragGesture(
        onMove: { [unowned self] in show(under($0.location), .itemHover, $0.event) },
        onEnd: { [unowned self] sample, isCanceled in
          let landed = isCanceled ? nil : under(sample.location)
          if let landed, landed != value(), !options.isDisabled(landed) { choose(landed, sample.event) }
          else { clear(landed == nil ? .focusOut : .itemPress, sample.event) }
        })
    }
  }

  /// Enter or Space keeps the preview, or chooses `key`; Escape puts things back.
  public func key(_ input: KeyPress, on key: String) -> Bool {
    switch input.key {
    case .enter, .space:
      if !input.isRepeat { choose(current ?? key, .key(input)) }
      return true
    case .escape: return clear(.escapeKey, .key(input))
    default: return false
    }
  }

  public func cancel() { drag.cancel() }
}
