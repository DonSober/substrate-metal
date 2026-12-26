/// Whether a key is in an ordered list of them, for a question asked of every row at every render: is this one
/// selected? Looking through the list each time costs rows × keys a render, which with everything selected is the
/// square of the rows. The list is looked through once here, and again only when it's another list.
@MainActor final class KeyLookup {
  private var keys: [String] = []
  private var members: Set<String> = []

  /// Two arrays that share storage compare at once, so asking again with the same list costs one lookup.
  func contains(_ key: String, in keys: [String]) -> Bool {
    if keys != self.keys {
      self.keys = keys
      members = Set(keys)
    }
    return members.contains(key)
  }
}
