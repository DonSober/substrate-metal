import Foundation

/// What makes a paragraph look right to `TextWrap.pretty`: what each flaw costs, and how far spacing may go to avoid
/// one. Every line and pair of neighbours adds up, and the cheapest paragraph wins. Lengths are in ems or in percent of the column.
///
/// The model is Good Rag's (`docs/zerokit/LICENSE-GOOD-RAG`); the values are ours.
public struct RagSettings: Equatable, Sendable {
    /// The settings every paragraph is set with. Changing them breaks the lines again, on the next frame.
    public nonisolated(unsafe) static var standard = RagSettings() {
        didSet { if standard != oldValue { version &+= 1 } }
    }
    /// Part of what a layout is kept by, so changing the settings leaves the old ones behind.
    nonisolated(unsafe) static var version = 0

    // How far spacing may go.

    /// The most added to or taken from after each letter, in ems.
    public var trackingLimit = 0.01
    /// The most added to or taken from a space, as a share of it.
    public var wordSpacingLimit = 0.1

    // A line on its own.

    /// A line more than 4% short of the edge, times the square of what's past it. Every line also costs the square of what it's short.
    public var dent = 8.0
    /// Spacing: this times the square of the tracking, at 1 for 0.02 em.
    public var spacing = 40.0
    /// A line more than 0.8 em short, times the square of what's past it.
    public var hole = 1200.0
    /// A last line under a quarter of the column.
    public var shortLastLine = 60.0
    /// A last line of one word.
    public var lonelyWord = 9000.0

    // What a line's end splits.

    /// "a | party", "Dr. | Chen", "16 | items".
    public var article = 200.0
    /// "of | gold", "their | house".
    public var preposition = 8.0
    /// "and | then", "is | ready".
    public var medium = 2.0
    /// "Penn | Avenue".
    public var name = 10.0
    /// "one- | click".
    public var compound = 200.0

    // Neighbouring lines.

    /// One line tracked more than the next, times the square of the difference.
    public var jump = 110.0
    /// The same past half of what's allowed at 0.02 em, where it shows.
    public var swing = 600.0
    /// Two lines ending at nearly the same place, so a ragged edge doesn't look like a straight one that failed.
    public var flush = 150.0
    /// How far apart they have to end, in ems.
    public var step = 0.4
    /// Two short lines in a row.
    public var pair = 400.0
    /// Every other line ending in the same place.
    public var zigzag = 8.0

    // The paragraph.

    /// Setting it narrower than its column: this times the square of the percent. At most 16.
    public var narrow = 5.0
    /// Whether the last line's spacing has to match the line above it.
    public var matchesLastLine = true

    public init(_ configure: (inout RagSettings) -> Void = { _ in }) { configure(&self) }
}

/// Finds the lines of a paragraph that cost least. A port of `search()` in Good Rag's src/engine.js
/// (github.com/jeanxcrj/good-rag), MIT, Copyright (c) 2026 Jean Chen; see docs/zerokit/LICENSE-GOOD-RAG.
/// Modified: rewritten in Swift, for one paragraph at a time and without hyphenation, and it finds the same answer sooner.
///
/// Good Rag tries 17 edges, each a percent further in, and at each works out every line that could end near it at up to
/// eight distances. This does too, but drops what can't win: first it works back from the end for the least that the rest
/// of the text can cost if neighbours never minded each other, then it sets the paragraph quickly for a price to beat.
final class LineSearch {
    struct Line: Equatable {
        /// Pieces `from..<to`.
        var from: Int
        var to: Int
        var width = 0.0
        var tracking = 0.0
        var wordSpacing = 0.0
    }
    private(set) var cost = 0.0

    /// A line that could be used at some edge.
    private struct Candidate {
        var to: Int32
        var gaps: Double
        var natural: Double
        /// With the next word, which is what tells whether it's far too short.
        var withNext: Double
        var letters: Double
        var space: Double
        var reach: Double
        /// What its end splits, and what it costs as a last line.
        var fixed: Double
        /// The least it can cost at this edge, and its places in `stops`.
        var atLeast = Double.infinity
        var firstStop: Int32 = 0
        var stopCount: Int32 = 0
    }
    /// A place that line can end, at one edge.
    private struct Stop {
        var cost: Double
        /// Tracking, 1 for 0.02 em, and how far short of the edge.
        var tracking: Double
        var short: Double
    }
    /// A way to set the text up to a piece.
    private struct Node {
        var cost: Double
        var tracking: Double
        var short: Double
        var shortBefore: Double
        var from: Int32
        var to: Int32
        var parent: Int32
        /// The next one ending at the same piece.
        var next: Int32
        var candidate: Int32
    }

