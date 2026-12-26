import CoreGraphics

/// A piece of a screen the app draws by hand, and where it is. A page lists its own, for the tooling to pick from.
struct PageRegion {
  /// Which one it is from one frame to the next: "docRow/inv-1204".
  let id: String
  /// What it's one of: "docRow". The tooling's story of that name says what it's made of.
  let component: String
  let frame: CGRect
  var clip: CGRect? = nil
  /// What lies over the page is on a higher one.
  var floor = 0
}
