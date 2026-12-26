import CoreGraphics
import Darwin
import Foundation
import Metal
import QuartzCore
import simd

/// Zero-allocation 128-frame rolling ring buffer tracking real `CAMetalDrawable.presentedTime`
/// cadence, `nextDrawable()` wait stalls, CPU encode time, and GPU execution time.
public struct FrameTimingSample: Sendable {
    public var cpuMs: Double = 0
    public var gpuMs: Double = 0
    public var drawableWaitMs: Double = 0
    public var presentedIntervalMs: Double = 0
    public var dropped: Bool = false

    public init(cpuMs: Double = 0, gpuMs: Double = 0, drawableWaitMs: Double = 0, presentedIntervalMs: Double = 0, dropped: Bool = false) {
        self.cpuMs = cpuMs
        self.gpuMs = gpuMs
        self.drawableWaitMs = drawableWaitMs
        self.presentedIntervalMs = presentedIntervalMs
        self.dropped = dropped
    }
}

public struct FrameTimingSummary: Sendable {
    public var sampleCount: Int = 0
    public var p50PresentedMs: Double = 0
    public var p95PresentedMs: Double = 0
    public var p99PresentedMs: Double = 0
    public var maxDrawableWaitMs: Double = 0
    public var droppedFrames: Int = 0

    public init() {}
}

public final class FrameTimingRing {
    private let lock = NSLock()
    private var samples: [FrameTimingSample]
    private var writeIndex: Int = 0
    private var count: Int = 0
    private var lastPresentedTime: CFTimeInterval = 0
    private var totalDropped: Int = 0

    public init(capacity: Int = 128) {
        self.samples = Array(repeating: FrameTimingSample(), count: max(16, capacity))
    }

    public func recordSubmission(cpuMs: Double, gpuMs: Double, drawableWaitMs: Double) {
        lock.lock()
        let idx = writeIndex
        samples[idx].cpuMs = cpuMs
        samples[idx].gpuMs = gpuMs
        samples[idx].drawableWaitMs = drawableWaitMs
        writeIndex = (writeIndex + 1) % samples.count
        if count < samples.count { count += 1 }
        lock.unlock()
    }

    public func recordPresented(time: CFTimeInterval, expectedVsyncMs: Double = 8.333) {
        guard time > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        if lastPresentedTime > 0 {
            let deltaMs = (time - lastPresentedTime) * 1000.0
            if deltaMs > 0.5 && deltaMs < 250.0 {
                let prevIdx = (writeIndex + samples.count - 1) % samples.count
                samples[prevIdx].presentedIntervalMs = deltaMs
                let isDrop = deltaMs > max(18.0, expectedVsyncMs * 1.65)
                samples[prevIdx].dropped = isDrop
                if isDrop { totalDropped += 1 }
            }
        }
        lastPresentedTime = time
    }

    public func resetPresentedBaseline() {
        lock.lock()
        lastPresentedTime = 0
        lock.unlock()
    }

    public func summary() -> FrameTimingSummary {
        lock.lock()
        let n = count
        let snapshot = Array(samples.prefix(n))
        let drops = totalDropped
        lock.unlock()

        var out = FrameTimingSummary()
        out.sampleCount = n
        out.droppedFrames = drops
        guard n > 0 else { return out }

        var intervals: [Double] = []
        intervals.reserveCapacity(n)
        var maxWait: Double = 0
        for s in snapshot {
            if s.drawableWaitMs > maxWait { maxWait = s.drawableWaitMs }
            if s.presentedIntervalMs > 0.5 { intervals.append(s.presentedIntervalMs) }
        }
        out.maxDrawableWaitMs = maxWait
        if !intervals.isEmpty {
            intervals.sort()
            func pct(_ p: Double) -> Double {
                let i = min(intervals.count - 1, max(0, Int((Double(intervals.count - 1) * p).rounded())))
                return intervals[i]
            }
            out.p50PresentedMs = pct(0.50)
            out.p95PresentedMs = pct(0.95)
            out.p99PresentedMs = pct(0.99)
        }
        return out
    }
}

public struct PerfMetrics: Sendable {
    public var cpuEncodeMs: Double = 0
    public var gpuExecMs: Double = 0
    public var drawableWaitMs: Double = 0
    public var gpuTimingValid: Bool = false
    public var drawCalls: Int = 0
    public var uiInstances: Int = 0
    public var cardCount: Int = 0
    public var glyphQuads: Int = 0
    public var offscreenTargetAllocations: Int = 0
    public var ringBufferBytes: Int = 0
    public var cachedGlyphs: Int = 0
    public var atlasResets: Int = 0
    public var wasSubmitted: Bool = false
    /// The frame wasn't submitted because a buffer, target, pipeline or command buffer it needs couldn't be made. Unlike a GPU
    /// that is behind, that doesn't pass by the next vsync: drawing the same frame again fails the same way.
    public var couldNotDraw: Bool = false
    public var psoArchiveLoaded: Bool = false
    public var idlePurgeCount: Int = 0

    public init(
        cpuEncodeMs: Double = 0,
        gpuExecMs: Double = 0,
        drawableWaitMs: Double = 0,
        gpuTimingValid: Bool = false,
        drawCalls: Int = 0,
        uiInstances: Int = 0,
        cardCount: Int = 0,
        glyphQuads: Int = 0,
        offscreenTargetAllocations: Int = 0,
        ringBufferBytes: Int = 0,
        cachedGlyphs: Int = 0,
        atlasResets: Int = 0,
        wasSubmitted: Bool = false,
        psoArchiveLoaded: Bool = false,
        idlePurgeCount: Int = 0
    ) {
        self.cpuEncodeMs = cpuEncodeMs
        self.gpuExecMs = gpuExecMs
        self.drawableWaitMs = drawableWaitMs
        self.gpuTimingValid = gpuTimingValid
        self.drawCalls = drawCalls
        self.uiInstances = uiInstances
        self.cardCount = cardCount
        self.glyphQuads = glyphQuads
        self.offscreenTargetAllocations = offscreenTargetAllocations
        self.ringBufferBytes = ringBufferBytes
        self.cachedGlyphs = cachedGlyphs
        self.atlasResets = atlasResets
        self.wasSubmitted = wasSubmitted
        self.psoArchiveLoaded = psoArchiveLoaded
        self.idlePurgeCount = idlePurgeCount
    }
}

public enum CompositorError: Error {
    case failedToCreateCommandQueue
    case failedToCompileShaders(String)
    case failedToCreatePipeline(String)
    case failedToCreateOffscreenTarget
    case failedToCreateBuffer
}

/// Device-keyed singleton sharing compiled `MTLRenderPipelineState`s, command queue,
/// fallback dummy textures, and the multi-page `GlyphAtlas` across any number of windows/canvases.
public final class CompositorSharedResources {
    private static let lock = NSLock()
    private static var cache: [UInt64: CompositorSharedResources] = [:]

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public let atlas: GlyphAtlas
    public let fallbackTexture: MTLTexture

    private let library: MTLLibrary
    private let psoLock = NSLock()
    private var loadedArchive: MTLBinaryArchive?
    private let archiveURL: URL?
    private var archiveSaveScheduled = false
    private let archiveQueue = DispatchQueue(label: "zerokit.pipeline-archive", qos: .utility)
    private var compiledDescriptors: [String: MTLRenderPipelineDescriptor] = [:]

    /// Every pipeline there is. One is built the first time something draws with it, so a mistake in one shows only
    /// then: `buildEveryPipeline` builds them all, and a test calls it.
    public enum Pipeline: Int, CaseIterable, Sendable {
        case backdrop, appleBlurCopy, appleBlurDownsample, blit, scrollEdgePocket, cutout, card, cardMultiply, ui,
             glassField, glyph, glyphDepth, glyphVibrantLighter, glyphVibrantDarker
    }

    private struct PipelineSpec {
        var vertex: String
        var fragment: String
        var blending: Bool
        var eraseBlend = false
        var vibrantBlend: GlyphVibrancy = .none
        var multiplyBlend = false
        var pixelFormat: MTLPixelFormat = .bgra8Unorm
        var depthFormat: MTLPixelFormat = .invalid
    }

    private static func spec(_ pipeline: Pipeline) -> PipelineSpec {
        switch pipeline {
        case .backdrop: PipelineSpec(vertex: "fullscreenVertex", fragment: "livingBackdropFragment", blending: false)
        case .appleBlurCopy:
            PipelineSpec(vertex: "fullscreenVertex", fragment: "appleBlurCopyFragment", blending: false, pixelFormat: .rgba16Float)
        case .appleBlurDownsample:
            PipelineSpec(vertex: "fullscreenVertex", fragment: "appleBlurDownsampleFragment", blending: false, pixelFormat: .rgba16Float)
        case .blit: PipelineSpec(vertex: "fullscreenVertex", fragment: "blitFragment", blending: false)
        case .scrollEdgePocket: PipelineSpec(vertex: "fullscreenVertex", fragment: "scrollEdgePocketFragment", blending: true)
        case .cutout: PipelineSpec(vertex: "fullscreenVertex", fragment: "liveCutoutFragment", blending: false, eraseBlend: true)
        case .card: PipelineSpec(vertex: "cardSurfaceVertex", fragment: "cardSurfaceFragment", blending: true)
        case .cardMultiply:
            PipelineSpec(vertex: "cardSurfaceVertex", fragment: "cardSurfaceFragment", blending: true, multiplyBlend: true)
        case .ui: PipelineSpec(vertex: "uiSurfaceVertex", fragment: "uiSurfaceFragment", blending: true)
        case .glassField: PipelineSpec(vertex: "uiSurfaceVertex", fragment: "glassSurfaceFragment", blending: true)
        case .glyph: PipelineSpec(vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true)
        case .glyphDepth:
            PipelineSpec(vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, depthFormat: .depth32Float)
        case .glyphVibrantLighter:
            PipelineSpec(vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, vibrantBlend: .plusLighter)
        case .glyphVibrantDarker:
            PipelineSpec(vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, vibrantBlend: .plusDarker)
        }
    }

