import CoreVideo
import Foundation
import Metal

/// The GPU half of the preview: decoder YUV in, display-ready BGRA out, without ffmpeg's per-pixel work.
///
/// Input is the pipe's frame exactly as it arrives: three planes (Y, Cb, Cr), little-endian 16-bit words
/// with 12 meaningful low bits, BT.2020 NCL at video levels, Apple Log. The pipe is read straight into a
/// shared `MTLBuffer`, the planes are `r16Unorm` textures over that same memory, and one fragment shader
/// does what the ffmpeg chain does, in its order:
///
///     area resample (in YUV, like swscale) and rotation -> BT.2020 NCL video range -> R'G'B' with
///     swscale's 255/256 output gain, clamped -> the cube (tetrahedral, clamped to its domain, as lut3d) -> lut3d's 16-bit floor
///     -> ffmpeg's rgb48 -> bgra rounding, (v + 128) >> 8
///
/// The render target is a `CVPixelBuffer` from a pool, through `CVMetalTextureCache`, so the frame goes to
/// `FramePresenter` like any other and keeps its PTS pacing. The table is read from the same `.cube` file
/// ffmpeg loads, so the two paths cannot carry different transforms. That holds for user looks too: their
/// output re-encode is baked into a derived cube (`LookLibrary.preparedCube`) that both paths read; never
/// move it into the shader, or the paths drift apart.
///
/// Highlight recovery (`recovery` > 0) takes a second branch: the standard look evaluated analytically
/// (Apple Log -> linear -> Rec.709 primaries -> `HighlightRecovery` shoulder -> OETF -> 2.4 / 1.961), on
/// R'G'B' that is not clipped at 1.0, so the shoulder sees the linear values the CST would have clipped and
/// any Y above video white as well. At 0 the shader runs the cube branch exactly as before.
public final class MetalFrameRenderer {
    public enum Err: Error, CustomStringConvertible {
        case noDevice, shader(String), lut(String), alloc(String), gpu(String)

        public var description: String {
            switch self {
            case .noDevice: return "no Metal device"
            case .shader(let m): return "shader: \(m)"
            case .lut(let m): return "cube: \(m)"
            case .alloc(let m): return "allocation: \(m)"
            case .gpu(let m): return "GPU: \(m)"
            }
        }
    }

    /// One frame's worth of pipe bytes and the plane textures that view them.
    public final class Slot {
        public let buffer: MTLBuffer
        fileprivate let planes: [MTLTexture]
        /// False when the planes could not alias the buffer (row alignment); they are then filled by copy.
        fileprivate let aliased: Bool
        public var bytes: UnsafeMutableRawPointer { buffer.contents() }

        fileprivate init(buffer: MTLBuffer, planes: [MTLTexture], aliased: Bool) {
            self.buffer = buffer
            self.planes = planes
            self.aliased = aliased
        }
    }

    /// A committed frame. `wait()` blocks until the GPU has written it.
    public struct Pending {
        fileprivate let commandBuffer: MTLCommandBuffer
        public let pixelBuffer: CVPixelBuffer
        /// Holds the Metal view of the pixel buffer alive until the GPU is done with it.
        fileprivate let texture: CVMetalTexture

        public func wait() throws -> CVPixelBuffer {
            commandBuffer.waitUntilCompleted()
            withExtendedLifetime(texture) {}
            if commandBuffer.status != .completed {
                throw Err.gpu(commandBuffer.error.map { "\($0)" } ?? "status \(commandBuffer.status.rawValue)")
            }
            return pixelBuffer
        }
    }

    public let sourceWidth: Int
    public let sourceHeight: Int
    public let outWidth: Int
    public let outHeight: Int
    public let rotation: Int
    /// What the render target holds.
    public enum Output: Sendable {
        /// 8-bit BGRA quantised exactly as ffmpeg's chain does: the preview.
        case display8
        /// 16-bit half-float RGBA, unquantised: an export, for the encoder to take to 10 or 12 bits.
        case half16
    }
    public let output: Output
    public var frameBytes: Int { sourceWidth * sourceHeight * 6 }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    /// The look's table. Swapped by `setLook` under `paramsLock`, read once per `render`.
    private var lut: MTLBuffer
    private let cache: CVMetalTextureCache
    private let pool: CVPixelBufferPool
    private var params: Params
    private let paramsLock = NSLock()

    /// Matches `Params` in the shader: eleven 32-bit words.
    private struct Params {
        var srcW: UInt32, srcH: UInt32, outW: UInt32, outH: UInt32
        var rotation: UInt32, lutSize: UInt32
        var scaleX: Float, scaleY: Float
        var recovery: Float, knee: Float
        var quantise8: UInt32
    }

