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

  /// The shaders ship precompiled (`ZeroKitCompiledShaders.swift`). If the MSL source changes
  /// without rerunning `tools/compile-metallib.sh`, ZeroKit silently falls back to compiling at
  /// launch (about 120 ms and 11 MB), so a stale metallib fails here instead.
  func testPrecompiledShadersAreCurrent() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no Metal device") }
    let resources = try CompositorSharedResources.shared(for: device)
    XCTAssertTrue(resources.precompiledMetallibLoaded, "Shader source changed: run tools/compile-metallib.sh")
  }

  /// `LiquidFieldUniformsGPU` mirrors the shader's `LiquidFieldUniforms` field for field: 29 float4s.
  func testLiquidFieldLayoutMatchesShader() {
    XCTAssertEqual(MemoryLayout<LiquidFieldUniformsGPU>.stride, 29 * 16)
    XCTAssertLessThanOrEqual(RenderContext.maxLiquidFields * MemoryLayout<LiquidFieldUniformsGPU>.stride, 4096)
  }
}
