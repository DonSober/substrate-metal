import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore

@MainActor
final class IconsStory: ComponentStory {
  let info = StoryInfo(id: "icons", name: "Icons", tier: .primitive,
                       description: "Every icon the app draws, tinted like text.")
  private var size: CGFloat = 24
  private var ink: Double = 0.8
  private var labels = true

  private static let all: [Icon] = NavItem.allCases.map(Icon.nav)
    + [.list, .grid, .timeline, .filter, .search, .newInvoice, .chevronDown, .chevronDownSmall, .chevronLeft, .chevronRight]
    + StatusIconStory.tones.map(Icon.status) + [.check, .more, .sortArrow, .sortClear, .agent, .closeSmall, .closeTiny, .clearFilters, .plus]

  var controls: [StoryControl] {
    [
      .slider("size", "Size", Double(size), 10...48, help: "Every icon's longest side. In the app each has its own size.") { "\(Int($0)) pt" },
      .slider("ink", "Ink", ink, 0.1...1, step: 0.05, help: "How strong the icons' colour is.") { String(format: "%.2f", $0) },
      .toggle("labels", "Names", labels, help: "Shows each icon's name."),
    ]
  }

  var paints: [StoryPaint] { [.color(AppTokens.Palette.ink)] }

  func set(_ key: String, to value: Double) {
    switch key {
    case "size": size = CGFloat(value)
    case "ink": ink = value
    case "labels": labels = value == 1
    default: break
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let cell = CGSize(width: 96, height: 84)
    let columns = max(1, min(6, Int(stage.width / cell.width)))
    let rows = (Self.all.count + columns - 1) / columns
    let left = (stage.midX - cell.width * CGFloat(columns) / 2).rounded()
    let top = max(stage.minY, (stage.midY - cell.height * CGFloat(rows) / 2).rounded())
    for (i, icon) in Self.all.enumerated() {
      let x = left + cell.width * (CGFloat(i % columns) + 0.5), y = top + cell.height * CGFloat(i / columns)
      ctx.drawSymbol(icon.symbolName, centerXPt: Float(x), centerYPt: Float(y + 30), pointSize: size, color: Theme.ink,
                     opacity: Float(ink))
      guard labels else { continue }
      let style = DocTableMetrics.secondary
      let name: String = if case .chevronRight = icon { "ChevronRight" } else { icon.fileName }
      ctx.drawText(name, xPt: Float(x - style.width(name, ctx.atlas) / 2),
                   yPt: Float(style.top(centringCapsOn: y + 66, scale: CGFloat(ctx.scale))), role: style.role,
                   sizePt: style.size, color: Theme.secondaryInk, features: style.features)
    }
  }
}

@MainActor
final class StatusIconStory: ComponentStory {
  static let tones: [Doc.Tone] = [.draft, .sent, .due, .partial, .paid, .void]

  let info = StoryInfo(id: "statusIcon", name: "StatusIcon", tier: .primitive,
                       description: "An invoice's status, as the table's Status cell draws it.")
  private var labels = true
  private var icons = tones.map(StatusSwap.init)

  let swaps = Swaps(inks: [AppTokens.Inks.statusQuiet])

  var controls: [StoryControl] {
    [
      .toggle("labels", "Labels", labels, help: "Shows the status's name beside its icon."),
      .button("swap", "Play swap", help: "Shrinks each icon away and grows it back, as when a row's status changes."),
    ]
  }

  var tokens: [Token] { [AppTokens.DocRow.statusIcon, AppTokens.DocRow.statusGap, AppTokens.DocRow.statusScale] }
  var paints: [StoryPaint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .color(P.overdue), .color(P.paid), .strength(P.secondary),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.inline] }
  var motions: [MotionPreset] { [AppMotion.statusOut, AppMotion.statusIn] }

  func set(_ key: String, to value: Double) {
    if key == "swap" {
      for (i, tone) in Self.tones.enumerated() { icons[i].show(tone, animate: true) }
    } else {
      labels = value == 1
    }
  }

  func advance(dtMs: Double) -> Bool {
    var moving = false
    for i in icons.indices { moving = icons[i].advance(dtMs: dtMs) || moving }
    return moving
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    typealias M = DocTableMetrics
    let gap: CGFloat = 24
    let names = Self.tones.map { labels ? Doc.statusLabels[$0] ?? "" : "" }
    let widths = names.map { M.statusIcon + ($0.isEmpty ? 0 : M.statusGap + M.inline.width($0, ctx.atlas)) }
    var x = (stage.midX - (widths.reduce(0, +) + gap * CGFloat(widths.count - 1)) / 2).rounded()
    for (i, tone) in Self.tones.enumerated() {
      let (color, opacity) = RowParts.statusInk(tone)
      ctx.drawSymbol(Icon.status(tone).symbolName, centerXPt: Float(x + M.statusIcon / 2), centerYPt: Float(stage.midY),
                     pointSize: M.statusIcon, drawScale: Float(icons[i].scale.value), color: color,
                     opacity: opacity * Float(icons[i].opacity.value))
      ctx.drawText(names[i], xPt: Float(x + M.statusIcon + M.statusGap),
                   yPt: Float(M.inline.top(centringCapsOn: stage.midY, scale: CGFloat(ctx.scale))), role: M.inline.role,
                   sizePt: M.inline.size, color: color, opacity: opacity, features: M.inline.features)
      x += widths[i] + gap
    }
  }
}

@MainActor
final class PaidRingStory: ComponentStory {
  let info = StoryInfo(id: "paidRing", name: "PaidRing", tier: .primitive,
                       description: "A ring filled clockwise from 12 o'clock by the share paid. Zoom in to inspect it.")
  private var share = MotionValue(0.6)

