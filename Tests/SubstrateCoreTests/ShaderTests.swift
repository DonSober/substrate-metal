import Metal
import XCTest
import ZeroKitCore

/// ZeroKit compiles its shaders from source when the canvas starts. A mistake there throws from
/// the canvas's init before AppKit's view is set up, which AppKit reports as an unrelated crash, so
/// the shaders are compiled here, where the compiler's message is shown.
final class ShaderTests: XCTestCase {
  func testShadersCompile() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no Metal device") }
    XCTAssertNoThrow(try Compositor(device: device))
  }
}
