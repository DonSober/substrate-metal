// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/resizable/{resizable-layout,resizable-storage}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with rem sizes left out and the frames worked out here, since no CSS lays panels out.

import CoreGraphics
import Foundation

/// A panel's size: a share of the space panels have, from 0 to 100, or points, which keep their size as
/// the group's changes.
public enum ResizableSize: Hashable, Sendable {
  case percent(Double)
  case points(Double)

  /// In percent of `space`, or nil for points before the group is measured.
  func percent(of space: Double) -> Double? {
    switch self {
    case .percent(let value): value
    case .points(let value): space > 0 ? value / space * 100 : nil
    }
  }
}

/// A panel and the handle after it.
public struct ResizablePanel: Equatable, Sendable {
  public var id: String
  /// Where it starts. Panels without one share what's left evenly.
  public var defaultSize: ResizableSize?
  /// The smallest it gets while open.
  public var minSize: ResizableSize
  public var maxSize: ResizableSize
  /// Lets it collapse below its minimum to `collapsedSize`: by dragging past half the way there, with
  /// Enter or a double-click on its handle, or from code.
  public var isCollapsible: Bool
  /// At 0 the panel leaves the tree while collapsed.
  public var collapsedSize: ResizableSize
  /// Stops the handle after this panel. Moves of the others stop at it too.
  public var isHandleDisabled: Bool
  /// What the handle after it is called, like "Resize sidebar".
  public var handleLabel: String?
  public init(_ id: String, defaultSize: ResizableSize? = nil, minSize: ResizableSize = .percent(0),
              maxSize: ResizableSize = .percent(100), isCollapsible: Bool = false, collapsedSize: ResizableSize = .percent(0),
              isHandleDisabled: Bool = false, handleLabel: String? = nil) {
    self.id = id
    self.defaultSize = defaultSize
    self.minSize = minSize
    self.maxSize = maxSize
    self.isCollapsible = isCollapsible
    self.collapsedSize = collapsedSize
    self.isHandleDisabled = isHandleDisabled
    self.handleLabel = handleLabel
  }
}

