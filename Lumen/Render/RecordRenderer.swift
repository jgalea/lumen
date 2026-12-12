import CoreGraphics
import CoreVideo
import Metal
import QuartzCore
import os

extension RenderConfig {
    /// What a recording keeps of the screen: the look, the LUT, de-squeeze and mirroring. Peaking, zebras, false colour,
    /// the waveform and frame guides are monitoring aids, and like the zoom and screen brightness they stay on screen.
    var recorded: RenderConfig {
        var c = self
        c.camera = camera.cleanFeed
        c.zoom = 1
        c.pan = .zero
        c.luminance = 1
        c.frozen = false
        c.look.upscale = false
        return c
    }

    /// Whether drawing changes the picture. A recording of an unchanged picture keeps the camera's own frames.
    var changesPicture: Bool {
        let l = look
        return l.picture != .neutral || l.retro.enabled || l.lcd.enabled || l.composite.enabled
            || l.aspect != .source || l.crop > 0 || camera.desqueeze != .off
            || (camera.lut && camera.lutName != nil) || flipHorizontal || flipVertical
    }
}

/// Draws camera frames through the look into a recording's frames, on the recorder's queue. It has its own command
/// queue and never touches the screen's render loop, so the live picture doesn't wait for it.
final class RecordRenderer: @unchecked Sendable {
    static let minHeight: CGFloat = 1080
    static let maxHeight: CGFloat = 2160
    static let maxWidth: CGFloat = 3840

    struct Timing {
        var frames = 0
        var totalMS: Double = 0
        var maxMS: Double = 0
        var gpuTotalMS: Double = 0
    }

    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let linearSampler: MTLSamplerState
    private let nearestSampler: MTLSamplerState
    private let identityLUT: MTLTexture
    private let falseColorTable = FalseColor.shaderTable
    private let device: MTLDevice
    private var textureCache: CVMetalTextureCache?
    private let bars: BarDetector

    private struct Shared {
        var config: RenderConfig
        var lut: Renderer.LoadedLUT?
        var loading: LUTStore.Version?
        var failed: LUTStore.Version?
    }

    private let shared: OSAllocatedUnfairLock<Shared>
    /// Touched only on the recorder's queue.
    private(set) var timing = Timing()

