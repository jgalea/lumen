import os
import CoreVideo
import Metal
#if canImport(MetalFX)
import MetalFX
#endif
import MetalKit
import QuartzCore
import simd

struct Uniforms {
    var uvRect: SIMD4<Float>
    var sourceSize: SIMD2<Float>
    var destSize: SIMD2<Float>
    var brightness: Float
    var contrast: Float
    var saturation: Float
    var hue: Float
    var gamma: Float
    var luminance: Float
    var crt: Float
    var curvature: Float
    var scanlines: Float
    var mask: Float
    var vignette: Float
    var flipX: Float
    var flipY: Float
    var lcd: Float
    var lcdGrid: Float
    /// 0 for RGB; 1 and 2 for Rec. 709 full and video range; 3 and 4 for Rec. 601.
    var yuv: Float = 0
    var maskStyle: Float = 0
    var composite: Float = 0
    var lcdColor: Float = 0
    /// Edge threshold for focus peaking; 0 is off.
    var peaking: Float = 0
    var peakR: Float = 0
    var peakG: Float = 0
    var peakB: Float = 0
    /// Zebra level as a 0...1 fraction of 100 IRE; 0 is off.
    var zebra: Float = 0
    var falseColor: Float = 0
    var falseColorCount: Float = 0
    /// Points along each edge of the 3D LUT; 0 is off.
    var lut: Float = 0
    var lutMinR: Float = 0
    var lutMinG: Float = 0
    var lutMinB: Float = 0
    var lutMaxR: Float = 1
    var lutMaxG: Float = 1
    var lutMaxB: Float = 1
}

struct WaveformParams {
    var columns: UInt32
    var levels: UInt32
    var samplesX: UInt32
    var samplesY: UInt32
    var yuv: Float
    var flipX: Float
    var flipY: Float
    var rangeLow: Float
    var rangeHigh: Float
}

/// Values the render loop reads each frame, copied from DisplaySettings on the main thread.
struct RenderConfig: Equatable {
    var look = Look()
    var camera = CameraTools()
    var luminance: Float = 1
    var flipHorizontal = false
    var flipVertical = false
    var zoom: CGFloat = 1
    var pan: CGPoint = .zero
    /// Holds the current picture on screen and ignores new frames.
    var frozen = false
    /// Controls the scopes keep clear of, which grow with the text size.
    var scopeInsets = ScopeInsets()

    var framing: Framing {
        Framing(aspect: look.aspect.ratio, desqueeze: camera.desqueeze.factor, crop: CGFloat(look.crop), zoom: zoom, pan: pan)
    }
}

final class Renderer: NSObject, MTKViewDelegate {
    private let log = Logger(subsystem: "com.jeangalea.lumen", category: "render")
    private(set) var textureFailures = 0
    let device: MTLDevice
    let upscaleSupported: Bool

    var config = RenderConfig() {
        didSet {
            guard config != oldValue else { return }
            dirty = true
            frames.bars.setEnabled(config.look.autoCrop)
            loadLUTIfNeeded()
        }
    }

    /// Stops drawing while the picture is elsewhere (Picture in Picture) or the app can't use the GPU (background).
    var suspended = false {
        didSet { if !suspended { dirty = true } }
    }

    private let frames: FrameBox
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let waveformPipeline: MTLRenderPipelineState
    private let waveformKernel: MTLComputePipelineState
    private let waveformBins: MTLBuffer
    private var waveformGeneration: UInt64 = .max
    private let scopes: ScopeRenderer?
    private let falseColorTable = FalseColor.shaderTable
    private let identityLUT: MTLTexture
    private var lut: LoadedLUT?
    private var lutLoading: LUTStore.Version?
    /// A LUT that failed to load isn't tried again until it changes or is switched off and on.
    private var lutFailed: LUTStore.Version?
    /// Called on the main thread with the file name when the chosen LUT can't be read.
    var onLUTFailure: ((String) -> Void)?
    private let linearSampler: MTLSamplerState
    private let nearestSampler: MTLSamplerState
    private var textureCache: CVMetalTextureCache?
    private var lastGeneration: UInt64 = .max
    private var dirty = true
    private var lastDrawableSize: CGSize = .zero
    private var lastTexture: MTLTexture?
    private var lastChroma: MTLTexture?
    private var lastYUV: Float = 0
    private var lastCVTextures: [CVMetalTexture] = []
    private var lastContent = BarDetector.full
    #if os(macOS)
    private var pacer = FramePacer()
    #if DEBUG
    private let pacing = !UserDefaults.standard.bool(forKey: "LumenNoPacer")
    #else
    private let pacing = true
    #endif
    /// New frames left out to clear a queue in front of the screen.
    private(set) var skipped: UInt64 = 0
    #endif

