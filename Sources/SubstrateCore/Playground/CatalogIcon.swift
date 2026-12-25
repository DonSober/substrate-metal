import CoreGraphics
import ZeroKitCore

/// An icon as the playground lists it: its file, where it's from, and how big the app draws it.
struct CatalogIcon {
  let file: String
  let family: String
  let size: CGFloat

  var symbol: String { Icon.symbolPrefix + file }
  /// "ChevronDownSmall" as "Chevron down small".
  var name: String {
    let words = file.replacingOccurrences(of: "Huge", with: "").reduce(into: "") { words, letter in
      words += letter.isUppercase && !words.isEmpty ? " \(letter.lowercased())" : "\(letter)"
    }
    return words
  }

  @MainActor static let all: [CatalogIcon] = {
    func own(_ family: String, _ icons: [Icon]) -> [CatalogIcon] { icons.map { CatalogIcon(file: $0.fileName, family: family, size: $0.size) } }
    return own("Rail", NavItem.allCases.map(Icon.nav)) + own("Statuses", StatusIconStory.tones.map(Icon.status))
      + own("Controls", [.list, .grid, .timeline, .filter, .search, .newInvoice, .more, .agent, .plus, .check])
      + own("Arrows and closes", [.chevronDown, .chevronDownSmall, .chevronLeft, .sortArrow, .sortClear, .closeSmall, .closeTiny, .clearFilters])
      + [CatalogIcon(file: "SelectedDot", family: "Controls", size: 8)]
      + ["Add", "Chevron", "Copy", "Delete", "Done", "Down", "File", "Folder", "More", "Right", "Search", "Send", "Settings", "Sparkles", "Warning"].map {
        CatalogIcon(file: "Huge\($0)", family: "Hugeicons", size: 16)
      }
  }()
}
