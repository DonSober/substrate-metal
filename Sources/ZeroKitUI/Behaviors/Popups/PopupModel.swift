// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/popups/{popup,popup-behavior,popup-presets,popup-hover-presets,create-popup}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Times are in seconds. What upstream reads from the content's props is in the options.

import CoreGraphics
import Foundation

/// What an open popup does to everything around it.
public enum PopupModality: Sendable, Hashable {
  /// The rest stays usable.
  case none
  /// An outside press only closes the popup, and reaches nothing else.
  case pointer
  /// Tab stays inside, and the rest stays usable.
  case trapsFocus
  /// Both, and nothing outside takes input or focus.
  case full

  public var consumesOutsidePress: Bool { self == .pointer || self == .full }
  public var trapsFocus: Bool { self == .trapsFocus || self == .full }
}

/// How a kind of popup behaves. Start from one of the presets and change what differs.
public struct PopupKind: Sendable {
  /// How Tab moves through it.
  public enum Tab: Sendable {
    /// Closes it, and focus moves on from the trigger, like a menu.
    case closes
    /// Goes from the trigger into the popup and on to what follows the trigger. When the popup
    /// traps focus, Tab wraps inside it instead.
    case flows
    /// Does what it does anywhere.
    case native
  }
  /// What opens it, besides code.
  public struct Openers: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let press = Openers(rawValue: 1)
    public static let hover = Openers(rawValue: 2)
    public static let focus = Openers(rawValue: 4)
  }

  public var role: Role?
  public var modality: PopupModality = .none
  public var tab: Tab = .closes
  public var openers: Openers = .press
  /// Where it goes beside its anchor. Nil for one that isn't placed, like a dialog.
  public var placement: PopupPlacement? = PopupPlacement()
  /// Seconds the pointer rests on the trigger before it opens.
  public var delay = 0.3
  /// Seconds before it closes once the pointer has left.
  public var closeDelay = 0.0
  /// Seconds keyboard focus rests on the trigger before it opens. `delay` when nil.
  public var focusDelay: Double?
  /// One is open at a time, the next opening at once while one is warm.
  public var sharesWarmth = false
  public var closesOnWindowBlur = true
  /// Whether focus moving out of a popup that `flows` closes it.
  public var closesOnFocusLoss = true
  /// An outside press it hears goes no further, so the popups beneath stay open.
  public var shieldsBeneath = false
  /// Whether focus moves in when it's open from the start.
  public var focusesFromStart = false
  /// Whether it ever moves focus: in as it opens, back as it closes. A tooltip never does.
  public var movesFocus = true
  /// Whether a close returns focus when nobody says. False for a list whose focus stays in a text field.
  public var returnsFocus = true
  /// Whether `isDismissible` can refuse a dismissal. Hover content always can be dismissed (WCAG 1.4.13).
  public var refusesDismissal = true
  /// Counts among the popups stacked above another, for looks like a dialog receding.
  public var stacks = false

  public init(role: Role? = nil) { self.role = role }

  /// Rich content beside its trigger. Part of the Tab order, and open while the window isn't key.
  public static let popover: PopupKind = {
    var kind = PopupKind(role: .dialog)
    kind.tab = .flows
    kind.closesOnWindowBlur = false
    return kind
  }()

  /// Waits for the user whatever has focus.
  public static let dialog: PopupKind = {
    var kind = PopupKind(role: .dialog)
    kind.modality = .full
    kind.tab = .flows
    kind.placement = nil
    kind.closesOnWindowBlur = false
    kind.closesOnFocusLoss = false
    kind.shieldsBeneath = true
    kind.focusesFromStart = true
    kind.stacks = true
    return kind
  }()

  public static let alertDialog: PopupKind = {
    var kind = dialog
    kind.role = .alertDialog
    return kind
  }()

  /// Describes its trigger, and never takes focus.
  public static let tooltip: PopupKind = {
    var kind = PopupKind(role: .tooltip)
    kind.tab = .native
    kind.openers = [.hover, .focus]
    kind.placement = PopupPlacement(side: .top)
    kind.delay = 0.6
    kind.focusDelay = 0
    kind.sharesWarmth = true
    kind.movesFocus = false
    kind.refusesDismissal = false
    return kind
  }()

  /// A list of commands. An outside press only closes it, and Tab closes it and moves on.
  public static let menu: PopupKind = {
    var kind = PopupKind(role: .menu)
    kind.modality = .pointer
    kind.placement = PopupPlacement(align: .start)
    return kind
  }()

  /// Opens beside an item of another menu, which closes it.
  public static let submenu: PopupKind = {
    var kind = menu
    kind.openers = []
    kind.placement = PopupPlacement(side: .end, align: .start, sideOffset: 0)
    kind.closesOnWindowBlur = false
    return kind
  }()

  /// Options to pick from, under the button that shows the picked one.
  public static let select: PopupKind = {
    var kind = menu
    kind.role = .listbox
    return kind
  }()

  /// Options for the text field they open from, where focus stays.
  public static let combobox: PopupKind = {
    var kind = PopupKind(role: .listbox)
    kind.tab = .native
    kind.placement = PopupPlacement(align: .start)
    kind.movesFocus = false
    kind.returnsFocus = false
    return kind
  }()

  /// A passing preview of what a link points to. Tab goes from the link into it.
  public static let hoverCard: PopupKind = {
    var kind = PopupKind()
    kind.tab = .flows
    kind.openers = [.hover, .focus]
    kind.delay = 0.6
    kind.closeDelay = 0.3
    kind.refusesDismissal = false
    return kind
  }()
}

/// What a popup is placed against when that isn't its trigger.
public enum PopupAnchor {
  case part(PartRef)
  /// Like the pointer, for a context menu.
  case point(CGPoint)
  /// Read on every layout, so it can move, like a caret.
  case rect(@MainActor () -> CGRect?)
}

