/// What each control in the component browser's right panel does, by id: shown while H is held and
/// read by VoiceOver. A material's knobs carry their own (`MaterialKnob.help`).
@MainActor
enum PanelHelp {
  static func glass(_ id: String) -> String? {
    if let knob = MaterialStage.knobs[id] { return knob.help }
    if id.hasPrefix("gl.select.") { return "Edits this preset. Every surface drawn in it changes too." }
    if id.hasPrefix("gl.removeShadow.") { return "Takes this shadow away." }
    if id.hasPrefix("gl.shadow."), let knob = ShadowKnob.all.first(where: { id.hasSuffix(".\($0.key)") }) { return knob.help }
    if id.hasPrefix("gl.surface.") { return "Shows the preset this piece of glass is drawn in." }
    if id.hasPrefix("gl.open.") { return "A colour of the palette's, or one of its own." }
    if id.hasPrefix("gl.color.") { return "Linked, a change to the colour changes the glass too. Its strength stays here." }
    if id.hasPrefix("gl.assign.") { return "Draws it in this preset, here and in the app." }
    return glass[id]
  }

  static func color(_ id: String) -> String? {
    if id == "color.behind" { return "What the glass lies on: the window's colour, or a backdrop of your own." }
    return color[id] ?? glass[id]
  }

  private static let color: [String: String] = [
    "color.save": "Writes the colours and ink strengths to component-tokens.json, and the glass links to glass-presets.json.",
    "color.copy": "Copies the colours and ink strengths as JSON.",
    "color.reset": "Puts every colour and ink strength back to its built-in value. Glass links stay.",
    "color.back": "Back to every colour, or to the story whose link brought you here.",
    "color.folder.colors": "The named colours. A change shows everywhere the colour is used.",
    "color.folder.inks": "How strongly the ink, or white, shows in each place.",
    "color.folder.ink": "Which strength each piece of this text takes.",
  ]

  static func motion(_ id: String) -> String? { motion[id] }

  /// The rows every component story shares; its own controls and tokens carry their help.
  static func browser(_ id: String) -> String? { browser[id] }

  private static let glass: [String: String] = [
    "gl.save": "Writes the presets to glass-presets.json, which the app loads at launch.",
    "gl.copy": "Copies the presets as JSON.",
    "gl.reset": "Puts the built-in presets back to their built-in values. Your own presets stay.",
    "gl.folder.presets": "The named glass styles. ⌘-click a piece on the canvas to pick which one it is drawn in.",
    "gl.new": "A new preset, starting as a copy of this one.",
    "gl.delete": "Removes this preset. Surfaces that had it go back to their default.",
    "gl.name": "The preset's name.",
    "gl.folder.shadows": "Shadows the glass casts on what's under it.",
    "gl.addShadow": "Adds a drop shadow.",
    "gl.folder.merge": "How near pieces drawn as one group come before they flow together.",
    "gl.merge": "Buttons closer than half of this join up.",
    "gl.folder.refraction": "How the glass bends and enlarges what's behind it.",
    "gl.folder.frost": "How blurred things look through the glass.",
    "gl.folder.face": "How the glass changes the colours behind it.",
    "gl.folder.bleed": "Blurred colour from around the glass, seeping in at its edge.",
    "gl.folder.ring": "A soft shadow just inside the glass's edge.",
    "gl.folder.tint": "A colour laid into the glass.",
    "gl.folder.rim": "The light along the glass's edge.",
    "gl.folder.bevel": "The thin dark line just outside the glass, and where the light comes from.",
    "bd.base": "Solid: one colour.\nGradient: from one colour to another.",
    "bd.axis": "Which way the gradient runs.",
    "bd.c1.l": "How light the first colour is.",
    "bd.c1.c": "How vivid the first colour is. 0 is grey.",
    "bd.c1.h": "The first colour's hue, in degrees.",
    "bd.c2.l": "How light the second colour is.",
    "bd.c2.c": "How vivid the second colour is. 0 is grey.",
    "bd.c2.h": "The second colour's hue, in degrees.",
    "bd.text": "Shows or hides the text behind the glass.",
    "bd.copyText": "The text behind the glass. Click to edit it, Escape to finish.",
    "bd.textSize": "The text's size.",
    "bd.weight": "The text's weight. Thin strokes show blur and colour fringes best.",
    "bd.leading": "The space between lines, as a multiple of the text's size.",
    "bd.ink.l": "How light the text is.",
    "bd.ink.c": "How vivid the text's colour is. 0 is grey.",
    "bd.ink.h": "The text's hue, in degrees.",
    "bd.image.choose": "Puts an image from your Mac behind the glass, under the text.",
    "bd.image.clear": "Removes the image.",
    "bd.imgScale": "The image's size. 1 fills the canvas.",
    "bd.imgX": "Moves the image sideways.",
    "bd.imgY": "Moves the image up or down.",
    "bd.imgOpacity": "How solid the image is.",
    "gl.frostMacro": "0 is completely clear, 1 is regular frosted glass. Sets the blurs, the Face values and the edge bleed together, replacing your own changes to them.",
    "gl.back": "Back to the presets, or to the story whose link brought you here.",
    "cv.putBack": "Puts every piece back where it started.",
    "gl.resetPreset": "A built-in preset goes back to its built-in values; one of yours to its saved ones.",
    "gl.fringes": "Spectrum: every colour, with green and magenta on thin strokes.\nWarm/cool: only red to yellow and blue to cyan.\nNeeds Dispersion above 0.",
    "gl.lightAngle": "Where the light comes from: 0° is above, 90° the right.",
  ]

