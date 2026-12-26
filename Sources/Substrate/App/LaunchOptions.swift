import Foundation
import SubstrateCore

/// Command-line options.
///
///     swift run Substrate                       open the window
///     swift run Substrate --snapshot shots/x.png [--change month] [--at 300] [--size 1440x900]
///     add --buttons web to draw button faces as the web's pills instead of liquid glass
///     add --scroll 600 to scroll the panel that many points down first (a negative value drags it
///     past the top on the rubber band, as a finger would)
///     elastic edges are on by default (--bounce is accepted for compatibility), and --friction 2
///     sets the extra friction on trackpad momentum, per second (default 1.5; 0 is macOS's own glide)
///     add --pointer 700,640 to rest the pointer there; --pointer 700,640:700,700 rests it at
///     the first point, lets the page settle, then moves it to the last, and --at counts from that
///     add --click 374,643:374,695 to then click each point in turn (settling between); --at
///     counts from the last click
///     add --inspector to have the inspector's circle in the corner, as the window does
///     swift run Substrate --agent-inspect [--actions '<json>'] [--screenshot x.png] [--assert-invariants]
///     prints hit regions, the accessibility tree, metrics and invariant checks as JSON (see
///     AgentInspect.swift); takes the snapshot options above
///
/// A snapshot renders one frame off screen at 2x on the reference clock (Dec 20, 2026, 12:00
/// local), `--at` ms after applying `--change`, stepped at exactly 1/120 s like the web harness.
struct LaunchOptions {
  enum Change: String, CaseIterable {
    case week, month, quarter, year, menu, next, prev, focus, list, grid, timeline

    var action: Action {
      switch self {
      case .week: .choosePeriod(.week)
      case .month: .choosePeriod(.month)
      case .quarter: .choosePeriod(.quarter)
      case .year: .choosePeriod(.year)
      case .menu: .togglePeriodMenu
      case .next: .stepPeriod(1)
      case .prev: .stepPeriod(-1)
      case .focus: .focusSearch
      case .list: .chooseLayout(.list)
      case .grid: .chooseLayout(.grid)
      case .timeline: .chooseLayout(.timeline)
      }
    }
  }

  struct UsageError: Error, CustomStringConvertible {
    let description: String
  }

  /// The web reference's clock: Dec 20, 2026, 12:00 local (`tools/web-clock.js`).
  static let referenceDate: Date = {
    let components = DateComponents(year: 2026, month: 12, day: 20, hour: 12)
    return Calendar(identifier: .gregorian).date(from: components) ?? Date(timeIntervalSince1970: 0)
  }()

  var snapshotPath: String?
  var change: Change?
  var atMs: Double = 0
  var viewport = PageLayout.referenceViewport
  var appearance = Appearance()
  var scrollY: CGFloat = 0
  var bounces = true
  var momentumFriction: Double?
  var pointer: [CGPoint] = []
  var clicks: [CGPoint] = []
  /// Snapshots: where the pointer goes after the clicks, in turn (settling between).
  var after: [CGPoint] = []
  /// Keys typed into the search after the pointer moves, settling between ("<" is Backspace).
  var typed = ""
  /// The inspector's circle, which the window always has.
  var inspector = false

  /// Headless runs (snapshots, `--agent-inspect`) use the reference clock so they compare with the
  /// web and with each other; the window uses today.
  var headless = false
  var today: Date { headless || snapshotPath != nil ? Self.referenceDate : Date() }

  init(arguments: [String], headless: Bool = false) throws {
    self.headless = headless
    var rest = arguments.dropFirst().makeIterator()
    func value(for flag: String) throws -> String {
      guard let value = rest.next() else { throw UsageError(description: "\(flag) needs a value") }
      return value
    }
    while let flag = rest.next() {
      switch flag {
      case "--snapshot":
        snapshotPath = try value(for: flag)
      case "--change":
        let name = try value(for: flag)
        guard let parsed = Change(rawValue: name) else {
          throw UsageError(description: "unknown --change \(name); use one of \(Change.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        change = parsed
      case "--type":
        typed = try value(for: flag)
      case "--at":
        let text = try value(for: flag)
        // Each is stepped a frame at a time, so there's an end to how many: ten minutes.
        guard let ms = Double(text), ms >= 0, ms <= 600_000 else {
          throw UsageError(description: "--at takes milliseconds, up to 600000, not \(text)")
        }
        atMs = ms
      case "--size":
        let text = try value(for: flag)
        let parts = text.split(separator: "x").compactMap { Double($0) }
        // Drawn at 2x, and a texture is at most 16384 pixels a side.
        guard parts.count == 2, parts.allSatisfy({ $0 > 0 && $0 <= 8192 }) else {
          throw UsageError(description: "--size takes WxH in points, each up to 8192, not \(text)")
        }
        viewport = CGSize(width: parts[0], height: parts[1])
      case "--scroll":
        let text = try value(for: flag)
        guard let y = Double(text), y.isFinite else { throw UsageError(description: "--scroll takes points, not \(text)") }
        scrollY = y
      case "--inspector":
        guard Page.hasTooling else { throw UsageError(description: "--inspector needs the tooling, which this build was made without") }
        inspector = true
      case "--bounce":
        bounces = true
      case "--friction":
        let text = try value(for: flag)
        guard let k = Double(text), k >= 0, k.isFinite else { throw UsageError(description: "--friction takes a rate per second, not \(text)") }
        momentumFriction = k
      case "--pointer", "--click", "--after":
        let text = try value(for: flag)
        let points = try text.split(separator: ":").map { pair in
          let xy = pair.split(separator: ",").compactMap { Double($0) }
          guard xy.count == 2, xy.allSatisfy(\.isFinite) else { throw UsageError(description: "\(flag) takes x,y[:x,y…], not \(text)") }
          return CGPoint(x: xy[0], y: xy[1])
        }
        switch flag {
        case "--click": clicks = points
        case "--after": after = points
        default: pointer = points
        }
      case "--buttons":
        let name = try value(for: flag)
        guard let surface = Appearance.ButtonSurface(rawValue: name) else {
          throw UsageError(description: "--buttons takes web or glass, not \(name)")
        }
        appearance.buttons = surface
      default:
        // Xcode and LaunchServices pass their own flags (-NSDocumentRevisionsDebugMode YES, -AppleLanguages (en),
        // -psn_…). Only those are let through: an option of ours typed with one dash is a mistake, not theirs.
        if flag.hasPrefix("-psn_") { continue }
        if flag.hasPrefix("-NS") || flag.hasPrefix("-Apple") { _ = rest.next(); continue }
        throw UsageError(description: "unknown option \(flag)")
      }
    }
    if scrollY < 0 && !bounces { throw UsageError(description: "a negative --scroll needs --bounce") }
  }
}
