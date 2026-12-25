import AppKit
import Metal
import simd

@MainActor
enum PaperCrumple {
    static let duration = 0.40
    private static let preparation: Void = {
        DispatchQueue.global(qos: .userInitiated).async { _ = CrumplePipeline.shared }
    }()

    static func prewarm() {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { _ = preparation }
    }

    /// The little ball in the drag panel is the actual first pose. Supply only
    /// paper color here, so dragging over another application reveals no text.
    static func thumbnail(paper: NSColor, size: CGFloat = Note.ballSize.width, scale: CGFloat = 2) -> NSImage {
        let length = max(1, Int((size * scale).rounded()))
        let bounds = NSSize(width: size, height: size)
        guard let cg = CGContext(data: nil, width: length, height: length, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return fallbackThumbnail(paper: paper, size: size)
        }
        cg.setFillColor(paper.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: length, height: length))
        guard let image = cg.makeImage(), let renderer = PaperReleaseRenderer(image: image, size: bounds),
              let bitmap = renderer.firstFrame() else { return fallbackThumbnail(paper: paper, size: size) }
        return NSImage(cgImage: bitmap, size: bounds)
    }
}

/// One vertex cache holds all poses, independent of window size and paper tint.
/// Each frame uses the same geometry in the light pass and the camera pass.
private final class CrumplePipeline {
    static let shared = CrumplePipeline()
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let shadowPipeline: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    let poses, coordinates, indices: MTLBuffer
    let count, stride: Int

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let spec = MTLRenderPipelineDescriptor()
        spec.depthAttachmentPixelFormat = .depth32Float
        do {
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            spec.vertexFunction = library.makeFunction(name: "shadowVertex")
            shadowPipeline = try device.makeRenderPipelineState(descriptor: spec)
            spec.vertexFunction = library.makeFunction(name: "releasePaper")
            spec.fragmentFunction = library.makeFunction(name: "lightPaper")
            spec.colorAttachments[0].pixelFormat = .bgra8Unorm
            spec.rasterSampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
            pipeline = try device.makeRenderPipelineState(descriptor: spec)
        } catch {
            NSLog("Mino paper rendering unavailable: %@", error.localizedDescription)
            return nil
        }
        let z = MTLDepthStencilDescriptor()
        z.depthCompareFunction = .lessEqual
        z.isDepthWriteEnabled = true
        let mesh = PaperMesh.shared
        func buffer<T>(_ values: [T]) -> MTLBuffer? {
            values.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
        }
        guard let depth = device.makeDepthStencilState(descriptor: z),
              let positions = buffer(mesh.poses), let uv = buffer(mesh.material),
              let order = buffer(mesh.indices) else { return nil }
        self.device = device
        self.queue = queue
        self.depth = depth
        self.poses = positions
        self.coordinates = uv
        self.indices = order
        self.count = mesh.indices.count
        self.stride = mesh.material.count * MemoryLayout<PaperMesh.Vertex>.stride
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Vertex { float3 point, normal; };

    struct Varying {
        float4 position [[position]];
        float3 point, normal;
        float2 uv;
    };

    // Orthographic key light, above and to the left of the paper.
    float3 fromLight(float3 p) {
        return float3((p.xy + p.z * float2(0.54,0.72)) / float2(208,164), 0.5 - p.z/200);
    }

    vertex float4 shadowVertex(uint id [[vertex_id]], device const Vertex *a [[buffer(0)]],
                               constant float4 &info [[buffer(1)]], device const Vertex *b [[buffer(2)]]) {
        float3 pos = fromLight(mix(a[id].point,b[id].point,info.w));
        return float4(pos.x,-pos.y,pos.z,1);
    }

    vertex Varying releasePaper(uint id [[vertex_id]], device const Vertex *a [[buffer(0)]],
                                constant float4 &info [[buffer(1)]], device const Vertex *b [[buffer(2)]],
                                device const float2 *uv [[buffer(3)]], constant float2 &offset [[buffer(4)]]) {
        float3 p = mix(a[id].point,b[id].point,info.w);
        float2 scale = mix(float2(1), info.xy / float2(320,240), smoothstep(0.0,0.57,info.z));
        Varying o;
        o.position = float4((p.xy * scale + offset) / info.xy * float2(2,-2), 0.5 - p.z/200, 1);
        o.point = p;
        o.normal = mix(a[id].normal,b[id].normal,info.w);
        o.uv = uv[id];
        return o;
    }

