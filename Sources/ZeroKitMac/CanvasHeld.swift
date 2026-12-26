#if os(macOS)
import Foundation
import ZeroKitCore

/// What the canvas has down between events: the left button on a press the controller took, the right button on a
/// part that took it, and the keys the controller took. Each goes down and comes up through here, so the controller
/// hears a release only of what it was given.
@MainActor
final class CanvasHeld {
    /// The left button is down on something that took the press, and hasn't come up.
    private(set) var press = false
    /// The right button is down, on a part that took it.
    private(set) var secondary = false
    /// Keys the controller took and hasn't been told are up.
    private var keys: [UInt16: KeyEvent] = [:]

    func pressTaken() { press = true }

    /// The left button came up. False when no press was held.
    func pressEnded() -> Bool {
        defer { press = false }
        return press
    }

    func secondaryTaken() { secondary = true }

    /// The right button came up. False when nothing held it.
    func secondaryEnded() -> Bool {
        defer { secondary = false }
        return secondary
    }

    func keyTaken(_ key: KeyEvent) { keys[key.keyCode] = key }

    /// The key that came up, if the controller took it going down.
    func keyEnded(code: UInt16) -> KeyEvent? { keys.removeValue(forKey: code) }

    /// Every key still down. They are no longer held: the caller tells the controller each is up.
    func takeKeys() -> [KeyEvent] {
        defer { keys.removeAll() }
        return Array(keys.values)
    }

    /// The buttons are no longer down, with no release to hear of, as when the window stops being key.
    func dropButtons() {
        press = false
        secondary = false
    }
}
#endif
