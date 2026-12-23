// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

/// A part's role, named as WAI-ARIA names it. The adapter maps it to the platform's.
public enum Role: String, Sendable, CaseIterable {
  case button, link, checkbox, `switch`, radio, radioGroup, slider, spinButton
  case tab, tabList, tabPanel
  case menu, menuBar, menuItem, menuItemCheckbox, menuItemRadio
  case listbox, option, combobox, tree, treeItem
  case grid, row, gridCell, columnHeader, rowHeader, table, cell
  case list, listItem, group, region, toolbar, separator, scrollbar
  case dialog, alertDialog, tooltip, alert, status
  case textField, searchField, textArea
  case progressBar, meter, image, heading, text, form, navigation
}

public enum Axis: Sendable, Hashable { case horizontal, vertical }
public enum LayoutDirection: Sendable, Hashable { case leftToRight, rightToLeft }
public enum CheckedState: Sendable, Hashable { case off, on, mixed }

/// How a part gets focus. `tabStop` is on the Tab path; `programmatic` takes focus only when asked,
/// like the items of a roving group that aren't current; `none` never does.
public enum FocusPolicy: Sendable, Hashable { case none, programmatic, tabStop }

/// What a part means, apart from how it looks. It's what `attrs` is in UI SDK, without the markup,
/// and all that accessibility reads.
public struct Semantics: Equatable, Sendable {
  public var label: String?
  /// The part whose text names this one. Wins over `label`.
  public var labelledBy: PartRef?
  public var describedBy: PartRef?
  public var help: String?
  /// The value as spoken, like "50 percent".
  public var value: String?
  public var placeholder: String?
  public var numericValue: Double?
  public var range: ClosedRange<Double>?
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var isInvalid = false
  public var isBusy = false
  /// Not in the accessibility tree, nor are its children. For decoration.
  public var isHidden = false
  public var isModal = false
  public var isMultiselectable = false
  public var isSelected: Bool?
  public var isExpanded: Bool?
  public var checked: CheckedState?
  /// A toggle button's state.
  public var isPressed: Bool?
  public var hasPopup: Role?
  public var controls: PartRef?
  /// The item that's current while focus stays on this part, like a combobox's highlighted option.
  public var activeDescendant: PartRef?
  public var orientation: Axis?
  public var level: Int?
  /// 1-based, with `setSize`, for lists that draw only some of their items.
  public var position: Int?
  public var setSize: Int?
  public var shortcut: String?
  public var customActions: [String] = []
  public init() {}
  public init(_ build: (inout Semantics) -> Void) { build(&self) }
}
