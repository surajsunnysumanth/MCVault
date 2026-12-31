import CoreVideo
import Foundation
import Metal
import MetalPerformanceShaders
import simd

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
///
/// A grade's local stage (`LocalTone`: Highlights, Shadows, Clarity) adds two steps in the same command
/// buffer ahead of the draw: a compute pass that averages log2 luminance over blocks of the full-resolution
/// source (so preview and export see the same neighbourhoods), and a Gaussian blur of that small image. The
/// fragment shader then reads the blurred base at each pixel and applies the gain before the cube.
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

    /// A frame on its way. `wait()` blocks until it is drawn; a film is drawn there and then.
    public struct Pending {
        fileprivate let finish: () throws -> CVPixelBuffer
        public func wait() throws -> CVPixelBuffer { try finish() }
    }

    /// Which plug-in process draws the film.
    public var filmEngine = FilmEngine.preview
    /// False (the preview): a film that cannot be drawn leaves the picture without it. True: it is an error.
    public var filmIsRequired = false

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
    /// The look's table. Swapped by `setLook` under `paramsLock`, read once per `render`.
    private var lut: MTLBuffer
    private let cache: CVMetalTextureCache
    private let pool: CVPixelBufferPool
    private var params: Params
    private let paramsLock = NSLock()

    /// The local stage, swapped with the look. Nil runs the cube alone.
    private var local: LocalTone?
    /// The film, with a table and local stage of its own, swapped with the look.
    private var film: FilmState?
    private struct FilmState { let film: Film, table: MTLBuffer, size: UInt32, local: MTLBuffer, localOn: Bool, params: LocalParams }
    private var localParams: LocalParams
    private var localTable: MTLBuffer
    private let dummyBase: MTLTexture
    /// Built on the first frame that needs them.
    private var baseRaw: MTLTexture?
    private var baseBlur: MTLTexture?
    private var blur: MPSImageGaussianBlur?
    private let baseGeometry: BaseParams
    /// What the planes hold: the engine's Y'CbCr Apple Log (nil), or a DirectLog movie's G, B, R in this log.
    public let input: DirectLogCST.Profile?
    private var inputParams: InputParams

    /// Matches `InputP`.
    private struct InputParams {
        var toBT: simd_float3x3, fromBT: simd_float3x3
        var planar: UInt32, kind: UInt32
        var cut: Float, a: Float, b: Float, c: Float, d: Float, e: Float, f: Float, toe: Float

        init(_ input: DirectLogCST.Profile?) {
            func f32(_ m: simd_double3x3) -> simd_float3x3 {
                simd_float3x3(SIMD3<Float>(m.columns.0), SIMD3<Float>(m.columns.1), SIMD3<Float>(m.columns.2))
            }
            let m = input?.matrixToBT2020 ?? matrix_identity_double3x3
            toBT = f32(m)
            fromBT = f32(m.inverse)
            planar = input == nil ? 0 : 1
            let k = input?.curve.shaderConstants
            kind = k == nil ? 0 : 1
            cut = Float(k?.cut ?? 0); a = Float(k?.a ?? 0); b = Float(k?.b ?? 0); c = Float(k?.c ?? 1)
            d = Float(k?.d ?? 0); e = Float(k?.e ?? 1); f = Float(k?.f ?? 0)
            toe = Float(k?.toe ?? 0)
        }
    }

    /// Matches `LocalP` in the shader: a float3x3 (three padded columns) then twelve 32-bit words.
    private struct LocalParams {
        var toCamera: simd_float3x3
        var neutralise: Float, clarity: Float, low: Float, high: Float
        var baseScaleX: Float, baseScaleY: Float, edge: Float, clarityGain: Float
        var count: UInt32, enabled: UInt32, byColour: UInt32 = 0, pad1: UInt32 = 0
    }

    /// Matches `BaseP`: the base image is `width`×`height` blocks of `block` source pixels, read every `step`.
    private struct BaseParams {
        var srcW: UInt32, srcH: UInt32, block: UInt32, step: UInt32, width: UInt32, height: UInt32
    }

    /// The base image's long side, in blocks, and the blur over it, in blocks (≈ 2% of the frame).
    static let baseLongSide = 256
    static let baseSigma: Float = 5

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
    public func setLook(table: CubeFile, analytic: Bool, local: LocalTone? = nil, film: FilmPass? = nil) throws {
        let buffer = try Self.buffer(for: table, device: device)
        let stage = try localState(local), film = try filmState(film)
        paramsLock.lock()
        lut = buffer
        params.lutSize = UInt32(table.size)
        self.analytic = analytic && input == nil
        params.recovery = analytic ? Float(requestedRecovery) : 0
        (self.local, localParams, localTable) = stage
        self.film = film
        paramsLock.unlock()
    }

    private func filmState(_ new: FilmPass?) throws -> FilmState? {
        guard let new else { return nil }
        let (l, p, b) = try localState(new.local)
        return FilmState(film: new.film, table: try Self.buffer(for: new.table, device: device), size: UInt32(new.table.size),
                         local: b, localOn: l != nil, params: p)
    }

    private func localState(_ new: LocalTone?) throws -> (LocalTone?, LocalParams, MTLBuffer) {
        let l = (new?.isIdentity ?? true) ? nil : new
        var p = LocalParams(toCamera: matrix_identity_float3x3, neutralise: 0, clarity: 0, low: LocalTone.low,
                            high: LocalTone.high,
                            baseScaleX: 1 / Float(Int(baseGeometry.block) * Int(baseGeometry.width)),
                            baseScaleY: 1 / Float(Int(baseGeometry.block) * Int(baseGeometry.height)),
                            edge: LocalTone.edgeStops, clarityGain: LocalTone.clarityGain, count: 2, enabled: 0)
        guard let l else {
            guard let b = device.makeBuffer(length: 16, options: .storageModeShared) else { throw Err.alloc("local table") }
            return (nil, p, b)
        }
        p.toCamera = l.toCamera
        p.neutralise = l.neutralise
        p.byColour = l.byColour ? 1 : 0
        p.clarity = l.clarity
        p.low = l.low
        p.high = l.high
        p.count = UInt32(l.table.count)
        p.enabled = 1
        guard let b = device.makeBuffer(bytes: l.table, length: l.table.count * MemoryLayout<SIMD2<Float>>.stride,
                                        options: .storageModeShared) else { throw Err.alloc("local table") }
        return (l, p, b)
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
                table: CubeFile, analytic: Bool, recovery: Double = 0, output: Output = .display8,
                local: LocalTone? = nil, input: DirectLogCST.Profile? = nil, film: FilmPass? = nil) throws {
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
        self.analytic = analytic && input == nil
        self.output = output
        self.input = input
        inputParams = InputParams(input)
        _ = try Self.pipeline(for: device, output: output)   // a shader that will not compile fails here, not mid-clip
        lut = try Self.buffer(for: table, device: device)

        let block = max(1, (max(sourceWidth, sourceHeight) + Self.baseLongSide - 1) / Self.baseLongSide)
        baseGeometry = BaseParams(srcW: UInt32(sourceWidth), srcH: UInt32(sourceHeight), block: UInt32(block),
                                  step: UInt32(max(1, block / 8)),
                                  width: UInt32((sourceWidth + block - 1) / block),
                                  height: UInt32((sourceHeight + block - 1) / block))
        let one = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 1, height: 1, mipmapped: false)
        one.usage = .shaderRead
        guard let dummy = device.makeTexture(descriptor: one) else { throw Err.alloc("base texture") }
        dummyBase = dummy
        localParams = LocalParams(toCamera: matrix_identity_float3x3, neutralise: 0, clarity: 0, low: 0, high: 1,
                                  baseScaleX: 1, baseScaleY: 1, edge: 1, clarityGain: 0, count: 2, enabled: 0)
        guard let empty = device.makeBuffer(length: 16, options: .storageModeShared) else { throw Err.alloc("local table") }
        localTable = empty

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
        (self.local, localParams, localTable) = try localState(local)
        self.film = try filmState(film)
    }

    /// The base image and its blur, made once per renderer.
    private func baseTextures() throws -> (MTLTexture, MTLTexture, MPSImageGaussianBlur) {
        if let baseRaw, let baseBlur, let blur { return (baseRaw, baseBlur, blur) }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: Int(baseGeometry.width),
                                                         height: Int(baseGeometry.height), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        guard let a = device.makeTexture(descriptor: d), let b = device.makeTexture(descriptor: d)
        else { throw Err.alloc("base textures") }
        let g = MPSImageGaussianBlur(device: device, sigma: Self.baseSigma)
        g.edgeMode = .clamp
        baseRaw = a; baseBlur = b; blur = g
        return (a, b, g)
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

    /// What a frame is drawn with. Read together, so a look swap never pairs one look's size with another's table.
    private struct Drawing { var params: Params, table: MTLBuffer, local: LocalParams, localTable: MTLBuffer, localOn: Bool }

    /// Draw one frame from `slot`, which must not be refilled until `wait()` returns. `frame` is its number in the
    /// clip: a film's grain is the same whenever that frame is shown.
    public func render(_ slot: Slot, frame: Int = 0) throws -> Pending {
        if !slot.aliased {
            let planeBytes = sourceWidth * sourceHeight * 2
            for (i, tex) in slot.planes.enumerated() {
                tex.replace(region: MTLRegionMake2D(0, 0, sourceWidth, sourceHeight), mipmapLevel: 0,
                            withBytes: slot.bytes.advanced(by: i * planeBytes), bytesPerRow: sourceWidth * 2)
            }
        }
        paramsLock.lock()
        let plain = Drawing(params: params, table: lut, local: localParams, localTable: localTable, localOn: local != nil && params.recovery == 0)
        let film = self.film
        paramsLock.unlock()
        guard let film else { return Pending(finish: try draw(slot, plain)) }
        return Pending { [self] in
            do { return try drawFilm(slot, film, plain.params, frame: frame) } catch {
                if filmIsRequired { throw error }
                return try draw(slot, plain)()
            }
        }
    }

    /// A texture view and the cache it came from. Letting go of a view after its cache is gone crashes, and a finished frame can
    /// wait to be shown on another queue while the renderer that made it is let go. Here the view always goes first.
    private final class View {
        private var texture: CVMetalTexture?
        private let cache: CVMetalTextureCache
        init(_ texture: CVMetalTexture, of cache: CVMetalTextureCache) { self.texture = texture; self.cache = cache }
        deinit { texture = nil }
    }
    private typealias Target = (buffer: CVPixelBuffer, view: View, pass: MTLRenderPassDescriptor)

    private func makeTarget() throws -> Target {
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
        return (pb, View(cvTex, of: cache), pass)
    }

    /// The blurred base image a local stage reads, when there is one to run.
    private func encodeBase(_ slot: Slot, _ d: Drawing, in cb: MTLCommandBuffer) throws -> MTLTexture {
        guard d.localOn else { return dummyBase }
        let (raw, blurred, gauss) = try baseTextures()
        guard let ce = cb.makeComputeCommandEncoder() else { throw Err.alloc("compute encoder") }
        ce.setComputePipelineState(try Self.computePipeline("mcv_base", for: device))
        ce.setTextures(slot.planes, range: 0 ..< 3)
        ce.setTexture(raw, index: 3)
        var g = baseGeometry
        ce.setBytes(&g, length: MemoryLayout<BaseParams>.stride, index: 0)
        ce.setBytes(&inputParams, length: MemoryLayout<InputParams>.stride, index: 1)
        let tg = MTLSize(width: 16, height: 16, depth: 1)
        ce.dispatchThreadgroups(MTLSize(width: (Int(g.width) + 15) / 16, height: (Int(g.height) + 15) / 16, depth: 1),
                                threadsPerThreadgroup: tg)
        ce.endEncoding()
        gauss.encode(commandBuffer: cb, sourceTexture: raw, destinationTexture: blurred)
        return blurred
    }

    private static func done(_ cb: MTLCommandBuffer) throws {
        cb.waitUntilCompleted()
        if cb.status != .completed { throw Err.gpu(cb.error.map { "\($0)" } ?? "status \(cb.status.rawValue)") }
    }

    /// Commits the frame, and returns the wait for it.
    private func draw(_ slot: Slot, _ d: Drawing) throws -> () throws -> CVPixelBuffer {
        let target = try makeTarget()
        guard let cb = queue.makeCommandBuffer() else { throw Err.alloc("command buffer") }
        var p = d.params, lp = d.local
        if !d.localOn { lp.enabled = 0 }
        let base = try encodeBase(slot, d, in: cb)
        guard let enc = cb.makeRenderCommandEncoder(descriptor: target.pass) else { throw Err.alloc("command buffer") }
        enc.setRenderPipelineState(try Self.pipeline(for: device, output: output))
        enc.setFragmentTextures(slot.planes, range: 0 ..< 3)
        enc.setFragmentTexture(base, index: 3)
        enc.setFragmentBytes(&p, length: MemoryLayout<Params>.stride, index: 0)
        enc.setFragmentBuffer(d.table, offset: 0, index: 1)
        enc.setFragmentBytes(&lp, length: MemoryLayout<LocalParams>.stride, index: 2)
        enc.setFragmentBuffer(d.localTable, offset: 0, index: 3)
        enc.setFragmentBytes(&inputParams, length: MemoryLayout<InputParams>.stride, index: 4)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cb.commit()
        // The Metal view of the pixel buffer has to outlive the GPU's work on it.
        return { try Self.done(cb); return withExtendedLifetime(target.view) { target.buffer } }
    }

    /// Graded light into shared memory, the plug-in's film over it, and its picture into the target.
    private func drawFilm(_ slot: Slot, _ f: FilmState, _ params: Params, frame: Int) throws -> CVPixelBuffer {
        var p = params, lp = f.params
        p.lutSize = f.size; p.recovery = 0
        let d = Drawing(params: p, table: f.table, local: lp, localTable: f.local, localOn: f.localOn)
        if !f.localOn { lp.enabled = 0 }
        return try filmEngine.frame(width: outWidth, height: outHeight, time: frame, film: f.film, fill: { shared in
            guard let cb = queue.makeCommandBuffer() else { throw Err.alloc("command buffer") }
            let base = try encodeBase(slot, d, in: cb)
            guard let ce = cb.makeComputeCommandEncoder() else { throw Err.alloc("compute encoder") }
            ce.setComputePipelineState(try Self.computePipeline("mcv_film_in", for: device))
            ce.setTextures(slot.planes, range: 0 ..< 3)
            ce.setTexture(base, index: 3)
            ce.setBytes(&p, length: MemoryLayout<Params>.stride, index: 0)
            ce.setBuffer(f.table, offset: 0, index: 1)
            ce.setBytes(&lp, length: MemoryLayout<LocalParams>.stride, index: 2)
            ce.setBuffer(f.local, offset: 0, index: 3)
            ce.setBytes(&inputParams, length: MemoryLayout<InputParams>.stride, index: 4)
            ce.setBuffer(shared, offset: 0, index: 5)
            ce.dispatchThreadgroups(MTLSize(width: (outWidth + 15) / 16, height: (outHeight + 15) / 16, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            ce.endEncoding()
            cb.commit()
            try Self.done(cb)
        }, take: { shared in
            let target = try makeTarget()
            guard let cb = queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: target.pass)
            else { throw Err.alloc("command buffer") }
            enc.setRenderPipelineState(try Self.pipeline(for: device, output: output, fragment: "mcv_film_out"))
            enc.setFragmentBytes(&p, length: MemoryLayout<Params>.stride, index: 0)
            enc.setFragmentBuffer(shared, offset: 0, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            cb.commit()
            try Self.done(cb)
            return withExtendedLifetime(target.view) { target.buffer }
        })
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
    private static var libraries: [UInt64: MTLLibrary] = [:]
    private static var computeCompiled: [String: MTLComputePipelineState] = [:]

    /// The shader library, compiled once per device. Callers hold `lock`.
    private static func library(for device: MTLDevice) throws -> MTLLibrary {
        if let l = libraries[device.registryID] { return l }
        do {
            let l = try device.makeLibrary(source: shaderSource, options: nil)
            libraries[device.registryID] = l
            return l
        } catch { throw Err.shader("\(error)") }
    }

    private static func computePipeline(_ name: String, for device: MTLDevice) throws -> MTLComputePipelineState {
        lock.lock(); defer { lock.unlock() }
        let key = "\(device.registryID)-\(name)"
        if let p = computeCompiled[key] { return p }
        guard let f = try library(for: device).makeFunction(name: name) else { throw Err.shader("missing \(name)") }
        do {
            let p = try device.makeComputePipelineState(function: f)
            computeCompiled[key] = p
            return p
        } catch { throw Err.shader("\(error)") }
    }

    private static func pixelFormat(_ output: Output) -> MTLPixelFormat {
        output == .half16 ? .rgba16Float : .bgra8Unorm
    }

    /// Compiled once per device and kept: source compile costs tens of ms, every loop restart would pay it.
    private static func pipeline(for device: MTLDevice, output: Output, fragment: String = "mcv_yuv_look") throws -> MTLRenderPipelineState {
        lock.lock(); defer { lock.unlock() }
        let key = "\(device.registryID)-\(output)-\(fragment)"
        if let p = compiled[key] { return p }
        let library = try Self.library(for: device)
        guard let vf = library.makeFunction(name: "mcv_fullscreen"),
              let ff = library.makeFunction(name: fragment) else { throw Err.shader("missing function") }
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

    struct LocalP {
        float3x3 toCam;
        float neutral, clarity, lo, hi;
        float baseSX, baseSY, edge, clarityGain;
        uint n, enabled, byColour, pad1;
    };

    struct BaseP {
        uint srcW, srcH, block, step, width, height;
    };

    struct InputP {
        float3x3 toBT, fromBT;
        uint planar, kind;
        float cut, a, b, c, d, e, f, toe;
    };

    constant float3 kLuma = float3(0.2627, 0.6780, 0.0593);
    constant float kLog2Floor = -14.0;

    // 12-bit codes -> R'G'B' as the decoder means it, with swscale's 255/256 output gain (see below).
    static float3 decodeRGB(float3 code) {
        float Y = (code.x - 256.0) / 3504.0;
        float Cb = (code.y - 2048.0) / 3584.0;
        float Cr = (code.z - 2048.0) / 3584.0;
        return float3(Y + 1.4746 * Cr,
                      Y - (0.0593 * 1.8814 / 0.6780) * Cb - (0.2627 * 1.4746 / 0.6780) * Cr,
                      Y + 1.8814 * Cb) * (255.0 / 256.0);
    }

    static float3 appleToLinear(float3 v) {
        const float r0 = -0.05641088, c = 47.28711236, beta = 0.00964052;
        const float gamma = 0.08550479, delta = 0.69336945;
        const float pT = c * (0.01 - r0) * (0.01 - r0);
        return select(sqrt(max(v, 0.0) / c) + r0, exp2((v - delta) / gamma) - beta, v >= pT);
    }

    static float3 linearToApple(float3 x) {
        const float r0 = -0.05641088, c = 47.28711236, beta = 0.00964052;
        const float gamma = 0.08550479, delta = 0.69336945;
        float3 low = select(float3(0.0), c * (x - r0) * (x - r0), x >= r0);
        return select(low, gamma * log2(max(x + beta, 1e-9)) + delta, x >= 0.01);
    }

    // A plane sample (0…1 of 16 bits) -> R'G'B' in the source's own log. Movie planes arrive G, B, R with
    // video white on code 65280 (`MovieDecode.whiteCode`).
    static float3 sourceRGB(float3 s, constant InputP& I) {
        return I.planar != 0 ? s.zxy * (65535.0 / 65280.0) : decodeRGB(s * 65535.0);
    }

    static float3 toScene(float3 v, constant InputP& I) {
        if (I.kind == 0) return appleToLinear(v);
        float knee = I.toe != 0 ? I.e * log10(I.toe - I.cut) + I.f : I.e * I.cut + I.f;
        float3 low = I.toe != 0 ? I.toe - exp10((v - I.f) / I.e) : (v - I.f) / I.e;
        return I.toBT * select(low, (exp10((v - I.d) / I.c) - I.b) / I.a, v >= knee);
    }

    static float3 fromScene(float3 lin, constant InputP& I) {
        if (I.kind == 0) return linearToApple(lin);
        float3 x = I.fromBT * lin;
        float3 low = I.toe != 0 ? I.e * log10(max(I.toe - x, 1e-9)) + I.f : I.e * x + I.f;
        return select(low, I.c * log10(max(I.a * x + I.b, 1e-9)) + I.d, x > I.cut);
    }

    // Log2 luminance averaged over one block of source pixels: the local stage's base, before the blur.
    kernel void mcv_base(texture2d<float, access::read> yT [[texture(0)]],
                         texture2d<float, access::read> cbT [[texture(1)]],
                         texture2d<float, access::read> crT [[texture(2)]],
                         texture2d<float, access::write> outT [[texture(3)]],
                         constant BaseP& B [[buffer(0)]],
                         constant InputP& I [[buffer(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= B.width || gid.y >= B.height) return;
        uint x0 = gid.x * B.block, y0 = gid.y * B.block;
        uint x1 = min(x0 + B.block, B.srcW), y1 = min(y0 + B.block, B.srcH);
        uint mid = B.step / 2;
        uint xs = x0 + min(mid, x1 - x0 - 1), ys = y0 + min(mid, y1 - y0 - 1);
        float acc = 0.0, n = 0.0;
        for (uint y = ys; y < y1; y += B.step) {
            for (uint x = xs; x < x1; x += B.step) {
                uint2 c = uint2(x, y);
                float3 s = float3(yT.read(c).r, cbT.read(c).r, crT.read(c).r);
                float3 lin = toScene(clamp(sourceRGB(s, I), 0.0, 1.0), I);
                acc += max(log2(max(dot(kLuma, lin), 1e-9)), kLog2Floor);
                n += 1.0;
            }
        }
        outT.write(float4(n > 0.0 ? acc / n : kLog2Floor), gid);
    }

    static float2 localAt(const device float2* t, constant LocalP& L, float l) {
        float pos = clamp((l - L.lo) / (L.hi - L.lo), 0.0, 1.0) * float(L.n - 1);
        uint i = min(uint(pos), L.n - 2);
        return mix(t[i], t[i + 1], pos - float(i));
    }

    // LocalTone.apply, on the cube's input: neutralise clipped areas, then the neighbourhood's gain.
    static float3 localTone(float3 v, constant LocalP& L, const device float2* t, float base,
                            constant InputP& I) {
        float3 lin = toScene(v, I);
        if (L.neutral > 0.0) {
            float w;
            if (L.byColour != 0) {
                float peak = max(lin.x, max(lin.y, lin.z));
                w = peak > 0.8 ? smoothstep(0.8, 1.2, peak) * smoothstep(0.02, 0.15, (min(lin.x, lin.z) - lin.y) / peak) : 0.0;
            } else {
                float3 cam = L.toCam * lin;
                w = smoothstep(0.8, 1.0, max(cam.x, max(cam.y, cam.z)));
            }
            w *= L.neutral;
            lin += (dot(kLuma, lin) - lin) * w;
        }
        float p = max(log2(max(dot(kLuma, lin), 1e-9)), kLog2Floor);
        float d = p - base;
        float e = L.edge;
        float at = mix(p, base, exp(-d * d / (2.0 * e * e)));
        float stops = localAt(t, L, at).x;
        if (L.clarity != 0.0) {
            float detail = clamp(d, -2.5, 2.5) * exp(-d * d / (8.0 * e * e));
            stops += L.clarity * L.clarityGain * detail * localAt(t, L, base).y;
        }
        return clamp(fromScene(lin * exp2(stops), I), 0.0, 1.0);
    }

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

    // One output pixel, `o` from the top left: resampled, decoded, through the local stage and the table.
    static float3 lookAt(float2 o,
                         texture2d<float, access::read> yT, texture2d<float, access::read> cbT,
                         texture2d<float, access::read> crT, texture2d<float> baseT,
                         constant Params& P, const device float4* lut, constant LocalP& L,
                         const device float2* ltab, constant InputP& I) {
        // This output pixel's footprint in the upright (rotated) source, in source pixels. Exact
        // integers at native size, so each output pixel reads exactly one source sample.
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
        if (I.planar != 0) rgb = sourceRGB(acc / max(wsum, 1e-6), I);
        float3 look;
        if (P.recovery > 0.0) {
            look = standardLook(max(rgb, 0.0), P.knee);    // unclipped: values past 1.0 reach the shoulder
        } else {
            float3 v = clamp(rgb, 0.0, 1.0);                                // rgb48 clips, then the cube
            if (L.enabled != 0) {
                constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
                float2 centre = float2(0.5 * (s0 + s1), 0.5 * (t0 + t1));
                v = localTone(v, L, ltab, baseT.sample(s, centre * float2(L.baseSX, L.baseSY), level(0)).r, I);
            }
            look = tetrahedral(lut, P.lutSize, v);
        }
        return look;
    }

    static float4 finished(float3 look, constant Params& P) {
        if (P.quantise8 == 0) return float4(clamp(look, 0.0, 1.0), 1.0);   // an export: the encoder quantises
        float3 v16 = floor(clamp(look, 0.0, 1.0) * 65535.0);  // lut3d writes rgb48 by truncation
        float3 v8 = min(floor((v16 + 128.0) / 256.0), 255.0); // ffmpeg rgb48 -> bgra
        return float4(v8 / 255.0, 1.0);
    }

    fragment float4 mcv_yuv_look(float4 pos [[position]],
                                 texture2d<float, access::read> yT [[texture(0)]],
                                 texture2d<float, access::read> cbT [[texture(1)]],
                                 texture2d<float, access::read> crT [[texture(2)]],
                                 texture2d<float> baseT [[texture(3)]],
                                 constant Params& P [[buffer(0)]],
                                 const device float4* lut [[buffer(1)]],
                                 constant LocalP& L [[buffer(2)]],
                                 const device float2* ltab [[buffer(3)]],
                                 constant InputP& I [[buffer(4)]]) {
        return finished(lookAt(floor(pos.xy), yT, cbT, crT, baseT, P, lut, L, ltab, I), P);
    }

    // Graded Apple Log for a film plug-in: the same pixel, into float RGBA with the bottom row first.
    kernel void mcv_film_in(texture2d<float, access::read> yT [[texture(0)]],
                            texture2d<float, access::read> cbT [[texture(1)]],
                            texture2d<float, access::read> crT [[texture(2)]],
                            texture2d<float> baseT [[texture(3)]],
                            constant Params& P [[buffer(0)]],
                            const device float4* lut [[buffer(1)]],
                            constant LocalP& L [[buffer(2)]],
                            const device float2* ltab [[buffer(3)]],
                            constant InputP& I [[buffer(4)]],
                            device float4* out [[buffer(5)]],
                            uint2 at [[thread_position_in_grid]]) {
        if (at.x >= P.outW || at.y >= P.outH) return;
        out[(P.outH - 1 - at.y) * P.outW + at.x] = float4(lookAt(float2(at), yT, cbT, crT, baseT, P, lut, L, ltab, I), 1.0);
    }

    // The film's picture back: Rec.709 for a 2.4 display, re-encoded for the Mac's 1.961 as looks are.
    fragment float4 mcv_film_out(float4 pos [[position]],
                                 constant Params& P [[buffer(0)]],
                                 const device float4* film [[buffer(1)]]) {
        uint2 at = uint2(pos.xy);
        return finished(pow(clamp(film[(P.outH - 1 - at.y) * P.outW + at.x].rgb, 0.0, 1.0), 2.4 / 1.961), P);
    }
    """
}
