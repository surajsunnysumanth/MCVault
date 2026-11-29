import AVFoundation
import CoreImage
import Foundation
import ImageIO

/// Bakes a proxy from the **raw DNG frames** rather than from the engine's Apple Log export.
///
/// Why this exists: a proxy has to carry the same development as the original it stands in for, or
/// toggling proxy/raw in Resolve jumps. Measured on `261127_085538` frame 100 — the engine's Log chain
/// developed to mean 65.5, a Rec.709 CST of that chain reached 81.9, and the raw itself (macOS's own
/// ImageIO decode, which agrees with Resolve) sat at 124.8. The difference is not a gamma offset but a
/// camera-raw tone curve: blacks at 36 against 26, highlights rolled at 235 against 185. No input
/// colour transform reproduces that, because the raw is *developed*, not merely colour-converted.
///
/// So this decodes the DNG through the same ImageIO path a raw processor uses and encodes the result
/// directly, which makes the proxy match the original by construction instead of by tuning.
public enum RawProxyBaker {
    public struct Result {
        public let frames: Int
        public let width: Int
        public let height: Int
        public let seconds: Double
    }

    public enum BakeError: LocalizedError {
        case noFrames(URL)
        case unreadable(URL)
        case writer(String)

        public var errorDescription: String? {
            switch self {
            case let .noFrames(mount): "no DNG frames in \(mount.path)"
            case let .unreadable(url): "cannot decode \(url.lastPathComponent)"
            case let .writer(reason): "asset writer: \(reason)"
            }
        }
    }

    /// Frames in mount order. The engine writes `…_000000.dng` onward, so a lexical sort is the shot order.
    public static func frames(in mount: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: mount, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return entries.filter { $0.pathExtension.lowercased() == "dng" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Which transfer curve the frames are encoded with.
    ///
    /// This is not cosmetic: encoded through Rec.709 the same developed image measures +6.4 luma against
    /// the raw, through sRGB −0.4 (p1 36/36, p50 119/119). Resolve reads the proxy's pixels through its own
    /// transfer assumption, so the curve the file is written with decides whether the toggle jumps.
    public enum Encoding: String {
        case srgb   // matches ImageIO's own development of the DNG
        case rec709
    }

    /// The codec a raw bake is written with.
    ///
    /// ProRes 422 at portrait 4K cost **704 MB for 195 frames**; the same frames at 422 LT are a fraction
    /// of that and still 10-bit 4:2:2, which is above what a proxy has to survive — it is graded and then
    /// relinked to the raw, never mastered. LT is the shipped default; 422 stays for anyone who wants the
    /// heavier file, Proxy for the smallest one.
    public enum Codec: String, CaseIterable, Sendable {
        case proRes422 = "422"
        case proRes422LT = "lt"
        case proRes422Proxy = "proxy"

        public var title: String {
            switch self {
            case .proRes422: "ProRes 422"
            case .proRes422LT: "ProRes 422 LT"
            case .proRes422Proxy: "ProRes 422 Proxy"
            }
        }

        var avCodec: AVVideoCodecType {
            switch self {
            case .proRes422: .proRes422
            case .proRes422LT: .proRes422LT
            case .proRes422Proxy: .proRes422Proxy
            }
        }
    }

    /// Decode `limit` frames (or all) and write a ProRes movie. Rotation is baked here because
    /// Resolve's Clip Attributes rotation does not reach a linked proxy.
    public static func encode(mount: URL,
                              to output: URL,
                              fps: Double,
                              rotation: Int = 0,
                              limit: Int? = nil,
                              encoding: Encoding = .srgb,
                              codec: Codec,
                              progress: ((Int, Int) -> Void)? = nil) throws -> Result
    {
        let all = frames(in: mount)
        guard !all.isEmpty else { throw BakeError.noFrames(mount) }
        let chosen = limit.map { Array(all.prefix($0)) } ?? all

        let started = Date()
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) as Any])

        // First frame decides the geometry, so the writer can be built before anything is appended.
        guard var first = decode(chosen[0], context: context) else { throw BakeError.unreadable(chosen[0]) }
        first = rotate(first, by: rotation)
        let extent = first.extent.integral
        let width = Int(extent.width), height = Int(extent.height)
        guard width > 0, height > 0 else { throw BakeError.unreadable(chosen[0]) }

        try? FileManager.default.removeItem(at: output)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        writer.shouldOptimizeForNetworkUse = false
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec.avCodec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ])
        guard writer.canAdd(input) else { throw BakeError.writer("cannot add video input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw BakeError.writer(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        let colourSpace = encoding == .srgb
            ? CGColorSpace(name: CGColorSpace.sRGB)
            : CGColorSpace(name: CGColorSpace.itur_709)
        let timescale: Int32 = 600
        let frameDuration = CMTime(value: CMTimeValue((Double(timescale) / fps).rounded()), timescale: timescale)

        var written = 0
        for (index, url) in chosen.enumerated() {
            // Resolve's own reader tolerates no stray backpressure: block until the writer accepts more.
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            guard var image = (index == 0 ? first : decode(url, context: context)) else {
                throw BakeError.unreadable(url)
            }
            if index > 0 { image = rotate(image, by: rotation) }
            guard let buffer = adaptor.pixelBufferPool.flatMap({ pool -> CVPixelBuffer? in
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
                return pb
            }) else { throw BakeError.writer("no pixel buffer") }
            context.render(image,
                           to: buffer,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           colorSpace: colourSpace)
            let time = CMTimeMultiply(frameDuration, multiplier: Int32(index))
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw BakeError.writer(writer.error?.localizedDescription ?? "append failed at frame \(index)")
            }
            written += 1
            if let progress, written % 20 == 0 { progress(written, chosen.count) }
        }

        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else {
            throw BakeError.writer(writer.error?.localizedDescription ?? "finish failed")
        }
        return Result(frames: written, width: width, height: height,
                      seconds: Date().timeIntervalSince(started))
    }

    private static func decode(_ url: URL, context: CIContext) -> CIImage? {
        guard let image = CIImage(contentsOf: url) else { return nil }
        // ImageIO hands back the raw developed into its own space; render converts to Rec.709 below.
        return image
    }

    /// Clockwise rotation, matching the app's own mapping (`90 → transpose=1`).
    private static func rotate(_ image: CIImage, by degrees: Int) -> CIImage {
        let angle: CGFloat
        switch ((degrees % 360) + 360) % 360 {
        case 90: angle = -.pi / 2
        case 180: angle = .pi
        case 270: angle = .pi / 2
        default: return image
        }
        let rotated = image.transformed(by: CGAffineTransform(rotationAngle: angle))
        // CI's origin is bottom-left; shift so the extent starts at zero rather than going negative.
        return rotated.transformed(by: CGAffineTransform(translationX: -rotated.extent.minX,
                                                         y: -rotated.extent.minY))
    }
}