    /// An array without the checks, which cost as much here as the work. It keeps its memory from one paragraph to the next.
    private struct Buffer<T> {
        private(set) var items = UnsafeMutablePointer<T>.allocate(capacity: 64)
        private var capacity = 64
        var count = 0
        @inline(__always) subscript(i: Int) -> T {
            get { items[i] }
            nonmutating set { items[i] = newValue }
        }
        @inline(__always) mutating func append(_ item: T) {
            if count == capacity { reserve(count + 1) }
            items[count] = item
            count += 1
        }
        mutating func reserve(_ wanted: Int) {
            guard wanted > capacity else { return }
            capacity = max(wanted, capacity * 2)
            let grown = UnsafeMutablePointer<T>.allocate(capacity: capacity)
            grown.update(from: items, count: count)
            items.deallocate()
            items = grown
        }
        func free() { items.deallocate() }
    }

    private var candidates = Buffer<Candidate>()
    private var firstCandidate = Buffer<Int32>()
    private var stops = Buffer<Stop>()
    private var nodes = Buffer<Node>()
    private var ending = Buffer<Int32>()
    private var least = Buffer<Double>()
    private var before = Buffer<Double>()
    private var sources = Buffer<Node>()
    private var sourceIDs = Buffer<Int32>()
    private var chain: [Node] = []

    deinit {
        candidates.free()
        firstCandidate.free()
        stops.free()
        nodes.free()
        ending.free()
        least.free()
        before.free()
        sources.free()
        sourceIDs.free()
    }

    private static let edges = 16, stopsPerLine = 8

    /// - Parameters:
    ///   - safety: kept clear of the column's edge.
    ///   - countsLastLetter: whether a line ends after its last letter's tracking, as it does in a browser. Ours ends at the letter.
    func solve(_ pieces: LinePieces, width: Double, em: Double, settings: RagSettings, safety: Double = 0, countsLastLetter: Bool = false) -> [Line]? {
        let n = pieces.count, room = width - safety, step = settings.step * em
        let trackingLimit = pieces.canTrack ? settings.trackingLimit : 0, wordLimit = pieces.canSpace ? settings.wordSpacingLimit : 0
        let flush = pieces.isSquare ? 0 : settings.flush, zigzag = pieces.isSquare ? 0 : settings.zigzag
        let isLastOut = !settings.matchesLastLine, perPercent = 100 / width, perEm = 1 / em, tail = countsLastLetter ? 0.0 : 1
        guard n > 1, width > 0 else { return nil }
        collect(pieces, room: room, narrowest: room - width * Double(Self.edges) * 0.01, em: em, tracking: trackingLimit, word: wordLimit, width: width, settings: settings, tail: tail)

        least.reserve(n + 1)
        before.reserve(n + 1)
        ending.reserve(n + 1)
        var best = Double.infinity, bestEdge = 0
        chain.removeAll(keepingCapacity: true)
        // Most paragraphs cost little, so lines that alone cost more than one should aren't looked at until none is found.
        let lineCount = pieces.natural(0, n) / width + 1
        for limit in [lineCount * 50, lineCount * 300, .infinity] where chain.isEmpty {
            best = limit
            for e in 0...Self.edges {
                let edge = room - width * Double(e) * 0.01, base = Double(e * e) * settings.narrow
                if base >= best { break }
                workBack(n: n, edge: edge, step: step, perPercent: perPercent, perEm: perEm, em: em, tracking: trackingLimit, word: wordLimit, price: best - base, settings: settings)
                guard least[0] + base < best else { continue }

                // The same pass twice: once going on only from the cheapest way to each place, for a price to beat, and once from all.
                var bound = best
                for isQuick in [true, false] {
                    nodes.count = 0
                    for i in 0...n { ending[i] = -1 }
                    nodes.append(Node(cost: 0, tracking: 0, short: 0, shortBefore: 0, from: 0, to: 0, parent: -1, next: -1, candidate: -1))
                    ending[0] = 0
                    forward(n: n, base: base, edge: edge, bound: bound, isQuick: isQuick, step: step, perEm: perEm, flush: flush, zigzag: zigzag, isLastOut: isLastOut, settings: settings)
                    var done: Int32 = -1, i = ending[n]
                    while i >= 0 {
                        if done < 0 || nodes[Int(i)].cost < nodes[Int(done)].cost { done = i }
                        i = nodes[Int(i)].next
                    }
                    guard done >= 0 else { continue }
                    let total = nodes[Int(done)].cost + base
                    if total < best {
                        best = total
                        bestEdge = e
                        chain.removeAll(keepingCapacity: true)
                        var at = done
                        while at > 0 {
                            chain.append(nodes[Int(at)])
                            at = nodes[Int(at)].parent
                        }
                    }
                    // Just over, so what costs exactly this much isn't dropped.
                    bound = min(bound, total + 1e-9)
                }
            }
        }
        guard !chain.isEmpty else { return nil }
        cost = best
        let edge = room - width * Double(bestEdge) * 0.01
        return chain.reversed().map { node in
            let c = candidates[Int(node.candidate)]
            let tracking = node.tracking * em / 50, isOver = c.natural - c.reach * 1.0001 > edge
            guard trackingLimit > 0 || wordLimit > 0, !isOver, c.reach > 0 else { return Line(from: Int(node.from), to: Int(node.to), width: c.natural) }
            // How much of the spacing allowed it took: what's left between the edge and where it stopped.
            let used = (edge - node.short - c.natural) / c.reach
            return Line(from: Int(node.from), to: Int(node.to), width: edge - node.short, tracking: tracking,
                        wordSpacing: c.gaps > 0 ? used * wordLimit * c.space / c.gaps : 0)
        }
    }

