// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/platform/{position,sides}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, as a pure function of rectangles. The caller asks again whenever it lays out.

import CoreGraphics
import Foundation

/// A side of the anchor. `start` and `end` follow the reading direction.
public enum PopupSide: Sendable, Hashable {
  case top, bottom, left, right, start, end

  public func edge(in direction: LayoutDirection) -> PopupEdge {
    switch self {
    case .top: .top
    case .bottom: .bottom
    case .left: .left
    case .right: .right
    case .start: direction == .rightToLeft ? .right : .left
    case .end: direction == .rightToLeft ? .left : .right
    }
  }
}

/// A side on screen, once logical sides are resolved.
public enum PopupEdge: Sendable, Hashable {
  case top, bottom, left, right
  public var opposite: PopupEdge {
    switch self {
    case .top: .bottom
    case .bottom: .top
    case .left: .right
    case .right: .left
    }
  }
  /// The axis the popup sits on from its anchor.
  public var axis: Axis { self == .top || self == .bottom ? .vertical : .horizontal }
}

/// How a popup lines up along the side it opens on. Above and below, `start` and `end` follow the
/// reading direction.
public enum PopupAlign: Sendable, Hashable { case start, center, end }

/// Where a popup would like to be. It flips to the other side when there isn't room, and shifts
/// along the anchor to stay on screen.
public struct PopupPlacement: Hashable, Sendable {
  public var side: PopupSide
  public var align: PopupAlign
  /// The gap between the anchor and the popup.
  public var sideOffset: CGFloat
  /// A shift along the anchor.
  public var alignOffset: CGFloat
  /// Space to keep from the edges of the viewport.
  public var collisionPadding: CGFloat
  /// Space to keep between the arrow and the popup's corners.
  public var arrowPadding: CGFloat

  public init(side: PopupSide = .bottom, align: PopupAlign = .center, sideOffset: CGFloat = 4, alignOffset: CGFloat = 0,
              collisionPadding: CGFloat = 8, arrowPadding: CGFloat = 6) {
    self.side = side
    self.align = align
    self.sideOffset = sideOffset
    self.alignOffset = alignOffset
    self.collisionPadding = collisionPadding
    self.arrowPadding = arrowPadding
  }
}

/// Where a popup goes.
public struct PopupPosition: Hashable, Sendable {
  /// Its size is the one asked for, cut to `available`.
  public var frame: CGRect
  /// The side it ended up on.
  public var side: PopupEdge
  public var align: PopupAlign
  /// The room it has there. Lay content out within it, scrolling the rest.
  public var available: CGSize
  /// It sits over its anchor, since neither side had room.
  public var isInside: Bool
  /// Where an arrow starts along the edge facing the anchor, from the popup's left or top.
  public var arrowOffset: CGFloat
  /// Where the arrow's tip belongs along that edge, kept clear of the corners.
  public var arrowTip: CGFloat
  /// The arrow stopped short of the anchor's center, at a corner.
  public var isArrowClamped: Bool
  /// The point nearest the anchor to scale from, in the popup's own coordinates.
  public var transformOrigin: CGPoint
}

extension PopupPlacement {
  /// Places a popup of `size` beside `anchor`.
  ///
  /// - Parameters:
  ///   - size: What the popup would take with all the room it wants.
  ///   - viewport: What the popup has to stay in, in the anchor's coordinates.
  ///   - keepsInside: Pass the last position's `isInside` while only the popup's size changes, so one
  ///     that shrinks to fit doesn't jump between beside and inside.
  public func position(
    _ size: CGSize, beside anchor: CGRect, in viewport: CGRect, direction: LayoutDirection = .leftToRight,
    arrow: CGSize = .zero, keepsInside: Bool = false
  ) -> PopupPosition {
    let align = physicalAlign(for: side.edge(in: direction), direction)
    var edge = side.edge(in: direction)
    var point = origin(edge, align, size, anchor)
    let over = overflow(edge, point, size, viewport)
    if over > 0 {
      let other = origin(edge.opposite, align, size, anchor)
      if overflow(edge.opposite, other, size, viewport) < over {
        edge = edge.opposite
        point = other
      }
    }

    let room = viewport.insetBy(dx: min(collisionPadding, viewport.width / 2), dy: min(collisionPadding, viewport.height / 2))
    var available = available(edge, anchor, viewport)
    var isInside = false
    // Beside an anchor at least its size, with room on neither side, it goes on screen inside the anchor.
    if overflow(edge, point, size, viewport) > 0 {
      if edge.axis == .vertical, size.height > 0, anchor.height >= size.height || keepsInside {
        isInside = true
        point.y = Self.clamp(Self.clamp(point.y, room.minY, room.maxY - size.height), anchor.minY, anchor.maxY - size.height)
        available.height = room.height
      } else if edge.axis == .horizontal, size.width > 0, anchor.width >= size.width || keepsInside {
        isInside = true
        point.x = Self.clamp(Self.clamp(point.x, room.minX, room.maxX - size.width), anchor.minX, anchor.maxX - size.width)
        available.width = room.width
      }
    }

    // What doesn't fit is cut, and the popup stays against its anchor.
    let fitted = CGSize(width: min(size.width, available.width), height: min(size.height, available.height))
    if fitted != size {
      let refit = origin(edge, align, fitted, anchor)
      if isInside {
        point = edge.axis == .vertical ? CGPoint(x: refit.x, y: point.y) : CGPoint(x: point.x, y: refit.y)
      } else {
        point = refit
      }
    }

    // Shifts along the anchor to stay on screen, but never past the anchor's far edge, so a popup
    // whose anchor scrolls away leaves with it. An offset that alone takes it past is kept.
    if edge.axis == .vertical {
      let x = Self.clamp(point.x, room.minX, room.maxX - fitted.width)
      if x != point.x { point.x = Self.clamp(x, anchor.minX - fitted.width, anchor.maxX) }
    } else {
      let y = Self.clamp(point.y, room.minY, room.maxY - fitted.height)
      if y != point.y { point.y = Self.clamp(y, anchor.minY - fitted.height, anchor.maxY) }
    }

    let frame = CGRect(origin: point, size: fitted)
    let (offset, tip, clamped) = arrowPlace(anchor, frame, arrow, edge)
    return PopupPosition(
      frame: frame, side: edge, align: self.align, available: available, isInside: isInside,
      arrowOffset: offset, arrowTip: tip, isArrowClamped: clamped,
      transformOrigin: transformOrigin(edge, align, anchor, frame, isInside))
  }