/// Where focus goes as a popup opens. Hover never moves it, and touch focuses the content itself
/// unless this names something.
public enum PopupInitialFocus {
  /// What the popup prefers, else its first Tab stop, else the content itself.
  case automatic
  case content
  /// Stays where it is, like in the text field of a combobox.
  case none
  case part(@MainActor () -> PartRef?)
}

/// Where focus goes as a popup closes while it has focus.
public enum PopupFinalFocus {
  /// The trigger, else what had focus before, else what was near the trigger.
  case trigger
  case none
  case part(@MainActor () -> PartRef?)
}

/// How a popup was last opened. Decides where focus goes.
public enum PopupOpener: Sendable {
  case pointer, touch, keyboard, hover, imperative
  /// It was open from the start.
  case initial

  public init(_ event: InputEvent?) {
    switch event?.source {
    case .mouse, .pen: self = .pointer
    case .touch: self = .touch
    // A screen reader's press moves focus in, like a key.
    case .keyboard, .virtual: self = .keyboard
    case .programmatic, .agent, nil: self = .imperative
    }
  }
}

/// When a close gives focus back.
public enum PopupFocusReturn: Sendable {
  case never, now
  /// Once the input that closed it is over, unless that moved focus or opened something, like a
  /// press on another control or a menu item that opens a dialog.
  case afterInput
}

/// How a popup closed.
public struct PopupResult {
  /// `Popup.unmounted` when its instance was destroyed while it was open.
  public var reason: ChangeReason
  public var source: ChangeSource
  /// What closed it reported, like the `value` of a Close part.
  public var value: AnyHashable?
}

/// The options every popup takes.
public struct PopupOptions {
  public var open: Control<Bool>
  /// Runs once opening or closing has finished, after any animation.
  public var onOpenChangeComplete: (@MainActor (Bool) -> Void)?
  /// Runs when a trigger or an open from code brings another payload. Another trigger taking over
  /// the open popup changes only this. Canceling keeps the previous one.
  public var onPayloadChange: (@MainActor (AnyHashable?, ChangeDetails) -> Void)?
  /// The kind's when nil.
  public var modality: PopupModality?
  public var placement: PopupPlacement?
  /// The trigger when nil. An anchor passed as it opens wins for that open.
  public var anchor: PopupAnchor?
  /// Whether resting the pointer on the trigger opens one that a press opens.
  public var opensOnHover = false
  /// Seconds. The kind's when nil.
  public var delay: Double?
  public var closeDelay: Double?
  /// Stops triggers from opening it. Code still can.
  public var isDisabled = false
  /// Whether Escape, an outside press or focus leaving can close it. Triggers, Close parts and code always can.
  public var isDismissible = true
  /// Hears a dismissal that was refused, made on purpose. Ask "Discard changes?" here.
  public var onDismissAttempt: (@MainActor (ChangeReason, InputEvent?) -> Void)?
  public var initialFocus = PopupInitialFocus.automatic
  public var finalFocus = PopupFinalFocus.trigger
  /// The longest its enter and exit animations take. See `Presence`.
  public var animation = Presence.Durations()
  /// Names the content when it has no title.
  public var label: String?

  public init(
    open: Control<Bool> = Control(initial: false), modality: PopupModality? = nil, placement: PopupPlacement? = nil,
    anchor: PopupAnchor? = nil, opensOnHover: Bool = false, delay: Double? = nil, closeDelay: Double? = nil,
    isDisabled: Bool = false, isDismissible: Bool = true, animation: Presence.Durations = .init(), label: String? = nil
  ) {
    self.open = open
    self.modality = modality
    self.placement = placement
    self.anchor = anchor
    self.opensOnHover = opensOnHover
    self.delay = delay
    self.closeDelay = closeDelay
    self.isDisabled = isDisabled
    self.isDismissible = isDismissible
    self.animation = animation
    self.label = label
  }
}

public struct PopupState: Equatable {
  /// False as soon as it starts closing, while it still animates out.
  public var open: Bool
  public internal(set) var phase: Presence.Phase
  /// The key of the trigger that opened it last.
  public internal(set) var trigger: String?
  /// What that trigger, or the code that opened it, handed the content.
  public internal(set) var payload: AnyHashable?
  public internal(set) var modality: PopupModality
  /// Opened without its delay, since another was warm. Animations can skip.
  public internal(set) var isInstant = false
  /// It opened from inside another popup of its kind.
  public internal(set) var isNested = false
  /// How many are open above it, one from inside the other.
  public internal(set) var stack = 0

  @MainActor public init(_ options: PopupOptions, kind: PopupKind) {
    open = options.open.start
    phase = open ? .shown : .hidden
    modality = options.modality ?? kind.modality
  }

  /// For a primitive's `sync`.
  @MainActor public mutating func sync(_ options: PopupOptions, kind: PopupKind) {
    options.open.sync(&open)
    modality = options.modality ?? kind.modality
  }

  /// Whether its parts should be rendered.
  public var isMounted: Bool { open || phase.isMounted }
  /// Whether it's open from the trigger with this key.
  public func isOpen(from key: String) -> Bool { open && (trigger == nil || trigger == key) }
}

/// Options that hold a popup's, for `Popup` to read.
@MainActor public protocol PopupOptionsProviding { var popup: PopupOptions { get } }
/// State that holds a popup's, for `Popup` to write.
public protocol PopupStateProviding: Equatable { var popup: PopupState { get set } }

extension PopupOptions: PopupOptionsProviding { public var popup: PopupOptions { self } }
extension PopupState: PopupStateProviding {
  public var popup: PopupState {
    get { self }
    set { self = newValue }
  }
}