    /// Every line that could be used at any edge.
    private func collect(_ pieces: LinePieces, room: Double, narrowest: Double, em: Double, tracking: Double, word: Double, width: Double, settings: RagSettings, tail: Double) {
        let n = pieces.count
        candidates.count = 0
        firstCandidate.count = 0
        for a in 0..<n {
            firstCandidate.append(Int32(candidates.count))
            for b in (a + 1)...n {
                let natural = pieces.natural(a, b), gaps = Double(pieces.spaces[b - 1] - pieces.spaces[a])
                let withNext = b + 1 < n ? pieces.width[b + 1] - pieces.width[a] + pieces.space[b] - pieces.space[a] : .infinity
                if withNext < narrowest * 0.5 { continue }
                let space = pieces.space[b - 1] - pieces.space[a], letters = Double(pieces.letters[b] - pieces.letters[a]) + gaps - tail
                let reach = (gaps > 0 ? space * word : 0) + letters * em * tracking
                if b - a > 1, natural - room > reach * 1.0001 { break }
                var fixed = 0.0
                if b < n {
                    fixed = pieces.joins[b - 1].cost(settings)
                } else if n > 3 {
                    if Int(pieces.hyphens[b - 1] - pieces.hyphens[a]) == b - a - 1 { fixed += settings.lonelyWord }
                    if natural < 0.25 * width { fixed += settings.shortLastLine }
                }
                candidates.append(Candidate(to: Int32(b), gaps: gaps, natural: natural, withNext: withNext, letters: letters, space: space, reach: reach, fixed: fixed))
            }
        }
        firstCandidate.append(Int32(candidates.count))
    }