    private var built = [MTLRenderPipelineState?](repeating: nil, count: Pipeline.allCases.count)
    private var unbuildable = [(any Error)?](repeating: nil, count: Pipeline.allCases.count)
    private var _glyphDepthStencilWrite: MTLDepthStencilState?

    public var backdropPipeline: MTLRenderPipelineState { get throws { try build(.backdrop) } }
    public var appleBlurCopyPipeline: MTLRenderPipelineState { get throws { try build(.appleBlurCopy) } }
    public var appleBlurDownsamplePipeline: MTLRenderPipelineState { get throws { try build(.appleBlurDownsample) } }
    public var blitPipeline: MTLRenderPipelineState { get throws { try build(.blit) } }
    public var scrollEdgePocketPipeline: MTLRenderPipelineState { get throws { try build(.scrollEdgePocket) } }
    public var cutoutPipeline: MTLRenderPipelineState { get throws { try build(.cutout) } }
    public var cardPipeline: MTLRenderPipelineState { get throws { try build(.card) } }
    /// Sprites drawn with `SpriteBlend.multiply`.
    public var cardMultiplyPipeline: MTLRenderPipelineState { get throws { try build(.cardMultiply) } }
    public var uiPipeline: MTLRenderPipelineState { get throws { try build(.ui) } }
    /// Liquid Glass (UI mode 10): every glass surface in a `GlassMaterial`.
    public var glassFieldPipeline: MTLRenderPipelineState { get throws { try build(.glassField) } }
    public var glyphPipeline: MTLRenderPipelineState { get throws { try build(.glyph) } }
    public var glyphDepthPipeline: MTLRenderPipelineState { get throws { try build(.glyphDepth) } }
    public var glyphDepthStencilWrite: MTLDepthStencilState {
        get throws {
            psoLock.lock()
            defer { psoLock.unlock() }
            if let existing = _glyphDepthStencilWrite { return existing }
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = .lessEqual
            d.isDepthWriteEnabled = true
            guard let state = device.makeDepthStencilState(descriptor: d) else {
                throw CompositorError.failedToCreatePipeline("glyphDepth: Metal made no depth state")
            }
            _glyphDepthStencilWrite = state
            return state
        }
    }
    public var glyphVibrantLighterPipeline: MTLRenderPipelineState { get throws { try build(.glyphVibrantLighter) } }
    public var glyphVibrantDarkerPipeline: MTLRenderPipelineState { get throws { try build(.glyphVibrantDarker) } }

    /// Builds each pipeline that isn't built yet, and throws for the first that can't be.
    public func buildEveryPipeline() throws {
        for pipeline in Pipeline.allCases { _ = try build(pipeline) }
    }

    public let psoArchiveLoadedFromDisk: Bool
    public let precompiledMetallibLoaded: Bool

    public static func shared(
        for device: MTLDevice,
        symbolRasterizer: SymbolRasterizer? = nil
    ) throws -> CompositorSharedResources {
        lock.lock()
        defer { lock.unlock() }
        if let existing = cache[device.registryID] {
            if let r = symbolRasterizer, existing.atlas.symbolRasterizer == nil {
                existing.atlas.symbolRasterizer = r
            }
            return existing
        }
        let created = try CompositorSharedResources(device: device, symbolRasterizer: symbolRasterizer)
        cache[device.registryID] = created
        return created
    }

    private init(device: MTLDevice, symbolRasterizer: SymbolRasterizer?) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else {
            throw CompositorError.failedToCreateCommandQueue
        }
        self.commandQueue = queue
        self.atlas = GlyphAtlas(device: device, pageSize: 2048, symbolRasterizer: symbolRasterizer)

        // 2x2 zeroed fallback texture preventing Metal nil-binding & read/write aliasing hazards
        let fbDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 2, height: 2, mipmapped: false)
        fbDesc.usage = [.shaderRead]
        fbDesc.storageMode = .shared
        guard let fb = device.makeTexture(descriptor: fbDesc) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        let zeros = [UInt8](repeating: 0, count: 16)
        fb.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0, withBytes: zeros, bytesPerRow: 8)
        self.fallbackTexture = fb

        // Prefer build-time precompiled `.metallib` (0 runtime MSL compiler heap, ~120ms faster launch!)
        // Load build-time precompiled Metal AIR library (.metallib) for macOS, iOS device, and iOS Simulator,
        // verified by exact FNV-1a hash against ZeroKitShaderSource.source; fall back to runtime compile if edited.
        let srcHash = Self.shaderSourceFNV64()
        let library: MTLLibrary
        var usedPrecompiled = false
        if let precompiled = ZeroKitCompiledShaders.makeDispatchDataIfCurrent(expectedSourceHash: srcHash),
           let preLib = try? device.makeLibrary(data: precompiled) {
            library = preLib
            usedPrecompiled = true
        } else {
            let opts = MTLCompileOptions()
            opts.fastMathEnabled = true
            do {
                library = try device.makeLibrary(source: ZeroKitShaderSource.source, options: opts)
            } catch {
                throw CompositorError.failedToCompileShaders("\(error)")
            }
        }
        self.library = library
        self.precompiledMetallibLoaded = usedPrecompiled

        // Disk-cached MTLBinaryArchive keyed by (shader source hash, GPU registryID, OS version)
        // skips AGX shader ISA compilation on warm launches; pipelines themselves are created LAZILY on first use!
        // Note: iOS Simulator Metal devices lack a physical slice ID and assert inside serialize(to:), so disable archive persistence on Simulator.
        #if targetEnvironment(simulator)
        self.archiveURL = nil
        self.loadedArchive = nil
        self.psoArchiveLoadedFromDisk = false
        #else
        let url = Self.psoArchiveURL(for: device, sourceHash: srcHash)
        self.archiveURL = url
        var archive: MTLBinaryArchive? = nil
        if let url, FileManager.default.isReadableFile(atPath: url.path) {
            let bad = MTLBinaryArchiveDescriptor()
            bad.url = url
            archive = try? device.makeBinaryArchive(descriptor: bad)
        }
        self.loadedArchive = archive
        self.psoArchiveLoadedFromDisk = (archive != nil)
        #endif
    }

    /// Built the first time it's asked for. A pipeline that can't be built is a mistake in the shaders or in `spec`,
    /// and there is nothing to draw with in its place: this throws, and the frame that asked isn't drawn. It's tried
    /// once and said once, since trying again fails the same way. `buildEveryPipeline` is how a test finds it first.
    private func build(_ which: Pipeline) throws -> MTLRenderPipelineState {
        psoLock.lock()
        defer { psoLock.unlock() }
        if let existing = built[which.rawValue] { return existing }
        if let error = unbuildable[which.rawValue] { throw error }
        do {
            return try make(which)
        } catch {
            unbuildable[which.rawValue] = error
            FileHandle.standardError.write(Data("ZeroKit: \(error). A frame that needs it isn't drawn.\n".utf8))
            throw error
        }
    }

    /// Makes the pipeline and keeps it. Called with `psoLock` held.
    private func make(_ which: Pipeline) throws -> MTLRenderPipelineState {
        let spec = Self.spec(which)
        guard let vf = library.makeFunction(name: spec.vertex), let ff = library.makeFunction(name: spec.fragment) else {
            throw CompositorError.failedToCreatePipeline("\(which): the shaders have no \(spec.vertex) or no \(spec.fragment)")
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vf
        desc.fragmentFunction = ff
        if spec.depthFormat != .invalid {
            desc.depthAttachmentPixelFormat = spec.depthFormat
        }
        let att = desc.colorAttachments[0]!
        att.pixelFormat = spec.pixelFormat
        if spec.eraseBlend {
            att.isBlendingEnabled = true
            att.sourceRGBBlendFactor = .zero
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .zero
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        } else if spec.multiplyBlend {
            // `dst × src + dst × (1 − a)` from a premultiplied source: CSS `multiply`.
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.sourceRGBBlendFactor = .destinationColor
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.alphaBlendOperation = .add
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        } else if spec.vibrantBlend == .plusLighter {
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .one
            att.alphaBlendOperation = .add
            att.sourceAlphaBlendFactor = .zero
            att.destinationAlphaBlendFactor = .one
        } else if spec.vibrantBlend == .plusDarker {
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .reverseSubtract
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .one
            att.alphaBlendOperation = .add
            att.sourceAlphaBlendFactor = .zero
            att.destinationAlphaBlendFactor = .one
        } else if spec.blending {
            att.isBlendingEnabled = true
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        var cached: MTLRenderPipelineState?
        if let arch = loadedArchive {
            desc.binaryArchives = [arch]
            cached = try? device.makeRenderPipelineState(descriptor: desc, options: [.failOnBinaryArchiveMiss], reflection: nil)
            desc.binaryArchives = nil
        }
        let pso: MTLRenderPipelineState
        if let cached {
            pso = cached
        } else {
            do {
                pso = try device.makeRenderPipelineState(descriptor: desc)
            } catch {
                throw CompositorError.failedToCreatePipeline("\(which): \(error)")
            }
        }
        built[which.rawValue] = pso
        if let copyDesc = desc.copy() as? MTLRenderPipelineDescriptor {
            copyDesc.binaryArchives = nil
            compiledDescriptors["\(which)"] = copyDesc
        }
        if cached == nil, let archiveURL, !archiveSaveScheduled {
            archiveSaveScheduled = true
            archiveQueue.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.saveArchive(to: archiveURL) }
        }
        return pso
    }

    /// Writes the pipelines built so far to the cache file. Only ever on `archiveQueue`, so one save is under way
    /// at a time, and into an archive of its own: the one pipelines are looked up in is never changed while in use.
    private func saveArchive(to dstURL: URL) {
        psoLock.lock()
        // Its own copies: the ones kept are read again by the next save.
        let descs = compiledDescriptors.values.compactMap { $0.copy() as? MTLRenderPipelineDescriptor }
        // Cleared before the work, so a pipeline built during it asks for a save of its own, which waits for this one.
        archiveSaveScheduled = false
        psoLock.unlock()
        guard !descs.isEmpty else { return }
        let onDisk = MTLBinaryArchiveDescriptor()
        if FileManager.default.isReadableFile(atPath: dstURL.path) { onDisk.url = dstURL }
        guard let arch = (try? device.makeBinaryArchive(descriptor: onDisk))
                ?? (try? device.makeBinaryArchive(descriptor: MTLBinaryArchiveDescriptor())) else { return }
        var addedAny = false
        for pd in descs where (try? arch.addRenderPipelineFunctions(descriptor: pd)) != nil {
            addedAny = true
        }
        guard addedAny else { return }
        let tmpURL = dstURL.appendingPathExtension("tmp.\(getpid()).\(UUID().uuidString)")
        do {
            try arch.serialize(to: tmpURL)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            return
        }
        guard rename(tmpURL.path, dstURL.path) == 0 else {
            try? FileManager.default.removeItem(at: tmpURL)
            return
        }
        psoLock.lock()
        loadedArchive = arch
        psoLock.unlock()
    }

    private static func shaderSourceFNV64() -> UInt64 {
        var h: UInt64 = 14695981039346656037
        let prime: UInt64 = 1099511628211
        for b in ZeroKitShaderSource.source.utf8 {
            h ^= UInt64(b)
            h &*= prime
        }
        return h
    }

    private static func psoArchiveURL(for device: MTLDevice, sourceHash: UInt64) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("ZeroKit", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var h = sourceHash
        let prime: UInt64 = 1099511628211
        h ^= device.registryID
        h &*= prime
        for b in ProcessInfo.processInfo.operatingSystemVersionString.utf8 {
            h ^= UInt64(b)
            h &*= prime
        }
        return dir.appendingPathComponent(String(format: "pso-%016llx.metallibcache", h))
    }
}

