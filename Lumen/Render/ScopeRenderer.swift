import Metal

struct ScopeParams {
    var samplesX: UInt32
    var samplesY: UInt32
    var yuv: Float
    var vectorSize: UInt32
    var vectorExtent: Float
    var labelStrip: Float
    var scale: Float
}

/// Counts the live frame into the vectorscope and RGB histogram on the GPU and draws them.
final class ScopeRenderer {
    static let samplesX = 480
    static let samplesY = 270
    /// Points reserved under the histogram's plot for its scale.
    static let labelStrip: CGFloat = 14

    private let vectorPipeline: MTLRenderPipelineState
    private let histogramPipeline: MTLRenderPipelineState
    private let vectorKernel: MTLComputePipelineState
    private let histogramKernel: MTLComputePipelineState
    private let normalizeKernel: MTLComputePipelineState
    let vectorBins: MTLBuffer
    /// 4 channels of 256 bins (luma, red, green, blue), then the scale the histogram is drawn to.
    let histogramBins: MTLBuffer
    private var vectorGeneration: UInt64 = .max
    private var histogramGeneration: UInt64 = .max

    init?(device: MTLDevice, library: MTLLibrary, pixelFormat: MTLPixelFormat) {
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "quad_vertex")
        desc.colorAttachments[0].pixelFormat = pixelFormat
        let blend = desc.colorAttachments[0]!
        blend.isBlendingEnabled = true
        blend.sourceRGBBlendFactor = .sourceAlpha
        blend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        blend.sourceAlphaBlendFactor = .one
        blend.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        desc.fragmentFunction = library.makeFunction(name: "vectorscope_fragment")
        guard let vectorPipeline = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }
        desc.fragmentFunction = library.makeFunction(name: "histogram_fragment")
        guard let histogramPipeline = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }

        func kernel(_ name: String) -> MTLComputePipelineState? {
            library.makeFunction(name: name).flatMap { try? device.makeComputePipelineState(function: $0) }
        }
        guard let vectorKernel = kernel("vectorscope_accumulate"),
              let histogramKernel = kernel("histogram_accumulate"),
              let normalizeKernel = kernel("histogram_normalize"),
              let vectorBins = device.makeBuffer(length: ScopeMath.vectorSize * ScopeMath.vectorSize * 4, options: .storageModeShared),
              let histogramBins = device.makeBuffer(length: (4 * ScopeMath.histogramBins + 8) * 4, options: .storageModeShared)
        else { return nil }
        self.vectorPipeline = vectorPipeline
        self.histogramPipeline = histogramPipeline
        self.vectorKernel = vectorKernel
        self.histogramKernel = histogramKernel
        self.normalizeKernel = normalizeKernel
        self.vectorBins = vectorBins
        self.histogramBins = histogramBins
    }

    private func params(yuv: Float, scale: CGFloat = 1, strip: CGFloat = 0) -> ScopeParams {
        ScopeParams(samplesX: UInt32(Self.samplesX), samplesY: UInt32(Self.samplesY), yuv: yuv,
                    vectorSize: UInt32(ScopeMath.vectorSize), vectorExtent: ScopeMath.vectorExtent,
                    labelStrip: Float(strip), scale: Float(scale))
    }

    /// Recounts the scopes that are on and whose counts are out of date for this frame.
    func accumulate(source: MTLTexture, chroma: MTLTexture?, yuv: Float, generation: UInt64,
                    vectorscope: Bool, histogram: Bool, commands: MTLCommandBuffer) {
        if !vectorscope { vectorGeneration = .max }
        if !histogram { histogramGeneration = .max }
        let doVector = vectorscope && vectorGeneration != generation
        let doHistogram = histogram && histogramGeneration != generation
        guard doVector || doHistogram else { return }
        if doVector { vectorGeneration = generation }
        if doHistogram { histogramGeneration = generation }

        if let blit = commands.makeBlitCommandEncoder() {
            if doVector { blit.fill(buffer: vectorBins, range: 0..<vectorBins.length, value: 0) }
            if doHistogram { blit.fill(buffer: histogramBins, range: 0..<histogramBins.length, value: 0) }
            blit.endEncoding()
        }
        guard let compute = commands.makeComputeCommandEncoder() else { return }
        var p = params(yuv: yuv)
        compute.setTexture(source, index: 0)
        compute.setTexture(chroma ?? source, index: 1)
        compute.setBytes(&p, length: MemoryLayout<ScopeParams>.stride, index: 1)
        func dispatch(_ kernel: MTLComputePipelineState, _ buffer: MTLBuffer) {
            compute.setComputePipelineState(kernel)
            compute.setBuffer(buffer, offset: 0, index: 0)
            let w = kernel.threadExecutionWidth
            let h = max(1, kernel.maxTotalThreadsPerThreadgroup / w)
            compute.dispatchThreadgroups(MTLSize(width: (Self.samplesX + w - 1) / w, height: (Self.samplesY + h - 1) / h, depth: 1),
                                         threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
        }
        if doVector { dispatch(vectorKernel, vectorBins) }
        if doHistogram {
            dispatch(histogramKernel, histogramBins)
            compute.setComputePipelineState(normalizeKernel)
            compute.setBuffer(histogramBins, offset: 0, index: 0)
            compute.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
        }
        compute.endEncoding()
    }

    /// Draws each scope's trace into its panel; `scale` is drawable pixels per point.
    func draw(_ panels: [Scope: CGRect], yuv: Float, scale: CGFloat, encoder: MTLRenderCommandEncoder) {
        func viewport(_ r: CGRect) {
            encoder.setViewport(MTLViewport(originX: r.minX * scale, originY: r.minY * scale,
                                            width: r.width * scale, height: r.height * scale, znear: 0, zfar: 1))
        }
        if let r = panels[.vectorscope] {
            viewport(r)
            var p = params(yuv: yuv, scale: scale)
            encoder.setRenderPipelineState(vectorPipeline)
            encoder.setFragmentBuffer(vectorBins, offset: 0, index: 0)
            encoder.setFragmentBytes(&p, length: MemoryLayout<ScopeParams>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        if let r = panels[.histogram] {
            viewport(r)
            var p = params(yuv: yuv, scale: scale, strip: Self.labelStrip / r.height)
            encoder.setRenderPipelineState(histogramPipeline)
            encoder.setFragmentBuffer(histogramBins, offset: 0, index: 0)
            encoder.setFragmentBytes(&p, length: MemoryLayout<ScopeParams>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }
}