    /// Works out where each line can end at this edge, and `least`: from each piece on, the least the rest can cost if
    /// neighbours never minded each other. A line that can't be part of a paragraph under `price` is left out.
    private func workBack(n: Int, edge: Double, step: Double, perPercent: Double, perEm: Double, em: Double, tracking: Double, word: Double, price: Double, settings: RagSettings) {
        let candidates = candidates, firstCandidate = firstCandidate, least = least, before = before
        var stops = stops
        defer { self.stops = stops }
        let dent = settings.dent, spacing = settings.spacing, hole = settings.hole, deep = 2 * settings.step
        @inline(__always) func raggedness(_ short: Double) -> Double {
            let percent = short * perPercent, past = max(0, percent - 4), inside = max(0, short * perEm - deep)
            return percent * percent + dent * past * past + hole * inside * inside
        }
        // On the way there: which places can be reached, and what each line costs at least, stretched all it can be.
        for i in 0...n { before[i] = .infinity }
        before[0] = 0
        for a in 0..<n where before[a] < price {
            for i in Int(firstCandidate[a])..<Int(firstCandidate[a + 1]) {
                let c = candidates[i], to = Int(c.to)
                candidates.items[i].atLeast = .infinity
                if c.withNext < edge * 0.5 { continue }
                let isOver = c.natural - edge > c.reach * 1.0001
                // Too wide, and no longer line will do either. One word has to go somewhere.
                if isOver, to - a > 1 {
                    for j in i..<Int(firstCandidate[a + 1]) { candidates.items[j].atLeast = .infinity }
                    break
                }
                let cost = isOver ? 400 : (to == n ? 0 : raggedness(max(0, edge - c.natural - c.reach))) + c.fixed
                candidates.items[i].atLeast = cost
                before[to] = min(before[to], before[a] + cost)
            }
        }
        // And back.
        stops.count = 0
        least[n] = 0
        for a in stride(from: n - 1, through: 0, by: -1) {
            var lowest = Double.infinity
            let left = price - before[a]
            if left > 0 {
                for i in Int(firstCandidate[a])..<Int(firstCandidate[a + 1]) {
                    let c = candidates[i], to = Int(c.to), room = left - least[to]
                    candidates.items[i].stopCount = 0
                    if c.atLeast >= room { continue }
                    candidates.items[i].firstStop = Int32(stops.count)
                    if c.natural - edge > c.reach * 1.0001 {
                        stops.append(Stop(cost: 400, tracking: 0, short: 0))
                        candidates.items[i].stopCount = 1
                        lowest = min(lowest, 400 + least[to])
                        continue
                    }
                    let isLast = to == n, loosest = c.natural + c.reach
                    var was = -Double.infinity, low = Double.infinity, count: Int32 = 0
                    for k in 0..<Self.stopsPerLine {
                        // In Good Rag's order: lines often stop exactly half a step apart, and rounding decides which side that falls.
                        let inset = Double(k) * 0.5 * step, target = edge - inset
                        if k > 0 {
                            if target >= loosest { continue }
                            // It stops there or further in, and every next one further still.
                            if raggedness(inset - 0.01) + c.fixed >= room { break }
                        }
                        var used = 0.0
                        if c.natural > target {
                            used = c.reach > 0 ? -(c.natural - target) / c.reach : -9
                            if used < -1.0001 { break }
                        } else if !isLast, c.natural < target { used = c.reach > 0 ? min(1, (target - c.natural) / c.reach) : 0 }
                        let short = edge - (c.natural + c.gaps * (c.gaps > 0 ? used * word * c.space / c.gaps : 0) + c.letters * (used * tracking * em))
                        if k > 0, abs(short - was) < 0.5 { continue }
                        was = short
                        let tracked = used * tracking * em / em * 50
                        var cost = spacing * tracked * tracked + c.fixed
                        if !isLast { cost += raggedness(short) }
                        if cost < room {
                            stops.append(Stop(cost: cost, tracking: tracked, short: short))
                            low = min(low, cost)
                            count += 1
                        }
                        if isLast { break }
                    }
                    candidates.items[i].stopCount = count
                    lowest = min(lowest, low + least[to])
                }
            } else {
                for i in Int(firstCandidate[a])..<Int(firstCandidate[a + 1]) { candidates.items[i].stopCount = 0 }
            }
            least[a] = lowest
        }
    }

