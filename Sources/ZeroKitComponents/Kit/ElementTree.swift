import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// What a kit drew in its last frame: each element, where it is, what it looks as, and what's in it. A panel or an
/// inspector reads it, and no control needs code for that:
///
///     let tree = ElementTree()
///     kit.tree = tree                       // from the next frame on
///     tree.path(at: pointer).last?.look     // the style of what's under the pointer
///     kit.tree = nil                        // nothing is kept, and a frame costs what it did
///
/// It only has what a kit draws. A scene that draws by hand isn't in it.
@MainActor public final class ElementTree {
  public enum Kind: Equatable, Sendable {
    case row, column, stack
    case text(String), icon(String)
    /// One of the kit's that draws itself, by name: "Button".
    case control(String)
    /// A `kit.box` of the app's.
    case drawing
  }

  /// What says how it looks.
  public enum Look: Sendable {
    case style(Style), button(ButtonStyle), text(TextStyle)
  }

  public struct Node: Identifiable, Sendable {
    /// Its part's, if it has one. If not, its place in what it's in, so that lasts only as long as the layout does.
    public let id: String
    public let kind: Kind
    public let look: Look?
    /// The primitive's part it is, which takes its input.
    public let part: PartRef?
    /// On the canvas, as pointer input is. What a press shrinks keeps the frame it was laid out in.
    public let frame: CGRect
    /// Nil: nothing cuts it off.
    public let clip: CGRect?
    /// 0 is the page. What floats over that is higher.
    public let floor: Int
    /// Nil: it draws itself, and keeps its states to itself.
    public let state: PartState?
    /// How far it has come to being on.
    public let on: Float
    public internal(set) var children: [Node] = []

    public func contains(_ point: CGPoint) -> Bool { frame.contains(point) && clip?.contains(point) != false }
  }

  /// In the order they were drawn.
  public private(set) var roots: [Node] = []
  private var open: [Node] = []
  private var next: [Node] = []

  public init() {}

  /// What's under a point, from the outermost to the innermost. Whatever lies on top wins.
  public func path(at point: CGPoint) -> [Node] {
    var best: [Node] = [], path: [Node] = []
    func visit(_ node: Node) {
      path.append(node)
      if node.contains(point), node.floor >= best.last?.floor ?? 0 { best = path }
      node.children.forEach(visit)
      path.removeLast()
    }
    roots.forEach(visit)
    return best
  }

  /// The way to an element, from the outermost. Empty: it isn't there any more.
  public func path(to id: Node.ID) -> [Node] {
    func find(_ nodes: [Node]) -> [Node]? {
      for node in nodes {
        if node.id == id { return [node] }
        if let rest = find(node.children) { return [node] + rest }
      }
      return nil
    }
    return find(roots) ?? []
  }

  // MARK: Filling it

  func begin() { (open, next) = ([], []) }
  func end() { roots = next }

  func enter(_ ctx: RenderContext, _ kind: Kind, _ look: Look?, _ part: AnyPart?, _ frame: CGRect, _ state: PartState? = nil, on: Float = 0) {
    let id = part?.ref.description ?? "\(open.last.map { "\($0.id)/" } ?? "")\(open.last?.children.count ?? next.count)"
    open.append(Node(id: id, kind: kind, look: look, part: part?.ref, frame: ctx.zoomed(frame), clip: ctx.scopedClipPt.map(ctx.zoomed), floor: ctx.floor,
                     state: state, on: on))
  }

  func leave() {
    let node = open.removeLast()
    if open.isEmpty { next.append(node) } else { open[open.count - 1].children.append(node) }
  }
}
