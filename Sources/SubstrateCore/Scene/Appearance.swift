/// How the page draws its chrome, where the native app departs from the web on purpose.
public struct Appearance: Equatable, Sendable {
  /// Button faces: the web's hand-styled raised pill, or liquid glass.
  public enum ButtonSurface: String, CaseIterable, Sendable {
    case web
    case glass

    /// As ZeroKitStyle's trays take it.
    var finish: Finish { self == .glass ? .glass : .flat }
  }

  /// The period trigger, pager buttons, filter and the layout toggle's indicator. Trays, date
  /// pills (which show values, not actions) and the dark new-invoice button keep the web's look.
  public var buttons: ButtonSurface

  public init(buttons: ButtonSurface = .glass) {
    self.buttons = buttons
  }
}
