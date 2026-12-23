import Foundation

/// Something worked out from a preset (a sampled curve), kept until the preset is tuned.
public final class SpecCache<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private let preset: MotionPreset
  private let make: @Sendable (MotionSpec) -> Value
  private var known: (spec: MotionSpec, value: Value)?

  public init(_ preset: MotionPreset, _ make: @escaping @Sendable (MotionSpec) -> Value) {
    self.preset = preset
    self.make = make
  }

  public var value: Value {
    let spec = preset.spec
    return lock.withLock {
      if let known, known.spec == spec { return known.value }
      let value = make(spec)
      known = (spec, value)
      return value
    }
  }
}
