import AppKit
import Metal
import QuartzCore
import SwiftUI

/// Side tabs bend the sheet into a narrow opening. The notch and remaining
/// handles reveal full-size content from the edge or the user's drop.
@MainActor
final class GenieRenderer {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var source: MTLTexture?
    private let pass = MTLRenderPassDescriptor()
    private var geometry = [SIMD4<Float>](repeating: .zero, count: 7)

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        do {
            let shader = try device.makeLibrary(source: Self.shader, options: nil)
            let spec = MTLRenderPipelineDescriptor()
            spec.vertexFunction = shader.makeFunction(name: "triangle")
            spec.fragmentFunction = shader.makeFunction(name: "gatherPaper")
            spec.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: spec)
        } catch {
            NSLog("Mino sidebar graphics unavailable: %@", error.localizedDescription)
            return nil
        }
    }

    func setSource(_ image: CGImage, sheet: CGRect, handle: CGRect, canvas: CGRect,
                   kind: DrawerPlacement.Kind, scale: CGFloat, dark: Bool,
                   islandInsets: EdgeInsets = EdgeInsets(), handleInsets: EdgeInsets = EdgeInsets()) -> Bool {
        guard let bitmap = Self.bitmap(width: image.width, height: image.height),
              let context = CGContext(data: bitmap.bitmapData, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: bitmap.bytesPerRow,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return setSource(bitmap, sheet: sheet, handle: handle, canvas: canvas, kind: kind, scale: scale, dark: dark,
                         islandInsets: islandInsets, handleInsets: handleInsets)
    }

    // Draw directly into premultiplied sRGB bytes in Metal's channel order.
    // AppKit's default bitmap uses the display profile and requires a second
    // full-sheet draw to convert it before submission.
    static func bitmap(width: Int, height: Int) -> NSBitmapImageRep? {
        guard width > 0, height > 0 else { return nil }
        return NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                bytesPerRow: 0, bitsPerPixel: 32)?.retagging(with: .sRGB)
    }

    func setSource(_ bitmap: NSBitmapImageRep, sheet: CGRect, handle: CGRect, canvas: CGRect,
                   kind: DrawerPlacement.Kind, scale: CGFloat, dark: Bool,
                   islandInsets: EdgeInsets, handleInsets: EdgeInsets) -> Bool {
        let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
        guard let data = bitmap.bitmapData else { return false }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return false }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: bitmap.bytesPerRow)
        source = texture
        func frame(_ rect: CGRect) -> SIMD4<Float> {
            .init(Float(rect.midX - canvas.minX), Float(canvas.maxY - rect.midY), Float(rect.width), Float(rect.height))
        }
        func rgb(_ color: NSColor) -> SIMD4<Float> {
            .init(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), 1)
        }
        let direction: Float = kind == .left ? 1 : kind == .right ? -1 : 0
        let island = kind == .island
        // Only hovered edge tabs extend beyond their resting 64 pt length.
        let edgeColor = max(handle.width, handle.height) > 64 ? Paper.malt.swatchColor : MinoColors(dark: false).panel
        let open = DrawerIsland(insets: islandInsets), closed = DrawerIsland(insets: handleInsets, collapsed: true)
        geometry[0] = frame(open.body(in: sheet))
        geometry[1] = frame(closed.body(in: handle))
        geometry[2] = .init(0, Float(scale), direction, island ? 1 : 0)
        geometry[3] = island ? .zero : rgb(MinoColors(dark: dark).panel)
        geometry[4] = rgb(kind == .floating ? NSColor(minoHex: 0x121212) : edgeColor)
        geometry[5] = frame(sheet)
        geometry[6] = .init(Float(closed.shoulder(in: handle)), Float(closed.bottomRadius(in: handle)),
                            Float(open.shoulder(in: sheet)), Float(open.bottomRadius(in: sheet)))
        return true
    }

    func clear() { source = nil }

    func encode(_ progress: CGFloat, into target: MTLTexture) -> MTLCommandBuffer? {
        guard let source, let command = queue.makeCommandBuffer() else { return nil }
        pass.colorAttachments[0].texture = target
        let encoder = command.makeRenderCommandEncoder(descriptor: pass)
        pass.colorAttachments[0].texture = nil // Do not keep a drawable out of the layer's pool.
        guard let enc = encoder else { return nil }
        geometry[2].x = Float(progress)
        enc.setRenderPipelineState(pipeline)
        geometry.withUnsafeBytes {
            enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0)
        }
        enc.setFragmentTexture(source, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        return command
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    vertex float4 triangle(uint id [[vertex_id]]) {
        const float2 v[] = {float2(-1,-1), float2(3,-1), float2(-1,3)};
        return float4(v[id], 0, 1);
    }

    float roundedDistance(float2 xy, float2 halfSize, float radius) {
        float2 d = abs(xy) - halfSize + radius;
        return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - radius;
    }

    float4 sideTab(float2 xy, float4 sheet, float4 tab, float t, float dir) {
        float spread = t * (1.8 - 0.8 * t);
        float width = mix(tab.z, sheet.z, spread);
        float x0 = mix(tab.x - 0.5 * tab.z * dir, sheet.x - 0.5 * sheet.z * dir, smoothstep(0.04, 0.93, t));
        float x = (xy.x - x0) * dir;
        float u = saturate(x / width);
        float bow = sin(t * M_PI_F);
        float column = smoothstep(0.01, 0.99, u);
        // Keep the neck narrow until the inner edge has almost fully unfurled.
        float phase = t + (0.84 * column - 0.46) * bow;
        float rise = smoothstep(0.035, 0.965, phase);
        float halfHeight = 0.5 * mix(tab.w, sheet.w, rise);
        float centerY = mix(tab.y, sheet.y, rise);
        float y = xy.y - centerY;
        float radius = min(width * 0.5, mix(tab.z * 0.5, 16.0, rise));
        float distance = roundedDistance(float2(x - width * 0.5, y), float2(width * 0.5, halfHeight), radius);
        // Stretch the material near the neck. Map back to unwarped texture
        // coordinates, so left and right drawers both keep text upright.
        float along = u + 0.118 * sin(u * M_PI_F) * bow;
        float2 uv = float2(dir < 0 ? 1.0 - along : along, 0.5 + y / (2.0 * halfHeight));
        float hinge = bow * (1.0 - column);
        return float4(uv, distance, 1.0 - 0.12 * hinge + 0.04 * bow * sin(column * M_PI_F));
    }

    float4 expandPill(float2 xy, float4 sheet, float4 tab, float t) {
        // Interpolating both edges keeps the side nearest a menu bar or Dock
        // attached while the opposite edge opens. Lead with the width.
        // Finish the reveal before the live panel fades in, so the last
        // row doesn't pop into view behind the moving lower edge.
        float u = saturate(t / 0.95);
        float open = u * (1.0 + u * (1.0 - u));
        float2 progress = float2(open * (1.65 - 0.65 * open), open);
        float2 center = mix(tab.xy, sheet.xy, progress);
        float2 size = mix(tab.zw, sheet.zw, progress);
        float radius = mix(0.5 * min(tab.z, tab.w), 16.0, open) + 8.0 * sin(open * M_PI_F);
        float distance = roundedDistance(xy - center, 0.5 * size, min(radius, 0.5 * min(size.x, size.y)));
        // Reveal the content at native scale. A top tab reveals the header
        // first, a bottom tab reveals the footer first, even near corners.
        float2 anchor = clamp((tab.xy - sheet.xy) / sheet.zw, -0.5, 0.5);
        float2 origin = center + anchor * (size - sheet.zw);
        float2 uv = 0.5 + (xy - origin) / sheet.zw;
        return float4(uv, distance, 1.0);
    }

    float4 expandNotch(float2 xy, float4 sheet, float4 tab, float t, float4 window, float4 radii) {
        // DrawerMotion already eases time. Lead slightly with the shoulders,
        // follow its height directly, and round off only the very last step.
        float u = saturate(t / 0.99);
        float spread = u * (2.0 - u);
        float settle = saturate((u - 0.94) / 0.06);
        float drop = u + 0.06 * settle * settle * (1.0 - settle);
        float width = mix(tab.z, sheet.z, spread);
        float height = mix(tab.w, sheet.w, drop);
        float center = mix(tab.x, sheet.x, spread);
        float top = sheet.y - 0.5 * sheet.w;

        // An inverted quarter-circle joins each side to the bezel. Keep
        // the two arcs tangent through the entire transition.
        float2 pair = mix(radii.xy, radii.zw, spread);
        float shoulder = min(pair.x, 0.5 * height);
        float radius = min(height - shoulder, pair.y);
        float side = abs(xy.x - center) - 0.5 * width;
        float y = xy.y - top;
        float distance;
        if (y < shoulder) {
            distance = side > shoulder ? length(float2(side - shoulder, y))
                                        : shoulder - length(float2(side, y) - shoulder);
        } else {
            float2 d = float2(side, y - height) + radius;
            distance = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - radius;
        }

        // The text stays on its final pixel grid under the moving black mask.
        // Fade ink near the advancing edge until it has cleared the last row.
        float2 uv = 0.5 + (xy - window.xy) / window.zw;
        float edge = mix(smoothstep(0.0, 22.0, -distance), 1.0, smoothstep(0.73, 0.91, t));
        return float4(uv, distance, edge * smoothstep(0.14, 0.52, t));
    }

    fragment float4 gatherPaper(float4 px [[position]], constant float4 *params [[buffer(0)]],
                                texture2d<float> paper [[texture(0)]]) {
        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
        float4 sheet = params[0], tab = params[1];
        float t = saturate(params[2].x), scale = params[2].y, dir = params[2].z;
        float2 xy = px.xy / scale;
        bool island = params[2].w != 0;
        float4 shape;
        if (island) shape = expandNotch(xy, sheet, tab, t, params[5], params[6]);
        else if (dir == 0) shape = expandPill(xy, sheet, tab, t);
        else shape = sideTab(xy, sheet, tab, t, dir);
        float distance = shape.z;
        if (island) {
            // This mask is in unwarped points, so one pixel of coverage
            // stays continuous even where a shoulder ends on the first row.
            float coverage = saturate(0.5 - distance * scale) * step(sheet.y - 0.5 * sheet.w, xy.y);
            // Only the live, independent tab owns the cat and tally.
            if (coverage == 0 || shape.w == 0 || xy.y < tab.y + 0.5 * tab.w)
                return float4(0,0,0,coverage);
            float3 color = paper.sample(s, shape.xy, level(0)).rgb * shape.w;
            return float4(color * coverage, coverage);
        }
        // Flatten translucent source edges against the stock, then apply the
        // animated silhouette exactly once.
        float4 texel = paper.sample(s, shape.xy);
        float3 color = (texel.rgb + params[3].rgb * (1.0 - texel.a)) * shape.w;
        float pixel = max(0.35 / scale, 0.6 * fwidth(distance));
        float coverage = 1.0 - smoothstep(-pixel, pixel, distance);
        if (dir == 0) {
            float3 base = mix(params[4].rgb, params[3].rgb, smoothstep(0.0, 0.44, t));
            color = mix(base, color, smoothstep(0.21, 0.68, t));
        } else {
            color = mix(params[4].rgb, color, smoothstep(0.0, 0.12, t));
        }
        // The live window owns its own shadow at the handoff.
        float shadow = 0.17 * t * (1.0 - smoothstep(0.90, 0.98, t)) * exp(-max(distance, 0.0) * 0.17);
        return float4(color * coverage, coverage + (1.0 - coverage) * shadow);
    }
    """
}

private final class GenieView: NSView {
    override func makeBackingLayer() -> CALayer { CAMetalLayer() }
}

@MainActor
final class DrawerGenie {
    private let panel: NSPanel
    private let surface: CAMetalLayer
    private let renderer: GenieRenderer
    private let inFlight = DispatchSemaphore(value: 2)
    private var scratch: NSBitmapImageRep?
    private var lastFrame: CGFloat?
    private var island = false
    private(set) var ready = false

    init?() {
        guard let renderer = GenieRenderer() else { return nil }
        self.renderer = renderer
        let view = GenieView()
        view.wantsLayer = true
        guard let surface = view.layer as? CAMetalLayer else { return nil }
        self.surface = surface
        surface.device = renderer.device
        surface.pixelFormat = .bgra8Unorm
        surface.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        surface.isOpaque = false
        surface.presentsWithTransaction = false
        surface.maximumDrawableCount = 3
        panel = DrawerOverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Mino · 侧栏过渡"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView = view
        view.setAccessibilityElement(false)
    }

    /// Capture only Mino's content, never other windows or the desktop. This
    /// texture lives in memory for one transition and its possible reversal.
    func prepare(host: NSView, sheet: CGRect, handle: CGRect, kind: DrawerPlacement.Kind, progress: CGFloat,
                 islandInsets: EdgeInsets = EdgeInsets(), handleInsets: EdgeInsets = EdgeInsets()) {
        let midpoint = CGPoint(x: sheet.midX, y: sheet.midY)
        guard !ready, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let display = NSScreen.screens.first(where: { $0.frame.contains(midpoint) }) ?? host.window?.screen
        else { return }
        island = kind == .island
        let canvas = island ? sheet.integral.intersection(display.frame)
                            : sheet.union(handle).insetBy(dx: -20, dy: -24).integral.intersection(display.visibleFrame)
        guard !canvas.isEmpty else { return }
        host.layoutSubtreeIfNeeded()
        let scale = display.backingScaleFactor
        let width = Int((host.bounds.width * scale).rounded()), height = Int((host.bounds.height * scale).rounded())
        if scratch?.pixelsWide != width || scratch?.pixelsHigh != height {
            scratch = GenieRenderer.bitmap(width: width, height: height)
        }
        guard let scratch else { return }
        scratch.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: scratch)
        let uploaded = renderer.setSource(scratch, sheet: sheet, handle: handle, canvas: canvas, kind: kind, scale: scale,
                                          dark: host.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua,
                                          islandInsets: islandInsets, handleInsets: handleInsets)
        // Retain the allocation, never the note contents.
        if let bytes = scratch.bitmapData { memset(bytes, 0, scratch.bytesPerRow * scratch.pixelsHigh) }
        guard uploaded else { return }
        let level = NSWindow.Level(rawValue: kind.sheetLevel.rawValue + 1)
        if panel.level != level { panel.level = level }
        if panel.frame != canvas { panel.setFrame(canvas, display: false) }
        if surface.contentsScale != scale { surface.contentsScale = scale }
        let size = CGSize(width: canvas.width * scale, height: canvas.height * scale)
        if surface.drawableSize != size { surface.drawableSize = size }
        // Attach the island layer to the display before the first animation
        // tick. A detached layer can discard the first few presentations.
        if island && !panel.isVisible {
            panel.alphaValue = 1.0 / 255
            panel.orderFrontRegardless()
        }
        ready = submit(progress)
        if !ready { clear() }
    }

    private func submit(_ progress: CGFloat) -> Bool {
        // Bound outstanding GPU work, but let CAMetalLayer manage the
        // drawables that are already waiting for the display.
        guard inFlight.wait(timeout: .now()) == .success else { return lastFrame != nil }
        guard let drawable = surface.nextDrawable(),
              let command = renderer.encode(progress, into: drawable.texture) else {
            inFlight.signal()
            return false
        }
        command.addCompletedHandler { [inFlight] _ in inFlight.signal() }
        command.present(drawable)
        command.commit()
        lastFrame = progress
        return true
    }

    func draw(_ progress: CGFloat) -> Bool {
        guard ready else { return false }
        // The island's final geometry and texture are stationary while the
        // opaque live panel takes over. No duplicate GPU frames are needed.
        let frame = island && progress >= 0.99 ? 1 : progress
        if lastFrame != frame && !submit(frame) {
            clear()
            return false
        }
        // A translucent first frame would show the menu bar through the notch.
        let alpha = island ? min(1, (1 - progress) / 0.01)
                           : min(1, progress / 0.08) * min(1, (1 - progress) / 0.045)
        if panel.alphaValue != alpha { panel.alphaValue = alpha }
        if !panel.isVisible { panel.orderFrontRegardless() }
        return true
    }

    func clear() {
        if panel.isVisible { panel.orderOut(nil) }
        renderer.clear()
        lastFrame = nil
        ready = false
    }
}
