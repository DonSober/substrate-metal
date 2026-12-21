import CoreText
import Foundation

/// Geist and Geist Mono for ZeroKit's text roles (Substrate's fonts; see docs/zerokit/CHANGES.md).
/// The app registers the bundled TTFs once at launch; until then, and for any name that isn't
/// registered, `GlyphAtlas` keeps the system font.
public enum GeistFonts {
    /// Set after `register(urls:)` finds the faces. Written once at launch, before any text is
    /// laid out, and only read afterwards.
    public private(set) nonisolated(unsafe) static var isRegistered = false

    /// Geist's variable face (`wght` 100–900), for weights the static files don't cover. Kept as a
    /// descriptor and never registered: its named instances reuse the static faces' PostScript
    /// names (`Geist-Regular`, `Geist-Medium`…), and registering it could put its outlines in
    /// their place. Same once-at-launch rule as `isRegistered`.
    private nonisolated(unsafe) static var variable: CTFontDescriptor?

    /// Registers font files for this process only.
    public static func register(urls: [URL]) {
        for url in urls {
            // A file registered before fails with "already registered"; what matters is below.
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        isRegistered = CTFontCreateWithName("Geist-Regular" as CFString, 12, nil).isGeist
    }

    /// Loads the variable face from `url` without registering it.
    public static func loadVariable(url: URL) {
        let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]
        guard let first = descriptors?.first else { return }
        let probe = CTFontCreateWithFontDescriptor(first, 12, nil)
        let hasWeightAxis = (CTFontCopyVariationAxes(probe) as? [[CFString: Any]])?.contains {
            ($0[kCTFontVariationAxisIdentifierKey] as? NSNumber)?.uint32Value == Self.wghtTag
        } ?? false
        if probe.isGeist && hasWeightAxis { variable = first }
    }

    /// The Geist face for a role, or `nil` to use the system font.
    public static func font(postScriptName: String, sizePt: CGFloat) -> CTFont? {
        guard isRegistered else { return nil }
        let font = CTFontCreateWithName(postScriptName as CFString, sizePt, nil)
        return font.isGeist ? font : nil
    }

    /// Geist at a CSS weight (100–900), from the variable face, or `nil` when it isn't loaded.
    public static func font(weight: CGFloat, sizePt: CGFloat) -> CTFont? {
        guard let variable else { return nil }
        let instance = CTFontDescriptorCreateCopyWithVariation(variable, NSNumber(value: Self.wghtTag), min(900, max(100, weight)))
        return CTFontCreateWithFontDescriptor(instance, sizePt, nil)
    }

    /// The OpenType `wght` axis tag.
    private static let wghtTag: UInt32 = 0x7767_6874
}

private extension CTFont {
    var isGeist: Bool {
        (CTFontCopyPostScriptName(self) as String).hasPrefix("Geist")
    }
}
