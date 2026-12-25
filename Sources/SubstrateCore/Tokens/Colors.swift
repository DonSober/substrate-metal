import ZeroKitCore
import ZeroKitStyle

extension AppTokens {
  /// Every colour value the app has, named for what it is. Nothing is drawn in these: it's drawn in a `ColorRole`, below, which
  /// takes one of them.
  public enum Palette {
    static let black = hue("black", "Black", 0, 0, 0, exact: SIMD4(0, 0, 0, 1), "Text, icons, lines and shade.")
    static let white = hue("white", "White", 1, 0, 0, exact: SIMD4(1, 1, 1, 1), "What's raised, and what's on black.")
    static let offWhite = hue("offWhite", "Off-white", 0.9821, 0, 0, exact: SIMD4(0.97647, 0.97647, 0.97647, 1), "The page.")
    static let blue = hue("blue", "Blue", 0.7392, 0.1576, 235.34, "The main blue: the heat map's busiest day.")
    static let blueDark = hue("blueDark", "Dark blue", 0.669, 0.1837, 248.81, "The blue white can be read on: a ticked checkbox.")
    static let bluePale = hue("bluePale", "Pale blue", 0.88226, 0.06206, 228.403, "The heat map's quietest day.")
    static let orange = hue("orange", "Orange", 0.6667, 0.2243, 36.78, "Overdue.")
    static let green = hue("green", "Green", 0.6446, 0.1994, 145.57, "Paid.")
    static let red = hue("red", "Red", 0.6322, 0.2542, 20.85, "Clearing the filters.")

    static let all = ZeroKitStyle.Palette([
      (black, [2, 4, 5, 6, 10, 12, 16, 20, 25, 33, 40, 50, 60, 66, 75, 80, 100]),
      (white, [5, 20, 40, 60, 80, 100]),
      (offWhite, [100]),
      (blue, [5, 12, 100]),
      (blueDark, [100]),
      (bluePale, [100]),
      (orange, [100]),
      (green, [100]),
      (red, [12, 100]),
    ])

    /// For the few details that are one component's own.
    static func black(_ percent: Int) -> Swatch { all.swatch(black, percent) }
    static func white(_ percent: Int) -> Swatch { all.swatch(white, percent) }

    private static func hue(_ name: String, _ label: String, _ l: Double, _ c: Double, _ h: Double, exact: SIMD4<Float>? = nil,
                            _ help: String) -> ColorToken {
      ColorToken("palette.\(name)", label, l, c, h, exact: exact, help: help)
    }
  }
}

/// The app's colours by what they're for: `.data.text.primary` is `color.data.text.primary`, here and in the design file.
///
/// A name says which group a thing competes in, which part of it is coloured, what it means if it means something, and its rank:
/// - Text and icons: `primary`, `secondary`, `tertiary`, by how much of the eye they take from the rest of their group.
/// - Surfaces and shadows: `base`, `recessed`, `raised`, by how near they are; `inverse` is dark with light on it.
/// - Lines: `faint`, `subtle`, `soft`.
///
/// Its state comes last, and is left out where it looks as it does at rest. Add one only for something none of these is for.
extension ColorRole {
  static let container = ContainerColors(), overlay = OverlayColors(), action = ActionColors(), input = InputColors()
  static let data = DataColors(), heading = HeadingColors(), navigation = NavigationColors(), chart = ChartColors()

  /// The groups, and every role in each, in the order they're written.
  static let groups: [(name: String, roles: [ColorRole])] = ([
    ("Container", container), ("Overlay", overlay), ("Action", action), ("Input", input),
    ("Data", data), ("Heading", heading), ("Navigation", navigation), ("Chart", chart),
  ] as [(String, Any)]).map { ($0, found(in: $1)) }
  static let everyRole = groups.flatMap(\.roles)

  private static func found(in colors: Any) -> [ColorRole] {
    Mirror(reflecting: colors).children.flatMap { ($0.value as? ColorRole)?.all ?? found(in: $0.value) }
  }
}

private typealias P = AppTokens.Palette

private func role(_ name: String, _ hue: ColorToken, _ percent: Int, hover: Swatch? = nil, selected: Swatch? = nil,
                  _ help: String) -> ColorRole {
  ColorRole("color.\(name)", P.all.swatch(hue, percent), hover: hover, selected: selected, in: P.all, help: help)
}

