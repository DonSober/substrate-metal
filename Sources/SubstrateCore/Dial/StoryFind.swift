import CoreGraphics
import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The search field over the component browser's list of stories (⌘K). Typing keeps the stories whose
/// name, tier or scenes hold every word, and lists the values that do under them; `ComponentBrowser`
/// routes the keys, and moves the highlight.
@MainActor
final class StoryFind {
  static let id = "cb.find"

  private(set) var isFocused = false
  private(set) var text = ""
  /// The row Return opens, once there is something typed or an arrow key was pressed.
  var highlight: String?
  /// What was typed, or cleared, has changed.
  var changed: () -> Void = {}
  private let ui: ZeroKitRenderer
  private lazy var field: FieldControl = {
    let field = FieldControl(
      ui: ui, id: Self.id, label: "Find a component or value", placeholder: "Find by name", isSearch: true,
      text: Control(get: { [unowned self] in text }, set: { [unowned self] new, _ in
        text = new
        changed()
      }),
      isFocused: { [unowned self] in isFocused },
      focusChanged: { [unowned self] focused in if focused { isFocused = true } else { blur() } })
    field.selectsAll = true
    return field
  }()

  init(ui: ZeroKitRenderer) { self.ui = ui }

  var words: [String] { text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }

  func matches(_ info: StoryInfo) -> Bool {
    let all = ([info.name, info.tier.rawValue] + info.covers).joined(separator: " ").lowercased()
    return words.allSatisfy(all.contains)
  }

  func focus() { isFocused = true }

  /// Leaves the field; what's typed keeps filtering.
  func blur() {
    isFocused = false
    highlight = nil
  }

  func end() {
    blur()
    text = ""
  }

  func draw(_ ctx: RenderContext, in rect: CGRect, hovered: String?) -> [DialHit] {
    let isEmpty = text.isEmpty
    ctx.addRect(rect, radiusPt: DialStyle.radius, fill: hovered == "\(Self.id)/control" && !isFocused ? DialStyle.surfaceHover : DialStyle.surface,
                border: isFocused ? DialStyle.focus : .zero, borderWidthPt: isFocused ? 1 : 0)
    let style = TextEditorStyle {
      $0.font = .systemMedium
      $0.fontSizePt = 13
      $0.drawsField = false
      $0.leadingInsetPt = -2
    }
    field.draw(frame: rect, style: style, trailingInsetPt: isEmpty ? 14 : 18)
    let scale = CGFloat(ctx.scale)
    if !isEmpty {
      let clear = CGRect(x: rect.maxX - 28, y: rect.minY, width: 28, height: rect.height)
      field.clearButton(frame: clear) { look in
        _ = ctx.drawSymbol("xmark", centerXPt: Float(clear.midX), centerYPt: Float(clear.midY), pointSize: 10, role: .semibold,
                           color: look.isHovered ? DialStyle.textPrimary : DialStyle.textSecondary)
      }
    } else if !isFocused {
      let w = ctx.atlas.measureWidth(text: "⌘K", role: .systemMedium, sizePt: 12)
      _ = ctx.drawText("⌘K", xPt: Float(rect.maxX - 9 - w), yPt: DialStyle.top(centringCapsOn: rect.midY, size: 12, scale: scale),
                       role: .systemMedium, sizePt: 12, color: DialStyle.textTertiary)
    }
    // For its hover fill; the field takes its own presses.
    return [DialHit(id: "\(Self.id)/control", rect: rect, kind: .button)]
  }

  /// The app's scenes, read from the source they're written in: none where that isn't on this Mac.
  static func scenes(in folder: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Scene")) -> [String] {
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    return files.filter { $0.pathExtension == "swift" }
      .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
      .flatMap { $0.matches(of: #/(?m)^struct (\w+)Scene\b/#).map { String($0.1) } }
      .sorted()
  }
}