/// How panels share a group, in percent. Every function here is pure.
public enum ResizableLayout {
  static let epsilon = 1e-6
  static func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < epsilon }
  static func same(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { same($0, $1) } }
  private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), high) }

  /// What a panel allows, in percent.
  struct Limits: Equatable, Sendable {
    var min = 0.0
    var max = 100.0
    var isCollapsible = false
    /// At most `min`.
    var collapsed = 0.0
    var initial: Double?

    init(min: Double = 0, max: Double = 100, isCollapsible: Bool = false, collapsed: Double = 0, initial: Double? = nil) {
      self.min = min
      self.max = max
      self.isCollapsible = isCollapsible
      self.collapsed = collapsed
      self.initial = initial
    }

    init(_ panel: ResizablePanel, space: Double) {
      min = clamp(panel.minSize.percent(of: space) ?? 0, 0, 100)
      max = clamp(panel.maxSize.percent(of: space) ?? 100, min, 100)
      isCollapsible = panel.isCollapsible
      collapsed = clamp(panel.collapsedSize.percent(of: space) ?? 0, 0, min)
      initial = panel.defaultSize?.percent(of: space).map { clamp($0, 0, 100) }
    }

    /// The smallest it gets: collapsed if it can, else its minimum.
    var lowest: Double { isCollapsible ? collapsed : min }
    func isCollapsed(_ size: Double) -> Bool { isCollapsible && size <= collapsed + epsilon && collapsed < min }
    func allows(_ size: Double) -> Bool {
      (size >= min - epsilon && size <= max + epsilon) || (isCollapsible && same(size, collapsed))
    }

    /// The size it takes when asked for `target`, coming from `current`. Between collapsed and the
    /// minimum it snaps to one or the other once the target crosses `threshold` of the way. Pointers use
    /// half; keys use all of it, so one step past the minimum collapses and one step out opens.
    func settled(_ target: Double, from current: Double, _ threshold: Double = 0.5) -> Double {
      if target >= min - epsilon { return clamp(target, min, max) }
      guard isCollapsible else { return min }
      let span = min - collapsed
      if current <= collapsed + epsilon {
        return target > collapsed + span * (1 - threshold) + epsilon ? min : collapsed
      }
      return target < collapsed + span * threshold - epsilon ? collapsed : min
    }
  }

  /// The layout after handle `handle`, between panels `handle` and `handle + 1`, moves by `delta`
  /// percent. The panel it moves away from grows; the other side shrinks from the handle outward, so a
  /// panel at its minimum passes the rest on, up to a handle in `locked`.
  static func move(_ layout: [Double], _ panels: [Limits], handle: Int, by delta: Double, threshold: Double = 0.5,
                   locked: Set<Int> = []) -> [Double] {
    guard abs(delta) >= epsilon, handle >= 0, handle < layout.count - 1 else { return layout }
    let isForward = delta > 0, pivot = isForward ? handle : handle + 1
    let shrinking: [Int] = isForward
      ? Array((handle + 1)..<layout.count).prefixUntilLocked { $0 != handle + 1 && locked.contains($0 - 1) }
      : (0...handle).reversed().prefixUntilLocked { $0 != handle && locked.contains($0) }
    let start = layout[pivot], room = panels[pivot].max - start
    let capacity = shrinking.reduce(0) { $0 + max(0, layout[$1] - panels[$1].lowest) }
    let wanted = panels[pivot].settled(start + min(abs(delta), room, capacity), from: start, threshold) - start
    guard wanted > epsilon else { return layout }
    var next = layout, given = 0.0
    for index in shrinking {
      let remaining = wanted - given, size = layout[index], panel = panels[index]
      if remaining <= epsilon { break }
      var settled = min(size, panel.settled(size - remaining, from: size, threshold))
      // A collapse that frees more than the growing panel can take stops at the minimum instead.
      if given + size - settled > room + epsilon { settled = min(size, max(panel.min, size - remaining)) }
      next[index] = settled
      given += size - settled
    }
    // Too little freed to open a collapsed panel, or to reach a size it allows.
    guard given > epsilon, panels[pivot].allows(start + given) else { return layout }
    next[pivot] = start + given
    return next
  }

  /// How far Home and End move a handle: its panel down to its smallest, and up to its largest.
  static func homeDelta(_ layout: [Double], _ panels: [Limits], _ handle: Int) -> Double { panels[handle].lowest - layout[handle] }
  static func endDelta(_ layout: [Double], _ panels: [Limits], _ handle: Int) -> Double { panels[handle].max - layout[handle] }

  /// The sizes a handle's panel can take from here.
  static func bounds(_ layout: [Double], _ panels: [Limits], handle: Int, locked: Set<Int> = []) -> ClosedRange<Double> {
    let low = move(layout, panels, handle: handle, by: homeDelta(layout, panels, handle), threshold: 1, locked: locked)[handle]
    let high = move(layout, panels, handle: handle, by: endDelta(layout, panels, handle), threshold: 1, locked: locked)[handle]
    return min(low, high)...max(low, high)
  }

  /// A layout every panel allows that adds up to 100: scaled when it doesn't, each size settled into its
  /// panel's bounds, and what's left over or short shared out in order. Collapsed panels stay collapsed.
  static func fit(_ layout: [Double], _ panels: [Limits]) -> [Double] {
    let total = layout.reduce(0, +), scale = total > epsilon && !same(total, 100) ? 100 / total : 1
    var next = zip(layout, panels).map { $1.settled($0 * scale, from: $0 * scale) }
    var left = 100 - next.reduce(0, +)
    for (index, panel) in panels.enumerated() where abs(left) > epsilon && !panel.isCollapsed(next[index]) {
      let change = left > 0 ? min(left, panel.max - next[index]) : max(left, panel.min - next[index])
      next[index] += change
      left -= change
    }
    // The rest goes to the last panel it fits, which can open a collapsed one. When it fits none, the
    // last open panel takes it so collapsed ones stay so.
    if abs(left) > epsilon, !next.isEmpty {
      let target = next.indices.last { panels[$0].allows(next[$0] + left) }
        ?? next.indices.last { !panels[$0].isCollapsed(next[$0]) } ?? next.count - 1
      next[target] += left
    }
    return next
  }

  /// Where panels start.
  static func initial(_ panels: [Limits]) -> [Double] {
    let given = panels.compactMap(\.initial)
    let share = panels.count > given.count ? max(0, 100 - given.reduce(0, +)) / Double(panels.count - given.count) : 0
    return fit(panels.map { $0.initial ?? share }, panels)
  }

  /// The layout after panels came or went: ones that stay keep their sizes relative to each other, and
  /// new ones start at their default or an even share.
  static func carried(_ layout: [Double], _ oldIDs: [String], to ids: [String], _ panels: [Limits]) -> [Double] {
    let kept = Dictionary(zip(oldIDs, layout)) { first, _ in first }
    guard ids.contains(where: { kept[$0] != nil }) else { return initial(panels) }
    let fresh = zip(ids, panels).map { kept[$0] != nil ? nil : $1.initial ?? 100 / Double(ids.count) }
    let keptTotal = ids.reduce(0) { $0 + (kept[$1] ?? 0) }
    let room = max(0, 100 - fresh.reduce(0) { $0 + ($1 ?? 0) })
    return fit(zip(ids, fresh).map { $1 ?? (kept[$0] ?? 0) / (keptTotal == 0 ? 1 : keptTotal) * room }, panels)
  }

  /// The layout with one panel at `target`, through the handle after it, or the one before when that
  /// gets closer, like for the last panel.
  static func resize(_ layout: [Double], _ panels: [Limits], panel index: Int, to target: Double, threshold: Double = 0.5,
                     locked: Set<Int> = []) -> [Double] {
    let delta = target - layout[index]
    var best = layout
    for (handle, by) in [(index, delta), (index - 1, -delta)] where !locked.contains(handle) {
      let next = move(layout, panels, handle: handle, by: by, threshold: threshold, locked: locked)
      if abs(next[index] - target) < abs(best[index] - target) - epsilon { best = next }
    }
    return best
  }

  /// The panel Enter and a double-click on a handle collapse or expand: the one before it, or the one
  /// after when only that can.
  static func toggled(_ panels: [Limits], handle: Int) -> Int? {
    [handle, handle + 1].first { panels.indices.contains($0) && panels[$0].isCollapsible }
  }

  /// Where panels and the handles between them go.
  public struct Frames: Equatable, Sendable {
    public var panels: [CGRect]
    /// One after each panel but the last.
    public var handles: [CGRect]
    /// What takes the pointer: each handle, at least `hitSize` across. Give these to the handle parts,
    /// above the panels, so a thin line is easy to grab.
    public var hits: [CGRect]
  }

  /// How wide a handle's hit area is at least.
  public static let hitSize: CGFloat = 10

  /// Panels at `layout`'s shares of what handles `handleSize` thick leave.
  public static func frames(_ layout: [Double], in rect: CGRect, _ orientation: Axis, handleSize: CGFloat,
                            _ direction: LayoutDirection = .leftToRight) -> Frames {
    let isVertical = orientation == .vertical
    let space = space(for: layout.count, in: rect, orientation, handleSize: handleSize)
    var at: CGFloat = 0, frames = Frames(panels: [], handles: [], hits: [])
    func slice(_ start: CGFloat, _ size: CGFloat) -> CGRect {
      if isVertical { return CGRect(x: rect.minX, y: rect.minY + start, width: rect.width, height: size) }
      let x = direction == .rightToLeft ? rect.maxX - start - size : rect.minX + start
      return CGRect(x: x, y: rect.minY, width: size, height: rect.height)
    }
    for (index, share) in layout.enumerated() {
      let size = space * CGFloat(share) / 100
      frames.panels.append(slice(at, size))
      at += size
      guard index < layout.count - 1 else { break }
      let reach = max(0, (hitSize - handleSize) / 2)
      frames.handles.append(slice(at, handleSize))
      frames.hits.append(slice(at - reach, handleSize + reach * 2))
      at += handleSize
    }
    return frames
  }

  /// The points panels share once handles are taken out.
  public static func space(for count: Int, in rect: CGRect, _ orientation: Axis, handleSize: CGFloat) -> CGFloat {
    max(0, (orientation == .vertical ? rect.height : rect.width) - handleSize * CGFloat(max(0, count - 1)))
  }
}

