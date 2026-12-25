import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle

/// Something of a screen the app draws by hand, that can be picked: a story says what it's made of.
struct InspectorRegion {
  /// Which one it is from one frame to the next: "docRow/inv-1204".
  let id: String
  /// The story that's its component's home.
  let story: String
  let frame: CGRect
  var clip: CGRect? = nil
  /// What lies over the page is on a higher one.
  var floor = 0
}

/// What the inspector has picked. It's found again each frame, so its outline goes where it goes.
struct InspectorTarget {
  enum Kind {
    /// One of a kit's elements, and the way to it from the outermost.
    case element(ElementTree.Node, path: [ElementTree.Node])
    case story(InspectorRegion, any ComponentStory)
    /// What's on the playground's stage, which needs no outline.
    case item(CatalogItem)
  }
  let kind: Kind

  var id: String {
    switch kind {
    case .element(let node, _): node.id
    case .story(let region, _): region.id
    case .item(let item): item.id
    }
  }
  var frame: CGRect {
    switch kind {
    case .element(let node, _): node.frame
    case .story(let region, _): region.frame
    case .item: .zero
    }
  }
  var clip: CGRect? {
    switch kind {
    case .element(let node, _): node.clip
    case .story(let region, _): region.clip
    case .item: nil
    }
  }

  @MainActor var name: String {
    switch kind {
    case .element(let node, _): node.title
    case .story(_, let story): story.info.name
    case .item(let item): item.title
    }
  }

  @MainActor var story: (any ComponentStory)? {
    switch kind {
    case .story(_, let story): return story
    case .item(let item): if case .story(let story) = item.kind { return story } else { return nil }
    case .element: return nil
    }
  }

  /// It's timing itself, a transition or a token of it, rather than something that moves.
  @MainActor var isTransition: Bool {
    guard case .item(let item) = kind else { return false }
    switch item.kind {
    case .motion, .size: return true
    default: return false
    }
  }
}

extension ElementTree.Node {
  /// The style with a name it's drawn as: one that can be changed.
  var namedStyle: Style? {
    if case .style(let style) = look, style.name != nil { return style }
    return nil
  }

  var button: ButtonStyle? { if case .button(let style) = look { style } else { nil } }

  /// "Nav item", or what kind of thing it is.
  @MainActor var title: String {
    if let name = namedStyle?.name { return Change.title(ofStyle: name) }
    switch kind {
    case .row: return "Row"
    case .column: return "Column"
    case .stack: return "Stack"
    case .text(let words): return words.count > 24 ? "\(words.prefix(24))…" : words
    case .icon: return "Icon"
    case .control(let name): return name
    case .drawing: return "Drawing"
    }
  }

  /// The first text in it.
  var firstText: TextStyle? {
    if case .text(let style) = look { return style }
    for child in children { if let text = child.firstText { return text } }
    return nil
  }

  func forEach(_ body: (ElementTree.Node) -> Void) {
    body(self)
    children.forEach { $0.forEach(body) }
  }
}