  private func physicalAlign(for edge: PopupEdge, _ direction: LayoutDirection) -> PopupAlign {
    guard direction == .rightToLeft, edge.axis == .vertical else { return align }
    switch align {
    case .start: return .end
    case .center: return .center
    case .end: return .start
    }
  }

  private func origin(_ edge: PopupEdge, _ align: PopupAlign, _ size: CGSize, _ anchor: CGRect) -> CGPoint {
    func along(_ low: CGFloat, _ high: CGFloat, _ length: CGFloat) -> CGFloat {
      switch align {
      case .start: low + alignOffset
      case .center: (low + high) / 2 - length / 2 + alignOffset
      case .end: high - length - alignOffset
      }
    }
    return switch edge {
    case .bottom: CGPoint(x: along(anchor.minX, anchor.maxX, size.width), y: anchor.maxY + sideOffset)
    case .top: CGPoint(x: along(anchor.minX, anchor.maxX, size.width), y: anchor.minY - size.height - sideOffset)
    case .right: CGPoint(x: anchor.maxX + sideOffset, y: along(anchor.minY, anchor.maxY, size.height))
    case .left: CGPoint(x: anchor.minX - size.width - sideOffset, y: along(anchor.minY, anchor.maxY, size.height))
    }
  }

  private func overflow(_ edge: PopupEdge, _ point: CGPoint, _ size: CGSize, _ viewport: CGRect) -> CGFloat {
    switch edge {
    case .bottom: point.y + size.height - (viewport.maxY - collisionPadding)
    case .top: viewport.minY + collisionPadding - point.y
    case .right: point.x + size.width - (viewport.maxX - collisionPadding)
    case .left: viewport.minX + collisionPadding - point.x
    }
  }

  private func available(_ edge: PopupEdge, _ anchor: CGRect, _ viewport: CGRect) -> CGSize {
    var size = CGSize(width: viewport.width - collisionPadding * 2, height: viewport.height - collisionPadding * 2)
    switch edge {
    case .bottom: size.height = viewport.maxY - collisionPadding - (anchor.maxY + sideOffset)
    case .top: size.height = anchor.minY - sideOffset - collisionPadding - viewport.minY
    case .right: size.width = viewport.maxX - collisionPadding - (anchor.maxX + sideOffset)
    case .left: size.width = anchor.minX - sideOffset - collisionPadding - viewport.minX
    }
    return CGSize(width: max(0, size.width), height: max(0, size.height))
  }

  private func arrowPlace(
    _ anchor: CGRect, _ popup: CGRect, _ arrow: CGSize, _ edge: PopupEdge
  ) -> (offset: CGFloat, tip: CGFloat, isClamped: Bool) {
    let isVertical = edge.axis == .vertical
    let length = isVertical ? arrow.width : arrow.height
    let whole = isVertical ? popup.width : popup.height
    let center = isVertical ? anchor.midX - popup.minX : anchor.midY - popup.minY
    let ideal = center - length / 2
    let offset = max(arrowPadding, min(ideal, whole - length - arrowPadding))
    let tip = min(max(center, arrowPadding), max(arrowPadding, whole - arrowPadding))
    return (Self.round(offset), Self.round(tip), abs(offset - ideal) > 0.5)
  }

  private func transformOrigin(
    _ edge: PopupEdge, _ align: PopupAlign, _ anchor: CGRect, _ popup: CGRect, _ isInside: Bool
  ) -> CGPoint {
    func along(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
      switch align {
      case .start: low
      case .center: (low + high) / 2
      case .end: high
      }
    }
    // Inside its anchor, a popup grows from its own edge, since the anchor's is past it.
    let point = switch edge {
    case .bottom: CGPoint(x: along(anchor.minX, anchor.maxX), y: isInside ? popup.minY : anchor.maxY)
    case .top: CGPoint(x: along(anchor.minX, anchor.maxX), y: isInside ? popup.maxY : anchor.minY)
    case .right: CGPoint(x: isInside ? popup.minX : anchor.maxX, y: along(anchor.minY, anchor.maxY))
    case .left: CGPoint(x: isInside ? popup.maxX : anchor.minX, y: along(anchor.minY, anchor.maxY))
    }
    return CGPoint(x: Self.round(point.x - popup.minX), y: Self.round(point.y - popup.minY))
  }

  /// `low` wins when the range is empty.
  private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
    min(max(value, low), max(low, high))
  }
  private static func round(_ value: CGFloat) -> CGFloat { (value + 0.5).rounded(.down) }
}