  var controls: [StoryControl] {
    [
      .slider("share", "Paid", share.target, 0...1, step: 0.01, help: "The share paid.") { "\(Int(($0 * 100).rounded()))%" },
      .choice("sweep", "Sweep to", ["0%", "50%", "100%"], [0, 0.5, 1].firstIndex(of: share.target) ?? -1,
              help: "Plays the ring to a share, as when a row changes invoice."),
    ]
  }

  var tokens: [Token] { [AppTokens.DocRow.ring] }
  var paints: [StoryPaint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .color(P.overdue), .strength(P.ringTrack),
    ]
  }
  var motions: [MotionPreset] { [AppMotion.ringSweep] }

  func set(_ key: String, to value: Double) {
    if key == "share" { share.snap(to: value) } else { share.animate(to: value / 2, spec: AppMotion.ringSweep.spec) }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    RowParts.ring(ctx, center: CGPoint(x: stage.midX.rounded(), y: stage.midY.rounded()), fraction: share.value)
  }

  func advance(dtMs: Double) -> Bool { share.advance(dtMs: dtMs) }
}

@MainActor
final class ClientAvatarStory: ComponentStory {
  let info = StoryInfo(id: "clientAvatar", name: "ClientAvatar", tier: .primitive,
                       description: "A gradient generated from the client's ID.")
  private let env: StoryEnvironment
  private let clients: [(id: String, name: String)]
  private var index = 0
  private var everyone = false

  init(_ env: StoryEnvironment) {
    self.env = env
    var seen = Set<String>()
    clients = env.docs.filter { seen.insert($0.clientId).inserted }.map { ($0.clientId, $0.name) }
  }

  var controls: [StoryControl] {
    let name = clients.indices.contains(index) ? clients[index].name : "—"
    return [
      .slider("client", "Client", Double(index), 0...Double(max(0, clients.count - 1)), help: "Whose avatar shows.") { _ in name },
      .toggle("everyone", "All clients", everyone, help: "Shows every client's avatar side by side."),
    ]
  }

  var tokens: [Token] { [AppTokens.DocRow.avatar] }
  var paints: [StoryPaint] { [.color(AppTokens.Palette.avatarFill), .strength(AppTokens.Palette.avatarRing)] }

  func set(_ key: String, to value: Double) {
    if key == "client" {
      index = Int(value)
      everyone = false
    } else {
      everyone = value == 1
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let shown = everyone ? clients : clients.indices.contains(index) ? [clients[index]] : []
    guard !shown.isEmpty else { return }
    let size = DocTableMetrics.avatar, step = size + 12
    let columns = max(1, min(shown.count, 8, Int((stage.width + 12) / step)))
    let rows = (shown.count + columns - 1) / columns
    let left = (stage.midX - (step * CGFloat(columns) - 12) / 2).rounded()
    let top = (stage.midY - (step * CGFloat(rows) - 12) / 2).rounded()
    for (i, client) in shown.enumerated() {
      RowParts.avatar(ctx, env.avatars, client.id, in: CGRect(x: left + step * CGFloat(i % columns),
                                                              y: top + step * CGFloat(i / columns), width: size, height: size))
    }
  }
}

@MainActor
final class CheckboxStory: ComponentStory {
  let info = StoryInfo(id: "checkbox", name: "Checkbox", tier: .primitive,
                       description: "A row's checkbox: hidden until the row is hovered or anything is selected. Click it.")
  private let env: StoryEnvironment
  private var checked = true
  private var shown = true
  private var fades = Fades(RowHover.fade)
  private var box: CGRect = .zero

  init(_ env: StoryEnvironment) {
    self.env = env
    fades.set("checked", on: true, reduceMotion: true)
    fades.set("shown", on: true, reduceMotion: true)
  }

  var controls: [StoryControl] {
    [
      .toggle("checked", "Checked", checked, help: "Checks the box, as a click does."),
      .toggle("shown", "Shown", shown, help: "Fades the box in or out, as hovering a row does."),
    ]
  }

  var tokens: [Token] { [AppTokens.DocRow.checkbox, AppTokens.DocRow.checkboxRadius] }
  let states = [AppTokens.States.checkbox]
  var stateSources: [ControlStates] { [buttons.states] }
  func prepare(for style: StateStyle) { set("shown", to: 1) }
  var paints: [StoryPaint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.checked), .strength(P.hairline),
      .color(P.checkBorder), .color(P.checkedBorder), .color(P.tick),
      .strength(P.unchecked),
    ]
  }
  private lazy var buttons = env.pageControls(info.id) { [unowned self] _ in set("checked", to: checked ? 0 : 1) }
  var motions: [MotionPreset] { [AppMotion.rowHoverFade, AppMotion.hoverFade, AppMotion.pressFade] }

  func set(_ key: String, to value: Double) {
    if key == "checked" { checked = value == 1 } else { shown = value == 1 }
    fades.set(key, on: value == 1, reduceMotion: env.reduceMotion())
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let size = DocTableMetrics.checkbox
    box = CGRect(x: (stage.midX - size / 2).rounded(), y: (stage.midY - size / 2).rounded(), width: size, height: size)
    RowParts.checkbox(ctx, box, isChecked: checked, fill: fades.progress("checked"), AppTokens.States.checkbox.look(buttons, "box"),
                      opacity: fades.progress("shown"))
    buttons.checkbox(ctx, id: "box", frame: box, label: "Checkbox", isChecked: checked)
  }
  func advance(dtMs: Double) -> Bool { fades.advance(dtMs: dtMs) }
}
