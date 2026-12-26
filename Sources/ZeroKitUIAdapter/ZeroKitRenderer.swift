import CoreGraphics
import ZeroKitCore
import ZeroKitUI

/// What a part's drawing may depend on, besides its primitive's state.
@MainActor public struct PartVisuals {
  public let ref: PartRef
  public let role: Role?
  public let semantics: Semantics
  public let frame: CGRect
  /// The pointer is over the part or something inside it.
  public let isHovered: Bool
  /// The pointer is down on the part and still over it, or the part is being dragged.
  public let isPressed: Bool
  public let isFocused: Bool
  /// Focused, and by something other than the pointer: draw a focus ring.
  public let showsFocus: Bool
  public var isDisabled: Bool { semantics.isDisabled }
  let transition: Transition?
  unowned let renderer: ZeroKitRenderer
}

/// Renders ZeroKitUI's parts through a `RenderContext` and feeds their `UIRuntime` input.
///
/// A page controller owns one, brackets each frame with `begin` and `end`, nests `part` calls in
/// between, and forwards its input calls (see `ZeroKitRenderer+Input.swift`). It draws nothing: how a
/// part looks is up to the closure it's rendered with.
@MainActor public final class ZeroKitRenderer {
  public let runtime: UIRuntime

  /// The last frame's context. Its hit regions stay valid until the next frame begins.
  public internal(set) var context: RenderContext?
  /// The parts on screen by the ID of their hit region.
  var refs: [String: PartRef] = [:]
  /// The pointer, or nil while it's off the canvas.
  public internal(set) var pointer: CGPoint?
  var pointerModifiers: Modifiers = []
  /// The button of the press under way: 1 for the right one or a Control-click.
  var pointerButton = 0
  /// The text editors on screen, by the ID of the part each is in.
  var editors: [String: Editor] = [:]
  /// The press that's selecting text, from where it began.
  var textDrag: TextDrag?
  /// The sizes its default look draws with.
  public var tokens = LookTokens()
  /// How fast parts ease into hover, press and focus.
  public var motion = MotionTimings()
  /// Moves a part's hover, press and focus the page's own way, from the value given; by default they
  /// glide over `motion`. Set it before the first frame.
  public var animation: ((PartAmount, Double) -> any PartAnimation)?
  /// How fast a part's hover, press and focus ease, as a share of normal: a playground's slow motion.
  public var pace: ((PartRef) -> Double)?
  /// Hover, press and focus, eased, of the parts that read them.
  var amounts: [PartRef: Amounts] = [:]
  /// Those of `amounts` that are lit or moving.
  var restless: Set<PartRef> = []
  /// The parts kept in a state (`hold`).
  var held: [PartRef: PartPhase] = [:]
  /// How many frames have ended.
  public internal(set) var frame = 0
  /// How many of `amounts` this frame has read.
  var readCount = 0
  /// How far popups and toasts have appeared, on its way or there, as the last frames read it.
  var eases: [PartRef: Ease] = [:]
  /// Ends the frame callback that keeps frames coming while one is on its way.
  var easing: Cleanup?
  struct TextDrag {
    enum Unit { case character, word, line }
    var id: String
    var unit: Unit
    var anchor: Range<Int>
  }
  /// The parts moved since the pointer was last checked against them.
  var hoverIsStale = false
  /// The system time that stands for `runtime.now == 0`, once a frame has been stepped.
  var origin: Double?
  /// False when a headless driver steps with a clock of its own.
  var followsSystemClock = false

  /// The children gathered so far of each part being rendered, outermost first.
  private var open: [Open] = []
  private struct Open {
    /// Counted from the floor it's on.
    var z: Int
    /// It holds what's on a floor and is no part itself.
    var isFloor = false
    /// The frame of the closest part that takes input, which speaks for plain parts drawn inside it.
    var target: CGRect?
    var nodes: [ComponentNode] = []
    /// What `says` was told while it was rendered, piece by piece. Joined once, when the part closes: joining as
    /// each piece comes would copy all of them again for every text drawn.
    var words: [String] = []
  }
  /// The hit region IDs of the parts being rendered, outermost first.
  private var parents: [String] = []

  /// What has a floor of its own, in the order it opened, and whether this frame has drawn it.
  private var floors: [(id: String, isDrawn: Bool)] = []
  /// The parts on this frame's floors.
  private var onFloors: [(floor: Int, nodes: [ComponentNode])] = []

  public init(runtime: UIRuntime = UIRuntime()) { self.runtime = runtime }