  private static let motion: [String: String] = [
    "pg.key": "The name the app's code reads this transition by.",
    "pg.folder.transition": "How the value gets from start to end.",
    "pg.folder.playback": "Waiting and repeating.",
    "pg.folder.stage": "How the canvas plays it. Nothing here is saved.",
    "pg.type": "Easing: a curve over a set time.\nTime: a spring set by duration and bounce.\nPhysics: a spring set by stiffness, damping and mass.",
    "pg.curve": "Progress over time. Drag the two handles to reshape the curve.",
    "pg.spring": "The spring's movement over time, with a tick every 100 ms. The dashed line is where it ends.",
    "pg.ease": "The curve's four control points, or its name.",
    "pg.easeName": "Sets the curve to a common shape.",
    "pg.duration": "How long the transition takes.",
    "pg.visualDuration": "How long the spring takes to look finished. Any bounce comes after.",
    "pg.bounce": "How much the spring overshoots. 0 doesn't.",
    "pg.stiffness": "How hard the spring pulls. Higher is faster.",
    "pg.damping": "How strongly the spring is slowed. Lower bounces longer.",
    "pg.mass": "How heavy the moving thing is. Higher is slower to start and stop.",
    "pg.delay": "The wait before it starts.",
    "pg.repeat": "How many extra times it plays. ∞ never stops.",
    "pg.repeatType": "Loop: starts over each time.\nReverse: plays back to the start, the easing reversed too.\nMirror: plays back to the start on the same easing.",
    "pg.repeatDelay": "The wait between repeats.",
    "pg.speed": "The canvas's playback speed. 0 pauses it.",
    "pg.staggerEach": "The wait between one bar and the next in the Stagger lane.",
    "pg.staggerFrom": "Which bar in the Stagger lane moves first.",
    "pg.replay": "Plays it again from the start.",
    "pg.toggle": "Plays it to the other end, from wherever it is.",
    "pg.save": "Writes every transition to motion-presets.json, which the app loads at launch.",
    "pg.copy": "Copies this transition as JSON.",
    "pg.newPattern": "Copies this transition into a new pattern of your own.",
    "pg.reset": "Puts an app transition back to its built-in value, or deletes a pattern.",
  ]

  private static let browser: [String: String] = [
    "cb.save": "Writes every component's tokens to component-tokens.json, which the app loads at launch.",
    "cb.copy": "Copies this component's tokens as JSON.",
    "cb.reset": "Puts this component's tokens, colours and text back to their built-in values. Colours shared with other components go back there too. The saved file stays until you save again.",
    "cb.folder.content": "What the canvas shows, and in what state. Nothing here is saved.",
    "cb.folder.tokens": "The component's design values. Changes reach the whole app at once.",
    "cb.folder.colour": "The colours the component is drawn in. Most are shared, so a change shows everywhere the colour is used.",
    "cb.folder.text": "The component's text styles: weight, size and letter spacing.",
    "cb.folder.stage": "How the canvas is set up, for every component. Nothing here is saved.",
    "cb.stage.width": "How wide the canvas is, in points, to see how the component fits. Full uses all the room there is.",
    "cb.stage.reduceMotion": "Shows the component as it is with Reduce Motion on in System Settings. Starts at your Mac's setting.",
    "cb.stage.reduceTransparency": "Shows the component as it is with Reduce Transparency on in System Settings: glass turns solid. Starts at your Mac's setting.",
    "cb.undo": "Takes back the last change to a saved value, in any story. Command-Z.",
    "cb.redo": "Puts back the last change undone. Shift-Command-Z.",
    "cb.folder.motion": "The transitions the component plays. Pick one to tune it in the Motion story.",
    "cb.speed": "How fast the canvas plays. The rest of the app keeps its speed.",
  ]
}
