import CoreGraphics

/// Geometry in points, measured from the web app at a 1280×800 viewport (`shots/web-home.png`,
/// divided by 2 for CSS pixels). The web's page is centred in a 801 pt column; these are its
/// absolute coordinates, so a side-by-side comparison needs no offset.
enum Layout {
  static let viewport = CGSize(width: 1280, height: 800)

  /// Pill and tray metrics (`styles.css`: `.period-date`, `.period-dates`).
  static let trayPad: CGFloat = 3
  static let trayHeight: CGFloat = 32
  static let pillHeight: CGFloat = 26
  static let pillSidePad: CGFloat = 11
  static let toGap: CGFloat = 6

  static let periodY: CGFloat = 32
  static let groupLeft: CGFloat = 270
  static let groupGap: CGFloat = 8
  static let chevronArea: CGFloat = 28
  static let arrowsWidth: CGFloat = 80

  static let newInvoiceSize = CGSize(width: 40, height: 30)
  static let contentRight: CGFloat = 1071

  static let toolbarY: CGFloat = 486
  static let toolbarHeight: CGFloat = 32
  static let segmentedRect = CGRect(x: 270, y: 486, width: 120, height: 32)
  static let filterRect = CGRect(x: 398, y: 486, width: 44, height: 32)
  static let searchRect = CGRect(x: 450, y: 486, width: 620, height: 32)
}