    fragment float4 lightPaper(Varying p [[stage_in]], bool front [[front_facing]],
                               constant float4 &info [[buffer(1)]], constant float4 &paper [[buffer(2)]],
                               texture2d<float> ink [[texture(0)]], depth2d<float> shadows [[texture(1)]]) {
        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
        constexpr sampler test(coord::normalized, filter::linear, compare_func::less_equal);
        // Keep the folded pose identical to the text-free draggable ball.
        float4 pixel = mix(paper, ink.sample(s,p.uv), smoothstep(0.055,0.29,info.z));
        // During overlap a partially covered edge must not punch a hole
        // in the folds below. Keep exact edge alpha when the paper is flat.
        float flatten = smoothstep(0.78,0.95,info.z);
        if (pixel.a < mix(0.50,0.001,flatten)) discard_fragment();
        pixel = mix(pixel/pixel.a,pixel,flatten);
        float3 n = normalize(cross(dfdx(p.point),dfdy(p.point)));
        if (n.z < 0) n = -n;
        float3 vertexNormal = front ? p.normal : -p.normal;
        float soften = 0.76 * smoothstep(0.45,0.95,dot(n,vertexNormal));
        n = normalize(mix(n,vertexNormal,soften));
        float3 light = fromLight(p.point + n*0.65);
        float shade = 0;
        for (int i = -1; i <= 1; ++i)
            for (int j = -1; j <= 1; ++j)
                shade += shadows.sample_compare(test,light.xy*0.5+0.5 + float2(i,j)*0.0028,light.z-0.003);
        shade = 1 - shade/9;
        float incidence = dot(n, float3(-0.40,-0.54,0.74));
        float dark = 1 - smoothstep(0.25,0.68,dot(paper.rgb,float3(0.21,0.72,0.07)));
        float tone = (incidence-0.74)*0.34 - 0.18*shade;
        tone += dark * (0.025 + 0.26*max(incidence-0.74,0.0));
        tone *= 1 - smoothstep(0.84,1.0,info.z);
        float3 back = mix(paper.rgb,float3(1),0.17 + 0.05*dark);
        float3 base = front ? pixel.rgb : back * pixel.a;
        float3 lit = mix(base,tone < 0 ? float3(0) : float3(pixel.a),min(0.63,abs(tone)));
        // Side light picks up the steep creases on dark stock. Fade it
        // before the text lies flat so the live editor's pixels match.
        float slope = 1 - saturate(n.z);
        lit += dark * (0.055 + 0.12*slope*slope) * (1 - smoothstep(0.14,0.62,info.z)) * pixel.a;
        return float4(lit,pixel.a);
    }
    """
}

@MainActor
final class PaperReleaseRenderer {
    private let shared: CrumplePipeline
    private let source: MTLTexture
    private let depth: MTLTexture
    private let multisample: MTLTexture?
    private let shadow: MTLTexture
    private var info: SIMD4<Float>
    private let ballOffset: SIMD2<Float>
    private let tint: SIMD4<Float>
    var device: MTLDevice { shared.device }

    init?(image: CGImage, size: CGSize, ballOffset: CGPoint = .zero) {
        let width = image.width, height = image.height
        guard size.width > 0, size.height > 0, let shared = CrumplePipeline.shared,
              let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = cg.data else { return nil }
        self.shared = shared
        self.ballOffset = SIMD2(Float(ballOffset.x), Float(ballOffset.y))
        cg.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Average the bare margin so a single dark fibre cannot tint the
        // entire reverse of the sheet during a drop.
        let rgb = bytes.assumingMemoryBound(to: UInt8.self)
        var total = SIMD4<Float>.zero
        for point in 7...13 {
            let x = min(width - 1, Int(CGFloat(point) * CGFloat(width) / size.width))
            let offset = 4 * (width * (height / 2) + x)
            total += SIMD4(Float(rgb[offset]), Float(rgb[offset + 1]), Float(rgb[offset + 2]), 255)
        }
        tint = total / (7 * 255)
        info = SIMD4(Float(size.width), Float(size.height), 0, 0)
        let texture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        texture.usage = .shaderRead
        guard let source = shared.device.makeTexture(descriptor: texture) else { return nil }
        self.source = source
        source.replace(region: MTLRegionMake2D(0,0,width,height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
        texture.pixelFormat = .depth32Float
        texture.usage = .renderTarget
        texture.storageMode = shared.device.supportsFamily(.apple1) ? .memoryless : .private
        if shared.device.supportsTextureSampleCount(4) {
            texture.textureType = .type2DMultisample
            texture.sampleCount = 4
            texture.pixelFormat = .bgra8Unorm
            guard let color = shared.device.makeTexture(descriptor: texture) else { return nil }
            multisample = color
            texture.pixelFormat = .depth32Float
        } else {
            multisample = nil
        }
        let map = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 512, height: 512, mipmapped: false)
        map.usage = [.renderTarget, .shaderRead]
        map.storageMode = .private
        guard let depth = shared.device.makeTexture(descriptor: texture),
              let shadow = shared.device.makeTexture(descriptor: map) else { return nil }
        self.depth = depth
        self.shadow = shadow
    }

    fileprivate func firstFrame() -> CGImage? {
        let w = source.width, h = source.height
        let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        spec.usage = .renderTarget
        spec.storageMode = .private
        let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let target = device.makeTexture(descriptor: spec), let command = frame(0, target: target),
              let buffer = device.makeBuffer(length: w*h*4, options: .storageModeShared),
              let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let blit = command.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(),
                  sourceSize: .init(width: w, height: h, depth: 1), to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: w*4, destinationBytesPerImage: w*h*4)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        cg.data?.copyMemory(from: buffer.contents(), byteCount: w*h*4)
        return cg.makeImage()
    }

    func frame(_ progress: Float, target: MTLTexture) -> MTLCommandBuffer? {
        guard target.width == source.width, target.height == source.height,
              let command = shared.queue.makeCommandBuffer() else { return nil }
        info.z = min(1,max(0,progress))
        let step = info.z * Float(PaperMesh.intervals)
        let first = min(Int(step),PaperMesh.intervals-1)
        info.w = step - Float(first)
        let light = MTLRenderPassDescriptor()
        light.depthAttachment.texture = shadow
        light.depthAttachment.loadAction = .clear
        light.depthAttachment.clearDepth = 1
        light.depthAttachment.storeAction = .store
        guard let pass1 = command.makeRenderCommandEncoder(descriptor: light) else { return nil }
        pass1.setRenderPipelineState(shared.shadowPipeline)
        draw(pass1, first: first)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = multisample ?? target
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
        pass.colorAttachments[0].loadAction = .clear
        if multisample != nil {
            pass.colorAttachments[0].storeAction = .multisampleResolve
            pass.colorAttachments[0].resolveTexture = target
        } else {
            pass.colorAttachments[0].storeAction = .store
        }
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(shared.pipeline)
        encoder.setVertexBuffer(shared.coordinates, offset: 0, index: 3)
        var offset = translation(first: first)
        encoder.setVertexBytes(&offset, length: MemoryLayout<SIMD2<Float>>.stride, index: 4)
        encoder.setFragmentBytes(&info, length: 16, index: 1)
        var paper = tint
        encoder.setFragmentBytes(&paper, length: 16, index: 2)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentTexture(shadow, index: 1)
        draw(encoder, first: first)
        return command
    }

    // The first pose can hug a corner. Bound the travel by the actual size
    // of each mesh pose, so it never gets cut off as the paper unfurls.
    private static let extents: [SIMD2<Float>] = {
        let mesh = PaperMesh.shared
        let stride = mesh.material.count
        return (0...PaperMesh.intervals).map { step in
            var extent = SIMD2<Float>.zero
            for v in mesh.poses[(step * stride)..<((step + 1) * stride)] {
                extent = simd_max(extent, simd_abs(SIMD2(v.position.x, v.position.y)))
            }
            return extent
        }
    }()

    private func translation(first: Int) -> SIMD2<Float> {
        guard ballOffset != .zero, info.z < 0.72 else { return .zero }
        let extent = simd_mix(Self.extents[first], Self.extents[first + 1], SIMD2(repeating: info.w))
        let size = SIMD2(info.x, info.y)
        let scale = simd_mix(SIMD2<Float>(repeating: 1), size / PaperMesh.size,
                             SIMD2(repeating: simd_smoothstep(0, 0.57, info.z)))
        let room = simd_max(size * 0.5 - extent * scale, .zero)
        return simd_clamp(ballOffset * (1 - simd_smoothstep(0, 0.72, info.z)), -room, room)
    }

    private func draw(_ encoder: MTLRenderCommandEncoder, first: Int) {
        encoder.setDepthStencilState(shared.depth)
        encoder.setFrontFacing(.clockwise)
        encoder.setVertexBuffer(shared.poses, offset: first * shared.stride, index: 0)
        encoder.setVertexBytes(&info, length: 16, index: 1)
        encoder.setVertexBuffer(shared.poses, offset: (first+1) * shared.stride, index: 2)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: shared.count,
                                      indexType: .uint16, indexBuffer: shared.indices, indexBufferOffset: 0)
        encoder.endEncoding()
    }
}