extension Sequence where Element == Int {
  fileprivate func prefixUntilLocked(_ isPast: (Int) -> Bool) -> [Int] { Array(prefix { !isPast($0) }) }
}

/// Where layouts are saved: the app's defaults unless you say otherwise.
@MainActor public struct ResizableStorage {
  public var read: (String) -> String?
  public var write: (_ key: String, _ value: String) -> Void
  public init(read: @escaping (String) -> String?, write: @escaping (_ key: String, _ value: String) -> Void) {
    self.read = read
    self.write = write
  }
  public static var userDefaults: ResizableStorage {
    ResizableStorage(read: { UserDefaults.standard.string(forKey: $0) }, write: { UserDefaults.standard.set($1, forKey: $0) })
  }

  /// The key a group saves under.
  public static func key(_ autosaveID: String) -> String { "ui-sdk-resizable:\(autosaveID)" }

  // One entry per group holds a layout for each set of panels it has had, so panels that come and go get
  // back the sizes they were left at.
  private func entries(_ autosaveID: String) -> [String: [Double]] {
    read(Self.key(autosaveID)).flatMap { try? JSONDecoder().decode([String: [Double]].self, from: Data($0.utf8)) } ?? [:]
  }
  func layout(_ autosaveID: String, _ ids: [String]) -> [Double]? {
    entries(autosaveID)[ids.joined(separator: ",")].flatMap { $0.count == ids.count && $0.allSatisfy(\.isFinite) ? $0 : nil }
  }
  func save(_ layout: [Double], _ autosaveID: String, _ ids: [String]) {
    var saved = entries(autosaveID)
    saved[ids.joined(separator: ",")] = layout.map { ($0 * 1000).rounded() / 1000 }
    if let data = try? JSONEncoder().encode(saved) { write(Self.key(autosaveID), String(decoding: data, as: UTF8.self)) }
  }
}
