import Foundation

/// A value the finder can open: where its home's panel shows it, and what it's searched by.
struct FoundValue {
  /// The name it's stored by ("color.hairline"), or its panel row's id if it has none of its own.
  let name: String
  let label: String
  /// Its row in the home's panel, and the folder holding that.
  let row: String
  var folder: String?
  /// More to find it by than its label and name.
  var words = ""

  /// Whether every one of `typed` is in it or its home's name. The home's name alone isn't enough:
  /// that finds the home, not everything in it.
  func matches(_ typed: [String], in home: String) -> Bool {
    let home = home.lowercased(), all = "\(label) \(name) \(words) \(home)".lowercased()
    return typed.allSatisfy(all.contains) && !typed.allSatisfy(home.contains)
  }
}

extension FoundValue {
  init(_ token: Token, row: String, folder: String) {
    self.init(name: token.name, label: token.label, row: "\(row)\(token.name)", folder: folder)
  }
}

extension ComponentStory {
  /// A component's own sizes. A view lists its family instead.
  var values: [FoundValue] { tokens.map { FoundValue($0, row: "cb.token.", folder: "cb.folder.tokens") } }
  func open(value name: String, usedBy story: String?, _ host: StoryHost) {}
}

/// What the finder lists while something is typed: a component or a view, or a value in one.
struct FindRow {
  /// Its row in the sidebar.
  let id: String
  let label: String
  /// The story it opens.
  let story: String
  var value: FoundValue?

  init(_ info: StoryInfo) {
    id = "cb.story.\(info.id)"
    label = info.name
    story = info.id
  }

  init(_ value: FoundValue, in info: StoryInfo) {
    id = "cb.value.\(info.id)/\(value.name)"
    label = value.label
    story = info.id
    self.value = value
  }
}
