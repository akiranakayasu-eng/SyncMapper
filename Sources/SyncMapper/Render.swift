import AppKit
import MetalKit
import AVFoundation
import CoreVideo
import simd

/// Metal: the Stage pass (surfaces -> one Stage texture) and the output pass (Stage -> a projector).
final class MapGPU {
    static let shared = MapGPU()!

    let device: MTLDevice
    let queue: MTLCommandQueue
    let stagePipeline: MTLRenderPipelineState
    let outPipeline: MTLRenderPipelineState
    let cache: CVMetalTextureCache
    let white: MTLTexture
    /// Index buffers for an nx × ny grid of a surface, made once per size.
    private var gridIndices: [Int: MTLBuffer] = [:]

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct SOut { float4 position [[position]]; float2 suv; };
    struct SU { float4 crop; float4 color; float opacity; float hasMask; float invert; float solid; float guide; float p1; float p2; float p3; };

    vertex SOut svert(uint vid [[vertex_id]], const device float4* v [[buffer(0)]]) {
        SOut o;
        float2 p = v[vid].xy;
        o.position = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
        o.suv = v[vid].zw;
        return o;
    }

    fragment float4 sfrag(SOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                          texture2d<float> mask [[texture(1)]], constant SU& u [[buffer(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 t = mix(u.crop.xy, u.crop.zw, in.suv);
        if (u.guide > 0.5) {
            // Outline of the surface, about 2 pixels wide, for lining up with the projector light.
            float2 w = max(fwidth(in.suv), float2(1e-6));
            float2 e = min(in.suv, 1.0 - in.suv) / w;
            if (min(e.x, e.y) < 2.0) return float4(0.95, 0.79, 0.30, 1.0);
        }
        float4 c = u.solid > 0.5 ? u.color : tex.sample(s, t);
        float a = clamp(u.opacity, 0.0, 1.0) * c.a;
        if (u.hasMask > 0.5) {
            float m = mask.sample(s, in.suv).r;
            a *= u.invert > 0.5 ? 1.0 - m : m;
        }
        return float4(c.rgb * a, a);
    }

    struct OOut { float4 position [[position]]; float2 st; };
    struct OU { float3x3 H; float4 blend; float gamma; float outline; float2 pad; };

    vertex OOut overt(uint vid [[vertex_id]]) {
        float2 p[4] = { float2(0, 0), float2(1, 0), float2(0, 1), float2(1, 1) };
        OOut o;
        o.st = p[vid];
        o.position = float4(p[vid].x * 2.0 - 1.0, 1.0 - p[vid].y * 2.0, 0.0, 1.0);
        return o;
    }

    fragment float4 ofrag(OOut in [[stage_in]], texture2d<float> stage [[texture(0)]], constant OU& u [[buffer(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float3 q = u.H * float3(in.st, 1.0);
        float2 p = q.xy / q.z;
        float2 st = in.st;
        float4 c = (p.x < 0.0 || p.x > 1.0 || p.y < 0.0 || p.y > 1.0) ? float4(0, 0, 0, 1) : stage.sample(s, p);
        float ig = 1.0 / max(u.gamma, 0.1);
        float f = 1.0;
        if (u.blend.x > 0.0) f *= pow(smoothstep(0.0, 1.0, clamp(st.x / u.blend.x, 0.0, 1.0)), ig);
        if (u.blend.y > 0.0) f *= pow(smoothstep(0.0, 1.0, clamp((1.0 - st.x) / u.blend.y, 0.0, 1.0)), ig);
        if (u.blend.z > 0.0) f *= pow(smoothstep(0.0, 1.0, clamp(st.y / u.blend.z, 0.0, 1.0)), ig);
        if (u.blend.w > 0.0) f *= pow(smoothstep(0.0, 1.0, clamp((1.0 - st.y) / u.blend.w, 0.0, 1.0)), ig);
        if (u.outline > 0.5) {
            // Frame of this projector's picture.
            float2 w = max(fwidth(st), float2(1e-6));
            float2 e = min(st, 1.0 - st) / w;
            if (min(e.x, e.y) < 3.0) return float4(0.95, 0.6, 0.2, 1.0);
        }
        return float4(c.rgb * f, 1.0);
    }
    """

    private init?() {
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else { return nil }
        device = dev
        queue = q
        do {
            let lib = try dev.makeLibrary(source: MapGPU.shader, options: nil)
            let sd = MTLRenderPipelineDescriptor()
            sd.vertexFunction = lib.makeFunction(name: "svert")
            sd.fragmentFunction = lib.makeFunction(name: "sfrag")
            let ca = sd.colorAttachments[0]!
            ca.pixelFormat = .bgra8Unorm
            ca.isBlendingEnabled = true
            ca.sourceRGBBlendFactor = .one
            ca.sourceAlphaBlendFactor = .one
            ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
            ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            stagePipeline = try dev.makeRenderPipelineState(descriptor: sd)
            let od = MTLRenderPipelineDescriptor()
            od.vertexFunction = lib.makeFunction(name: "overt")
            od.fragmentFunction = lib.makeFunction(name: "ofrag")
            od.colorAttachments[0].pixelFormat = .bgra8Unorm
            outPipeline = try dev.makeRenderPipelineState(descriptor: od)
        } catch {
            print("Metal setup failed: \(error)")
            return nil
        }
        var c: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, dev, nil, &c)
        guard let c else { return nil }
        cache = c
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        guard let w = dev.makeTexture(descriptor: td) else { return nil }
        var px: [UInt8] = [255, 255, 255, 255]
        w.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
        white = w
    }

    func gridIndex(_ nx: Int, _ ny: Int) -> MTLBuffer? {
        let key = nx * 10_000 + ny
        if let b = gridIndices[key] { return b }
        var idx: [UInt32] = []
        idx.reserveCapacity(nx * ny * 6)
        for j in 0..<ny {
            for i in 0..<nx {
                let a = UInt32(j * (nx + 1) + i), b = a + 1, cc = a + UInt32(nx + 1), d = cc + 1
                idx += [a, b, d, a, d, cc]
            }
        }
        let b = device.makeBuffer(bytes: idx, length: idx.count * 4)
        gridIndices[key] = b
        return b
    }

    /// Subdivisions along one side: about 32, and a multiple of the mesh count so every mesh point is a vertex.
    static func subdivisions(_ mesh: Int) -> Int { mesh * max(1, Int((32.0 / Double(max(1, mesh))).rounded(.up))) }
}

/// Shader uniforms (layouts match the Metal structs).
struct SurfaceUniforms {
    var crop: SIMD4<Float>
    var color: SIMD4<Float>
    var opacity: Float
    var hasMask: Float
    var invert: Float
    var solid: Float
    var guide: Float = 0
    var p1: Float = 0
    var p2: Float = 0
    var p3: Float = 0
}

struct OutputUniforms {
    var H: simd_float3x3
    var blend: SIMD4<Float>
    var gamma: Float
    var outline: Float
    var pad: SIMD2<Float> = .zero
}

/// A movie that loops by itself (stage 1: each movie on its own; SyncPlayer's shared loop comes in stage 2).
final class MoviePlayer {
    let player: AVPlayer
    let output: AVPlayerItemVideoOutput
    private var texRef: CVMetalTexture?
    /// The frame before, kept one more frame so the GPU is done with it before it is released.
    private var prevRef: CVMetalTexture?
    private(set) var texture: MTLTexture?
    private var endObserver: NSObjectProtocol?

    init(url: URL) {
        let item = AVPlayerItem(url: url)
        output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .none
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.player.seek(to: .zero)
        }
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        player.pause()
    }

    func update() {
        let t = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: t),
              let pb = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) else { return }
        var ref: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, MapGPU.shared.cache, pb, nil, .bgra8Unorm,
                                                  CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), 0, &ref)
        if let ref, let tex = CVMetalTextureGetTexture(ref) {
            prevRef = texRef
            texRef = ref
            texture = tex
        }
    }
}

/// Footage pictures on the GPU, made when first needed.
final class MediaBank {
    private var movies: [UUID: MoviePlayer] = [:]
    private var images: [UUID: MTLTexture] = [:]
    private var masks: [UUID: (key: Int, tex: MTLTexture)] = [:]
    private var failed: Set<String> = []
    private var sources: [UUID: String] = [:]
    /// The show file, to find footage moved along with it.
    var base: URL? {
        didSet {
            guard base?.deletingLastPathComponent() != oldValue?.deletingLastPathComponent() else { return }
            failed.removeAll(); images.removeAll(); movies.removeAll()
        }
    }
    private lazy var gridTex: MTLTexture? = MediaBank.makeGrid()
    var playing = true {
        didSet { movies.values.forEach { playing ? $0.player.play() : $0.player.pause() } }
    }

    /// Drop what the show no longer uses.
    func keep(_ show: MapShow) {
        // A footage whose file was replaced: load it again.
        for f in show.footage where sources[f.id] != nil && sources[f.id] != f.path {
            movies[f.id] = nil
            images[f.id] = nil
            failed.removeAll()
        }
        for f in show.footage { sources[f.id] = f.path }
        let ids = Set(show.footage.map { $0.id })
        for id in movies.keys where !ids.contains(id) { movies[id] = nil }
        for id in images.keys where !ids.contains(id) { images[id] = nil }
        let sids = Set(show.surfaces.map { $0.id })
        for id in masks.keys where !sids.contains(id) { masks[id] = nil }
    }

    func texture(_ f: Footage) -> MTLTexture? {
        switch f.kind {
        case .solid: return MapGPU.shared.white
        case .grid: return gridTex
        case .image:
            if let t = images[f.id] { return t }
            guard let p = f.resolvedPath(base: base), !failed.contains(p) else { return nil }
            let loader = MTKTextureLoader(device: MapGPU.shared.device)
            do {
                let t = try loader.newTexture(URL: URL(fileURLWithPath: p), options: [.origin: MTKTextureLoader.Origin.topLeft, .SRGB: false])
                images[f.id] = t
                return t
            } catch {
                print("image: cannot read \(p): \(error)")
                failed.insert(p)
                return nil
            }
        case .movie:
            if let m = movies[f.id] { m.update(); return m.texture }
            guard let p = f.resolvedPath(base: base) else { return nil }
            let m = MoviePlayer(url: URL(fileURLWithPath: p))
            movies[f.id] = m
            if playing { m.player.play() }
            return nil
        }
    }

    /// The surface's mask outlines drawn into a 2048x2048 picture (white = inside), made again when they change.
    func mask(_ s: Surface) -> MTLTexture? {
        let polys = s.masks.filter { $0.count >= 3 }
        guard !polys.isEmpty else { return nil }
        var hasher = Hasher()
        for p in polys { for q in p { hasher.combine(q.x); hasher.combine(q.y) }; hasher.combine(-1) }
        let key = hasher.finalize()
        if let m = masks[s.id], m.key == key { return m.tex }
        let W = 2048
        var data = [UInt8](repeating: 0, count: W * W)
        let ok: Bool = data.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: W, height: W, bitsPerComponent: 8, bytesPerRow: W,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.setFillColor(gray: 1, alpha: 1)
            for p in polys {
                // Row 0 of the data is the top (v = 0): CG's y points up, so y = (1 - v) * W.
                ctx.beginPath()
                ctx.move(to: CGPoint(x: p[0].x * Double(W), y: (1 - p[0].y) * Double(W)))
                for q in p.dropFirst() { ctx.addLine(to: CGPoint(x: q.x * Double(W), y: (1 - q.y) * Double(W))) }
                ctx.closePath()
                ctx.fillPath(using: .evenOdd)
            }
            return true
        }
        guard ok else { return nil }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: W, height: W, mipmapped: false)
        guard let tex = MapGPU.shared.device.makeTexture(descriptor: td) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, W, W), mipmapLevel: 0, withBytes: data, bytesPerRow: W)
        masks[s.id] = (key, tex)
        return tex
    }

    /// A test picture: grid every 1/16, centre cross, circle, corner numbers. 1920x1080.
    static func makeGrid() -> MTLTexture? {
        let W = 1920, H = 1080
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setStrokeColor(CGColor(gray: 0.85, alpha: 1))
        ctx.setLineWidth(2)
        for i in 0...16 {
            let x = Double(W) * Double(i) / 16
            ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: Double(H)))
            let y = Double(H) * Double(i) / 16
            ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: Double(W), y: y))
        }
        ctx.strokePath()
        ctx.setStrokeColor(CGColor(red: 0.95, green: 0.79, blue: 0.3, alpha: 1))
        ctx.setLineWidth(6)
        ctx.stroke(CGRect(x: 3, y: 3, width: W - 6, height: H - 6))
        ctx.strokeEllipse(in: CGRect(x: W / 2 - H / 3, y: H / 6, width: H * 2 / 3, height: H * 2 / 3))
        ctx.move(to: CGPoint(x: W / 2, y: 0)); ctx.addLine(to: CGPoint(x: W / 2, y: H))
        ctx.move(to: CGPoint(x: 0, y: H / 2)); ctx.addLine(to: CGPoint(x: W, y: H / 2))
        ctx.strokePath()
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 90), .foregroundColor: NSColor.white]
        // CG y is up: "1" top-left, "2" top-right, "3" bottom-right, "4" bottom-left (the corner order).
        ("1" as NSString).draw(at: CGPoint(x: 40, y: H - 140), withAttributes: attrs)
        ("2" as NSString).draw(at: CGPoint(x: W - 100, y: H - 140), withAttributes: attrs)
        ("3" as NSString).draw(at: CGPoint(x: W - 100, y: 30), withAttributes: attrs)
        ("4" as NSString).draw(at: CGPoint(x: 40, y: 30), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        guard let img = ctx.makeImage() else { return nil }
        return try? MTKTextureLoader(device: MapGPU.shared.device).newTexture(cgImage: img, options: [.origin: MTKTextureLoader.Origin.topLeft, .SRGB: false])
    }
}

/// Draws the Stage once per frame; editor and output views read the same texture.
final class StageRenderer {
    static let shared = StageRenderer()
    let media = MediaBank()
    private(set) var texture: MTLTexture?
    private var last: CFTimeInterval = 0
    /// Set by the app: the show to draw.
    var show: () -> MapShow = { MapShow.starter() }
    /// Outline every surface (Doc.guides).
    var guides = false
    /// Test grid on every surface (Doc.testGrid).
    var testGrid = false
    private let gridFootage = Footage(name: "Test Grid", kind: .grid)

    /// Surface geometry on the GPU, made again only when the surface's shape changes.
    private struct Geo: Equatable { var corners: [P2]; var mesh: [P2]; var cols: Int; var rows: Int }
    private var geometry: [UUID: (geo: Geo, buffer: MTLBuffer, nx: Int, ny: Int)] = [:]

    /// Draws the Stage if this frame has not drawn it yet. Returns the Stage texture.
    func frame() -> MTLTexture? {
        let now = CACurrentMediaTime()
        if now - last < 0.004, let texture { return texture }
        last = now
        render(show())
        return texture
    }

    private func vertices(_ surf: Surface) -> (MTLBuffer, Int, Int)? {
        let g = Geo(corners: surf.corners, mesh: surf.mesh, cols: surf.meshCols, rows: surf.meshRows)
        if let c = geometry[surf.id], c.geo == g { return (c.buffer, c.nx, c.ny) }
        let nx = MapGPU.subdivisions(surf.meshCols), ny = MapGPU.subdivisions(surf.meshRows)
        let H = surf.homography
        var verts: [SIMD4<Float>] = []
        verts.reserveCapacity((nx + 1) * (ny + 1))
        for j in 0...ny {
            for i in 0...nx {
                let u = Double(i) / Double(nx), v = Double(j) / Double(ny)
                let p = H.map(u, v) + surf.meshOffset(u, v)
                verts.append(SIMD4(Float(p.x), Float(p.y), Float(u), Float(v)))
            }
        }
        guard let vb = MapGPU.shared.device.makeBuffer(bytes: verts, length: verts.count * MemoryLayout<SIMD4<Float>>.stride) else { return nil }
        geometry[surf.id] = (g, vb, nx, ny)
        return (vb, nx, ny)
    }

    private func render(_ s: MapShow) {
        let gpu = MapGPU.shared
        let w = max(64, min(8192, s.stageW)), h = max(64, min(8192, s.stageH))
        if texture?.width != w || texture?.height != h {
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            td.usage = [.renderTarget, .shaderRead]
            td.storageMode = .private
            texture = gpu.device.makeTexture(descriptor: td)
        }
        let live = Set(s.surfaces.map { $0.id })
        for id in geometry.keys where !live.contains(id) { geometry[id] = nil }
        guard let texture, let cmd = gpu.queue.makeCommandBuffer() else { return }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = texture
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        enc.setRenderPipelineState(gpu.stagePipeline)
        for surf in s.surfaces.reversed() where surf.visible {
            let f = testGrid ? gridFootage : s.footage(surf.footageID)
            var tex: MTLTexture? = nil
            if let f { tex = media.texture(f) }
            let hasPicture = f != nil && (tex != nil || f?.kind == .solid)
            // Without a picture the surface is drawn only for its guide outline.
            if !hasPicture && !guides { continue }
            guard let geo = vertices(surf), let ib = gpu.gridIndex(geo.1, geo.2) else { continue }
            let vb = geo.0, nx = geo.1, ny = geo.2
            let c = f?.color ?? [1, 1, 1, 1]
            let maskTex = media.mask(surf)
            let cr = surf.crop.count == 4 ? surf.crop : [0, 0, 1, 1]
            var u = SurfaceUniforms(crop: SIMD4(Float(cr[0]), Float(cr[1]), Float(cr[2]), Float(cr[3])),
                                    color: SIMD4(Float(c[0]), Float(c[1]), Float(c[2]), Float(c.count > 3 ? c[3] : 1)),
                                    opacity: hasPicture ? Float(surf.opacity) : 0, hasMask: maskTex == nil ? 0 : 1,
                                    invert: surf.maskInvert ? 1 : 0, solid: (f?.kind == .solid || !hasPicture) ? 1 : 0,
                                    guide: guides ? 1 : 0)
            enc.setVertexBuffer(vb, offset: 0, index: 0)
            enc.setFragmentTexture(tex ?? gpu.white, index: 0)
            enc.setFragmentTexture(maskTex ?? gpu.white, index: 1)
            enc.setFragmentBytes(&u, length: MemoryLayout<SurfaceUniforms>.stride, index: 0)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: nx * ny * 6, indexType: .uint32,
                                      indexBuffer: ib, indexBufferOffset: 0)
        }
        enc.endEncoding()
        cmd.commit()
    }
}

/// Shows the Stage through a homography: a projector output, or (identity) the editor's preview.
final class StageView: NSObject, MTKViewDelegate {
    /// nil = the editor preview (whole Stage, fitted with the Stage's aspect).
    var screen: () -> Screen?
    var stageAspect: () -> Double

    init(view: MTKView, screen: @escaping () -> Screen?, stageAspect: @escaping () -> Double) {
        self.screen = screen
        self.stageAspect = stageAspect
        super.init()
        view.device = MapGPU.shared.device
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
        view.preferredFramesPerSecond = 60
        view.delegate = self
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let gpu = MapGPU.shared
        guard let stage = StageRenderer.shared.frame(),
              let rp = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cmd = gpu.queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        let sc = screen()
        var u = OutputUniforms(H: (sc?.homography ?? Homography([SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])).matrix,
                               blend: SIMD4((sc?.blend ?? [0, 0, 0, 0]).map { Float($0) }),
                               gamma: Float(sc?.gamma ?? 2.2),
                               outline: sc != nil && StageRenderer.shared.guides ? 1 : 0)
        if sc == nil {
            // Editor: fit the Stage in the view with its aspect.
            let r = StageView.fit(CGSize(width: view.drawableSize.width, height: view.drawableSize.height), aspect: stageAspect())
            enc.setViewport(MTLViewport(originX: r.minX, originY: r.minY, width: r.width, height: r.height, znear: 0, zfar: 1))
        }
        enc.setRenderPipelineState(gpu.outPipeline)
        enc.setFragmentTexture(stage, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<OutputUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    /// The largest rect of the given aspect centred in size (top-left origin).
    static func fit(_ size: CGSize, aspect: Double) -> CGRect {
        guard size.width > 0, size.height > 0, aspect > 0 else { return .zero }
        var w = size.width, h = size.height
        if w / h > aspect { w = h * aspect } else { h = w / aspect }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}
