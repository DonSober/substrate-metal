import Foundation

/// Motion's `stagger` (`motion-dom`, `utils/stagger.mjs`): a delay for each of `total` items,
/// `eachMs` apart, spreading from an origin. Items can sit on a grid, where the spread is by
/// distance from the origin, and the delays can be eased across the whole spread.
///
///     let s = MotionStagger(eachMs: 30, from: .center)
///     s.delaysMs(count: 5)  // [60, 30, 0, 30, 60]
public struct MotionStagger: Hashable, Sendable, Codable {
  public enum Origin: Hashable, Sendable, Codable {
    case first, last, center
    case index(Int)
    /// From the outside in.
    case edges
    /// A shuffled order, each item its own step.
    case random
  }

  public struct Grid: Hashable, Sendable, Codable {
    public var columns: Int
    public var rows: Int
    public init(columns: Int, rows: Int) {
      self.columns = columns
      self.rows = rows
    }
  }

  public var eachMs: Double
  public var startDelayMs: Double
  public var from: Origin
  /// Eases the delays across the spread: `.easeIn` bunches the late ones together.
  public var ease: MotionEase?
  public var grid: Grid?

  public init(eachMs: Double = 100, startDelayMs: Double = 0, from: Origin = .first, ease: MotionEase? = nil, grid: Grid? = nil) {
    self.eachMs = eachMs
    self.startDelayMs = startDelayMs
    self.from = from
    self.ease = ease
    self.grid = grid
  }

  /// Every item's delay, ms. `random` draws its order from `generator`.
  public func delaysMs<G: RandomNumberGenerator>(count total: Int, using generator: inout G) -> [Double] {
    guard total > 0 else { return [] }
    var distances = self.distances(total, using: &generator)
    let normaliser = grid != nil ? distances.max() ?? 0 : Double(total)
    let maxDelay = eachMs * normaliser
    let easing = ease?.function
    distances = distances.map { distance in
      var delay = eachMs * distance
      if let easing, maxDelay != 0 { delay = easing(delay / maxDelay) * maxDelay }
      return startDelayMs + delay
    }
    return distances
  }

  public func delaysMs(count total: Int) -> [Double] {
    var rng = SystemRandomNumberGenerator()
    return delaysMs(count: total, using: &rng)
  }

  /// Item `index`'s delay of `total`, ms. For many items, `delaysMs(count:)` works them out at once.
  public func delayMs(_ index: Int, of total: Int) -> Double {
    delaysMs(count: total)[index]
  }

  private func distances<G: RandomNumberGenerator>(_ total: Int, using generator: inout G) -> [Double] {
    let columns = grid.map { Double($0.columns) } ?? .infinity
    let rows = grid.map { Double($0.rows) } ?? 1
    let count = Double(total)
    let lastX = min(columns, count) - 1
    let lastY = max(rows, (count / columns).rounded(.up)) - 1
    let scale: Double
    switch from {
    case .first: scale = 0
    case .last: scale = 1
    default: scale = 0.5
    }
    let originX: Double, originY: Double
    if case .index(let i) = from {
      originX = Double(i).truncatingRemainder(dividingBy: columns)
      originY = (Double(i) / columns).rounded(.down)
    } else {
      originX = lastX * scale
      originY = lastY * scale
    }
    var distances: [Double] = []
    distances.reserveCapacity(total)
    for j in 0..<total {
      let x = Double(j).truncatingRemainder(dividingBy: columns)
      let y = (Double(j) / columns).rounded(.down)
      let edgeX = min(x, lastX - x)
      let edgeY = min(y, lastY - y)
      switch from {
      case .random:
        // Inside-out shuffle, so each item gets a distinct step.
        let k = Int.random(in: 0...j, using: &generator)
        distances.append(k == j ? Double(j) : distances[k])
        if k != j { distances[k] = Double(j) }
      case .edges:
        distances.append(min(lastX != 0 ? edgeX : edgeY, lastY != 0 ? edgeY : edgeX))
      default:
        distances.append(hypot(x - originX, y - originY))
      }
    }
    return distances
  }
}