    /// Highlight recovery, 0...1; 0 is the cube exactly. Takes effect from the next `render`, so a playing
    /// preview follows the slider without restarting the decoder. Ignored with the LOG cube.
    public var recovery: Double {
        get { paramsLock.lock(); defer { paramsLock.unlock() }; return Double(params.recovery) }
        set {
            let r = min(1, max(0, newValue))
            paramsLock.lock()
            requestedRecovery = r
            params.recovery = analytic ? Float(r) : 0
            params.knee = Float(HighlightRecovery.knee(recovery: r))
            paramsLock.unlock()
        }
    }
    /// The analytic branch reproduces the standard look; any other cube (LOG, a user look) never leaves the
    /// table. Changes with `setLook`.
    private var analytic: Bool
    /// The last recovery asked for, so switching back to the standard look restores it.
    private var requestedRecovery = 0.0

    /// Replace the look between frames: the next `render` uses the new table, with no decoder restart.
    /// `analytic` is true only for the standard look's cube (it enables the highlight-recovery branch).
    public func setLook(table: CubeFile, analytic: Bool) throws {
        let buffer = try Self.buffer(for: table, device: device)
        paramsLock.lock()
        lut = buffer
        params.lutSize = UInt32(table.size)
        self.analytic = analytic
        params.recovery = analytic ? Float(requestedRecovery) : 0
        paramsLock.unlock()
    }

    /// `rotation` is clockwise degrees, as the catalogue stores it; `outWidth`/`outHeight` are the rotated,
    /// scaled size `LiveFrameSource` computed.
    public convenience init(sourceWidth: Int, sourceHeight: Int, outWidth: Int, outHeight: Int, rotation: Int,
                            lutURL: URL, recovery: Double = 0, standardLook: Bool = true) throws {
        try self.init(sourceWidth: sourceWidth, sourceHeight: sourceHeight, outWidth: outWidth,
                      outHeight: outHeight, rotation: rotation, table: try Self.loadCube(lutURL),
                      analytic: standardLook, recovery: recovery)
    }

