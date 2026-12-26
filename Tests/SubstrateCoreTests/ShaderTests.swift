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

  /// A pipeline is built the first time something draws with it, and no frame that needs one that can't be built is
  /// drawn: a shader function renamed on one side only would pass every check that doesn't draw that one thing.
  func testEveryPipelineBuilds() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no Metal device") }
    try CompositorSharedResources.shared(for: device).buildEveryPipeline()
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
  }

  /// `GlassMaterial` mirrors the shader's struct of the same name: the same float4 fields in the
  /// same order. A field added on one side only would shift every value after it without an error.
  func testGlassMaterialLayoutMatchesShader() throws {
    let swiftFields = Mirror(reflecting: GlassMaterial.liquidField(frost: 0)).children.compactMap(\.label)
    XCTAssertEqual(MemoryLayout<GlassMaterial>.stride, swiftFields.count * 16)
    let source = ZeroKitShaderSource.source
    let start = try XCTUnwrap(source.range(of: "struct GlassMaterial {"))
    let end = try XCTUnwrap(source.range(of: "};", range: start.upperBound..<source.endIndex))
    let mslFields = source[start.upperBound..<end.lowerBound].split(separator: "\n").compactMap { line -> String? in
      let words = line.split(separator: "/", maxSplits: 1).first?.split(whereSeparator: \.isWhitespace) ?? []
      guard words.count == 2, words[0] == "float4" else { return nil }
      return String(words[1].dropLast()) // "name;"
    }
    XCTAssertEqual(mslFields, swiftFields)
  }
}