/// Multi-pass 120Hz Metal compositor with:
/// - 256px-bucketed `.private` offscreen targets (zero VRAM reallocs inside resize buckets)
/// - Lazy offscreen skip when no Liquid Glass / Sky Smoke is visible
/// - Triple-buffered dynamically-growing + post-burst hysteresis-shrinking ring buffers
/// - 6-level 13-tap Gaussian mip pyramid at 0.25× Retina for optical Liquid Glass blur & EdgeBleed
/// - Headless `encodeOffscreen` for deterministic 10ms agent snapshots & XCTest pixel verification
public final class Compositor {
    public let resources: CompositorSharedResources
    public var device: MTLDevice { resources.device }
    public var commandQueue: MTLCommandQueue { resources.commandQueue }
    public var atlas: GlyphAtlas { resources.atlas }

    public private(set) var targetAllocationCount: Int = 0
    public private(set) var idlePurgeCount: Int = 0
    public let timingRing = FrameTimingRing(capacity: 128)
    private let metricsLock = NSLock()
    private var _lastMetrics = PerfMetrics()
    public var lastMetrics: PerfMetrics {
        metricsLock.lock()
        defer { metricsLock.unlock() }
        return _lastMetrics
    }
    public var onGpuCompleted: ((Double) -> Void)?

    // Triple-buffered ring buffers with post-burst hysteresis shrink
    private let inflightSemaphore = DispatchSemaphore(value: 3)
    private var ringSlot: Int = 0
    private var uiBuffers: [MTLBuffer] = []
    private var cardBuffers: [MTLBuffer] = []
    private var glyphBuffers: [MTLBuffer] = []
    /// Per ring slot: the frame's liquid fields, then (256-byte aligned) its glass materials. One
    /// buffer, bound at fragment slots 0 and 1 at the two offsets. Grows by doubling; it never
    /// shrinks, since a busy frame needs only a few KB.
    private var glassDataBuffers: [MTLBuffer] = []
    private let minGlassDataBytes = 8 * 1024
    private var uiCaps: [Int] = [128, 128, 128]
    private var cardCaps: [Int] = [32, 32, 32]
    private var glyphCaps: [Int] = [512, 512, 512]
    private var uiLowStreak: [Int] = [0, 0, 0]
    private var glyphLowStreak: [Int] = [0, 0, 0]

    private let minUICap = 128
    private let minGlyphCap = 512
    private let shrinkHysteresisFrames = 16
    private var offscreenTargetsVolatile: Bool = false

    // 256px-bucketed offscreen targets: crisp sceneTex + 6-level rgba16Float 13-tap variable-blur mip pyramid
    private var bucketSizePx: (Int, Int) = (0, 0)
    private var sceneTex: MTLTexture?
    private var arDepthTex: MTLTexture?
    private var glassMipTex: MTLTexture?
    private var glassMipViews: [MTLTexture] = []
    // What raised glass samples: the same pair again, with the glass beneath it drawn in. Only the
    // region around raised glass is kept current. Allocated on the first frame that has any.
    private var raisedSceneTex: MTLTexture?
    private var raisedMipTex: MTLTexture?
    private var raisedMipViews: [MTLTexture] = []
    private var cachedOffscreenDstTex: MTLTexture?

    private let displayP3 = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    public var totalRingBufferBytes: Int {
        uiBuffers.reduce(0) { $0 + $1.length }
            + cardBuffers.reduce(0) { $0 + $1.length }
            + glyphBuffers.reduce(0) { $0 + $1.length }
            + glassDataBuffers.reduce(0) { $0 + $1.length }
    }

    public init(device: MTLDevice, symbolRasterizer: SymbolRasterizer? = nil) throws {
        self.resources = try CompositorSharedResources.shared(for: device, symbolRasterizer: symbolRasterizer)
        func buffer(_ bytes: Int) throws -> MTLBuffer {
            guard let made = device.makeBuffer(length: bytes, options: .storageModeShared) else {
                throw CompositorError.failedToCreateBuffer
            }
            return made
        }
        for i in 0..<3 {
            uiBuffers.append(try buffer(uiCaps[i] * MemoryLayout<UIInstanceGPU>.stride))
            cardBuffers.append(try buffer(cardCaps[i] * MemoryLayout<CardInstanceGPU>.stride))
            glyphBuffers.append(try buffer(glyphCaps[i] * MemoryLayout<GlyphInstanceGPU>.stride))
            glassDataBuffers.append(try buffer(minGlassDataBytes))
        }
    }

    /// Puts a buffer of `count` instances in the slot, and says whether the device had one to give. When it
    /// hasn't, the slot keeps the buffer it has: a frame that needed more room is skipped, one that needed less isn't.
    private func resize<T>(_ buffers: inout [MTLBuffer], _ caps: inout [Int], slot: Int, to count: Int, of: T.Type) -> Bool {
        guard let made = device.makeBuffer(length: count * MemoryLayout<T>.stride, options: .storageModeShared) else {
            return false
        }
        buffers[slot] = made
        caps[slot] = count
        return true
    }

    private func releaseRaisedTargets() {
        raisedSceneTex = nil
        raisedMipTex = nil
        raisedMipViews.removeAll(keepingCapacity: false)
    }

    public func releaseOffscreenTargets() {
        sceneTex = nil
        arDepthTex = nil
        glassMipTex = nil
        glassMipViews.removeAll(keepingCapacity: false)
        releaseRaisedTargets()
        cachedOffscreenDstTex = nil
        bucketSizePx = (0, 0)
        offscreenTargetsVolatile = false
    }

