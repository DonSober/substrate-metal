import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUIAdapter

// What the panel holds for a glass preset: the stages of the effect a few at a time, what lies behind it, and what's drawn in it.

extension Inspector {
  func glassRows(_ form: InspectorForm, _ section: InspectorSection, _ id: String) {
    guard let preset = GlassPresetLibrary.shared.preset(id) else { return }
    switch section {
    case .lens: stageRows(form, preset, ["refraction"])
    case .frost:
      let library = GlassPresetLibrary.shared
      form.slider("gl.frostMacro", "Frost", Double(preset.style.material.frost.x), 0...1, step: 0.01,
                  help: "0 is completely clear, 1 is regular frosted glass. Sets the blurs, the Face values and the edge bleed together, replacing your own changes to them.",
                  covers: ["glass.\(id).gl.frostMacro"], format: InspectorForm.plain) { value in library.update(id) { $0.material.setFrost(Float(value)) } }
      stageRows(form, preset, ["frost"])
    case .color: stageRows(form, preset, ["tint", "face"])
    case .edge: stageRows(form, preset, ["rim", "bevel", "ring", "bleed"])
    case .shadow: shadowRows(form, preset)
    case .behind: behindRows(form, host.preview().glass)
    case .used: usedRows(form, preset)
    default: break
    }
  }

  private static func written(_ step: Double) -> (Double) -> String {
    { String(format: step >= 1 ? "%.0f" : step >= 0.1 ? "%.1f" : step >= 0.01 ? "%.2f" : "%.3f", $0) }
  }

  /// The knobs of some of the effect's stages, without those that would change nothing. More than one stage opens one at a time.
  private func stageRows(_ form: InspectorForm, _ preset: GlassPreset, _ keys: [String]) {
    let stages = MaterialStage.all.filter { keys.contains($0.key) }.sorted { keys.firstIndex(of: $0.key)! < keys.firstIndex(of: $1.key)! }
    guard stages.count > 1 else { return stages.forEach { knobRows(form, preset, $0) } }
    for stage in stages {
      group(form, "glass.\(stage.key)", stage.title, detail: "", help: stage.help, covers: stage.knobs.map { "glass.\(preset.id).\($0.id)" }) { knobRows(form, preset, stage) }
    }
  }

  private func knobRows(_ form: InspectorForm, _ preset: GlassPreset, _ stage: MaterialStage) {
    let library = GlassPresetLibrary.shared, id = preset.id, style = preset.style, material = style.material, isTint = stage.key == "tint"
    if isTint, material.tint.w > 0 {
      linkRows(form, "tint", style.tintColor, covers: ["glass.\(id).tintColor"]) { color in
        library.update(id) { if let color { $0.tintColor = color } else { $0 = $0.unlinkedTint } }
      }
    }
    // Linked to a colour, the tint's red, green and blue are the colour's.
    let linked = isTint && AppTokens.color(named: style.tintColor) != nil ? ["gl.m.tR", "gl.m.tG", "gl.m.tB"] : []
    for knob in stage.knobs where knob.changes(material) && !linked.contains(knob.id) {
      form.slider(knob.id, knob.label, Double(material[keyPath: knob.row][knob.lane]), knob.range, step: knob.step, help: knob.help, covers: ["glass.\(id).\(knob.id)"],
                  format: Self.written(knob.step)) { value in library.update(id) { $0.material[keyPath: knob.row][knob.lane] = Float(value) } }
    }
    if stage.key == "refraction", material.innerRefraction.w > 0 {
      form.choice("gl.fringes", "Fringes", ["Spectrum", "Warm/cool"], material.dispersionStyle.rawValue,
                  help: "Spectrum: every color, with green and magenta on thin strokes. Warm/cool: only red to yellow and blue to cyan.") { choice in
        library.update(id) { $0.material.dispersionStyle = GlassMaterial.DispersionStyle(rawValue: choice) ?? .spectrum }
      }
    }
    if stage.key == "bevel" {
      let angle = atan2(Double(material.bevelAxis.x), Double(-material.bevelAxis.y)) * 180 / .pi
      form.slider("gl.lightAngle", "Light from", angle, -180...180, help: "Where the light comes from: 0° is above, 90° the right.", format: { "\(Int($0.rounded()))°" }) { value in
        library.update(id) {
          $0.material.bevelAxis.x = Float(sin(value * .pi / 180))
          $0.material.bevelAxis.y = Float(-cos(value * .pi / 180))
        }
      }
    }
  }

