import ZeroKitCore

/// The web's reshape spring (`RESHAPE_SPRING` in `spring-width.ts`): stiffness 305, damping 35,
/// mass 1. ZeroKit's `Spring1D` is the same damped oscillator (F = -k·x - c·v), stepped per frame
/// and keeping its velocity when the target moves mid-flight, as the web's springs do.
enum WebSpring {
  static let reshapeStiffness: Float = 305
  static let reshapeDamping: Float = 35

  static func reshape(at value: Float) -> Spring1D {
    Spring1D(position: value, target: value, stiffness: reshapeStiffness, damping: reshapeDamping)
  }
}
