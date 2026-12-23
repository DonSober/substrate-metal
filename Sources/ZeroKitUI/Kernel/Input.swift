// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

public struct Modifiers: OptionSet, Hashable, Sendable {
  public let rawValue: UInt8
  public init(rawValue: UInt8) { self.rawValue = rawValue }
  public static let shift = Modifiers(rawValue: 1)
  public static let control = Modifiers(rawValue: 2)
  public static let option = Modifiers(rawValue: 4)
  public static let command = Modifiers(rawValue: 8)
}

public enum Key: Hashable, Sendable {
  case up, down, left, right, home, end, pageUp, pageDown
  case enter, space, escape, tab, backspace, delete
  case function(Int)
  /// What the key types without modifiers, lowercased, like "a" or "/".
  case character(String)
}

public struct KeyPress: Hashable, Sendable {
  public var key: Key
  /// The text the press types with its modifiers, like "A". Empty for keys that type nothing.
  public var characters: String
  public var modifiers: Modifiers
  public var isRepeat: Bool
  public var time: Double
  public init(_ key: Key, characters: String? = nil, modifiers: Modifiers = [], isRepeat: Bool = false, time: Double = 0) {
    self.key = key
    if let characters { self.characters = characters }
    else if case .character(let text) = key { self.characters = text }
    else { self.characters = key == .space ? " " : "" }
    self.modifiers = modifiers
    self.isRepeat = isRepeat
    self.time = time
  }
}

public struct PointerInput: Hashable, Sendable {
  public enum Phase: Sendable { case down, move, up, cancel, enter, leave }
  public enum Kind: Sendable { case mouse, touch, pen }
  public var phase: Phase
  /// In the canvas's points, top-left origin, like every frame a host reports.
  public var location: CGPoint
  public var kind: Kind
  /// 0 is the primary button, 1 the secondary.
  public var button: Int
  public var clickCount: Int
  public var modifiers: Modifiers
  public var time: Double
  public init(_ phase: Phase, at location: CGPoint, kind: Kind = .mouse, button: Int = 0, clickCount: Int = 1,
              modifiers: Modifiers = [], time: Double = 0) {
    self.phase = phase
    self.location = location
    self.kind = kind
    self.button = button
    self.clickCount = clickCount
    self.modifiers = modifiers
    self.time = time
  }
}

public struct ScrollInput: Hashable, Sendable {
  public enum Phase: Sendable { case began, changed, ended, momentum, discrete }
  /// Positive moves toward the end of the content.
  public var delta: CGVector
  public var location: CGPoint
  public var phase: Phase
  public var modifiers: Modifiers
  public var time: Double
  public init(delta: CGVector, at location: CGPoint, phase: Phase = .discrete, modifiers: Modifiers = [], time: Double = 0) {
    self.delta = delta
    self.location = location
    self.phase = phase
    self.modifiers = modifiers
    self.time = time
  }
}

public struct FocusInput: Hashable, Sendable {
  public var isFocused: Bool
  /// Where focus came from, or where it went. Nil when it left the canvas.
  public var other: PartRef?
  public var source: ChangeSource
  public init(isFocused: Bool, other: PartRef? = nil, source: ChangeSource = .programmatic) {
    self.isFocused = isFocused
    self.other = other
    self.source = source
  }
}

/// What assistive technology asks of a part.
public enum AccessibilityAction: Hashable, Sendable {
  case press, increment, decrement, showMenu, dismiss
  case setValue(String)
  /// One of the part's `Semantics.customActions`, by name.
  case custom(String)
}

public enum InputEvent: Hashable, Sendable {
  case pointer(PointerInput)
  case key(KeyPress)
  case scroll(ScrollInput)
  case focus(FocusInput)
  case accessibility(AccessibilityAction)

  public var source: ChangeSource {
    switch self {
    case .pointer(let input):
      switch input.kind {
      case .mouse: .mouse
      case .touch: .touch
      case .pen: .pen
      }
    case .key: .keyboard
    case .scroll: .mouse
    case .focus(let input): input.source
    case .accessibility: .virtual
    }
  }
}