  /// A tint's or a shadow's colour: one of the palette's, by name, or its own.
  private func linkRows(_ form: InspectorForm, _ key: String, _ linked: String?, covers ids: [String], _ link: @escaping (String?) -> Void) {
    let color = AppTokens.color(named: linked)
    form.b.caption("Color: \(color?.label ?? "its own")")
    form.swatches("gl.color.\(key)", [("own", "Its own", nil)] + AppTokens.Palette.all.hues.map { ($0.name, $0.label, $0.value) }, selected: color?.name ?? "own",
                  help: "Linked, a change to the color changes the glass too. Its strength stays here.") { link(AppTokens.color(named: $0)?.name) }
  }

  private func shadowRows(_ form: InspectorForm, _ preset: GlassPreset) {
    let library = GlassPresetLibrary.shared, id = preset.id
    for (i, shadow) in preset.style.shadows.enumerated() {
      @MainActor func change(_ body: @escaping (inout GlassShadow) -> Void) { library.update(id) { if $0.shadows.indices.contains(i) { body(&$0.shadows[i]) } } }
      let knobs = ShadowKnob.all.filter { AppTokens.color(named: shadow.color) == nil || !["l", "c", "h"].contains($0.key) }
      group(form, "glass.shadow.\(i)", "Shadow \(i + 1)", detail: "\(Int(shadow.y)) · \(Int(shadow.blur))", help: "A shadow the glass casts on what's under it.") {
        linkRows(form, "shadow.\(i)", shadow.color, covers: []) { color in change { if let color { $0.color = color } else { $0 = $0.unlinked } } }
        for knob in knobs {
          form.slider("gl.shadow.\(i).\(knob.key)", knob.label, Double(shadow[keyPath: knob.path]), knob.range, step: knob.step, help: knob.help,
                      format: Self.written(knob.step)) { value in change { $0[keyPath: knob.path] = Float(value) } }
        }
        form.buttons([("gl.removeShadow.\(i)", "Remove shadow \(i + 1)", "Takes this shadow away.", .plain, {
          library.update(id) { if $0.shadows.indices.contains(i) { $0.shadows.remove(at: i) } }
        })])
      }
    }
    if preset.style.shadows.count < GlassStyle.maxShadows {
      form.buttons([("gl.addShadow", "Add shadow", "Adds a soft shadow.", .plain, {
        library.update(id) { $0.shadows.append(GlassShadow(y: 8, blur: 24, opacity: 0.12, color: "palette.black")) }
      })])
    } else {
      form.note("Glass casts two shadows at most.")
    }
    form.slider("gl.merge", "Merge distance", Double(preset.style.merge), 0...40, step: 0.5, help: "Buttons closer than half of this run together. Show Buttons to see it.",
                covers: ["glass.\(id).merge"], format: { String(format: "%.1f pt", $0) }) { value in library.update(id) { $0.merge = Float(value) } }
  }

  // MARK: Behind it