    /// From a parsed table (normally `LookTableCache`'s, so a seek does not re-read the file).
    public init(sourceWidth: Int, sourceHeight: Int, outWidth: Int, outHeight: Int, rotation: Int,
                table: CubeFile, analytic: Bool, recovery: Double = 0, output: Output = .display8) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw Err.noDevice }
        guard let queue = device.makeCommandQueue() else { throw Err.alloc("command queue") }
        let rot = ((rotation % 360) + 360) % 360
        guard [0, 90, 180, 270].contains(rot) else { throw Err.alloc("rotation \(rotation)") }
        self.device = device
        self.queue = queue
        self.sourceWidth = sourceWidth
        self.sourceHeight = sourceHeight
        self.outWidth = outWidth
        self.outHeight = outHeight
        self.rotation = rot
        self.analytic = analytic
        self.output = output
        pipeline = try Self.pipeline(for: device, output: output)
        lut = try Self.buffer(for: table, device: device)

        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else { throw Err.alloc("texture cache") }
        self.cache = cache

        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: output == .half16 ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: outWidth,
            kCVPixelBufferHeightKey: outHeight,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool) == kCVReturnSuccess,
              let pool else { throw Err.alloc("pixel buffer pool") }
        self.pool = pool

        // Upright (rotated) source size over output size: source pixels per output pixel on each axis.
        let swap = rot == 90 || rot == 270
        let uprightW = swap ? sourceHeight : sourceWidth
        let uprightH = swap ? sourceWidth : sourceHeight
        params = Params(srcW: UInt32(sourceWidth), srcH: UInt32(sourceHeight),
                        outW: UInt32(outWidth), outH: UInt32(outHeight),
                        rotation: UInt32(rot), lutSize: UInt32(table.size),
                        scaleX: Float(uprightW) / Float(outWidth), scaleY: Float(uprightH) / Float(outHeight),
                        recovery: 0, knee: 1, quantise8: output == .display8 ? 1 : 0)
        self.recovery = recovery
    }

    /// A buffer the pipe can be read into, with its three plane textures. Allocate a few and rotate.
    public func makeSlot() throws -> Slot {
        let planeBytes = sourceWidth * sourceHeight * 2
        guard let buffer = device.makeBuffer(length: planeBytes * 3, options: .storageModeShared)
        else { throw Err.alloc("frame buffer (\(planeBytes * 3) bytes)") }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Unorm, width: sourceWidth,
                                                            height: sourceHeight, mipmapped: false)
        desc.usage = .shaderRead
        desc.storageMode = .shared
        // Zero-copy when the rows and plane offsets meet the linear-texture alignment (4000-wide rows of
        // 8000 bytes do); otherwise the planes are separate textures filled by a copy each frame.
        let align = device.minimumLinearTextureAlignment(for: .r16Unorm)
        let rowBytes = sourceWidth * 2
        if rowBytes % align == 0 && planeBytes % align == 0 {
            let planes = (0 ..< 3).compactMap {
                buffer.makeTexture(descriptor: desc, offset: $0 * planeBytes, bytesPerRow: rowBytes)
            }
            if planes.count == 3 { return Slot(buffer: buffer, planes: planes, aliased: true) }
        }
        let planes = (0 ..< 3).compactMap { _ in device.makeTexture(descriptor: desc) }
        guard planes.count == 3 else { throw Err.alloc("plane textures") }
        return Slot(buffer: buffer, planes: planes, aliased: false)
    }

    /// Encode and commit one frame from `slot`. The slot must not be refilled until `wait()` returns.
    public func render(_ slot: Slot) throws -> Pending {
        if !slot.aliased {
            let planeBytes = sourceWidth * sourceHeight * 2
            for (i, tex) in slot.planes.enumerated() {
                tex.replace(region: MTLRegionMake2D(0, 0, sourceWidth, sourceHeight), mipmapLevel: 0,
                            withBytes: slot.bytes.advanced(by: i * planeBytes), bytesPerRow: sourceWidth * 2)
            }
        }
        var pb: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb) == kCVReturnSuccess, let pb
        else { throw Err.alloc("pixel buffer") }
        var cvTex: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pb, nil, Self.pixelFormat(output),
                                                        outWidth, outHeight, 0, &cvTex) == kCVReturnSuccess,
              let cvTex, let target = CVMetalTextureGetTexture(cvTex)
        else { throw Err.alloc("render target") }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { throw Err.alloc("command buffer") }
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentTextures(slot.planes, range: 0 ..< 3)
        // Params and table are read together, so a look swap never pairs one look's size with another's table.
        paramsLock.lock(); var p = params; let table = lut; paramsLock.unlock()
        enc.setFragmentBytes(&p, length: MemoryLayout<Params>.stride, index: 0)
        enc.setFragmentBuffer(table, offset: 0, index: 1)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cb.commit()
        return Pending(commandBuffer: cb, pixelBuffer: pb, texture: cvTex)
    }

    // MARK: cube

    /// A `.cube` through the shared table cache: float4 entries in file order (red fastest), the layout the
    /// shader indexes.
    static func loadCube(_ url: URL) throws -> CubeFile {
        do { return try LookTableCache.table(for: url) }
        catch let p as CubeFile.Problem { throw Err.lut("\(url.lastPathComponent): \(p.description)") }
    }

    /// Kept for existing callers and tests; `CubeFile` does the parsing now.
    public static func parseCube(_ text: String) throws -> (size: Int, values: [Float]) {
        do {
            let cube = try CubeFile.parse(text)
            return (cube.size, cube.values)
        } catch let p as CubeFile.Problem {
            throw Err.lut(p.description)
        }
    }

    private static let bufferLock = NSLock()
    private static var buffers: [String: (table: CubeFile, buffer: MTLBuffer)] = [:]

    /// One shared, read-only GPU copy per table and device: the renderer is rebuilt on every seek and loop,
    /// and a 65³ table is 4.4 MB. The table comparison is exact, so a key collision can only cost a copy.
    private static func buffer(for table: CubeFile, device: MTLDevice) throws -> MTLBuffer {
        let key = "\(device.registryID)-\(table.size)-\(table.title ?? "")"
        bufferLock.lock(); defer { bufferLock.unlock() }
        if let hit = buffers[key], hit.table.values == table.values { return hit.buffer }
        guard let buffer = device.makeBuffer(bytes: table.values, length: table.values.count * 4,
                                             options: .storageModeShared)
        else { throw Err.alloc("cube buffer") }
        if buffers.count >= 6 { buffers.removeAll() }
        buffers[key] = (table, buffer)
        return buffer
    }

    // MARK: pipeline

    private static let lock = NSLock()
    private static var compiled: [String: MTLRenderPipelineState] = [:]

    private static func pixelFormat(_ output: Output) -> MTLPixelFormat {
        output == .half16 ? .rgba16Float : .bgra8Unorm
    }

    /// Compiled once per device and kept: source compile costs tens of ms, every loop restart would pay it.
    private static func pipeline(for device: MTLDevice, output: Output) throws -> MTLRenderPipelineState {
        lock.lock(); defer { lock.unlock() }
        let key = "\(device.registryID)-\(output)"
        if let p = compiled[key] { return p }
        let library: MTLLibrary
        do { library = try device.makeLibrary(source: shaderSource, options: nil) }
        catch { throw Err.shader("\(error)") }
        guard let vf = library.makeFunction(name: "mcv_fullscreen"),
              let ff = library.makeFunction(name: "mcv_yuv_look") else { throw Err.shader("missing function") }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vf
        desc.fragmentFunction = ff
        desc.colorAttachments[0].pixelFormat = pixelFormat(output)
        let p: MTLRenderPipelineState
        do { p = try device.makeRenderPipelineState(descriptor: desc) } catch { throw Err.shader("\(error)") }
        compiled[key] = p
        return p
    }

    /// Kept as source rather than a .metal resource: SwiftPM's command-line build does not compile Metal.
    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Params {
        uint srcW, srcH, outW, outH;
        uint rotation, lutSize;
        float scaleX, scaleY;
        float recovery, knee;
        uint quantise8;
    };

    vertex float4 mcv_fullscreen(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        return float4(p * 2.0 - 1.0, 0.0, 1.0);
    }

    static float3 cubeAt(const device float4* lut, uint n, uint r, uint g, uint b) {
        return lut[(b * n + g) * n + r].rgb;
    }

    // ffmpeg lut3d's interp_tetrahedral, input clamped to the domain.
    static float3 tetrahedral(const device float4* lut, uint n, float3 rgb) {
        float lmax = float(n - 1);
        float3 s = clamp(rgb * lmax, 0.0, lmax);
        uint3 p = uint3(s);
        uint3 q = min(p + 1, uint3(n - 1));
        float3 d = s - float3(p);
        float3 c000 = cubeAt(lut, n, p.x, p.y, p.z);
        float3 c111 = cubeAt(lut, n, q.x, q.y, q.z);
        if (d.x > d.y) {
            if (d.y > d.z) {
                float3 c100 = cubeAt(lut, n, q.x, p.y, p.z), c110 = cubeAt(lut, n, q.x, q.y, p.z);
                return (1 - d.x) * c000 + (d.x - d.y) * c100 + (d.y - d.z) * c110 + d.z * c111;
            } else if (d.x > d.z) {
                float3 c100 = cubeAt(lut, n, q.x, p.y, p.z), c101 = cubeAt(lut, n, q.x, p.y, q.z);
                return (1 - d.x) * c000 + (d.x - d.z) * c100 + (d.z - d.y) * c101 + d.y * c111;
            } else {
                float3 c001 = cubeAt(lut, n, p.x, p.y, q.z), c101 = cubeAt(lut, n, q.x, p.y, q.z);
                return (1 - d.z) * c000 + (d.z - d.x) * c001 + (d.x - d.y) * c101 + d.y * c111;
            }
        } else {
            if (d.z > d.y) {
                float3 c001 = cubeAt(lut, n, p.x, p.y, q.z), c011 = cubeAt(lut, n, p.x, q.y, q.z);
                return (1 - d.z) * c000 + (d.z - d.y) * c001 + (d.y - d.x) * c011 + d.x * c111;
            } else if (d.z > d.x) {
                float3 c010 = cubeAt(lut, n, p.x, q.y, p.z), c011 = cubeAt(lut, n, p.x, q.y, q.z);
                return (1 - d.y) * c000 + (d.y - d.z) * c010 + (d.z - d.x) * c011 + d.x * c111;
            } else {
                float3 c010 = cubeAt(lut, n, p.x, q.y, p.z), c110 = cubeAt(lut, n, q.x, q.y, p.z);
                return (1 - d.y) * c000 + (d.y - d.x) * c010 + (d.x - d.z) * c110 + d.z * c111;
            }
        }
    }

    // StandardLook.apply with HighlightRecovery's shoulder, on decoder R'G'B' that may exceed 1.0.
    static float3 standardLook(float3 v, float k) {
        const float r0 = -0.05641088, c = 47.28711236, beta = 0.00964052;
        const float gamma = 0.08550479, delta = 0.69336945;
        const float pT = c * (0.01 - r0) * (0.01 - r0);
        float3 lin = select(sqrt(v / c) + r0, exp2((v - delta) / gamma) - beta, v >= pT);
        float3 l = max(float3(dot(float3( 1.660491, -0.587641, -0.072850), lin),
                              dot(float3(-0.124550,  1.132900, -0.008349), lin),
                              dot(float3(-0.018151, -0.100579,  1.118730), lin)), 0.0);
        float3 t = (l - k) / (1.0 - k);
        l = select(l, k + (1.0 - k) * t / (1.0 + t), l > k);   // Reinhard above the knee
        l = min(l, 1.0);
        float3 e = select(4.5 * l, 1.099 * pow(l, 0.45) - 0.099, l > 0.018);
        return pow(e, 2.4 / 1.961);
    }

    fragment float4 mcv_yuv_look(float4 pos [[position]],
                                 texture2d<float, access::read> yT [[texture(0)]],
                                 texture2d<float, access::read> cbT [[texture(1)]],
                                 texture2d<float, access::read> crT [[texture(2)]],
                                 constant Params& P [[buffer(0)]],
                                 const device float4* lut [[buffer(1)]]) {
        // This output pixel's footprint in the upright (rotated) source, in source pixels. Exact
        // integers at native size, so each output pixel reads exactly one source sample.
        float2 o = floor(pos.xy);
        float ux0 = o.x * P.scaleX, ux1 = (o.x + 1) * P.scaleX;
        float uy0 = o.y * P.scaleY, uy1 = (o.y + 1) * P.scaleY;
        float W = float(P.srcW), H = float(P.srcH);
        float s0, s1, t0, t1;   // the same footprint in stored (unrotated) source coordinates
        switch (P.rotation) {   // clockwise, as ffmpeg transpose=1 (90) / transpose=2 (270)
            case 90:  s0 = uy0;     s1 = uy1;     t0 = H - ux1; t1 = H - ux0; break;
            case 180: s0 = W - ux1; s1 = W - ux0; t0 = H - uy1; t1 = H - uy0; break;
            case 270: s0 = W - uy1; s1 = W - uy0; t0 = ux0;     t1 = ux1;     break;
            default:  s0 = ux0;     s1 = ux1;     t0 = uy0;     t1 = uy1;     break;
        }
        // Area resample in YUV, as swscale's flags=area does ahead of its RGB conversion.
        int i0 = max(0, int(floor(s0))), i1 = min(int(P.srcW), int(ceil(s1)));
        int j0 = max(0, int(floor(t0))), j1 = min(int(P.srcH), int(ceil(t1)));
        float3 acc = 0.0;
        float wsum = 0.0;
        for (int j = j0; j < j1; j++) {
            float wy = min(t1, float(j + 1)) - max(t0, float(j));
            if (wy <= 0.0) continue;
            for (int i = i0; i < i1; i++) {
                float wx = min(s1, float(i + 1)) - max(s0, float(i));
                if (wx <= 0.0) continue;
                uint2 c = uint2(i, j);
                acc += (wx * wy) * float3(yT.read(c).r, cbT.read(c).r, crT.read(c).r);
                wsum += wx * wy;
            }
        }
        // r16Unorm reads code/65535; back to 12-bit codes, then BT.2020 NCL at video range.
        float3 code = acc / max(wsum, 1e-6) * 65535.0;
        float Y = (code.x - 256.0) / 3504.0;
        float Cb = (code.y - 2048.0) / 3584.0;
        float Cr = (code.z - 2048.0) / 3584.0;
        float3 rgb = float3(Y + 1.4746 * Cr,
                            Y - (0.0593 * 1.8814 / 0.6780) * Cb - (0.2627 * 1.4746 / 0.6780) * Cr,
                            Y + 1.8814 * Cb);
        // swscale's 16-bit RGB output carries its 8-bit scaling: video white lands on 255 << 8, not
        // 65535 (measured: luma gain 18.631 vs 18.703 per 12-bit code, chroma the same ratio). The cube
        // was graded through that, so it is part of the look; without it the GPU ran ~1 level bright.
        rgb *= 255.0 / 256.0;
        float3 look;
        if (P.recovery > 0.0) {
            look = standardLook(max(rgb, 0.0), P.knee);    // unclipped: values past 1.0 reach the shoulder
        } else {
            look = tetrahedral(lut, P.lutSize, clamp(rgb, 0.0, 1.0));   // rgb48 clips, then the cube
        }
        if (P.quantise8 == 0) return float4(clamp(look, 0.0, 1.0), 1.0);   // an export: the encoder quantises
        float3 v16 = floor(clamp(look, 0.0, 1.0) * 65535.0);  // lut3d writes rgb48 by truncation
        float3 v8 = min(floor((v16 + 128.0) / 256.0), 255.0); // ffmpeg rgb48 -> bgra
        return float4(v8 / 255.0, 1.0);
    }
    """
}