    /// The frame currently on screen, so a screenshot of a frozen picture saves what you see.
    private(set) var shownBuffer: CVPixelBuffer?
    /// Frames presented since launch, and the capture-to-screen delay of the latest one in seconds.
    private(set) var presented: UInt64 = 0
    private(set) var latency: Double?
    /// The part of the delay spent inside Lumen, from the frame reaching the app to it being drawn.
    private(set) var appLatency: Double?

    #if canImport(MetalFX)
    private var scaler: MTLFXSpatialScaler?
    #endif
    private var scalerKey: (Int, Int, Int, Int) = (0, 0, 0, 0)
    private var scaledTexture: MTLTexture?

    /// Whether this device's GPU can run MetalFX upscaling, for settings shown before a renderer exists.
    static let upscaleAvailable: Bool = {
        #if canImport(MetalFX)
        MTLCreateSystemDefaultDevice().map(MTLFXSpatialScalerDescriptor.supportsDevice) ?? false
        #else
        false
        #endif
    }()

    init?(frames: FrameBox) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary()
        else { return nil }
        self.device = device
        self.queue = queue
        self.frames = frames
        #if canImport(MetalFX)
        upscaleSupported = MTLFXSpatialScalerDescriptor.supportsDevice(device)
        #else
        upscaleSupported = false
        #endif

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "quad_vertex")
        desc.fragmentFunction = library.makeFunction(name: "present_fragment")
        desc.colorAttachments[0].pixelFormat = .rgba16Float
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }
        self.pipeline = pipeline

        desc.fragmentFunction = library.makeFunction(name: "waveform_fragment")
        let blend = desc.colorAttachments[0]!
        blend.isBlendingEnabled = true
        blend.sourceRGBBlendFactor = .sourceAlpha
        blend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        blend.sourceAlphaBlendFactor = .one
        blend.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let waveformPipeline = try? device.makeRenderPipelineState(descriptor: desc),
              let kernel = library.makeFunction(name: "waveform_accumulate"),
              let waveformKernel = try? device.makeComputePipelineState(function: kernel),
              let bins = device.makeBuffer(length: WaveformLayout.columns * WaveformLayout.levels * 4, options: .storageModePrivate),
              let identity = Self.makeLUTTexture(CubeLUT.identity(size: 2), device: device)
        else { return nil }
        self.waveformPipeline = waveformPipeline
        self.waveformKernel = waveformKernel
        waveformBins = bins
        scopes = ScopeRenderer(device: device, library: library, pixelFormat: .rgba16Float)
        identityLUT = identity

        func sampler(_ filter: MTLSamplerMinMagFilter) -> MTLSamplerState? {
            let d = MTLSamplerDescriptor()
            d.minFilter = filter
            d.magFilter = filter
            d.sAddressMode = .clampToEdge
            d.tAddressMode = .clampToEdge
            return device.makeSamplerState(descriptor: d)
        }
        guard let linear = sampler(.linear), let nearest = sampler(.nearest) else { return nil }
        linearSampler = linear
        nearestSampler = nearest
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
        super.init()
    }

    deinit {
        frames.setObserver(nil, for: self)
    }

    func configure(_ view: MTKView) {
        view.device = device
        view.delegate = self
        view.colorPixelFormat = .rgba16Float
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 120
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        if let layer = view.layer as? CAMetalLayer {
            layer.wantsExtendedDynamicRangeContent = true
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
            #if os(macOS)
            // Two drawables instead of three keeps one less frame queued between the card and the screen.
            layer.maximumDrawableCount = 2
            #endif
        }
    }

    /// Draws each frame as soon as it arrives instead of waiting for the next display tick.
    func drive(_ view: MTKView) {
        let pending = OSAllocatedUnfairLock(initialState: false)
        nonisolated(unsafe) weak var target = view
        frames.setObserver({
            let schedule = pending.withLock { waiting -> Bool in
                guard !waiting else { return false }
                waiting = true
                return true
            }
            guard schedule else { return }
            DispatchQueue.main.async {
                pending.withLock { $0 = false }
                target?.draw()
            }
        }, for: self)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        dirty = true
    }

    func draw(in view: MTKView) {
        guard !suspended else { return }
        let (buffer, generation, time, arrival) = frames.latest()
        let sizeChanged = view.drawableSize != lastDrawableSize
        let content = frames.bars.content
        if content != lastContent {
            lastContent = content
            dirty = true
        }
        // Freezing with nothing on screen yet would hold a black picture, so the first frame always gets through.
        let newFrame = generation != lastGeneration && (!config.frozen || lastTexture == nil)
        guard newFrame || dirty || sizeChanged else { return }
        #if os(macOS)
        if newFrame, pacing, !dirty, !sizeChanged, pacer.takeSkip() {
            lastGeneration = generation
            skipped &+= 1
            return
        }
        #endif
        lastDrawableSize = view.drawableSize
        dirty = false

        if newFrame {
            lastGeneration = generation
            shownBuffer = buffer
            if let buffer {
                // A failed conversion keeps the last good picture on screen rather than flashing black.
                if let made = Self.makeTextures(from: buffer, cache: textureCache) {
                    lastCVTextures = made.retained
                    lastTexture = made.luma
                    lastChroma = made.chroma
                    lastYUV = made.yuv
                } else {
                    textureFailures &+= 1
                    log.error("Texture conversion failed (\(self.textureFailures)) for \(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer)) format \(CVPixelBufferGetPixelFormatType(buffer))")
                }
                let now = CACurrentMediaTime()
                latency = time.isValid ? max(0, now - time.seconds) : nil
                appLatency = arrival > 0 ? max(0, now - arrival) : nil
            } else {
                lastTexture = nil
                lastChroma = nil
                lastCVTextures = []
                latency = nil
                appLatency = nil
            }
        }

        let waitStart = CACurrentMediaTime()
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer()
        else { return }
        #if os(macOS)
        if newFrame { pacer.drew(waited: CACurrentMediaTime() - waitStart) }
        #endif

        var sampleSource = lastTexture
        var placement = Placement(dest: .zero, uv: .zero)
        if let source = lastTexture {
            let srcSize = CGSize(width: source.width, height: source.height)
            var framing = config.framing
            framing.content = content
            placement = Placement.compute(source: srcSize, container: view.drawableSize, mode: config.look.scaleMode, framing: framing)
            if config.look.upscale, upscaleSupported, lastYUV == 0, let up = upscaled(source, placement: placement, commands: commands) {
                sampleSource = up
            }
        }

        if !config.camera.waveform {
            waveformGeneration = .max
        } else if let source = lastTexture, lastGeneration != waveformGeneration {
            waveformGeneration = lastGeneration
            encodeWaveform(source, commands: commands)
        }
        if let source = lastTexture {
            scopes?.accumulate(source: source, chroma: lastChroma, yuv: lastYUV, generation: lastGeneration,
                               vectorscope: config.camera.vectorscope, histogram: config.camera.histogram, commands: commands)
        }

        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let tex = sampleSource, let source = lastTexture {
            let d = placement.dest
            encoder.setViewport(MTLViewport(originX: d.minX, originY: d.minY, width: d.width, height: d.height, znear: 0, zfar: 1))
            var u = Self.uniforms(config: config, lut: lut, falseColorCount: falseColorTable.count, source: source, placement: placement)
            u.yuv = sampleSource === lastTexture ? lastYUV : 0
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(tex, index: 0)
            encoder.setFragmentTexture(lastChroma ?? tex, index: 1)
            encoder.setFragmentTexture(lut?.texture ?? identityLUT, index: 2)
            let nearest = config.look.sharpPixels && sampleSource === lastTexture
            encoder.setFragmentSamplerState(nearest ? nearestSampler : linearSampler, index: 0)
            encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            falseColorTable.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

            if view.bounds.width > 0, !config.camera.activeScopes.isEmpty {
                let scale = view.drawableSize.width / view.bounds.width
                let panels = ScopeLayout.panels(config.camera.activeScopes, in: view.bounds.size, insets: config.scopeInsets)
                scopes?.draw(panels, yuv: lastYUV, scale: scale, encoder: encoder)
                if let panel = panels[.waveform] {
                    encoder.setViewport(MTLViewport(originX: panel.minX * scale, originY: panel.minY * scale,
                                                    width: panel.width * scale, height: panel.height * scale, znear: 0, zfar: 1))
                    var params = waveformParams(for: source)
                    encoder.setRenderPipelineState(waveformPipeline)
                    encoder.setFragmentBuffer(waveformBins, offset: 0, index: 0)
                    encoder.setFragmentBytes(&params, length: MemoryLayout<WaveformParams>.stride, index: 1)
                    encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                }
            }
        }
        encoder.endEncoding()
        // The pixel buffer goes back to its pool once released; keep it until the GPU has finished reading it.
        let inFlight = lastCVTextures
        commands.addCompletedHandler { _ in withExtendedLifetime(inFlight) {} }
        // The simulator's drawables can't report when they reach the screen.
        #if DEBUG && !targetEnvironment(simulator)
        if newFrame, UserDefaults.standard.bool(forKey: "LumenLogStats"), time.isValid {
            let captured = time.seconds
            (drawable as MTLDrawable).addPresentedHandler { shown in
                if shown.presentedTime > 0 { print(String(format: "LUMENGLASS %.1f", (shown.presentedTime - captured) * 1000)) }
            }
        }
        #endif
        commands.present(drawable)
        commands.commit()
        presented &+= 1
    }

    static func uniforms(config: RenderConfig, lut: LoadedLUT?, falseColorCount: Int, source: MTLTexture, placement: Placement) -> Uniforms {
        let p = config.look.picture
        let r = config.look.retro
        let lcd = config.look.lcd
        let composite = config.look.composite
        let camera = config.camera
        let uv = placement.uv
        var u = Uniforms(
            uvRect: SIMD4(Float(uv.minX), Float(uv.minY), Float(uv.width), Float(uv.height)),
            sourceSize: SIMD2(Float(source.width), Float(source.height)),
            destSize: SIMD2(Float(placement.dest.width), Float(placement.dest.height)),
            brightness: p.brightness, contrast: p.contrast, saturation: p.saturation,
            hue: p.hue * .pi / 180, gamma: p.gamma, luminance: config.luminance,
            crt: r.enabled ? 1 : 0, curvature: r.curvature, scanlines: r.scanlines, mask: r.mask, vignette: r.vignette,
            flipX: config.flipHorizontal ? 1 : 0, flipY: config.flipVertical ? 1 : 0,
            lcd: lcd.enabled && !r.enabled ? 1 : 0, lcdGrid: lcd.grid,
            maskStyle: r.maskStyle.shaderIndex, composite: composite.enabled ? composite.strength : 0,
            lcdColor: lcd.enabled && !r.enabled && lcd.handheldColors ? 1 : 0)
        if camera.peaking {
            u.peaking = camera.peakingThreshold
            let c = camera.peakingColor.rgb
            (u.peakR, u.peakG, u.peakB) = (c.x, c.y, c.z)
        }
        if camera.zebras { u.zebra = min(max(camera.zebraLevel, CameraTools.zebraRange.lowerBound), CameraTools.zebraRange.upperBound) / 100 }
        if camera.falseColor {
            u.falseColor = 1
            u.falseColorCount = Float(falseColorCount)
        }
        if camera.lut, let lut, lut.version.name == camera.lutName {
            u.lut = Float(lut.size)
            (u.lutMinR, u.lutMinG, u.lutMinB) = (lut.domainMin.x, lut.domainMin.y, lut.domainMin.z)
            (u.lutMaxR, u.lutMaxG, u.lutMaxB) = (lut.domainMax.x, lut.domainMax.y, lut.domainMax.z)
        }
        return u
    }

    private func waveformParams(for source: MTLTexture) -> WaveformParams {
        let columns = WaveformLayout.columns
        return WaveformParams(columns: UInt32(columns), levels: UInt32(WaveformLayout.levels),
                              samplesX: UInt32(columns * 2), samplesY: UInt32(min(source.height, 432)),
                              yuv: lastYUV, flipX: config.flipHorizontal ? 1 : 0, flipY: config.flipVertical ? 1 : 0,
                              rangeLow: WaveformLayout.range.lowerBound, rangeHigh: WaveformLayout.range.upperBound)
    }

    /// Clears the waveform's bins and counts a grid of samples from the frame into them, on the GPU.
    private func encodeWaveform(_ source: MTLTexture, commands: MTLCommandBuffer) {
        guard let blit = commands.makeBlitCommandEncoder() else { return }
        blit.fill(buffer: waveformBins, range: 0..<waveformBins.length, value: 0)
        blit.endEncoding()
        guard let compute = commands.makeComputeCommandEncoder() else { return }
        var params = waveformParams(for: source)
        compute.setComputePipelineState(waveformKernel)
        compute.setTexture(source, index: 0)
        compute.setBuffer(waveformBins, offset: 0, index: 0)
        compute.setBytes(&params, length: MemoryLayout<WaveformParams>.stride, index: 1)
        let w = waveformKernel.threadExecutionWidth
        let h = max(1, waveformKernel.maxTotalThreadsPerThreadgroup / w)
        let groups = MTLSize(width: (Int(params.samplesX) + w - 1) / w, height: (Int(params.samplesY) + h - 1) / h, depth: 1)
        compute.dispatchThreadgroups(groups, threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
        compute.endEncoding()
    }

    // MARK: LUT

    struct LoadedLUT {
        let version: LUTStore.Version
        let texture: MTLTexture
        let size: Int
        let domainMin: SIMD3<Float>
        let domainMax: SIMD3<Float>
    }

    /// Reads and uploads the chosen LUT off the main thread; the picture shows without it until it's ready.
    private func loadLUTIfNeeded() {
        let camera = config.camera
        let version = camera.lutName.map { LUTStore.shared.version(of: $0) }
        // A different, removed or replaced file drops the old table, so a stale LUT is never drawn.
        if lut?.version != version { lut = nil }
        guard camera.lut, let version else {
            lutLoading = nil
            lutFailed = nil
            return
        }
        guard lut == nil, lutLoading != version, lutFailed != version else { return }
        lutLoading = version
        let device = device
        let log = log
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var loaded: LoadedLUT?
            do {
                let cube = try LUTStore.shared.load(version.name)
                if let texture = Self.makeLUTTexture(cube, device: device) {
                    loaded = LoadedLUT(version: version, texture: texture, size: cube.size, domainMin: cube.domainMin, domainMax: cube.domainMax)
                }
            } catch {
                log.error("LUT \(version.name, privacy: .public) couldn't be loaded: \(error.localizedDescription, privacy: .public)")
            }
            DispatchQueue.main.async {
                guard let self, self.lutLoading == version else { return }
                self.lutLoading = nil
                if let loaded {
                    self.lut = loaded
                    self.dirty = true
                } else {
                    self.lutFailed = version
                    self.onLUTFailure?(version.name)
                }
            }
        }
    }

    static func makeLUTTexture(_ cube: CubeLUT, device: MTLDevice) -> MTLTexture? {
        let n = cube.size
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba16Float
        desc.width = n
        desc.height = n
        desc.depth = n
        desc.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        var texels = [Float16](repeating: 1, count: n * n * n * 4)
        for (i, v) in cube.values.enumerated() {
            texels[i * 4] = Float16(v.x)
            texels[i * 4 + 1] = Float16(v.y)
            texels[i * 4 + 2] = Float16(v.z)
        }
        texels.withUnsafeBytes {
            texture.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: n * 8, bytesPerImage: n * n * 8)
        }
        return texture
    }

    /// Wraps the frame's memory as Metal textures without copying: one BGRA texture, or luma and chroma planes for YUV.
    /// `retained` must outlive the GPU's use of the textures.
    static func makeTextures(from buffer: CVPixelBuffer, cache: CVMetalTextureCache?)
        -> (luma: MTLTexture, chroma: MTLTexture?, yuv: Float, retained: [CVMetalTexture])? {
        guard let cache else { return nil }
        CVMetalTextureCacheFlush(cache, 0)
        func plane(_ index: Int, _ format: MTLPixelFormat, _ width: Int, _ height: Int) -> CVMetalTexture? {
            var texture: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, format, width, height, index, &texture)
            return texture
        }
        let type = CVPixelBufferGetPixelFormatType(buffer)
        let video = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let full = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        if type == video || type == full {
            guard let y = plane(0, .r8Unorm, CVPixelBufferGetWidthOfPlane(buffer, 0), CVPixelBufferGetHeightOfPlane(buffer, 0)),
                  let c = plane(1, .rg8Unorm, CVPixelBufferGetWidthOfPlane(buffer, 1), CVPixelBufferGetHeightOfPlane(buffer, 1)),
                  let luma = CVMetalTextureGetTexture(y),
                  let chroma = CVMetalTextureGetTexture(c)
            else { return nil }
            let matrix = CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String
            let is601 = matrix.map { $0 == (kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String) }
                ?? (CVPixelBufferGetHeight(buffer) <= 576)
            return (luma, chroma, (is601 ? 3 : 1) + (type == full ? 0 : 1), [y, c])
        }
        guard let t = plane(0, .bgra8Unorm, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)),
              let texture = CVMetalTextureGetTexture(t)
        else { return nil }
        return (texture, nil, 0, [t])
    }

    /// Spatially upscales the whole source to the size it occupies on screen, so the present pass only filters a little.
    private func upscaled(_ source: MTLTexture, placement: Placement, commands: MTLCommandBuffer) -> MTLTexture? {
        // Zooming in grows the virtual output; cap it so the scaler's texture stays a sensible size.
        let limit: CGFloat = 4096
        let wantW = placement.dest.width / placement.uv.width
        let wantH = placement.dest.height / placement.uv.height
        let cap = min(1, limit / max(wantW, wantH))
        let outW = Int((wantW * cap).rounded())
        let outH = Int((wantH * cap).rounded())
        guard outW > source.width || outH > source.height else { return nil }

        #if canImport(MetalFX)
        let key = (source.width, source.height, outW, outH)
        if scaler == nil || key != scalerKey {
            let desc = MTLFXSpatialScalerDescriptor()
            desc.inputWidth = source.width
            desc.inputHeight = source.height
            desc.outputWidth = outW
            desc.outputHeight = outH
            desc.colorTextureFormat = .bgra8Unorm
            desc.outputTextureFormat = .bgra8Unorm
            desc.colorProcessingMode = .perceptual
            guard let made = desc.makeSpatialScaler(device: device) else { return nil }
            let tdesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: outW, height: outH, mipmapped: false)
            tdesc.usage = made.outputTextureUsage.union(.shaderRead)
            tdesc.storageMode = .private
            scaledTexture = device.makeTexture(descriptor: tdesc)
            scaler = made
            scalerKey = key
        }
        guard let scaler, let output = scaledTexture else { return nil }
        scaler.colorTexture = source
        scaler.outputTexture = output
        scaler.inputContentWidth = source.width
        scaler.inputContentHeight = source.height
        scaler.encode(commandBuffer: commands)
        return output
        #else
        return nil
        #endif
    }
}
