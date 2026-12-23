import CoreGraphics

/// A small glyph turned to dust (`dust.ts`): its strokes become one-device-pixel specks that let
/// go from left to right, drift off on a swirling breeze and fade. The specks are about the
/// glyph's centre, in points; whoever draws them puts that centre on the glyph, frame by frame,
/// and draws them over everything, outside every clip.
///
/// The web seeds the specks with `Math.random`; here a seeded generator does, so a frame can be
/// drawn again the same. Its frames are compared with the web's by ink, not pixel by pixel.
struct Dust {
  /// A straight stroke, from (x1, y1) to (x2, y2), in points about the glyph's centre.
  typealias Stroke = (x1: CGFloat, y1: CGFloat, x2: CGFloat, y2: CGFloat)

  /// The sort header's clear line (`sortClearLine`): 7 pt long and 1.5 pt thick, its round ends
  /// reaching half its thickness past each end.
  static let clearLine: (strokes: [Stroke], width: CGFloat) = ([(-4.25, 0, 4.25, 0)], 1.5)
  /// `sortClearDust`.
  static var clearDuration: Double { AppTokens.TableHeader.dust.value }

  /// Parts of the duration: the sweep across the glyph, a scatter on when each speck lets go, and
  /// its life after (the shortest plus up to the spread).
  private static let sweep = 0.18, letGoScatter = 0.05, life = 0.4, lifeSpread = 0.37
  /// The speed a speck lets go with, outward from the centre, in pt/s: this plus up to the spread.
  private static let burst: Float = 4, burstSpread: Float = 10
  /// The flow field's pull, a steady breeze up and to the right, and drag, per second.
  private static let flowPull: Float = 110, windX: Float = 56, windY: Float = -42, drag: Float = 3
  /// How fast the field turns with distance (per pt) and time (per s).
  private static let fieldScale: Float = 0.35, fieldDriftX: Float = 2.1, fieldDriftY: Float = 1.7
  /// The longest step a frame takes: a stalled frame pauses the dust rather than skipping it on.
  private static let maxStepMs = 1000.0 / 30

  /// Per speck: x, y, vx, vy, let-go time (ms), life (ms).
  private var specks: [Float]
  private static let stride = 6
  /// The dust's own time, moved on only by the frames it's given.
  private(set) var elapsed: Double = 0
  /// A speck's side: one device pixel.
  let size: CGFloat

  /// `scale`: device pixels per point; one speck per device pixel of the glyph.
  init(strokes: [Stroke], width: CGFloat, scale: CGFloat, duration: Double, seed: UInt64) {
    var random = SplitMix(seed)
    size = 1 / scale
    let points = Self.sample(strokes, width: width, density: scale)
    var left = CGFloat.infinity, right = -CGFloat.infinity
    for p in points {
      left = min(left, p.x)
      right = max(right, p.x)
    }
    let span = max(right - left, 1)
    specks = []
    specks.reserveCapacity(points.count * Self.stride)
    for p in points {
      let out = atan2(Float(p.y), Float(p.x))
      let speed = Self.burst + Float(random.next()) * Self.burstSpread
      let letGo = Double((p.x - left) / span) * Self.sweep * duration + random.next() * Self.letGoScatter * duration
      let life = (Self.life + random.next() * Self.lifeSpread) * duration
      specks += [Float(p.x), Float(p.y), cos(out) * speed, sin(out) * speed, Float(letGo), Float(life)]
    }
  }

  /// Specks along the strokes, `density` per point along and across each, one per grid spot where
  /// strokes cross (two would start out darker than the glyph).
  private static func sample(_ strokes: [Stroke], width: CGFloat, density: CGFloat) -> [CGPoint] {
    var points: [CGPoint] = []
    var taken = Set<Int>()
    let rows = max(1, Int((width * density).rounded()))
    for s in strokes {
      let length = hypot(s.x2 - s.x1, s.y2 - s.y1)
      guard length > 0 else { continue }
      let steps = max(1, Int((length * density).rounded()))
      let nx = -(s.y2 - s.y1) / length, ny = (s.x2 - s.x1) / length
      for step in 0...steps {
        let t = CGFloat(step) / CGFloat(steps)
        for row in 0..<rows {
          let across = (CGFloat(row) - CGFloat(rows - 1) / 2) / density
          let x = s.x1 + (s.x2 - s.x1) * t + nx * across
          let y = s.y1 + (s.y2 - s.y1) * t + ny * across
          let spot = Int((x * density).rounded()) * 65_536 + Int((y * density).rounded())
          if taken.insert(spot).inserted { points.append(CGPoint(x: x, y: y)) }
        }
      }
    }
    return points
  }

  /// Whether any speck is still to fade.
  var isAlive: Bool {
    var o = 0
    while o < specks.count {
      if elapsed - Double(specks[o + 4]) < Double(specks[o + 5]) { return true }
      o += Self.stride
    }
    return false
  }

  /// Moves the specks on. Returns whether any are left.
  @discardableResult
  mutating func advance(dtMs: Double) -> Bool {
    let stepMs = min(max(dtMs, 0), Self.maxStepMs)
    elapsed += stepMs
    let step = Float(stepMs / 1000)
    let seconds = Float(elapsed / 1000)
    let keep = exp(-Self.drag * step)
    var alive = false
    var o = 0
    while o < specks.count {
      defer { o += Self.stride }
      let age = Float(elapsed) - specks[o + 4]
      guard age < specks[o + 5] else { continue }
      alive = true
      guard age > 0 else { continue }
      let angle = sin(specks[o] * Self.fieldScale + seconds * Self.fieldDriftX)
        * cos(specks[o + 1] * Self.fieldScale - seconds * Self.fieldDriftY) * .pi * 2
      specks[o + 2] = (specks[o + 2] + (cos(angle) * Self.flowPull + Self.windX) * step) * keep
      specks[o + 3] = (specks[o + 3] + (sin(angle) * Self.flowPull + Self.windY) * step) * keep
      specks[o] += specks[o + 2] * step
      specks[o + 1] += specks[o + 3] * step
    }
    return alive
  }

  /// Each speck still showing: its centre about the glyph's and its opacity (it fades on the
  /// square of the life it has left once it lets go).
  func forEachSpeck(_ body: (CGPoint, Float) -> Void) {
    var o = 0
    while o < specks.count {
      defer { o += Self.stride }
      let age = Float(elapsed) - specks[o + 4], life = specks[o + 5]
      guard age < life else { continue }
      let remaining = 1 - age / life
      body(CGPoint(x: CGFloat(specks[o]), y: CGFloat(specks[o + 1])), age > 0 ? remaining * remaining : 1)
    }
  }
}

/// A small seeded generator (SplitMix64), for repeatable dust.
struct SplitMix {
  private var state: UInt64
  init(_ seed: UInt64) { state = seed }
  /// The next number in 0 ..< 1.
  mutating func next() -> Double {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    z ^= z >> 31
    return Double(z >> 11) / Double(1 << 53)
  }
}