    /// Reclaims idle GPU & allocator memory ~1.5s after display-link pause:
    /// marks transient offscreen blur targets and glyph atlas pages `.volatile` so macOS
    /// can reclaim VRAM under pressure without losing live state or forcing 17 MiB reallocations
    /// on brief reading pauses, and nudges `malloc_zone_pressure_relief`.
    public func enterIdleMemoryReclaim() {
        if !offscreenTargetsVolatile {
            _ = sceneTex?.setPurgeableState(.volatile)
            _ = glassMipTex?.setPurgeableState(.volatile)
            // Written from the two above every frame that uses them, so they can simply go.
            _ = raisedSceneTex?.setPurgeableState(.volatile)
            _ = raisedMipTex?.setPurgeableState(.volatile)
            offscreenTargetsVolatile = true
        }
        atlas.setIdlePurgeable(true)
        idlePurgeCount += 1
        DispatchQueue.global(qos: .utility).async {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// Restores offscreen targets & atlas pages to `.nonVolatile` before encoding; automatically recovers if purged.
    @discardableResult
    public func wakeFromIdleMemoryReclaim() -> Bool {
        if offscreenTargetsVolatile {
            offscreenTargetsVolatile = false
            let sPrev = sceneTex?.setPurgeableState(.nonVolatile)
            let gPrev = glassMipTex?.setPurgeableState(.nonVolatile)
            let raisedPrev = [raisedSceneTex?.setPurgeableState(.nonVolatile), raisedMipTex?.setPurgeableState(.nonVolatile)]
            if raisedPrev.contains(.empty) { releaseRaisedTargets() }
            if sPrev == .empty || gPrev == .empty {
                releaseOffscreenTargets()
            }
        }
        return atlas.setIdlePurgeable(false)
    }

    public func trimOversizedTargets(currentPxW: Int, currentPxH: Int) {
        let bW = bucketDimension(currentPxW)
        let bH = bucketDimension(currentPxH)
        if bucketSizePx.0 - bW > 512 || bucketSizePx.1 - bH > 512 {
            releaseOffscreenTargets()
        }
    }

    private func bucketDimension(_ px: Int) -> Int {
        max(256, ((max(1, px) + 255) / 256) * 256)
    }

    /// The blur pyramid's levels: 6, or 9 while glass is drawn under a canvas zoom, whose blurs reach
    /// up to three levels further (`withZoom`, up to 8x).
    private func glassMipLevels(zoom: Float) -> Int { zoom > 1 ? 9 : 6 }

    /// A render target per level of `texture`.
    private func levelViews(_ texture: MTLTexture) -> [MTLTexture] {
        (0..<texture.mipmapLevelCount).compactMap {
            texture.makeTextureView(pixelFormat: texture.pixelFormat, textureType: .type2D, levels: $0..<($0 + 1), slices: 0..<1)
        }
    }

    private func ensureRaisedTargets(like scene: MTLTexture, _ mip: MTLTexture) {
        if let s = raisedSceneTex, let m = raisedMipTex, s.width == scene.width, s.height == scene.height,
           m.mipmapLevelCount == mip.mipmapLevelCount { return }
        func twin(_ t: MTLTexture) -> MTLTexture? {
            let d = MTLTextureDescriptor()
            d.pixelFormat = t.pixelFormat
            d.width = t.width
            d.height = t.height
            d.mipmapLevelCount = t.mipmapLevelCount
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        raisedSceneTex = twin(scene)
        raisedMipTex = twin(mip)
        raisedMipViews = raisedMipTex.map(levelViews) ?? []
        targetAllocationCount += 1
    }

    private func ensureOffscreenTargets(pxW: Int, pxH: Int, mipLevels: Int) {
        if offscreenTargetsVolatile {
            offscreenTargetsVolatile = false
            let sPrev = sceneTex?.setPurgeableState(.nonVolatile)
            let gPrev = glassMipTex?.setPurgeableState(.nonVolatile)
            let raisedPrev = [raisedSceneTex?.setPurgeableState(.nonVolatile), raisedMipTex?.setPurgeableState(.nonVolatile)]
            if raisedPrev.contains(.empty) { releaseRaisedTargets() }
            if sPrev == .empty || gPrev == .empty {
                releaseOffscreenTargets()
            }
        }
        let bW = bucketDimension(pxW)
        let bH = bucketDimension(pxH)
        let levels = min(mipLevels, Int(floor(log2(Double(max(16, max(bW, bH) / 4))))) + 1)
        if sceneTex != nil && glassMipTex?.mipmapLevelCount == levels && bucketSizePx.0 >= pxW && bucketSizePx.1 >= pxH &&
            bucketSizePx.0 - bW <= 512 && bucketSizePx.1 - bH <= 512 {
            return
        }
        let sDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: max(4, bW),
            height: max(4, bH),
            mipmapped: false
        )
        sDesc.usage = [.renderTarget, .shaderRead]
        sDesc.storageMode = .private
        sceneTex = device.makeTexture(descriptor: sDesc)

        // 0.25× Retina mipmapped 16-bit half-float variable-blur pyramid (6 mip levels: Mip 5 sigma ≈ 70.2pt)
        let mip0W = max(16, bW / 4)
        let mip0H = max(16, bH / 4)
        let mDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: mip0W,
            height: mip0H,
            mipmapped: true
        )
        mDesc.mipmapLevelCount = levels
        mDesc.usage = [.renderTarget, .shaderRead]
        mDesc.storageMode = .private
        let mipTex = device.makeTexture(descriptor: mDesc)
        glassMipTex = mipTex
        glassMipViews = mipTex.map(levelViews) ?? []
        bucketSizePx = (bW, bH)
        targetAllocationCount += 1
    }

    /// The last frame's metrics, for a frame that wasn't submitted.
    private func skipped(couldNotDraw: Bool) -> PerfMetrics {
        var skipped = lastMetrics
        skipped.wasSubmitted = false
        skipped.couldNotDraw = couldNotDraw
        return skipped
    }

    /// Encodes `scene` directly into a `CAMetalDrawable` (supports synchronous `presentsWithTransaction` resize lock).
    /// A frame it skips comes back with `wasSubmitted` false, and `couldNotDraw` true when trying again won't help.
    @discardableResult
    public func encode(
        scene: RenderScene,
        drawable: CAMetalDrawable,
        presentsWithTransaction: Bool = false,
        drawableWaitMs: Double = 0,
        expectedVsyncMs: Double = 8.333
    ) -> PerfMetrics {
        // Wait for a free ring slot (the GPU three frames behind) at most one vsync: blocking the
        // main thread longer drops more frames than skipping this one does.
        let waitResult = inflightSemaphore.wait(timeout: .now() + .microseconds(Int(expectedVsyncMs * 1000)))
        if waitResult == .timedOut { return skipped(couldNotDraw: false) }
        let slot = ringSlot
        ringSlot = (ringSlot + 1) % 3

        let t0 = CACurrentMediaTime()
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            inflightSemaphore.signal()
            return skipped(couldNotDraw: true)
        }

        let dstTex = drawable.texture
        guard let drawCalls = try? encodeFrameGraph(scene: scene, dstTex: dstTex, cmdBuf: cmdBuf, slot: slot) else {
            // Nothing was drawn into the drawable, so it isn't shown, and the frame isn't said to be.
            inflightSemaphore.signal()
            return skipped(couldNotDraw: true)
        }

        #if !targetEnvironment(simulator)
        if !presentsWithTransaction {
            let ring = self.timingRing
            drawable.addPresentedHandler { presentedDrawable in
                ring.recordPresented(time: presentedDrawable.presentedTime, expectedVsyncMs: expectedVsyncMs)
            }
        }
        #else
        if !presentsWithTransaction {
            timingRing.recordPresented(time: CACurrentMediaTime(), expectedVsyncMs: expectedVsyncMs)
        }
        #endif

        let retainedRefs = collectRetainedRefs(scene)
        let sem = self.inflightSemaphore
        cmdBuf.addCompletedHandler { [weak self] cb in
            _ = retainedRefs
            sem.signal()
            guard let self else { return }
            if cb.status == .completed && cb.gpuEndTime > cb.gpuStartTime {
                let gpuMs = (cb.gpuEndTime - cb.gpuStartTime) * 1000.0
                self.metricsLock.lock()
                self._lastMetrics.gpuExecMs = gpuMs
                self._lastMetrics.gpuTimingValid = true
                self.metricsLock.unlock()
                self.onGpuCompleted?(gpuMs)
            } else {
                self.metricsLock.lock()
                self._lastMetrics.gpuTimingValid = false
                self.metricsLock.unlock()
            }
        }

        if presentsWithTransaction {
            cmdBuf.commit()
            cmdBuf.waitUntilScheduled()
            drawable.present()
        } else {
            cmdBuf.present(drawable)
            cmdBuf.commit()
        }

        let cpuMs = (CACurrentMediaTime() - t0) * 1000.0
        metricsLock.lock()
        var m = _lastMetrics
        m.cpuEncodeMs = cpuMs
        m.drawableWaitMs = drawableWaitMs
        m.drawCalls = drawCalls
        m.uiInstances = scene.totalUIInstances
        m.cardCount = scene.totalCards
        m.glyphQuads = scene.totalGlyphQuads
        m.offscreenTargetAllocations = targetAllocationCount
        m.ringBufferBytes = totalRingBufferBytes
        m.cachedGlyphs = atlas.cachedGlyphCount
        m.atlasResets = atlas.resetCount
        m.wasSubmitted = true
        m.psoArchiveLoaded = resources.psoArchiveLoadedFromDisk
        m.idlePurgeCount = idlePurgeCount
        _lastMetrics = m
        let lastGpuMs = m.gpuExecMs
        metricsLock.unlock()
        timingRing.recordSubmission(cpuMs: cpuMs, gpuMs: lastGpuMs, drawableWaitMs: drawableWaitMs)
        return m
    }