/// The page, and the trays and cards things are kept in.
struct ContainerColors: Sendable {
  let background = Background(), border = Border()

  struct Background: Sendable {
    let base = role("container.background.base", P.offWhite, 100, "The page.")
    let recessed = role("container.background.recessed", P.black, 2, "A tray: the bars, the search field, and round a table.")
    let raised = role("container.background.raised", P.white, 20, "The card in a tray.")
  }
  struct Border: Sendable {
    let faint = role("container.border.faint", P.black, 5, "Round trays and what's raised on them.")
    let subtle = role("container.border.subtle", P.black, 10, "Round a card.")
  }
}

/// What floats over the page: menus and the selection bar.
struct OverlayColors: Sendable {
  let text = Text(), icon = Icon(), background = Background(), border = Border(), shadow = Shadow()

  struct Text: Sendable {
    let primary = role("overlay.text.primary", P.black, 80, "Words to press: “Actions”.")
    let secondary = role("overlay.text.secondary", P.black, 60, "Words that only tell: “3 selected”.")
  }
  struct Icon: Sendable {
    let primary = role("overlay.icon.primary", P.black, 80, "The selection bar's icons.")
  }
  struct Background: Sendable {
    let base = role("overlay.background.base", P.black, 2, "A flat menu, laid over its glass.")
    let raised = role("overlay.background.raised", P.white, 80, "The flat selection bar, at its foot.")
  }
  struct Border: Sendable {
    let faint = role("overlay.border.faint", P.black, 4, "Round a flat menu, and the line under its field.")
    let soft = role("overlay.border.soft", P.black, 20, "Round the flat selection bar and its buttons.")
  }
  struct Shadow: Sendable {
    let raised = role("overlay.shadow.raised", P.black, 4, "Under the flat selection bar.")
  }
}

/// What's pressed: buttons, menu rows and filter chips.
struct ActionColors: Sendable {
  let text = Text(), icon = Icon(), background = Background(), border = Border(), shadow = Shadow()

  struct Text: Sendable {
    let primary = role("action.text.primary", P.black, 66, hover: P.black(100), "Button labels and menu rows.")
    let secondary = role("action.text.secondary", P.black, 60, "Quieter ones: “Show more”, a chip's name.")
    let tertiary = role("action.text.tertiary", P.black, 50, "Words beside them: “to”, a menu row's count or key.")
  }
  struct Icon: Sendable {
    let primary = role("action.icon.primary", P.black, 66, "On a raised button: the arrows, the layout picked, the filter.")
    let secondary = role("action.icon.secondary", P.black, 50, "Beside a label, or with no button of its own: chevrons, the check, + and Clear all.")
    let tertiary = role("action.icon.tertiary", P.black, 33, "What isn't picked: the other layouts, a chip's ×.")
    let inverse = role("action.icon.inverse", P.white, 100, "On a black button.")
    let negative = Negative()

    struct Negative: Sendable {
      let primary = role("action.icon.negative.primary", P.red, 100, "Clear all, under the pointer.")
    }
  }
  struct Background: Sendable {
    let recessed = role("action.background.recessed", P.black, 5, "The box behind a sort arrow.")
    let raised = role("action.background.raised", P.white, 40, "A flat button.")
    let inverse = role("action.background.inverse", P.black, 100, "The one button a page most wants pressed: New invoice.")
    let negative = role("action.background.negative", P.red, 12, "The wash behind Clear all.")
  }
  struct Border: Sendable {
    let focused = role("action.border.focused", P.black, 50, "The ring round what the keyboard is on.")
  }
  struct Shadow: Sendable {
    let raised = role("action.shadow.raised", P.black, 2, "Under a flat button.")
  }
}

/// What's typed in or ticked.
struct InputColors: Sendable {
  let text = Text(), icon = Icon(), background = Background(), border = Border()

  struct Text: Sendable {
    let primary = role("input.text.primary", P.black, 80, "What's typed.")
    let secondary = role("input.text.secondary", P.black, 40, "The words in an empty field.")
  }
  struct Icon: Sendable {
    let primary = role("input.icon.primary", P.black, 50, selected: P.white(100), "In a field: the magnifying glass. In a ticked box: the tick.")
  }
  struct Background: Sendable {
    let recessed = role("input.background.recessed", P.black, 6, selected: P.all.swatch(P.blueDark, 100), "The inside of a checkbox.")
  }
  struct Border: Sendable {
    let subtle = role("input.border.subtle", P.black, 12, "Round a checkbox.")
  }
}