  private func behindRows(_ form: InspectorForm, _ bench: GlassBench) {
    let backdrop = bench.backdrop
    switch bench.piece {
    case .panel?:
      group(form, "bd.piece", "Glass", detail: "\(Int(bench.size.width)) × \(Int(bench.size.height))", help: "How big the piece shown here is.") {
        form.b.pair({ form.slider("bd.width", "Width", bench.size.width, 40...720, help: "How wide it is here.") { bench.size.width = $0 } },
                    { form.slider("bd.height", "Height", bench.size.height, 24...480, help: "How tall it is here.") { bench.size.height = $0 } })
        form.slider("bd.corner", "Corners", bench.corner, 0...80, help: "How round its corners are here.") { bench.corner = $0 }
      }
    case .buttons?: form.slider("bd.apart", "Apart", bench.apart, 0...40, step: 0.5, help: "How far apart the buttons are, to see when they run together.") { bench.apart = $0 }
    case .pill?, nil: break
    }
    func color(_ key: String, _ label: String, _ path: WritableKeyPath<CanvasBackdrop, LabColor>, _ help: String) {
      let now = backdrop[keyPath: path]
      group(form, "bd.\(key)", label, detail: "", swatch: now.rgba, help: help) {
        form.color("bd.\(key)", label, .init(l: now.l, c: now.c, h: now.h, alpha: 1), hasAlpha: false) { new, _ in bench.backdrop[keyPath: path] = LabColor(l: new.l, c: new.c, h: new.h) }
      }
    }
    let isGradient = backdrop.base == .gradient
    form.choice("bd.base", "Fill", ["Solid", "Gradient"], backdrop.base.rawValue, help: "One color, or from one to another.") { bench.backdrop.base = .init(rawValue: $0) ?? .solid }
    if isGradient { form.choice("bd.axis", "Runs", ["Down", "Across", "Diagonal"], backdrop.axis, help: "Which way the gradient runs.") { bench.backdrop.axis = $0 } }
    color("c1", isGradient ? "From" : "Color", \.color, "The color behind the glass.")
    if isGradient { color("c2", "To", \.color2, "What the gradient ends in.") }

    group(form, "bd.words", "Text", detail: backdrop.showsText ? "\(Int(backdrop.textSize)) pt" : "Off", help: "The text behind the glass.") {
      form.toggle("bd.text", "Show", backdrop.showsText, help: "Shows or hides the text behind the glass.") { bench.backdrop.showsText = $0 }
      guard backdrop.showsText else { return }
      field(form, "bd.copyText", height: 96, isMultiline: true, copyField)
      form.slider("bd.textSize", "Size", backdrop.textSize, 8...120, help: "The text's size.") { bench.backdrop.textSize = $0 }
      form.choice("bd.weight", nil, CanvasBackdrop.weights.map(\.label), backdrop.textWeight, help: "The text's weight. Thin strokes show blur and color fringes best.") { bench.backdrop.textWeight = $0 }
      form.slider("bd.leading", "Line height", backdrop.textLineHeight, 0.9...2.5, step: 0.05, help: "The space between lines, as a multiple of the text's size.", format: InspectorForm.plain) {
        bench.backdrop.textLineHeight = $0
      }
    }
    if backdrop.showsText { color("ink", "Text color", \.ink, "The color of the text behind the glass.") }

    group(form, "bd.image", "Image", detail: backdrop.imageName ?? "None", help: "A picture from your Mac behind the glass, under the text.") {
      form.buttons([("bd.image.choose", backdrop.image == nil ? "Choose…" : "Replace…", "Puts an image from your Mac behind the glass.", .plain, { bench.pickImage() }),
                    ("bd.image.clear", "Clear", "Removes the image.", backdrop.image == nil ? .disabled : .plain, { bench.clearImage() })])
      if let problem = bench.problem { form.note(problem) }
      guard backdrop.image != nil else { return }
      form.slider("bd.imgScale", "Scale", backdrop.imageScale, 0.2...4, step: 0.05, help: "The image's size. 1 fills the stage.", format: InspectorForm.plain) { bench.backdrop.imageScale = $0 }
      form.b.pair({ form.slider("bd.imgX", "X", backdrop.imageX, -1...1, step: 0.01, help: "Moves the image sideways.", format: InspectorForm.plain) { bench.backdrop.imageX = $0 } },
                  { form.slider("bd.imgY", "Y", backdrop.imageY, -1...1, step: 0.01, help: "Moves the image up or down.", format: InspectorForm.plain) { bench.backdrop.imageY = $0 } })
      form.slider("bd.imgOpacity", "Opacity", backdrop.imageOpacity, 0...1, step: 0.01, help: "How solid the image is.", format: InspectorForm.plain) { bench.backdrop.imageOpacity = $0 }
    }
    form.toggle("bd.solid", "Reduce transparency", bench.isSolid, help: "The glass as it is with Reduce Transparency on: solid, with an outline.") { bench.isSolid = $0 }
  }

  /// A text field among the rows.
  private func field(_ form: InspectorForm, _ key: String, height: CGFloat, isMultiline: Bool, _ field: FieldControl) {
    let frame = form.b.reserve(key, height: height)
    guard frame.intersects(form.b.clip) else { return }
    field.draw(frame: frame, style: TextEditorStyle {
      $0.font = .systemRegular
      $0.fontSizePt = 12
      $0.focusBorder = (DialStyle.focus, 1)
    }, clip: form.b.clip, multiline: isMultiline)
  }

  // MARK: What's drawn in it

  private func usedRows(_ form: InspectorForm, _ preset: GlassPreset) {
    let library = GlassPresetLibrary.shared, id = preset.id
    form.b.caption("Drawn in it")
    for surface in GlassSurface.allCases {
      let picked = library.presetID(for: surface), isOn = picked == id
      form.listRow("gl.use.\(surface.rawValue)", surface.label, detail: isOn ? "" : library.preset(picked)?.name ?? "", isSelected: isOn,
                   help: isOn ? "Goes back to its default glass." : "Draws it in this glass, everywhere in the app.", covers: ["surface.\(surface.rawValue)"]) {
        library.assign(isOn ? surface.defaultPreset : id, to: surface)
      }
    }
    form.b.caption("Preset")
    if !preset.isBuiltIn {
      renamed = id
      field(form, "gl.name", height: 30, isMultiline: false, nameField)
    }
    form.buttons([("gl.new", "Duplicate", "A new preset, starting as a copy of this one.", .plain, { [self] in library.duplicate(id).map { host.open("glass/\($0)") } }),
                  ("gl.delete", "Delete", "Removes this preset. What was drawn in it goes back to its default.", preset.isBuiltIn ? .disabled : .plain, { [self] in
                    host.open("glass/\(GlassPreset.house.id)")
                    library.delete(id)
                  })])
    if preset.isBuiltIn { form.note("It's built in, so it can't be renamed or deleted.") }
  }
}
