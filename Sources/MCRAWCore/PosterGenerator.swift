import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Renders a poster JPEG for a clip that has none.
///
/// Posters were previously made by a separate decoder binary that only exists in the research tree, so any
/// clip that arrived after that build — offloaded, imported, moved in — had a row but no picture. This uses
/// the same `LiveFrameSource` the player uses, at a preview width, in the Rec.709 picture it plays: the standard look
/// for raw, a log movie's own conversion.
public enum PosterGenerator {
    public struct Request: Sendable {
        public let clipId: Int64
        public let path: String
        public let width: Int
        public let height: Int
        public let fps: Double
        public let rotation: Int
        public let frameCount: Int
        /// Books and movies need different machinery: a container is decoded by the engine, a DirectLog movie
        /// by AVFoundation. The caller knows which from the catalogue row.
        public let kind: MediaKind
        /// A log movie's log: without it the poster is the flat recording.
        public let input: DirectLogCST.Profile?

        public init(clipId: Int64, path: String, width: Int, height: Int, fps: Double,
                    rotation: Int, frameCount: Int, kind: MediaKind,
                    input: DirectLogCST.Profile? = nil) {
            self.clipId = clipId
            self.path = path
            self.width = width
            self.height = height
            self.fps = fps
            self.rotation = rotation
            self.frameCount = frameCount
            self.kind = kind
            self.input = input
        }

        public init(clip: Clip, rotation: Int) {
            self.init(clipId: clip.id, path: clip.path, width: clip.width, height: clip.height, fps: clip.fps ?? 24,
                      rotation: rotation, frameCount: clip.numFrames, kind: clip.kind, input: clip.logProfile)
        }
    }

    public enum Outcome: Sendable {
        case written(URL)
        case failed(String)
    }

    /// Middle frame, because the first frame of a clip is often a hand in front of the lens or a dark
    /// exposure while the camera settles.
    static func posterFrame(_ r: Request) -> Int {
        r.frameCount > 2 ? min(r.frameCount - 1, r.frameCount / 2) : 0
    }

    /// `look`: the poster through this look (a graded poster's grade cube) instead of the plain Rec.709 picture.
    public static func render(_ r: Request, to url: URL, maxWidth: Int = 960, look: ResolvedLook? = nil) -> Outcome {
        guard FileManager.default.fileExists(atPath: r.path) else { return .failed("file missing") }
        let plain = look == nil
        let look = look ?? (r.kind == .movie ? r.input.flatMap(ResolvedLook.directLog) : .standard)
        let logMovie = r.kind == .movie && r.input != nil && look != nil
        if logMovie, plain {
            let made = renderFrames(r, to: url, maxWidth: maxWidth, look: look, logMovie: true)
            // A flat poster is better than none.
            if case .written = made { return made }
            return renderMovie(r, to: url, maxWidth: maxWidth)
        }
        if r.kind == .movie, !logMovie { return renderMovie(r, to: url, maxWidth: maxWidth) }
        if r.kind == .still { return renderStill(path: r.path, to: url, maxWidth: maxWidth) }
        let frame = posterFrame(r)
        if r.kind == .mlv {
            // MLV is read by the helper, not by LiveFrameSource: one frame to DNG, then ImageIO develops it.
            return MLV.renderPoster(path: r.path, frame: frame, to: url, maxWidth: maxWidth)
                ? .written(url) : .failed("mlvhelper could not render frame \(frame)")
        }
        return renderFrames(r, to: url, maxWidth: maxWidth, look: look, logMovie: logMovie)
    }

    private static func renderFrames(_ r: Request, to url: URL, maxWidth: Int, look: ResolvedLook?, logMovie: Bool) -> Outcome {
        let frame = posterFrame(r)
        let src = LiveFrameSource()
        // A grade's regional stage runs only on the GPU; everything else keeps the ffmpeg chain.
        src.filmEngine = .swatches
        src.filmIsRequired = true   // a poster is kept: never one that only looks finished
        src.renderer = look?.local == nil && look?.film == nil && !logMovie ? .ffmpeg : .metal
        let lock = NSLock()
        var captured: Data?
        var index = 0
        var done = false

        src.onFrame = { ptr, bytes in
            lock.lock()
            if captured == nil { captured = Data(bytes: ptr, count: bytes) }
            index += 1
            if captured != nil { done = true }
            lock.unlock()
        }
        src.onPixelBuffer = { pb in
            lock.lock()
            if captured == nil { captured = BGRA.read(pb) }
            done = true
            lock.unlock()
        }
        src.onEnd = { lock.lock(); done = true; lock.unlock() }
        src.onError = { _ in lock.lock(); done = true; lock.unlock() }

        do {
            // frameCount 0 = "as many as the decoder will give"; the seek discards everything before the
            // poster frame, so the first frame delivered is the one wanted.
            try src.start(path: r.path, width: r.width, height: r.height, fps: r.fps,
                          rotationDegrees: r.rotation, maxWidth: maxWidth, frameCount: 0,
                          look: look, startFrame: frame,
                          input: logMovie ? r.input : nil)
        } catch {
            return .failed("decode: \(error)")
        }

        let deadline = Date().addingTimeInterval(30)
        while !done && Date() < deadline { usleep(20_000) }
        src.stop()

        lock.lock()
        let pixels = captured
        let geometry = src.geometry
        lock.unlock()

        guard let pixels, let geometry else { return .failed("no frame decoded") }
        guard let image = cgImage(fromBGRA: pixels, width: geometry.width, height: geometry.height) else {
            return .failed("frame is not a usable bitmap")
        }
        guard writeJPEG(image, to: url) else { return .failed("could not write JPEG") }
        return .written(url)
    }