/// The table: its rows, and the names over its columns.
struct DataColors: Sendable {
  let text = Text(), icon = Icon(), background = Background(), border = Border()

  struct Text: Sendable {
    let primary = role("data.text.primary", P.black, 100, "What a row is read for: the client, the amount, the date.")
    let secondary = role("data.text.secondary", P.black, 60, "A row's second line, the share paid, and a status that needs nothing.")
    let tertiary = role("data.text.tertiary", P.black, 50, "The names over the columns.")
    let positive = Positive(), negative = Negative()

    struct Positive: Sendable { let primary = role("data.text.positive.primary", P.green, 100, "Paid.") }
    struct Negative: Sendable { let primary = role("data.text.negative.primary", P.orange, 100, "Overdue.") }
  }
  struct Icon: Sendable {
    let primary = role("data.icon.primary", P.black, 75, "The “…” at a row's end.")
    let secondary = role("data.icon.secondary", P.black, 60, "A status that needs nothing.")
    let positive = Positive(), negative = Negative()

    struct Positive: Sendable { let primary = role("data.icon.positive.primary", P.green, 100, "Paid.") }
    struct Negative: Sendable { let primary = role("data.icon.negative.primary", P.orange, 100, "Overdue, and the share paid in its ring.") }
  }
  struct Background: Sendable {
    let base = role("data.background.base", P.black, 2, selected: P.all.swatch(P.blue, 5), "Every second row.")
    let recessed = role("data.background.recessed", P.black, 10, "The ring behind the share paid, and a client's picture until it's painted.")
  }
  struct Border: Sendable {
    let subtle = role("data.border.subtle", P.black, 12, "Between columns.")
    let soft = role("data.border.soft", P.black, 16, "Round a client's picture.")
  }
}

/// The line over a table.
struct HeadingColors: Sendable {
  let text = Text(), border = Border()

  struct Text: Sendable {
    let primary = role("heading.text.primary", P.black, 80, "The title.")
    let secondary = role("heading.text.secondary", P.black, 60, "The dates.")
    let tertiary = role("heading.text.tertiary", P.black, 40, "The subtitle, and the “to” between the dates.")
  }
  struct Border: Sendable {
    let soft = role("heading.border.soft", P.black, 20, "Between the title and the subtitle.")
  }
}

/// The rail.
struct NavigationColors: Sendable {
  let icon = Icon(), background = Background(), border = Border()

  struct Icon: Sendable {
    let primary = role("navigation.icon.primary", P.black, 100, "The section you're in.")
    let secondary = role("navigation.icon.secondary", P.black, 50, "The others.")
  }
  struct Background: Sendable {
    let base = Base()

    struct Base: Sendable { let selected = role("navigation.background.base.selected", P.black, 4, "Behind the section you're in.") }
  }
  struct Border: Sendable {
    let soft = role("navigation.border.soft", P.black, 20, "Round your picture.")
  }
}

/// The heat map and its timeline.
struct ChartColors: Sendable {
  let text = Text(), background = Background(), border = Border()

  struct Text: Sendable {
    let primary = role("chart.text.primary", P.black, 75, "The years on show.")
    let secondary = role("chart.text.secondary", P.black, 50, "The days, the months and the other years.")
  }
  struct Background: Sendable {
    let recessed = role("chart.background.recessed", P.black, 4, "A day with nothing in it.")
    let raised = role("chart.background.raised", P.white, 20, "The strip the brush moves along.")
    let low = role("chart.background.low", P.bluePale, 100, "The quietest day. Those between take a colour in between.")
    let high = role("chart.background.high", P.blue, 100, "The busiest day.")
    let base = Base()

    struct Base: Sendable { let selected = role("chart.background.base.selected", P.black, 5, "What the brush lays over the weeks on show.") }
  }
  struct Border: Sendable {
    let subtle = role("chart.border.subtle", P.black, 12, hover: P.black(33), selected: P.all.swatch(P.blue, 12),
                      "Round each day, the stripes over days to come, and the marks between quarters. Selected, the brush's stripes.")
    let soft = Soft()

    struct Soft: Sendable { let selected = role("chart.border.soft.selected", P.blue, 100, "Round the brush.") }
  }
}
