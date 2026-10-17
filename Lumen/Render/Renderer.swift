import CoreVideo
import Metal
#if canImport(MetalFX)
import MetalFX
#endif
import MetalKit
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
    var pad: Float = 0
}

/// Values the render loop reads each frame, copied from DisplaySettings on the main thread.
struct RenderConfig: Equatable {
    var scaleMode: ScaleMode = .fit
    var sharpPixels = false
    var upscale = false
    var luminance: Float = 1
    var picture = PictureAdjustment.neutral
    var retro = RetroEffect.defaults
}

final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let upscaleSupported: Bool

    var config = RenderConfig() {
        didSet { if config != oldValue { dirty = true } }
    }

    private let frames: FrameBox
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let linearSampler: MTLSamplerState
    private let nearestSampler: MTLSamplerState
    private var textureCache: CVMetalTextureCache?
    private var lastGeneration: UInt64 = .max
    private var dirty = true
    private var lastDrawableSize: CGSize = .zero
    private var lastTexture: MTLTexture?
    private var lastCVTexture: CVMetalTexture?

    #if canImport(MetalFX)
    private var scaler: MTLFXSpatialScaler?
    #endif
    private var scalerKey: (Int, Int, Int, Int) = (0, 0, 0, 0)
    private var scaledTexture: MTLTexture?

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
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        dirty = true
    }

    func draw(in view: MTKView) {
        let (buffer, generation) = frames.latest()
        let sizeChanged = view.drawableSize != lastDrawableSize
        guard generation != lastGeneration || dirty || sizeChanged else { return }
        lastGeneration = generation
        lastDrawableSize = view.drawableSize
        dirty = false

        if let buffer {
            lastTexture = makeTexture(from: buffer)
        } else {
            lastTexture = nil
            lastCVTexture = nil
        }

        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer()
        else { return }

        var sampleSource = lastTexture
        var placement = Placement(dest: .zero, uv: .zero)
        if let source = lastTexture {
            let srcSize = CGSize(width: source.width, height: source.height)
            placement = Placement.compute(source: srcSize, container: view.drawableSize, mode: config.scaleMode)
            if config.upscale, upscaleSupported, let up = upscaled(source, placement: placement, commands: commands) {
                sampleSource = up
            }
        }

        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let tex = sampleSource, let source = lastTexture {
            let d = placement.dest
            encoder.setViewport(MTLViewport(originX: d.minX, originY: d.minY, width: d.width, height: d.height, znear: 0, zfar: 1))
            var u = uniforms(source: source, placement: placement)
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(tex, index: 0)
            let nearest = config.sharpPixels && sampleSource === lastTexture
            encoder.setFragmentSamplerState(nearest ? nearestSampler : linearSampler, index: 0)
            encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    private func uniforms(source: MTLTexture, placement: Placement) -> Uniforms {
        let p = config.picture
        let r = config.retro
        let uv = placement.uv
        return Uniforms(
            uvRect: SIMD4(Float(uv.minX), Float(uv.minY), Float(uv.width), Float(uv.height)),
            sourceSize: SIMD2(Float(source.width), Float(source.height)),
            destSize: SIMD2(Float(placement.dest.width), Float(placement.dest.height)),
            brightness: p.brightness, contrast: p.contrast, saturation: p.saturation,
            hue: p.hue * .pi / 180, gamma: p.gamma, luminance: config.luminance,
            crt: r.enabled ? 1 : 0, curvature: r.curvature, scanlines: r.scanlines, mask: r.mask, vignette: r.vignette)
    }

    private func makeTexture(from buffer: CVPixelBuffer) -> MTLTexture? {
        guard let cache = textureCache else { return nil }
        var cvTexture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, .bgra8Unorm,
                                                  CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &cvTexture)
        guard let cvTexture else { return nil }
        lastCVTexture = cvTexture
        return CVMetalTextureGetTexture(cvTexture)
    }

    /// Spatially upscales the whole source to the size it occupies on screen, so the present pass only filters a little.
    private func upscaled(_ source: MTLTexture, placement: Placement, commands: MTLCommandBuffer) -> MTLTexture? {
        let limit = 8192
        let outW = min(limit, Int((placement.dest.width / placement.uv.width).rounded()))
        let outH = min(limit, Int((placement.dest.height / placement.uv.height).rounded()))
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