  /// Starts a frame. `pointer` is the canvas's `pointerPt`, which also covers moves the canvas kept
  /// to itself, like those during a scroll.
  public func begin(_ context: RenderContext, pointer: CGPoint? = nil) {
    self.context = context
    if let pointer { self.pointer = pointer }
    runtime.viewport = CGRect(origin: .zero, size: context.viewportPt)
    runtime.beginRender()
    refs.removeAll(keepingCapacity: true)
    open = [Open(z: 0)]
    parents = []
    onFloors = []
    // One that a frame leaves out has closed, and opens on top the next time.
    floors.removeAll { !$0.isDrawn }
    for i in floors.indices { floors[i].isDrawn = false }
  }

  // MARK: Floors

  /// Draws `body` and the parts in it over the page, on a floor of its own. Call it wherever suits you, like inside the
  /// button that opens it: no clip, zoom or part around the call reaches it, only a fade or a scale does. Floors stack
  /// in the order they opened, so a menu opened from a dialog lies over that dialog, and so on up. On it, draw as you
  /// would on a page: `z` and `RenderLayer` both start again from the bottom.
  ///
  /// It opens the first frame you call this, so don't while there's nothing to show. `popup` sees to that itself.
  ///
  /// - Parameters:
  ///   - id: Which floor it is from one frame to the next.
  ///   - isTopmost: Over every other floor, whenever it opened, like toasts.
  public func floor(_ id: String, isTopmost: Bool = false, _ body: () -> Void) {
    guard let context, !open.isEmpty else { return assertionFailure("Draw floors between begin and end") }
    let place = floors.firstIndex { $0.id == id } ?? floors.count
    if place == floors.count { floors.append((id, true)) }
    floors[place].isDrawn = true
    // Room between them for what's `raised` on each.
    let number = (place + 1 + (isTopmost ? 1000 : 0)) * 8
    let outer = (open: open, parents: parents)
    open = [Open(z: 0, isFloor: true)]
    parents = []
    context.withFloor(number, body)
    onFloors.append((number, open[0].nodes))
    (open, parents) = outer
  }

  /// A part on a floor of its own, like a menu, a popover or a dialog. See `floor` and `part`.
  @discardableResult public func popup(_ part: AnyPart, frame: CGRect, isTopmost: Bool = false,
                                       content: (PartVisuals) -> Void = { _ in }) -> Bool {
    // One that's closed has no place in the stack yet.
    guard let context, part.read(at: context.zoomed(frame)) != nil else { return false }
    var isPresent = false
    floor(part.ref.description, isTopmost: isTopmost) { isPresent = self.part(part, frame: frame, content: content) }
    return isPresent
  }

  /// Renders a part and, through nested calls in `content`, the parts inside it. A part that isn't
  /// present is skipped with its content.
  ///
  /// Every part is also a hit region named `part.ref.description`, so hit testing, `--agent-inspect`
  /// and `diagnoseClick` see it. A plain part inside one that takes input isn't: the outer one
  /// answers for it.
  ///
  /// - Parameters:
  ///   - clip: Clips the part and its content, on top of the clips around it.
  ///   - z: Its place in the stack for input, on its floor; by default that of the part around it. A part raised above
  ///     its surroundings keeps the pointer from what it covers even if it takes no input. For one that has to be drawn
  ///     above them too, like a popup, use `popup`.
  ///   - scrollsSideways: Registers a horizontal scroll zone, which the canvas needs before it sends
  ///     sideways scrolling. On by itself for a part with a horizontal `orientation` and `onScroll`.
  /// - Returns: Whether the part is present.
  @discardableResult public func part(
    _ part: AnyPart, frame: CGRect, clip: CGRect? = nil, z: Int? = nil, scrollsSideways: Bool = false,
    content: (PartVisuals) -> Void = { _ in }
  ) -> Bool {
    guard let context, !open.isEmpty else {
      assertionFailure("Render parts between begin and end")
      return false
    }
    // Only these two: a copy of the whole entry would share its `nodes`, and every part would copy its siblings.
    let around = (z: open[open.count - 1].z, target: open[open.count - 1].target, isFloor: open[open.count - 1].isFloor)
    // Pointer input is measured against this, so under a zoom it's where the part shows on the canvas.
    // At once, so a popup rendered after its trigger is placed against where that is now.
    let onCanvas = context.zoomed(frame)
    guard let reading = part.read(at: onCanvas) else { return false }
    let id = part.ref.description
    assert(refs[id] == nil, "\(id) was rendered twice in one frame")
    refs[id] = part.ref

    let place = z ?? around.z
    let takesInput = reading.takesInput
    let isRaised = place > around.z || around.isFloor
    assert(isRaised || (reading.role != .dialog && reading.role != .alertDialog && reading.role != .tooltip),
           "Render \(id) with `popup`, or what it covers takes its input")
    var inner = Open(z: place, target: takesInput ? frame : around.target)

    func render() {
      if takesInput || isRaised || around.target?.contains(frame) != true {
        context.registerHit(HitRegion(
          id: id, rectPt: frame, zOrder: place, role: reading.role.map { $0.hitRole(for: reading.semantics) } ?? (part.hasPress ? .button : .group),
          label: reading.semantics.label ?? "", value: reading.semantics.value, groupID: parents.last,
          isSelected: reading.semantics.isSelected ?? reading.semantics.isPressed ?? (reading.semantics.checked == .on),
          isEnabled: !reading.semantics.isDisabled, isInteractive: takesInput || isRaised))
      }
      if scrollsSideways || (part.hasScroll && reading.semantics.orientation == .horizontal) {
        context.registerScrollZone(id: id, rectPt: context.scopedClipPt.map(frame.intersection) ?? frame, isHorizontal: true)
      }
      open.append(inner)
      parents.append(id)
      content(visuals(of: part.ref, reading, frame: frame))
      parents.removeLast()
      inner = open.removeLast()
      open[open.count - 1].nodes.append(
        ComponentNode(part: part, frame: onCanvas, clip: context.scopedClipPt.map(context.zoomed), z: place + context.floor * RenderContext.floorHeight,
                      children: inner.nodes, text: inner.words.isEmpty ? nil : inner.words.joined(separator: " ")))
    }
    if let clip { context.withClip(clip, render) } else { render() }
    return true
  }

