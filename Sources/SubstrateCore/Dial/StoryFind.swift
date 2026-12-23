import CoreGraphics
import Foundation
import ZeroKitCore

/// The search field over the component browser's list of stories (⌘K). Typing keeps the stories whose
/// name, tier or scenes hold every word; `ComponentBrowser` routes the presses and keys, and moves
/// the highlight.
@MainActor
final class StoryFind {
  static let id = "cb.find", clearID = "cb.find.clear"

  private(set) var isFocused = false
  private(set) var text = TextEditorState()
  /// The story Return opens, once there is something typed or an arrow key was pressed.
  var highlight: String?
  /// Where the field and its × were last drawn.
  private(set) var field: CGRect = .zero
  private(set) var clear: CGRect = .null
  private var layout: TextEditorLayout?

  var input: StoryTextInput? {
    guard isFocused, let layout else { return nil }
    return StoryTextInput(id: Self.id, rect: field, layout: layout, state: text, multiline: false)
  }

  var words: [String] { text.text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }

  func matches(_ info: StoryInfo) -> Bool {
    let all = ([info.name, info.tier.rawValue] + info.covers).joined(separator: " ").lowercased()
    return words.allSatisfy(all.contains)
  }

  func focus() {
    guard !isFocused else { return }
    isFocused = true
    text.setText(text.text, selectAll: true)
  }

  /// Leaves the field; what's typed keeps filtering.
  func blur() {
    isFocused = false
    highlight = nil
  }

  func end() {
    blur()
    text = TextEditorState()
  }

  /// Returns whether the words changed.
  func edit(_ mutate: (inout TextEditorState) -> Void) -> Bool {
    let before = text.text
    mutate(&text)
    return text.text != before
  }

  func draw(_ ctx: RenderContext, in rect: CGRect, hovered: String?) -> [DialHit] {
    field = rect
    let isEmpty = text.text.isEmpty
    ctx.addRect(rect, radiusPt: DialStyle.radius, fill: hovered == Self.id && !isFocused ? DialStyle.surfaceHover : DialStyle.surface,
                border: isFocused ? DialStyle.focus : .zero, borderWidthPt: isFocused ? 1 : 0)
    layout = ctx.textEditor(id: Self.id, rect: rect, state: text, placeholder: "Find a component", role: .systemMedium,
                            fontSizePt: 13, multiline: false, isFocused: isFocused, drawsField: false, axRole: .textField,
                            trailingInsetPt: isEmpty ? 14 : 18, leadingInsetPt: -2)
    var hits = [DialHit(id: Self.id, rect: rect, kind: .button)]
    let scale = CGFloat(ctx.scale)
    clear = .null
    if !isEmpty {
      clear = CGRect(x: rect.maxX - 28, y: rect.minY, width: 28, height: rect.height)
      _ = ctx.drawSymbol("xmark", centerXPt: Float(clear.midX), centerYPt: Float(clear.midY), pointSize: 10, role: .semibold,
                         color: hovered == Self.clearID ? DialStyle.textPrimary : DialStyle.textSecondary)
      ctx.registerHit(HitRegion(id: Self.clearID, rectPt: clear, zOrder: 20, role: .button, label: "Clear the search"))
      hits.append(DialHit(id: Self.clearID, rect: clear, kind: .button))
    } else if !isFocused {
      let w = ctx.atlas.measureWidth(text: "⌘K", role: .systemMedium, sizePt: 12)
      _ = ctx.drawText("⌘K", xPt: Float(rect.maxX - 9 - w), yPt: DialStyle.top(centringCapsOn: rect.midY, size: 12, scale: scale),
                       role: .systemMedium, sizePt: 12, color: DialStyle.textTertiary)
    }
    return hits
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
