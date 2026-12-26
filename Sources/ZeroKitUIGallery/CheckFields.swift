import AppKit
import ZeroKitCore
import ZeroKitUI

extension CheckRun {
  /// As the Edit menu pastes, without touching the clipboard of whoever runs this.
  private func paste(_ text: String) throws {
    page.ui.editText { $0.paste(text) }
    try frames()
  }
  private func undo(_ redo: Bool = false) throws {
    if redo { canvas.redo(nil) } else { canvas.undo(nil) }
    try frames()
  }

  func checkFields() throws {
    try open("fields")
    let fields = page.fields
    try checkCode(fields)
    try checkMessage(fields)
    try checkTags(fields)
  }

  private func checkCode(_ fields: FieldsPage) throws {
    about("otp input")
    let code = fields.code
    func state() -> String { code.state.value + code.state.slots.map { $0.isActive ? "^" : "." }.joined() }
    equal("it's one field to VoiceOver", says("code/control"), "AXTextField \"Code\" = ")
    try click("code/control")
    equal("a press on an empty slot goes to the first", state(), "^...")
    try type("1a2")
    equal("letters are ignored, and typing moves on", state(), "12..^.")
    try press(.left)
    equal("Left takes the slot before", state(), "12.^..")
    try type("9")
    equal("typing replaces what's in it", state(), "19..^.")
    try paste("12 34")
    equal("a whole code replaces everything, spaces and all", state(), "1234...^")
    equal("and is reported", fields.model.entered, ["1234"])
    try type("5")
    equal("a full code's last slot can be typed over", code.state.value, "1235")
    try paste("Your code is 1")
    equal("what isn't a code is ignored", code.state.value, "1235")
    try click(CGPoint(x: 24 + 46 + 20, y: 100))
    equal("a press takes the slot under it", state(), "1235.^..")
    try press(.delete)
    equal("deleting leaves the place open", state(), "135.^..")
    try type("7")
    equal("for the character that goes there", state(), "1735..^.")
    try undo()
    equal("undo takes back the last", code.state.value, "135")
    try undo(true)
    equal("and redo puts it back", code.state.value, "1735")
    element("code/control")?.setAccessibilityValue("42")
    try frames()
    equal("VoiceOver sets it", value("code/control"), "42")

    about("kit otp input")
    try click("f-code/input/control")
    try type("123456")
    equal("the kit's reaches the model", fields.model.code, "123456")
  }

  private func checkMessage(_ fields: FieldsPage) throws {
    about("token input")
    let message = fields.message, api = message.api
    let file = "[@routes.ts](file:src/routes.ts)"
    equal("VoiceOver reads the token as its label", value("message/control"), "Explain routes.ts please")
    let token = message.state.value.tokens[0].id
    try click(CGPoint(x: frame("message/token:\(token)").minX + 10, y: frame("message/token:\(token)").midY))
    expect("a press on a token selects it", message.state.isSelected(token), message.state.selection)
    equal("copying it writes the codec's text", page.readActiveTextEditor()?.copiedText, file)
    try press(.right)
    try press(.delete)
    equal("Backspace after it removes all of it", api.encoded, "Explain  please")
    try undo()
    equal("and undo brings it back", api.encoded, "Explain \(file) please")
    try press(.end)
    try type(" right now")
    try undo()
    equal("undo takes back a word at a time", api.encoded, "Explain \(file) please right ")
    try undo()
    try undo()
    equal("and the space before it", api.encoded, "Explain \(file) please")
    try paste(" and [@Ada](person:ada)")
    equal("pasted codec text becomes tokens again", api.value.labels, ["routes.ts", "Ada"])
    try press(.delete, .option)
    equal("deleting a word takes one token", api.encoded, "Explain \(file) please and ")
    try press(.enter)
    equal("Return submits", fields.model.sent, ["Explain \(file) please and "])
    try press(.enter, .shift)
    equal("Shift-Return starts a line", api.value.text.last, "\n")
    try click("message/remove:\(api.value.tokens[0].id)")
    equal("its button removes it", api.value.labels, [])
    api.setValue(["a ", .token(InputToken("x")), .token(InputToken("y")), " b"])
    try frames()
    equal("tokens beside each other each have a name", Set(api.value.tokens.map(\.id)).count, 2)
    try click("f-code/input/control")
    expect("VoiceOver's confirm submits as Return does, from another field",
           try voiceConfirm("message/control") && fields.model.sent.count == 2 && focused == "message/control", "\(fields.model.sent), focus on \(focused ?? "nothing")")
    let odd: TokenText = ["\\[@not](one:1) \\", .token(InputToken("a]b\\", value: "(c)")), " [@ end"]
    equal("what's written reads back the same", TokenCodec.standard.read(TokenCodec.standard.write(odd)), odd)
  }

  private func checkTags(_ fields: FieldsPage) throws {
    about("kit tag input")
    func labels() -> [String] { fields.model.tags.labels + (fields.model.tags.looseText.isEmpty ? [] : ["(\(fields.model.tags.looseText))"]) }
    let height = frame("f-tags/input/control").height
    try click(CGPoint(x: frame("f-tags/input/control").maxX - 8, y: frame("f-tags/input/control").midY))
    try type("Swift")
    equal("what's typed is text at first", labels(), ["Design", "Metal", "(Swift)"])
    try type(",")
    equal("a comma makes it a tag", labels(), ["Design", "Metal", "Swift"])
    try type("Metal")
    try press(.enter)
    equal("one that's there already stays text", labels(), ["Design", "Metal", "Swift", "(Metal)"])
    try press(.delete, .option)
    try paste("Layout, Color")
    equal("a pasted list makes one of each", labels(), ["Design", "Metal", "Swift", "Layout", "Color"])
    expect("and it grows to hold them", frame("f-tags/input/control").height > height, frame("f-tags/input/control").height)
    try press(.delete)
    equal("Backspace removes the last", labels(), ["Design", "Metal", "Swift", "Layout"])
    try type("Type")
    try click("f-code/input/control")
    equal("leaving the field makes a tag of the rest", labels(), ["Design", "Metal", "Swift", "Layout", "Type"])
    expect("VoiceOver removes one", try voicePress("f-tags/input/remove:\(fields.model.tags.tokens[0].id)") && labels().first == "Metal")
  }
}
