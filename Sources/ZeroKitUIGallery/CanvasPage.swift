import CoreGraphics
import ZeroKitUI
import ZeroKitUIAdapter

/// Surfaces that are dragged on: panels their owner sizes, a canvas that pans and zooms, a rectangle
/// that selects, a strip that scrolls sideways, and a part with a menu of its own.
@MainActor final class CanvasPage {
  private let ui: ZeroKitRenderer
  private(set) var panels: PrimitiveInstance<ResizableOptions, ResizableState, ResizableApi, ResizableSlots>!
  /// The panels' sizes, which this page owns: the group shows what it's given back.
  private(set) var layout = [25.0, 50, 25]
  private(set) var layoutCommits = 0
  let viewport: Viewport
  private(set) var nodePresses = 0
  private(set) var lasso: Lasso!
  private(set) var chosen: [String] = []
  private(set) var stripOffset: CGFloat = 0
  private(set) var isMenuOpen = false

  private static let group = CGRect(24, 86, 648, 110)
  private static let board = CGRect(24, 236, 310, 150)
  private static let field = CGRect(362, 236, 310, 150)
  private static let strip = CGRect(24, 426, 310, 50)

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    viewport = Viewport(host: ui.runtime, surface: { Self.board })
    panels = resizable.make(id: "panels", host: ui.runtime, options: options())
    panels.api.setSpace(ResizableLayout.space(for: 3, in: Self.group, .horizontal, handleSize: 2))
    lasso = Lasso(
      host: ui.runtime, draft: StateLink(nil), items: { Self.boxes.map { Lasso.Item($0.key, frame: $0.frame) } },
      selected: { [unowned self] in chosen },
      set: { [unowned self] keys, _ in
        chosen = keys
        return true
      })
  }

  private func options() -> ResizableOptions {
    ResizableOptions(
      panels: [.init("files", minSize: .percent(15), isCollapsible: true, handleLabel: "Resize files"),
               .init("editor", minSize: .percent(20), handleLabel: "Resize editor"), .init("notes", minSize: .percent(10))],
      layout: Control(value: layout, onChange: { [unowned self] layout, _ in
        self.layout = layout
        ui.runtime.invalidate()
      }, onCommit: { [unowned self] _, _ in layoutCommits += 1 }))
  }

  /// Hands the group the sizes it asked for, before a frame is drawn.
  func update() { if panels.options.layout.value != layout { panels.setOptions(options()) } }

  func pinch(_ factor: CGFloat, at point: CGPoint) { if Self.board.contains(point) { viewport.pinch(factor, at: point) } }

  func render(_ draw: Draw) {
    renderPanels(draw)
    renderBoard(draw)
    renderField(draw)
    renderStrip(draw)
    renderMenu(draw)
  }

  private func renderPanels(_ draw: Draw) {
    draw.string("Resizable, sized by its owner", x: 24, y: 74, muted: true)
    let frames = panels.api.frames(in: Self.group, handleSize: 2)
    ui.part(panels.part(\.root), frame: Self.group) { _ in
      for (index, panel) in panels.state.panels.enumerated() {
        ui.part(panels.part(\.panel, panel.id), frame: frames.panels[index]) { look in
          draw.well(look.frame)
          draw.string("\(panel.id) \(Int(panels.state.size(panel.id).rounded()))%", x: look.frame.minX + 10, y: look.frame.midY,
                      width: look.frame.width - 14)
        }
      }
      for (index, handle) in frames.handles.enumerated() {
        let id = panels.state.panels[index].id
        ui.part(panels.part(\.handle, id), frame: frames.hits[index]) { look in
          let isLit = look.isHovered || look.isPressed || look.showsFocus
          draw.fill(isLit ? handle.insetBy(dx: -1, dy: 0) : handle, isLit ? draw.colors.accent : draw.colors.borderStrong)
        }
      }
    }
  }

  private static let nodes = [("Input", CGRect(20, 20, 80, 34)), ("Blur", CGRect(130, 60, 80, 34)), ("Output", CGRect(240, 20, 80, 34))]

  private func renderBoard(_ draw: Draw) {
    draw.string("Viewport: drag, scroll, pinch, + - 0", x: 24, y: 224, muted: true)
    let props = SurfaceProps(
      semantics: Semantics { $0.label = "Board"; $0.value = "\(Int((viewport.transform.zoom * 100).rounded()))%" }, focus: .tabStop,
      onKey: { [viewport] in viewport.key($0) }, onPointer: { [viewport] in viewport.pointer($0) },
      onScroll: { [viewport] in viewport.scroll($0) })
    ui.part(draw.area.part(\.surface, "board", props), frame: Self.board, clip: Self.board, scrollsSideways: true) { look in
      draw.well(look.frame)
      for (name, frame) in Self.nodes {
        let node = SurfaceProps(role: .button, semantics: Semantics { $0.label = name }, onPointer: { [unowned self] input in
          guard input.phase == .down, input.button == 0, !viewport.isPanPress(input) else { return false }
          nodePresses += 1
          return true
        })
        ui.part(draw.area.part(\.surface, "node-\(name)", node), frame: viewport.toScreen(frame)) { draw.box($0, name) }
      }
      draw.ring(look.frame.insetBy(dx: 3, dy: 3), look.showsFocus)
    }
  }

  private static let boxes = (0..<8).map { index in
    (key: "\(index + 1)", frame: CGRect(field.minX + 24 + CGFloat(index % 4) * 68, field.minY + 24 + CGFloat(index / 4) * 60, 48, 40))
  }

  private func renderField(_ draw: Draw) {
    draw.string("Lasso: drag across the boxes", x: 362, y: 224, muted: true)
    let props = SurfaceProps(
      semantics: Semantics { $0.label = "Boxes"; $0.value = "\(chosen.count) selected" },
      onPointer: { [unowned self] in lasso.pointer($0, surface: Self.field) })
    ui.part(draw.area.part(\.surface, "field", props), frame: Self.field, clip: Self.field) { look in
      draw.well(look.frame)
      for box in Self.boxes {
        let isOn = lasso.draft == nil ? chosen.contains(box.key) : lasso.touches(box.key)
        draw.fill(box.frame, isOn ? draw.colors.accent : draw.colors.border, radius: 5)
        draw.string(box.key, x: box.frame.midX - 4, y: box.frame.midY)
      }
      if let rect = lasso.draft?.rect {
        draw.ctx.addRect(rect.offsetBy(dx: Self.field.minX, dy: Self.field.minY), fill: draw.colors.accentSoft,
                         border: draw.colors.accent, borderWidthPt: 1)
      }
    }
  }

  private func renderStrip(_ draw: Draw) {
    draw.string("Scrolls sideways", x: 24, y: 414, muted: true)
    let scroller = draw.area.part(\.scroller, "strip", { [unowned self] input in
      guard input.delta.dx != 0 else { return false }
      stripOffset = min(20 * 70 - Self.strip.width, max(0, stripOffset + input.delta.dx))
      ui.runtime.invalidate()
      return true
    })
    ui.part(scroller, frame: Self.strip, clip: Self.strip, scrollsSideways: true) { look in
      draw.well(look.frame)
      for index in 0..<20 {
        let frame = CGRect(Self.strip.minX + 6 + CGFloat(index) * 70 - stripOffset, Self.strip.minY + 8, 64, 34)
        guard frame.intersects(Self.strip) else { continue }
        draw.box(frame, "Day \(index + 1)", hovered: false, ring: false)
      }
    }
  }

  private func renderMenu(_ draw: Draw) {
    draw.string("Secondary press", x: 362, y: 414, muted: true)
    let props = SurfaceProps(
      role: .button, semantics: Semantics { $0.label = "Has a menu"; $0.hasPopup = .menu; $0.isExpanded = isMenuOpen },
      onPointer: { [unowned self] input in
        guard input.phase == .down else { return false }
        isMenuOpen = input.button == 1
        ui.runtime.invalidate()
        return true
      },
      onAction: { [unowned self] action in
        guard action == .showMenu else { return false }
        isMenuOpen = true
        ui.runtime.invalidate()
        return true
      })
    ui.part(draw.area.part(\.surface, "menu", props), frame: CGRect(362, 426, 150, 50)) {
      draw.box($0, isMenuOpen ? "Menu is open" : "Right-click me", on: isMenuOpen)
    }
  }
}
