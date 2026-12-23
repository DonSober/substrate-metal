// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/menu/{menu,menu-api,menu-parts}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Upstream's context area is a part of its menu; here it's a primitive of its own.

import CoreGraphics
import Foundation

/// What an area takes. Several can share one menu, told apart by key, like the rows of a list.
public struct ContextMenuAreaProps {
  /// Handed to the menu's `entries`, like the row that was pressed.
  public var payload: AnyHashable?
  public var isDisabled: Bool
  public init(payload: AnyHashable? = nil, isDisabled: Bool = false) {
    self.payload = payload
    self.isDisabled = isDisabled
  }
}

@MainActor public final class ContextMenuApi: MenuTreeApi {
  public let tree: MenuTree
  private let host: any UIHost
  init(_ context: PrimitiveContext<MenuOptions, MenuState>) {
    host = context.host
    tree = MenuTree(context, kind: .contextMenu) { $0 }
    tree.popup.rules.opensFromArea = true
    // One that lands on an area moves the menu there instead.
    tree.popup.rules.ignoresOutsidePress = { [unowned context] event in
      guard case .pointer(let input) = event, Self.isSecondary(input) else { return false }
      return context.elements("area").contains {
        $0.frame.contains(input.location) && context.props("area", $0.ref.key, as: ContextMenuAreaProps.self)?.isDisabled == false
      }
    }
  }

  static func isSecondary(_ input: PointerInput) -> Bool {
    input.button == 1 || input.button == 0 && input.modifiers.contains(.control)
  }

  fileprivate func press(_ area: PartRef, _ props: ContextMenuAreaProps, _ input: PointerInput) {
    tree.open(PopupOpenRequest(
      reason: .triggerPress, event: .pointer(input), opener: .pointer, trigger: area.key, payload: props.payload,
      anchor: .point(input.location)), focus: .content)
    tree.press = MenuTree.Press(start: input, owner: area, trigger: nil, opens: true)
  }
  /// From the keyboard or a screen reader, it opens at what has focus in the area, or at the area.
  fileprivate func open(_ area: PartRef, _ props: ContextMenuAreaProps, _ event: InputEvent) {
    let focused = host.focused.flatMap { host.isInside($0, area) ? $0 : nil }
    tree.open(PopupOpenRequest(
      reason: .triggerPress, event: event, opener: .keyboard, trigger: area.key, payload: props.payload,
      anchor: .part(focused ?? area)), focus: .first)
  }
}

extension PopupKind {
  /// Opens at the pointer.
  public static let contextMenu: PopupKind = {
    var kind = menu
    kind.openers = []
    kind.placement = PopupPlacement(align: .start, sideOffset: 0)
    return kind
  }()
}

@MainActor public struct ContextMenuSlots {
  typealias Parts = MenuParts<ContextMenuApi>
  /// What a secondary press, Control-click, Shift-F10, Control-Return or VoiceOver's "show menu"
  /// opens the menu on. Presses inside go to the parts there as always.
  public let area = Slot<MenuState, ContextMenuApi, ContextMenuAreaProps>(
    "area",
    semantics: { part in Semantics { $0.hasPopup = part.props.isDisabled ? nil : .menu } },
    onKey: { part, input in
      let opens = input.key == .function(10) && input.modifiers == .shift || input.key == .enter && input.modifiers == .control
      guard opens, !part.props.isDisabled else { return false }
      part.api.open(part.ref, part.props, .key(input))
      return true
    },
    onPointer: { part, input in
      switch input.phase {
      case .down:
        guard ContextMenuApi.isSecondary(input), !part.props.isDisabled else { return false }
        part.api.press(part.ref, part.props, input)
        return true
      case .move, .up, .cancel:
        guard part.api.tree.press?.owner == part.ref else { return false }
        part.api.tree.dragged(input)
        return true
      case .enter, .leave: return false
      }
    },
    onAction: { part, action in
      guard action == .showMenu, !part.props.isDisabled else { return false }
      part.api.open(part.ref, part.props, .accessibility(action))
      return true
    },
    bind: { part in
      let (host, ref, first) = (part.host, part.ref, part.props)
      let props = { [unowned host] in
        (host.part(ref) as? Part<MenuState, ContextMenuApi, ContextMenuAreaProps>)?.props ?? first
      }
      return part.api.popup.bindTrigger(ref, key: part.key, payload: { props().payload }, isDisabled: { props().isDisabled })
    })
  public let content = Parts.content()
  public let item = Parts.item()
  public let indicator = Parts.indicator()
  public let shortcut = Parts.shortcut()
  public let group = Parts.group()
  public let groupLabel = Parts.groupLabel()
  public let separator = Parts.separator()
}

/// A menu that opens where an area is pressed with the secondary button. Its `entries` get the
/// area's payload, so one menu can serve every row of a list.
@MainActor public let contextMenu = definePrimitive(
  name: "contextMenu",
  state: { (options: MenuOptions) in MenuState(options.popup, kind: .contextMenu) },
  sync: { options, state in state.popup.sync(options.popup, kind: .contextMenu) },
  api: ContextMenuApi.init, slots: ContextMenuSlots())
