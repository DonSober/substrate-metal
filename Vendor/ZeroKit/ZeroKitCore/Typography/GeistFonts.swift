import CoreText
import Foundation

/// Geist and Geist Mono for ZeroKit's text roles (Substrate's fonts; see Vendor/ZeroKit/CHANGES.md).
/// The app registers the bundled TTFs once at launch; until then, and for any name that isn't
/// registered, `GlyphAtlas` keeps the system font.
public enum GeistFonts {
    /// Set after `register(urls:)` finds the faces. Written once at launch, before any text is
    /// laid out, and only read afterwards.
    public private(set) nonisolated(unsafe) static var isRegistered = false

    /// Registers font files for this process only.
    public static func register(urls: [URL]) {
        var ok = true
        for url in urls {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                ok = false
            }
        }
        isRegistered = ok && CTFontCreateWithName("Geist-Regular" as CFString, 12, nil).isGeist
    }

    /// The Geist face for a role, or `nil` to use the system font.
    public static func font(postScriptName: String, sizePt: CGFloat) -> CTFont? {
        guard isRegistered else { return nil }
        let font = CTFontCreateWithName(postScriptName as CFString, sizePt, nil)
        return font.isGeist ? font : nil
    }
}

private extension CTFont {
    var isGeist: Bool {
        (CTFontCopyPostScriptName(self) as String).hasPrefix("Geist")
    }
}