  /// Tells VoiceOver the text drawn in the part being rendered, which it can't see. Call it inside `part`, beside the
  /// drawing. A part with no label of its own is then named by it, like a title, and so is what that part labels or
  /// describes: a dialog by its title, a control by its field's label and help. One with a label keeps that.
  public func says(_ words: String) {
    guard open.count > 1, !words.isEmpty else { return }
    open[open.count - 1].words.append(words)
  }

  /// Ends the frame: new parts bind, parts that left unbind. A state change made while binding asks
  /// for another frame through `runtime.onInvalidate`, which the canvas answers.
  public func end() {
    guard open.count == 1 else { return assertionFailure("end without begin") }
    let roots = open[0].nodes + onFloors.sorted { $0.floor < $1.floor }.flatMap(\.nodes)
    open = []
    onFloors = []
    runtime.commit(roots)
    editors = editors.filter { refs[$0.key] != nil }
    hoverIsStale = true
    keepEasing()
    settleAmounts()
  }

  private func visuals(of ref: PartRef, _ reading: PartReading, frame: CGRect) -> PartVisuals {
    let facts = facts(of: ref)
    return PartVisuals(
      ref: ref, role: reading.role, semantics: reading.semantics, frame: frame, isHovered: facts.isHovered, isPressed: facts.isPressed,
      isFocused: facts.isFocused, showsFocus: facts.showsFocus, transition: reading.transition, renderer: self)
  }
}

extension Role {
  /// The closest role a hit region has, for the cursor, the canvas's Tab order and `--agent-inspect`.
  /// VoiceOver doesn't read it: it gets the part's own role.
  func hitRole(for semantics: Semantics) -> AXRole {
    switch self {
    case .button: semantics.hasPopup == nil ? .button : .popUpButton
    case .link: .link
    case .checkbox, .switch: .toggle
    case .radio, .tab: .tab
    case .slider, .spinButton, .scrollbar: .slider
    case .combobox: .popUpButton
    case .menu, .menuBar: .menu
    case .menuItem, .menuItemCheckbox, .menuItemRadio: .menuItem
    case .listbox, .list, .tree: .list
    case .option, .listItem, .treeItem, .row: .row
    case .grid, .table: .table
    case .gridCell, .cell, .columnHeader, .rowHeader: .cell
    case .textField: .textField
    case .searchField: .searchField
    case .textArea: .textArea
    case .progressBar, .meter: .progressIndicator
    case .image: .image
    case .heading: .heading
    case .text, .status, .alert: .staticText
    case .radioGroup, .tabList, .tabPanel, .group, .region, .toolbar, .separator, .dialog, .alertDialog, .tooltip,
         .form, .navigation: .group
    }
  }
}