    private func forward(n: Int, base: Double, edge: Double, bound: Double, isQuick: Bool, step: Double, perEm: Double, flush: Double, zigzag: Double, isLastOut: Bool, settings: RagSettings) {
        let candidates = candidates, firstCandidate = firstCandidate, stops = stops, least = least, ending = ending
        var nodes = nodes, sources = sources, sourceIDs = sourceIDs
        defer {
            self.nodes = nodes
            self.sources = sources
            self.sourceIDs = sourceIDs
        }
        let jump = settings.jump, swing = settings.swing, pair = settings.pair, perStep = step > 0 ? 1 / step : 0
        for a in 0..<n where ending[a] >= 0 {
            // Cheapest first, so looking can stop early. Those that can't win are left out.
            sources.count = 0
            sourceIDs.count = 0
            var id = ending[a]
            while id >= 0 {
                let node = nodes[Int(id)]
                if node.cost + base + least[a] < bound {
                    if isQuick, sources.count > 0 {
                        if node.cost < sources[0].cost {
                            sources[0] = node
                            sourceIDs[0] = id
                        }
                    } else {
                        var at = sources.count
                        sources.append(node)
                        sourceIDs.append(id)
                        while at > 0, sources[at - 1].cost > node.cost {
                            sources[at] = sources[at - 1]
                            sourceIDs[at] = sourceIDs[at - 1]
                            at -= 1
                        }
                        sources[at] = node
                        sourceIDs[at] = id
                    }
                }
                id = node.next
            }
            guard sources.count > 0 else { continue }
            let cheapest = sources[0].cost
            for i in Int(firstCandidate[a])..<Int(firstCandidate[a + 1]) {
                let c = candidates[i], to = Int(c.to), isLast = to == n, rest = base + least[to]
                for s in Int(c.firstStop)..<Int(c.firstStop + c.stopCount) {
                    let stop = stops[s]
                    if cheapest + stop.cost + rest >= bound { continue }
                    var top = bound - rest, from = -1
                    let shortHere = isLast ? 0 : stop.short
                    for j in 0..<sources.count {
                        let source = sources[j]
                        var cost = source.cost + stop.cost
                        if cost >= top { break }
                        if a > 0 {
                            if !(isLast && isLastOut) {
                                let change = abs(source.tracking - stop.tracking), past = max(0, change - 0.5)
                                cost += jump * change * change + swing * past * past
                            }
                            let apart = abs(source.short - stop.short), both = min(source.short, shortHere) * perEm - 0.8
                            if both > 0 { cost += pair * min(1, both * 2.5) }
                            if apart < step - 0.5 { cost += flush * (1 - apart * perStep * 0.5) }
                            if source.from > 0, abs(source.shortBefore - stop.short) < step * 0.5 { cost += zigzag }
                        }
                        if cost < top {
                            top = cost
                            from = j
                        }
                    }
                    guard from >= 0 else { continue }
                    nodes.append(Node(cost: top, tracking: stop.tracking, short: stop.short, shortBefore: sources[from].short, from: Int32(a), to: c.to,
                                      parent: sourceIDs[from], next: ending[to], candidate: Int32(i)))
                    ending[to] = Int32(nodes.count - 1)
                }
            }
        }
    }

    // MARK: Balance

    /// As many lines as filling each would take, all as near the same width as they can be.
    func balance(_ pieces: LinePieces, width: Double, settings: RagSettings) -> [Line]? {
        let n = pieces.count
        var count = 0, from = 0
        while from < n {
            var to = from + 1
            while to < n, pieces.natural(from, to + 1) <= width { to += 1 }
            from = to
            count += 1
        }
        guard count > 1, count <= 10 else { return nil }
        let target = pieces.natural(0, n) / Double(count)
        // cost[a]: the least the text from piece `a` on costs in the lines that are left.
        var cost = [Double](repeating: .infinity, count: n + 1), picks = [[Int32]]()
        cost[n] = 0
        for _ in 0..<count {
            var next = [Double](repeating: .infinity, count: n + 1), pick = [Int32](repeating: 0, count: n + 1)
            for a in 0..<n {
                for b in (a + 1)...n {
                    let natural = pieces.natural(a, b)
                    if natural > width, b - a > 1 { break }
                    let off = (natural - target) / target * 100
                    let total = off * off + (b < n ? pieces.joins[b - 1].cost(settings) : 0) + cost[b]
                    if total < next[a] {
                        next[a] = total
                        pick[a] = Int32(b)
                    }
                }
            }
            cost = next
            picks.append(pick)
        }
        guard cost[0] < .infinity else { return nil }
        self.cost = cost[0]
        var lines: [Line] = [], a = 0
        for pick in picks.reversed() {
            lines.append(Line(from: a, to: Int(pick[a]), width: pieces.natural(a, Int(pick[a]))))
            a = Int(pick[a])
        }
        return lines
    }
}