    /// A DirectLog movie's poster, straight from AVFoundation.
    ///
    /// No engine and no transcode: the file already is a movie. `appliesPreferredTrackTransform` honours the
    /// rotation the recorder wrote, so a portrait capture is not laid on its side, and the middle of the clip
    /// is used for the same reason the container path uses the middle frame.
    static func renderMovie(_ r: Request, to url: URL, maxWidth: Int) -> Outcome {
        let asset = AVURLAsset(url: URL(fileURLWithPath: r.path))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: 0)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let at = max(0, (r.fps > 0 ? Double(max(0, r.frameCount - 1)) / r.fps : 0) / 2)
        do {
            let image = try generator.copyCGImage(at: CMTime(seconds: at, preferredTimescale: 600),
                                                  actualTime: nil)
            guard writeJPEG(image, to: url) else { return .failed("could not write JPEG") }
            return .written(url)
        } catch {
            // CineForm (MotionCam's log clips from an iPhone) and APV: ffmpeg reads what AVFoundation cannot.
            return renderMovieWithFFmpeg(r, at: at, to: url, maxWidth: maxWidth)
                ? .written(url) : .failed("frame: \(error)")
        }
    }

    /// The same frame through ffmpeg, which applies the recorder's rotation by itself.
    private static func renderMovieWithFFmpeg(_ r: Request, at seconds: Double, to url: URL, maxWidth: Int) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).jpg")
        defer { try? fm.removeItem(at: temp) }
        Tool.run(Tool.locate("ffmpeg"), ["-nostdin", "-v", "error", "-y", "-ss", String(format: "%.3f", seconds), "-i", r.path,
                                         "-frames:v", "1", "-vf", "scale='min(\(maxWidth),iw)':-2", "-q:v", "3", temp.path],
                 timeout: 60)
        guard let image = CGImageSourceCreateWithURL(temp as CFURL, nil), CGImageSourceGetCount(image) > 0 else { return false }
        try? fm.removeItem(at: url)
        return (try? fm.moveItem(at: temp, to: url)) != nil
    }

    /// A still's poster: the photograph itself, downscaled by ImageIO with its EXIF orientation applied, so a
    /// portrait shot is upright without any rotation recorded in the catalogue. No frame, no decoder.
    /// `maxWidth` is the poster's width as for every other kind; ImageIO's limit is the longer side, so a
    /// portrait still asks for proportionally more.
    public static func renderStill(path: String, to url: URL, maxWidth: Int) -> Outcome {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return .failed("not a readable image")
        }
        let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        guard w > 0, h > 0 else { return .failed("image has no size") }
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let turned = (5 ... 8).contains(orientation)
        let (dw, dh) = turned ? (h, w) : (w, h)
        let longest = max(dw, dh)
        let limit = min(longest, Double(maxWidth) * longest / dw)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(limit.rounded()),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return .failed("could not decode the image")
        }
        guard writeJPEG(image, to: url) else { return .failed("could not write JPEG") }
        return .written(url)
    }

    /// The renderers hand over premultiplied BGRA, little-endian, so the bitmap info has to say so or the
    /// channels come out swapped and every poster looks blue.
    public static func cgImage(fromBGRA data: Data, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, data.count >= width * height * 4 else { return nil }
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue)
        return data.withUnsafeBytes { raw -> CGImage? in
            guard let ctx = CGContext(data: UnsafeMutableRawPointer(mutating: raw.baseAddress),
                                      width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space, bitmapInfo: info.rawValue)
            else { return nil }
            return ctx.makeImage()
        }
    }

    static func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.86) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}