    /// Headless deterministic offscreen render returning a 2x Retina Display P3 `CGImage` + exact GPU timing.
    public func encodeOffscreen(scene: RenderScene) throws -> (image: CGImage, metrics: PerfMetrics) {
        let pxW = max(4, Int((Float(scene.viewportPt.width) * scene.scale).rounded()))
        let pxH = max(4, Int((Float(scene.viewportPt.height) * scene.scale).rounded()))

        let dstTex: MTLTexture
        if let existing = cachedOffscreenDstTex, existing.width == pxW, existing.height == pxH {
            dstTex = existing
        } else {
            cachedOffscreenDstTex = nil
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: pxW,
                height: pxH,
                mipmapped: false
            )
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .shared
            guard let created = device.makeTexture(descriptor: desc) else {
                throw CompositorError.failedToCreateOffscreenTarget
            }
            cachedOffscreenDstTex = created
            dstTex = created
        }
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw CompositorError.failedToCreateOffscreenTarget
        }

        // Never advance ringSlot or overwrite shared ring buffers without holding an in-flight permit!
        let waitResult = inflightSemaphore.wait(timeout: .now() + .milliseconds(500))
        guard waitResult == .success else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        defer { inflightSemaphore.signal() }

        let slot = ringSlot
        ringSlot = (ringSlot + 1) % 3
        let t0 = CACurrentMediaTime()
        guard let drawCalls = try encodeFrameGraph(scene: scene, dstTex: dstTex, cmdBuf: cmdBuf, slot: slot) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        cmdBuf.commit()
        // Measure CPU submission latency BEFORE blocking on GPU completion
        let cpuSubmitMs = (CACurrentMediaTime() - t0) * 1000.0
        cmdBuf.waitUntilCompleted()

        let validGPU = (cmdBuf.status == .completed && cmdBuf.gpuEndTime > cmdBuf.gpuStartTime)
        let gpuMs = validGPU ? (cmdBuf.gpuEndTime - cmdBuf.gpuStartTime) * 1000.0 : 0.0

        let bytesPerRow = pxW * 4
        var data = Data(count: pxH * bytesPerRow)
        data.withUnsafeMutableBytes { rawBuf in
            if let base = rawBuf.baseAddress {
                dstTex.getBytes(base, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, pxW, pxH), mipmapLevel: 0)
            }
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: displayP3,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }

        let metrics = PerfMetrics(
            cpuEncodeMs: cpuSubmitMs,
            gpuExecMs: gpuMs,
            gpuTimingValid: validGPU,
            drawCalls: drawCalls,
            uiInstances: scene.totalUIInstances,
            cardCount: scene.totalCards,
            glyphQuads: scene.totalGlyphQuads,
            offscreenTargetAllocations: targetAllocationCount,
            ringBufferBytes: totalRingBufferBytes,
            cachedGlyphs: atlas.cachedGlyphCount,
            atlasResets: atlas.resetCount,
            wasSubmitted: true
        )
        metricsLock.lock()
        _lastMetrics = metrics
        metricsLock.unlock()
        return (cgImage, metrics)
    }

    // MARK: - Core Multi-Pass Frame Graph

    /// The draw calls it made, or nil if the buffers the frame is written to or the targets the glass passes draw
    /// into couldn't be had: nothing is drawn then.
    private func encodeFrameGraph(
        scene: RenderScene,
        dstTex: MTLTexture,
        cmdBuf: MTLCommandBuffer,
        slot: Int
    ) throws -> Int? {
        let pxW = dstTex.width
        let pxH = dstTex.height
        let res = SIMD2<Float>(Float(pxW), Float(pxH))
        guard let staging = uploadBuffers(scene: scene, slot: slot) else { return nil }
        var drawCalls = 0

        if !scene.needsBlurPyramid {
            // Fast single-pass path (zero offscreen VRAM allocations when no glass is present)
            let passDesc = makeRenderPass(texture: dstTex, clear: scene.clearColor)
            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc) {
                defer { enc.endEncoding() }
                enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
                drawCalls += try encodeBackdrop(enc: enc, backdrop: scene.backdrop, res: res)
                for layerIdx in 0...2 {
                    drawCalls += try encodeLayer(
                        enc: enc,
                        layerIdx: layerIdx,
                        scene: scene,
                        staging: staging,
                        res: res,
                        uvScale: SIMD2<Float>(1, 1),
                        glassMipTex: resources.fallbackTexture,
                        sceneTex: resources.fallbackTexture
                    )
                }
                for cutout in scene.cutouts {
                    drawCalls += try encodeCutout(enc: enc, cutout: cutout, res: res)
                }
                for layerIdx in scene.layersAbove {
                    drawCalls += try encodeLayer(
                        enc: enc,
                        layerIdx: layerIdx,
                        scene: scene,
                        staging: staging,
                        res: res,
                        uvScale: SIMD2<Float>(1, 1),
                        glassMipTex: resources.fallbackTexture,
                        sceneTex: resources.fallbackTexture
                    )
                }
            }
            return drawCalls
        }

        // Multi-pass optical Liquid Glass path with 256px-bucketed offscreen targets
        ensureOffscreenTargets(pxW: pxW, pxH: pxH, mipLevels: glassMipLevels(zoom: scene.glassZoom))
        guard let sTex = sceneTex,
              let gMip = glassMipTex,
              glassMipViews.count == gMip.mipmapLevelCount else {
            return nil
        }

        let uvScale = SIMD2<Float>(Float(pxW) / Float(sTex.width), Float(pxH) / Float(sTex.height))

        // Pass 0: Backdrop + layers 0..2 into sceneTex
        let pass0 = makeRenderPass(texture: sTex, clear: scene.clearColor)
        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: pass0) {
            defer { enc.endEncoding() }
            enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
            drawCalls += try encodeBackdrop(enc: enc, backdrop: scene.backdrop, res: res)
            for layerIdx in 0...2 {
                drawCalls += try encodeLayer(
                    enc: enc,
                    layerIdx: layerIdx,
                    scene: scene,
                    staging: staging,
                    res: res,
                    uvScale: uvScale,
                    glassMipTex: resources.fallbackTexture,
                    sceneTex: resources.fallbackTexture
                )
            }
        }

        // Pass 0.5: Hardware Z-buffered 3D AR Crystal Glyph Extrusion (ONLY active in 3D AR mode; 0 overhead on 2D frames!)
        let s3dAR = scene.stage3D
        let arExtrudePx = (s3dAR.isActive(forLayer: 2) && s3dAR.arCrystalStrength > 0.01 && s3dAR.glyphExtrudeDepthPt > 0.05)
            ? (s3dAR.glyphExtrudeDepthPt * scene.scale)
            : 0.0
        if arExtrudePx > 0.1 && !staging.glyphRanges[2].isEmpty {
            if arDepthTex == nil || arDepthTex?.width != sTex.width || arDepthTex?.height != sTex.height {
                let dDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: sTex.width, height: sTex.height, mipmapped: false)
                dDesc.usage = [.renderTarget]
                dDesc.storageMode = .private
                arDepthTex = device.makeTexture(descriptor: dDesc)
            }
            if let depthTex = arDepthTex {
                let passAR = MTLRenderPassDescriptor()
                passAR.colorAttachments[0].texture = sTex
                passAR.colorAttachments[0].loadAction = .load
                passAR.colorAttachments[0].storeAction = .store
                passAR.depthAttachment.texture = depthTex
                passAR.depthAttachment.loadAction = .clear
                passAR.depthAttachment.clearDepth = 1.0
                passAR.depthAttachment.storeAction = .dontCare
                if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: passAR) {
                    defer { enc.endEncoding() }
                    enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
                    try enc.setRenderPipelineState(resources.glyphDepthPipeline)
                    try enc.setDepthStencilState(resources.glyphDepthStencilWrite)
                    let baseFrameU = UIFrameUniformsGPU(
                        resolution: res,
                        uvScale: uvScale,
                        aux: SIMD4<Float>(0, scene.isLightMode ? 1.0 : 0.0, scene.scale, 0),
                        stage3D0: SIMD4<Float>(s3dAR.centerPt.x * scene.scale, s3dAR.centerPt.y * scene.scale, s3dAR.perspDistPt * scene.scale, s3dAR.scaleFactor),
                        stage3D1: SIMD4<Float>(s3dAR.pitchRad, s3dAR.yawRad, s3dAR.foldRad, s3dAR.amount)
                    )
                    let arStr = s3dAR.arCrystalStrength
                    let batches = staging.glyphRanges[2]
                    func drawARDepthSlice(stage3D2: SIMD4<Float>) {
                        var passU = baseFrameU
                        passU.stage3D2 = stage3D2
                        enc.setVertexBytes(&passU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
                        for batch in batches where batch.count > 0 && batch.pageIndex < atlas.pages.count {
                            let byteOffset = batch.start * MemoryLayout<GlyphInstanceGPU>.stride
                            enc.setVertexBuffer(staging.glyphBuffer, offset: byteOffset, index: 0)
                            enc.setFragmentTexture(atlas.pages[batch.pageIndex], index: 0)
                            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: batch.count)
                            drawCalls += 1
                        }
                    }
                    let sliceCount = min(140, max(0, Int(ceilf(arExtrudePx * 3.5))))
                    for sIdx in 0..<sliceCount {
                        let h = Float(sIdx) / Float(max(1, sliceCount))
                        drawARDepthSlice(stage3D2: SIMD4<Float>(h * arExtrudePx, max(0.002, min(0.996, h)), arStr, arExtrudePx))
                    }
                    drawARDepthSlice(stage3D2: SIMD4<Float>(arExtrudePx, 1.0, arStr, arExtrudePx))
                }
            }
        }

        // Pass 1: Apple QuartzCore variable_blur mip pyramid (0.25x base copy + 13-tap Gaussian downsamples)
        drawCalls += try encodeAppleBlurPyramid(
            cmdBuf: cmdBuf,
            sceneTex: sTex,
            glassMipTex: gMip,
            mipViews: glassMipViews,
            maxUV: uvScale,
            viewportPx: SIMD2<Int>(pxW, pxH)
        )

        // Pass 1.5: glass lying on glass samples the page with the glass beneath it drawn in.
        var raisedTextures: (mip: MTLTexture, scene: MTLTexture)?
        if let region = scene.raisedGlassPx {
            drawCalls += try encodeRaisedBackdrop(cmdBuf: cmdBuf, region: region, scene: scene, staging: staging, res: res,
                                              uvScale: uvScale, sceneTex: sTex, mipTex: gMip, viewportPx: SIMD2(pxW, pxH))
            if let m = raisedMipTex, let s = raisedSceneTex { raisedTextures = (m, s) }
        }

        // Pass 2: Blit crisp sceneTex -> dstTex + composite glassChrome / promotedCard / overlay
        let pass2 = makeRenderPass(texture: dstTex, clear: nil)
        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: pass2) {
            defer { enc.endEncoding() }
            enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
            try enc.setRenderPipelineState(resources.blitPipeline)
            var blitU = BlitUniformsGPU(uvScale: uvScale)
            enc.setFragmentBytes(&blitU, length: MemoryLayout<BlitUniformsGPU>.stride, index: 0)
            enc.setFragmentTexture(sTex, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            drawCalls += 1

            for cutout in scene.cutouts {
                drawCalls += try encodeCutout(enc: enc, cutout: cutout, res: res)
            }

            // macOS 26/27 AppKit NSScrollPocket soft top scroll-edge blur (scissored strictly to top band,
            // rendered BEFORE .glassChrome so floating Liquid Glass toolbar capsules sit crisply above the pocket!)
            if let pocket = scene.scrollEdgePocket, pocket.intensity > 0.002 {
                let s = scene.scale
                let minXPx = max(0, min(pxW, Int(floorf(pocket.leadingInsetPt * s))))
                let maxXPx = max(minXPx, min(pxW, Int(ceilf((Float(scene.viewportPt.width) - pocket.trailingInsetPt) * s))))
                let bandHPx = max(0, min(pxH, Int(ceilf(pocket.pocketExtentPt * s))))
                if maxXPx > minXPx && bandHPx > 0 {
                    enc.setScissorRect(MTLScissorRect(x: minXPx, y: 0, width: maxXPx - minXPx, height: bandHPx))
                    var edgeU = ScrollEdgePocketUniformsGPU(
                        resolution: res,
                        uvScale: uvScale,
                        boundsX: SIMD2<Float>(Float(minXPx), Float(maxXPx)),
                        cutoffPt: pocket.barHeightPt * 0.72,
                        maskSigmaPt: pocket.maskSigmaPt,
                        backingScale: s,
                        intensity: pocket.intensity,
                        isLightMode: scene.isLightMode ? 1.0 : 0.0,
                        tintColor: pocket.tintColor
                    )
                    try enc.setRenderPipelineState(resources.scrollEdgePocketPipeline)
                    enc.setFragmentTexture(gMip, index: 0)
                    enc.setFragmentTexture(sTex, index: 1)
                    enc.setFragmentBytes(&edgeU, length: MemoryLayout<ScrollEdgePocketUniformsGPU>.stride, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    enc.setScissorRect(MTLScissorRect(x: 0, y: 0, width: pxW, height: pxH))
                    drawCalls += 1
                }
            }

            for layerIdx in scene.layersAbove {
                drawCalls += try encodeLayer(
                    enc: enc,
                    layerIdx: layerIdx,
                    scene: scene,
                    staging: staging,
                    res: res,
                    uvScale: uvScale,
                    glassMipTex: gMip,
                    sceneTex: sTex,
                    raised: raisedTextures
                )
            }
        }

        return drawCalls
    }

    private func encodeBackdrop(enc: MTLRenderCommandEncoder, backdrop: BackdropUniformsGPU, res: SIMD2<Float>) throws -> Int {
        var u = backdrop
        u.resolution = res
        try enc.setRenderPipelineState(resources.backdropPipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<BackdropUniformsGPU>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return 1
    }

    private func encodeCutout(enc: MTLRenderCommandEncoder, cutout: BehindWindowCutout, res: SIMD2<Float>) throws -> Int {
        var u = CutoutUniformsGPU(rect: cutout.rectPx, resolution: res, radiusPx: cutout.radiusPx, opacity: cutout.opacity)
        try enc.setRenderPipelineState(resources.cutoutPipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<CutoutUniformsGPU>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return 1
    }

    /// Brings `raisedSceneTex` and `raisedMipTex` up to date around raised glass: the page copied,
    /// the glass beneath drawn over it, and the pyramid's texels there blurred again. Elsewhere the
    /// pyramid is the page's own, so a level's kernel always reads valid texels.
    private func encodeRaisedBackdrop(
        cmdBuf: MTLCommandBuffer, region: SIMD4<Float>, scene: RenderScene, staging: StagingLayout, res: SIMD2<Float>,
        uvScale: SIMD2<Float>, sceneTex: MTLTexture, mipTex: MTLTexture, viewportPx: SIMD2<Int>
    ) throws -> Int {
        ensureRaisedTargets(like: sceneTex, mipTex)
        guard let rScene = raisedSceneTex, let rMip = raisedMipTex, raisedMipViews.count == rMip.mipmapLevelCount else { return 0 }
        // Whole mip-0 texels (4 px), inside the canvas.
        let x0 = max(0, Int(floorf(region.x / 4)) * 4), y0 = max(0, Int(floorf(region.y / 4)) * 4)
        let x1 = min(viewportPx.x, Int(ceilf((region.x + region.z) / 4)) * 4)
        let y1 = min(viewportPx.y, Int(ceilf((region.y + region.w) / 4)) * 4)
        guard x1 - x0 > 8, y1 - y0 > 8, let blit = cmdBuf.makeBlitCommandEncoder() else { return 0 }
        let origin = MTLOrigin(x: x0, y: y0, z: 0)
        blit.copy(from: sceneTex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: origin,
                  sourceSize: MTLSize(width: x1 - x0, height: y1 - y0, depth: 1),
                  to: rScene, destinationSlice: 0, destinationLevel: 0, destinationOrigin: origin)
        blit.copy(from: mipTex, to: rMip)
        blit.endEncoding()

        var draws = 0
        let load = makeRenderPass(texture: rScene, clear: nil)
        load.colorAttachments[0].loadAction = .load
        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: load) {
            defer { enc.endEncoding() }
            enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(viewportPx.x), height: Double(viewportPx.y), znear: 0, zfar: 1))
            enc.setScissorRect(MTLScissorRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
            var frameU = UIFrameUniformsGPU(resolution: res, uvScale: uvScale,
                                            aux: SIMD4<Float>(0, scene.isLightMode ? 1.0 : 0.0, scene.scale, 0),
                                            stage3D0: .zero, stage3D1: .zero)
            // `.promotedCard` too: a floating panel there, over the chrome's text, can hold raised glass.
            // Nothing on a floor above the glass, which it can't see. With glass on several floors, they share the
            // highest one's view.
            let perFloor = RenderLayer.allCases.count, highest = RenderLayer.promotedCard.rawValue
            for layerIdx in scene.layersAbove.prefix(scene.layersUnderRaisedGlass) where layerIdx % perFloor <= highest {
                draws += try encodeUISurfaces(enc: enc, layerIdx: layerIdx, scene: scene, staging: staging,
                                          frame: &frameU, glassMipTex: mipTex, sceneTex: sceneTex, raised: nil, drawsRaised: false)
            }
        }
        // A level 0 texel reads 2 px around itself, so it stays that far inside the copied region
        // (except at the canvas's own edge, where the shader clamps).
        let area = SIMD4<Int>(x0 == 0 ? 0 : x0 + 4, y0 == 0 ? 0 : y0 + 4,
                              x1 == viewportPx.x ? x1 : x1 - 4, y1 == viewportPx.y ? y1 : y1 - 4)
        return try draws + encodeAppleBlurPyramid(cmdBuf: cmdBuf, sceneTex: rScene, glassMipTex: rMip, mipViews: raisedMipViews,
                                              maxUV: uvScale, viewportPx: viewportPx, updating: area)
    }

    /// `updating`: only the texels over these canvas pixels (x0, y0, x1, y1) and as far as their
    /// blur spreads at each level, over a pyramid that's already valid. nil fills every level.
    private func encodeAppleBlurPyramid(
        cmdBuf: MTLCommandBuffer,
        sceneTex: MTLTexture,
        glassMipTex: MTLTexture,
        mipViews: [MTLTexture],
        maxUV: SIMD2<Float>,
        viewportPx: SIMD2<Int>,
        updating: SIMD4<Int>? = nil
    ) throws -> Int {
        var draws = 0
        // The changed texels of the level last written, grown by the kernel's reach at each level.
        var dirty = updating.map { SIMD4<Int>($0.x / 4, $0.y / 4, ($0.z + 3) / 4, ($0.w + 3) / 4) }
        func scissor(_ enc: MTLRenderCommandEncoder, _ w: Int, _ h: Int) {
            guard let d = dirty else { return }
            let x0 = min(max(0, d.x), w - 1), y0 = min(max(0, d.y), h - 1)
            enc.setScissorRect(MTLScissorRect(x: x0, y: y0, width: max(1, min(w, d.z) - x0), height: max(1, min(h, d.w) - y0)))
        }
        let mipCount = glassMipTex.mipmapLevelCount
        guard mipCount >= 1, mipViews.count == mipCount else { return 0 }
        _ = viewportPx

        // Mip 0: 4x4 box-averaged 0.25x capture from full-res sceneTex (clamping bucket border!)
        // Always fill 100% of every mip level (no scissor with `.dontCare`) so uninitialized rgba16Float texels
        // can NEVER poison downstream 13-tap Gaussian mips 1..5 with NaN!
        do {
            let desc = MTLRenderPassDescriptor()
            desc.colorAttachments[0].texture = mipViews[0]
            desc.colorAttachments[0].loadAction = updating == nil ? .dontCare : .load
            desc.colorAttachments[0].storeAction = .store
            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: desc) {
                defer { enc.endEncoding() }
                enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(glassMipTex.width), height: Double(glassMipTex.height), znear: 0, zfar: 1))
                try enc.setRenderPipelineState(resources.appleBlurCopyPipeline)
                scissor(enc, glassMipTex.width, glassMipTex.height)
                var u = BlurUniformsGPU(
                    texelSize: SIMD2<Float>(1.0 / Float(sceneTex.width), 1.0 / Float(sceneTex.height)),
                    maxUV: maxUV,
                    offset: 1.0
                )
                enc.setFragmentBytes(&u, length: MemoryLayout<BlurUniformsGPU>.stride, index: 0)
                enc.setFragmentTexture(sceneTex, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                draws += 1
            }
        }

        // Mips 1..<mipCount: 13-tap Gaussian mipmap downsample pyramid
        for dstMip in 1..<mipCount {
            let srcW = max(1, glassMipTex.width >> (dstMip - 1))
            let srcH = max(1, glassMipTex.height >> (dstMip - 1))
            let dstW = max(1, glassMipTex.width >> dstMip)
            let dstH = max(1, glassMipTex.height >> dstMip)
            let desc = MTLRenderPassDescriptor()
            desc.colorAttachments[0].texture = mipViews[dstMip]
            desc.colorAttachments[0].loadAction = updating == nil ? .dontCare : .load
            // The 13 taps reach 4 source texels (5 with filtering), 3 of these.
            if let d = dirty { dirty = SIMD4(d.x / 2 - 3, d.y / 2 - 3, (d.z + 1) / 2 + 3, (d.w + 1) / 2 + 3) }
            desc.colorAttachments[0].storeAction = .store
            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: desc) {
                defer { enc.endEncoding() }
                enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(dstW), height: Double(dstH), znear: 0, zfar: 1))
                try enc.setRenderPipelineState(resources.appleBlurDownsamplePipeline)
                scissor(enc, dstW, dstH)
                var u = BlurUniformsGPU(
                    texelSize: SIMD2<Float>(1.0 / Float(srcW), 1.0 / Float(srcH)),
                    maxUV: maxUV,
                    offset: 1.0
                )
                enc.setFragmentBytes(&u, length: MemoryLayout<BlurUniformsGPU>.stride, index: 0)
                enc.setFragmentTexture(mipViews[dstMip - 1], index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                draws += 1
            }
        }

        return draws
    }

    /// A layer's UI surfaces: one instanced draw per run of instances sharing a pipeline (plain UI,
    /// glass rects, liquid fields) and a backdrop, in the layer's order. Raised glass samples
    /// `raised`; without `drawsRaised` it's left out.
    private func encodeUISurfaces(
        enc: MTLRenderCommandEncoder, layerIdx: Int, scene: RenderScene, staging: StagingLayout,
        frame: inout UIFrameUniformsGPU, glassMipTex: MTLTexture, sceneTex: MTLTexture,
        raised: (mip: MTLTexture, scene: MTLTexture)?, drawsRaised: Bool
    ) throws -> Int {
        let uiRange = staging.uiRanges[layerIdx]
        guard uiRange.count > 0 else { return 0 }
        var draws = 0
        enc.setVertexBytes(&frame, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
        // The frame's liquid fields and glass materials (each at least one entry, so both
        // slots are always bound); a glass instance picks its own of each by index.
        enc.setFragmentBuffer(staging.glassDataBuffer, offset: 0, index: 0)
        enc.setFragmentBuffer(staging.glassDataBuffer, offset: staging.glassMaterialsOffset, index: 1)
        enc.setFragmentTexture(glassMipTex, index: 0)
        enc.setFragmentTexture(sceneTex, index: 1)
        let instances = scene.layerUI[layerIdx]
        func run(_ i: Int) -> (kind: UISurfaceKind, raised: Bool) {
            let kind = UISurfaceKind(mode: instances[i].params0.z)
            return (kind, kind == .glassField && instances[i].params2.z > 0.5)
        }
        var runStart = 0
        var bindsRaised = false
        while runStart < instances.count {
            let current = run(runStart)
            var runEnd = runStart + 1
            while runEnd < instances.count, run(runEnd) == current { runEnd += 1 }
            defer { runStart = runEnd }
            if current.raised && !drawsRaised { continue }
            if let raised, current.raised != bindsRaised {
                bindsRaised = current.raised
                enc.setFragmentTexture(bindsRaised ? raised.mip : glassMipTex, index: 0)
                enc.setFragmentTexture(bindsRaised ? raised.scene : sceneTex, index: 1)
            }
            switch current.kind {
            case .plain: try enc.setRenderPipelineState(resources.uiPipeline)
            case .glassField: try enc.setRenderPipelineState(resources.glassFieldPipeline)
            }
            let byteOffset = (uiRange.start + runStart) * MemoryLayout<UIInstanceGPU>.stride
            enc.setVertexBuffer(staging.uiBuffer, offset: byteOffset, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: runEnd - runStart)
            draws += 1
        }
        return draws
    }

    private func encodeLayer(
        enc: MTLRenderCommandEncoder,
        layerIdx: Int,
        scene: RenderScene,
        staging: StagingLayout,
        res: SIMD2<Float>,
        uvScale: SIMD2<Float>,
        glassMipTex: MTLTexture,
        sceneTex: MTLTexture,
        raised: (mip: MTLTexture, scene: MTLTexture)? = nil
    ) throws -> Int {
        var draws = 0

        let s3d = scene.stage3D
        let layerUses3D = s3d.isActive(forLayer: layerIdx)
        let s3d0 = layerUses3D
            ? SIMD4<Float>(s3d.centerPt.x * scene.scale, s3d.centerPt.y * scene.scale, s3d.perspDistPt * scene.scale, s3d.scaleFactor)
            : .zero
        let s3d1 = layerUses3D
            ? SIMD4<Float>(s3d.pitchRad, s3d.yawRad, s3d.foldRad, s3d.amount)
            : .zero
        var layerFrameU = UIFrameUniformsGPU(
            resolution: res,
            uvScale: uvScale,
            aux: SIMD4<Float>(0, scene.isLightMode ? 1.0 : 0.0, scene.scale, 0),
            stage3D0: s3d0,
            stage3D1: s3d1
        )

        // 1. UI Surfaces
        draws += try encodeUISurfaces(enc: enc, layerIdx: layerIdx, scene: scene, staging: staging, frame: &layerFrameU,
                                  glassMipTex: glassMipTex, sceneTex: sceneTex, raised: raised, drawsRaised: true)

        // 2. 3D Media Cards (batched when consecutive cards share textures)
        let cards = scene.layerCards[layerIdx]
        if !cards.isEmpty {
            // A multiply sprite is a sprite (`mediaMode` 4) flagged in `params4.z`.
            func multiplies(_ c: CardDrawCommand) -> Bool {
                c.instance.params2.x > 3.5 && c.instance.params2.x < 4.5 && c.instance.params4.z > 0.5
            }
            var multiplyBound = false
            try enc.setRenderPipelineState(resources.cardPipeline)
            enc.setVertexBytes(&layerFrameU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
            let baseIdx = staging.cardStarts[layerIdx]
            var i = 0
            while i < cards.count {
                let first = cards[i]
                let multiply = multiplies(first)
                if multiply != multiplyBound {
                    try enc.setRenderPipelineState(multiply ? resources.cardMultiplyPipeline : resources.cardPipeline)
                    multiplyBound = multiply
                }
                var j = i + 1
                while j < cards.count &&
                        cards[j].rgbaTexture === first.rgbaTexture &&
                        cards[j].videoYTexture === first.videoYTexture &&
                        cards[j].videoCbCrTexture === first.videoCbCrTexture &&
                        multiplies(cards[j]) == multiply {
                    j += 1
                }
                let byteOffset = (baseIdx + i) * MemoryLayout<CardInstanceGPU>.stride
                enc.setVertexBuffer(staging.cardBuffer, offset: byteOffset, index: 0)
                enc.setFragmentTexture(first.rgbaTexture ?? resources.fallbackTexture, index: 0)
                enc.setFragmentTexture(first.videoYTexture ?? resources.fallbackTexture, index: 1)
                enc.setFragmentTexture(first.videoCbCrTexture ?? resources.fallbackTexture, index: 2)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: j - i)
                draws += 1
                i = j
            }
        }

        // 3. Retina Glyphs & SF Symbols (1 instanced draw call per active atlas page + vibrancy blend mode)
        //    When 3D glyph extrusion is active (e.g. Immersive 3D Reflow), reuse the EXACT SAME GPU glyph buffer
        //    to emit paper cast shadow + 14 sculpted 3D side-wall slices + illuminated top face with 0.00 ms CPU overhead!
        let pageBatches = staging.glyphRanges[layerIdx]
        if !pageBatches.isEmpty {
            let extrudePx = (layerUses3D && s3d.glyphExtrudeDepthPt > 0.05) ? (s3d.glyphExtrudeDepthPt * scene.scale) : 0.0

            func drawGlyphPass(stage3D2: SIMD4<Float>, overrideVibrancy: GlyphVibrancy? = nil) throws {
                var passU = layerFrameU
                passU.stage3D2 = stage3D2
                var activeVibrancy: GlyphVibrancy? = nil
                enc.setVertexBytes(&passU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
                for batch in pageBatches where batch.count > 0 && batch.pageIndex < atlas.pages.count {
                    let targetVib: GlyphVibrancy = overrideVibrancy ?? batch.vibrancy
                    if activeVibrancy != targetVib {
                        switch targetVib {
                        case .none:
                            try enc.setRenderPipelineState(resources.glyphPipeline)
                        case .plusLighter:
                            try enc.setRenderPipelineState(resources.glyphVibrantLighterPipeline)
                        case .plusDarker:
                            try enc.setRenderPipelineState(resources.glyphVibrantDarkerPipeline)
                        }
                        activeVibrancy = targetVib
                    }
                    let byteOffset = batch.start * MemoryLayout<GlyphInstanceGPU>.stride
                    enc.setVertexBuffer(staging.glyphBuffer, offset: byteOffset, index: 0)
                    enc.setFragmentTexture(atlas.pages[batch.pageIndex], index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: batch.count)
                    draws += 1
                }
            }

            if extrudePx > 0.1 {
                let t3D = s3d.amount
                let arStr = s3d.arCrystalStrength
                if arStr > 0.01 {
                    // 3D AR Crystal Typography Pipeline (0.00 ms extra CPU — reuses exact live GPU glyph buffer!)
                    // 1. Live mirrored wooden-desk reflection & anisotropic sheen (5 blurred wood-grain shimmer taps)
                    if s3d.arDeskHorizonYPt > 1.0 {
                        let deskYPx = s3d.arDeskHorizonYPt * scene.scale
                        for shimmer in [-12.0, -6.0, 0.0, 6.0, 12.0] as [Float] {
                            try drawGlyphPass(stage3D2: SIMD4<Float>(deskYPx, -2.0, shimmer * scene.scale, arStr), overrideVibrancy: .plusLighter)
                        }
                    }
                    // 2. Delicate spatial ambient bloom halo around illuminated AR crystal glyphs
                    for bloomOff in [-1.8, 1.8] as [Float] {
                        try drawGlyphPass(stage3D2: SIMD4<Float>(extrudePx * 0.55, -3.0, bloomOff * scene.scale, arStr), overrideVibrancy: .plusLighter)
                    }
                    // Steps 3 & 4 (hardware Z-buffered 3D extruded crystal walls + front face) execute in Pass 0.5
                    // with a `.depth32Float` depth attachment for exact inter-letter and inter-line 3D occlusion!
                    if layerIdx != 2 {
                        let sliceCount = min(140, max(0, Int(ceilf(extrudePx * 3.5))))
                        for sIdx in 0..<sliceCount {
                            let h = Float(sIdx) / Float(max(1, sliceCount))
                            try drawGlyphPass(stage3D2: SIMD4<Float>(h * extrudePx, max(0.002, min(0.996, h)), arStr, extrudePx), overrideVibrancy: GlyphVibrancy.none)
                        }
                        try drawGlyphPass(stage3D2: SIMD4<Float>(extrudePx, 1.0, arStr, extrudePx), overrideVibrancy: nil)
                    }
                } else {
                    // Standard letterpress extrusion (when non-AR depth is requested)
                    try drawGlyphPass(stage3D2: SIMD4<Float>(0.0, -1.0, 1.8 * scene.scale * t3D, 2.6 * scene.scale * t3D), overrideVibrancy: GlyphVibrancy.none)
                    let sliceCount = 12
                    for sIdx in 0..<sliceCount {
                        let h = Float(sIdx + 1) / Float(sliceCount + 1)
                        try drawGlyphPass(stage3D2: SIMD4<Float>(h * extrudePx, h, 0.0, 0.0), overrideVibrancy: GlyphVibrancy.none)
                    }
                    try drawGlyphPass(stage3D2: SIMD4<Float>(extrudePx, 0.0, 0.0, 0.0), overrideVibrancy: nil)
                }
            } else {
                try drawGlyphPass(stage3D2: .zero, overrideVibrancy: nil)
            }
        }

        return draws
    }

    private func makeRenderPass(texture: MTLTexture, clear: SIMD4<Float>?) -> MTLRenderPassDescriptor {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = texture
        if let c = clear {
            d.colorAttachments[0].loadAction = .clear
            d.colorAttachments[0].clearColor = MTLClearColor(red: Double(c.x), green: Double(c.y), blue: Double(c.z), alpha: Double(c.w))
        } else {
            d.colorAttachments[0].loadAction = .dontCare
        }
        d.colorAttachments[0].storeAction = .store
        return d
    }

    /// Which pipeline draws a UI instance, from its mode (`params0.z`).
    private enum UISurfaceKind: Equatable {
        case plain, glassField
        init(mode: Float) { self = mode > 9.5 ? .glassField : .plain }
    }

    // MARK: - Dynamically-Growing + Post-Burst Shrinking Ring Buffer Upload

    private struct StagingRange {
        let start: Int
        let count: Int
    }
    private struct GlyphBatchRange {
        let pageIndex: Int
        let start: Int
        let count: Int
        let vibrancy: GlyphVibrancy
    }
    private struct StagingLayout {
        let uiBuffer: MTLBuffer
        let cardBuffer: MTLBuffer
        let glyphBuffer: MTLBuffer
        let glassDataBuffer: MTLBuffer
        let glassMaterialsOffset: Int
        let uiRanges: [StagingRange]
        let cardStarts: [Int]
        let glyphRanges: [[GlyphBatchRange]]
    }

    /// Nil when a buffer had to grow and couldn't: nothing of the frame is written then.
    private func uploadBuffers(scene: RenderScene, slot: Int) -> StagingLayout? {
        let totalUI = scene.totalUIInstances
        let totalCards = scene.totalCards
        let totalGlyphInstances = scene.totalGlyphQuads

        // Dynamic grow + post-burst hysteresis shrink
        if totalUI > uiCaps[slot] {
            var newCap = uiCaps[slot]
            while newCap < totalUI { newCap *= 2 }
            guard resize(&uiBuffers, &uiCaps, slot: slot, to: newCap, of: UIInstanceGPU.self) else { return nil }
            uiLowStreak[slot] = 0
        } else if uiCaps[slot] > minUICap && totalUI < uiCaps[slot] / 4 {
            uiLowStreak[slot] += 1
            if uiLowStreak[slot] >= shrinkHysteresisFrames {
                _ = resize(&uiBuffers, &uiCaps, slot: slot, to: max(minUICap, uiCaps[slot] / 2), of: UIInstanceGPU.self)
                uiLowStreak[slot] = 0
            }
        } else {
            uiLowStreak[slot] = 0
        }

        if totalCards > cardCaps[slot] {
            var newCap = cardCaps[slot]
            while newCap < totalCards { newCap *= 2 }
            guard resize(&cardBuffers, &cardCaps, slot: slot, to: newCap, of: CardInstanceGPU.self) else { return nil }
        }

        if totalGlyphInstances > glyphCaps[slot] {
            var newCap = glyphCaps[slot]
            while newCap < totalGlyphInstances { newCap *= 2 }
            guard resize(&glyphBuffers, &glyphCaps, slot: slot, to: newCap, of: GlyphInstanceGPU.self) else { return nil }
            glyphLowStreak[slot] = 0
        } else if glyphCaps[slot] > minGlyphCap && totalGlyphInstances < glyphCaps[slot] / 4 {
            glyphLowStreak[slot] += 1
            if glyphLowStreak[slot] >= shrinkHysteresisFrames {
                _ = resize(&glyphBuffers, &glyphCaps, slot: slot, to: max(minGlyphCap, glyphCaps[slot] / 2), of: GlyphInstanceGPU.self)
                glyphLowStreak[slot] = 0
            }
        } else {
            glyphLowStreak[slot] = 0
        }

        guard let glassMaterialsOffset = uploadGlassData(scene: scene, slot: slot) else { return nil }

        let uiPtr = uiBuffers[slot].contents().assumingMemoryBound(to: UIInstanceGPU.self)
        var uiCursor = 0
        var uiRanges: [StagingRange] = []
        for layer in scene.layerUI {
            uiRanges.append(StagingRange(start: uiCursor, count: layer.count))
            if !layer.isEmpty {
                layer.withUnsafeBufferPointer { src in
                    uiPtr.advanced(by: uiCursor).update(from: src.baseAddress!, count: src.count)
                }
                uiCursor += layer.count
            }
        }

        let cardPtr = cardBuffers[slot].contents().assumingMemoryBound(to: CardInstanceGPU.self)
        var cardCursor = 0
        var cardStarts: [Int] = []
        for layer in scene.layerCards {
            cardStarts.append(cardCursor)
            for cmd in layer {
                cardPtr[cardCursor] = cmd.instance
                cardCursor += 1
            }
        }

        let glyphPtr = glyphBuffers[slot].contents().assumingMemoryBound(to: GlyphInstanceGPU.self)
        var glyphCursor = 0
        var glyphRanges: [[GlyphBatchRange]] = []
        let layerCount = scene.layerGlyphs.count
        for layerIdx in 0..<layerCount {
            var batches: [GlyphBatchRange] = []
            func appendPages(_ pageList: [[GlyphInstanceGPU]], vibrancy: GlyphVibrancy) {
                for (pageIdx, instances) in pageList.enumerated() where !instances.isEmpty {
                    batches.append(GlyphBatchRange(pageIndex: pageIdx, start: glyphCursor, count: instances.count, vibrancy: vibrancy))
                    instances.withUnsafeBufferPointer { src in
                        glyphPtr.advanced(by: glyphCursor).update(from: src.baseAddress!, count: src.count)
                    }
                    glyphCursor += instances.count
                }
            }
            appendPages(scene.layerGlyphs[layerIdx], vibrancy: .none)
            appendPages(scene.layerVibrantLighterGlyphs[layerIdx], vibrancy: .plusLighter)
            appendPages(scene.layerVibrantDarkerGlyphs[layerIdx], vibrancy: .plusDarker)
            glyphRanges.append(batches)
        }

        return StagingLayout(
            uiBuffer: uiBuffers[slot],
            cardBuffer: cardBuffers[slot],
            glyphBuffer: glyphBuffers[slot],
            glassDataBuffer: glassDataBuffers[slot],
            glassMaterialsOffset: glassMaterialsOffset,
            uiRanges: uiRanges,
            cardStarts: cardStarts,
            glyphRanges: glyphRanges
        )
    }

    /// Writes the frame's liquid fields and glass materials into the slot's glass buffer (an
    /// empty list writes one placeholder, so the shader's slots always point at something) and
    /// returns where the materials start, or nil if the buffer had to grow and couldn't.
    private func uploadGlassData(scene: RenderScene, slot: Int) -> Int? {
        let fieldStride = MemoryLayout<LiquidFieldUniformsGPU>.stride
        let materialStride = MemoryLayout<GlassMaterial>.stride
        let fieldCount = max(1, scene.liquidFields.count)
        let materialCount = max(1, scene.glassMaterials.count)
        // Constant-buffer offsets must be 256-byte aligned on some Mac GPUs.
        let materialsOffset = (fieldCount * fieldStride + 255) & ~255
        let needed = materialsOffset + materialCount * materialStride
        if needed > glassDataBuffers[slot].length {
            var newLength = glassDataBuffers[slot].length
            while newLength < needed { newLength *= 2 }
            guard let made = device.makeBuffer(length: newLength, options: .storageModeShared) else { return nil }
            glassDataBuffers[slot] = made
        }
        let base = glassDataBuffers[slot].contents()
        let fieldPtr = base.assumingMemoryBound(to: LiquidFieldUniformsGPU.self)
        if scene.liquidFields.isEmpty {
            fieldPtr.pointee = .empty
        } else {
            scene.liquidFields.withUnsafeBufferPointer { fieldPtr.update(from: $0.baseAddress!, count: $0.count) }
        }
        let materialPtr = (base + materialsOffset).assumingMemoryBound(to: GlassMaterial.self)
        if scene.glassMaterials.isEmpty {
            materialPtr.pointee = .liquidField(frost: 0)
        } else {
            scene.glassMaterials.withUnsafeBufferPointer { materialPtr.update(from: $0.baseAddress!, count: $0.count) }
        }
        return materialsOffset
    }

    private func collectRetainedRefs(_ scene: RenderScene) -> [AnyObject] {
        var refs: [AnyObject] = []
        for layer in scene.layerCards {
            for cmd in layer where !cmd.retainedRefs.isEmpty {
                refs.append(contentsOf: cmd.retainedRefs)
            }
        }
        return refs
    }
}