    /// `config` is the screen's; the recording takes its `recorded` form.
    init?(config: RenderConfig, bars: BarDetector) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let identity = Renderer.makeLUTTexture(CubeLUT.identity(size: 2), device: device)
        else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "quad_vertex")
        desc.fragmentFunction = library.makeFunction(name: "present_fragment")
        // The shader writes linear light; an sRGB target encodes it back to the values the screen shows.
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }

        func sampler(_ filter: MTLSamplerMinMagFilter) -> MTLSamplerState? {
            let d = MTLSamplerDescriptor()
            d.minFilter = filter
            d.magFilter = filter
            d.sAddressMode = .clampToEdge
            d.tAddressMode = .clampToEdge
            return device.makeSamplerState(descriptor: d)
        }
        guard let linear = sampler(.linear), let nearest = sampler(.nearest) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        linearSampler = linear
        nearestSampler = nearest
        identityLUT = identity
        self.bars = bars
        shared = OSAllocatedUnfairLock(initialState: Shared(config: config.recorded))
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
        loadLUTIfNeeded()
    }

    var config: RenderConfig {
        get { shared.withLock { $0.config } }
        set {
            shared.withLock { $0.config = newValue.recorded }
            loadLUTIfNeeded()
        }
    }

    /// False while the LUT the picture uses is still loading, so a recording doesn't open with frames missing it.
    var isReady: Bool {
        shared.withLock { s in
            guard s.config.camera.lut, let name = s.config.camera.lutName else { return true }
            return s.lut?.version.name == name || s.failed?.name == name
        }
    }

    /// Size of each recorded frame for a source of this size.
    func size(for source: CVPixelBuffer) -> (width: Int, height: Int) {
        Self.size(source: CGSize(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source)),
                  config: config, content: bars.content)
    }

    /// The framed picture without bars, at least 1080 lines tall so CRT and LCD effects have pixels to draw with,
    /// at most 2160. Pixel Perfect keeps a whole-number scale.
    static func size(source: CGSize, config: RenderConfig, content: CGRect) -> (width: Int, height: Int) {
        guard source.width > 0, source.height > 0 else { return (2, 2) }
        var framing = config.recorded.framing
        framing.content = content
        let rows = Placement.compute(source: source, container: source, mode: .stretch, framing: framing).uv.height * source.height
        let picture = Placement.pictureRect(source: source, container: CGSize(width: 100_000, height: 100_000), mode: .fit, framing: framing)
        guard rows > 0, !picture.isNull, picture.height > 0 else { return (2, 2) }

        var height: CGFloat
        if config.look.scaleMode == .integer {
            height = rows * max(1, min((minHeight / rows).rounded(.up), (maxHeight / rows).rounded(.down)))
        } else {
            height = max(rows, minHeight)
        }
        height = min(height, maxHeight)
        var width = height * picture.width / picture.height
        if width > maxWidth {
            height *= maxWidth / width
            width = maxWidth
        }
        func even(_ v: CGFloat) -> Int { max(2, Int((v / 2).rounded()) * 2) }
        return (even(width), even(height))
    }

    /// Draws `source` into `target`, an IOSurface-backed BGRA buffer, and waits for the GPU. Call on one queue only.
    func render(_ source: CVPixelBuffer, into target: CVPixelBuffer) -> Bool {
        let start = CACurrentMediaTime()
        let (config, lut) = shared.withLock { ($0.config, $0.lut) }
        guard let made = Renderer.makeTextures(from: source, cache: textureCache),
              let cache = textureCache
        else { return false }
        let width = CVPixelBufferGetWidth(target), height = CVPixelBufferGetHeight(target)
        var cvOut: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, target, nil, .bgra8Unorm_srgb, width, height, 0, &cvOut)
        guard let cvOut, let output = CVMetalTextureGetTexture(cvOut), let commands = queue.makeCommandBuffer() else { return false }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return false }

        let placement = Self.placement(source: CGSize(width: made.luma.width, height: made.luma.height),
                                       canvas: CGSize(width: width, height: height), config: config, content: bars.content)
        let d = placement.dest
        encoder.setViewport(MTLViewport(originX: d.minX, originY: d.minY, width: d.width, height: d.height, znear: 0, zfar: 1))
        var u = Renderer.uniforms(config: config, lut: lut, falseColorCount: falseColorTable.count, source: made.luma, placement: placement)
        u.yuv = made.yuv
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(made.luma, index: 0)
        encoder.setFragmentTexture(made.chroma ?? made.luma, index: 1)
        encoder.setFragmentTexture(lut?.texture ?? identityLUT, index: 2)
        encoder.setFragmentSamplerState(config.look.sharpPixels ? nearestSampler : linearSampler, index: 0)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        falseColorTable.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        withExtendedLifetime((made.retained, cvOut)) {}
        guard commands.status == .completed else { return false }

        Self.tagRec709(target)
        let ms = (CACurrentMediaTime() - start) * 1000
        timing.frames += 1
        timing.totalMS += ms
        timing.maxMS = max(timing.maxMS, ms)
        timing.gpuTotalMS += max(0, commands.gpuEndTime - commands.gpuStartTime) * 1000
        return true
    }

    /// Fills the frame when the picture's shape matches it, the usual case; a look changed mid-recording to another
    /// shape is fitted inside it.
    static func placement(source: CGSize, canvas: CGSize, config: RenderConfig, content: CGRect) -> Placement {
        var framing = config.framing
        framing.content = content
        let fitted = Placement.compute(source: source, container: canvas, mode: .fit, framing: framing)
        let fills = abs(fitted.dest.width - canvas.width) <= 2 && abs(fitted.dest.height - canvas.height) <= 2
        return fills ? Placement.compute(source: source, container: canvas, mode: .stretch, framing: framing) : fitted
    }

    /// The frames carry the values the screen shows, so they're tagged as the Rec. 709 the movie declares, and the
    /// encoder takes them as they are.
    private static func tagRec709(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    private func loadLUTIfNeeded() {
        let version: LUTStore.Version? = shared.withLock { s in
            guard s.config.camera.lut, let name = s.config.camera.lutName else { return nil }
            let version = LUTStore.shared.version(of: name)
            guard s.lut?.version != version, s.loading != version, s.failed != version else { return nil }
            s.loading = version
            return version
        }
        guard let version else { return }
        let device = device
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded: Renderer.LoadedLUT? = (try? LUTStore.shared.load(version.name)).flatMap { cube in
                Renderer.makeLUTTexture(cube, device: device).map {
                    Renderer.LoadedLUT(version: version, texture: $0, size: cube.size, domainMin: cube.domainMin, domainMax: cube.domainMax)
                }
            }
            self?.shared.withLock { s in
                guard s.loading == version else { return }
                s.loading = nil
                if let loaded { s.lut = loaded } else { s.failed = version }
            }
        }
    }
}
