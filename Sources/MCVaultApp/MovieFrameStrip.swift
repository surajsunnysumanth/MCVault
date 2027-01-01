import AppKit
import MCRAWCore
import SwiftUI

/// Movie frames as images, decoded by ffmpeg.
///
/// `AVPlayerLayer` was the wrong tool twice over: it only decodes what AVFoundation knows (so CineForm and
/// APV show black), and its content lives on a video surface a bitmap snapshot cannot capture — which made
/// "is it black because it is broken, or because it is playing?" unanswerable. BGRA frames over a pipe work
/// for every codec ffmpeg reads, and they are ordinary images: they show up in a screenshot, so this can be
/// verified without a human squinting at a window.
///
/// One player serves the phone column and the library inspector. It plays once through and holds the last
/// frame; `seek` and `resume` start a new decoder at an offset, because a pipe cannot be rewound.
@MainActor
final class MovieFrameStrip: ObservableObject {
    @Published private(set) var frame: NSImage?
    @Published private(set) var playing = false
    @Published private(set) var failure: String?
    /// The clip has played to its end and the last frame is held. The decoder is off.
    @Published private(set) var finished = false
    /// Where the clip is, in seconds from its own start, as far as the decoder has delivered.
    @Published private(set) var position: Double = 0

    private struct Spec {
        var path: String
        var rotation: Int
        var width: Int
        var height: Int
        var fps: Double
        var duration: Double
        /// The camera transform to bake into the frames, or nil to show them as recorded.
        var look: DirectLogCST.Profile?
    }
    private var spec: Spec?
    /// The marked part, in seconds: it plays from its start and goes round. Nil plays the clip once through.
    var part: ClosedRange<Double>?
    /// Called as it goes round, with the second it goes back to.
    var onRound: ((Double) -> Void)?
    private var process: Process?
    private var carry = Data()
    private var generation = 0
    /// Seconds the current run started from, and frames delivered since: `position` is the sum.
    private var startSeconds: Double = 0
    private var delivered = 0

    /// Longest edge of the decoded frame. A strip is not a grading monitor; 560 px is plenty and keeps the
    /// CPU cost of decoding a 4K ProRes file at 24 fps trivial.
    static let target = 560
    /// The expanded viewer's frames: big enough to fill it and to zoom into, still cheap for ffmpeg to pipe.
    static let expandedTarget = 1920
    /// Longest edge of frames from the next `open`.
    var maxEdge = MovieFrameStrip.target

    func open(path: String, width: Int, height: Int, rotation: Int,
              fps: Double = 24, duration: Double = 0, look: DirectLogCST.Profile? = nil) {
        stop()
        guard width > 0, height > 0 else { failure = "no picture size"; return }
        // `width`/`height` are the stored frame size, which is not what comes out of the decoder: ffmpeg
        // autorotates by default, so a clip with a 90° display matrix delivers portrait frames from a
        // landscape stream. Sizing the surface from the stored size squashed every MotionCam clip — the
        // picture was right way up and still wrong. Derive the display size first.
        let turned = rotation == 90 || rotation == 270
        let displayW = turned ? height : width
        let displayH = turned ? width : height
        let scale = min(1, Double(maxEdge) / Double(max(displayW, displayH)))
        var w = Int((Double(displayW) * scale).rounded())
        var h = Int((Double(displayH) * scale).rounded())
        w -= w % 2; h -= h % 2                      // yuv420 needs even dimensions
        spec = Spec(path: path, rotation: rotation, width: max(2, w), height: max(2, h),
                    fps: fps > 0 ? fps : 24, duration: max(0, duration), look: look)
        failure = nil
        finished = false
        start(from: part?.lowerBound ?? 0)
    }

    func toggle() { playing ? pause() : resume() }

    /// Play from the start, or again after the end.
    func replay() {
        finished = false
        start(from: part?.lowerBound ?? 0)
    }

    /// Continue from where the frames stopped.
    func resume() {
        guard let spec else { return }
        let atEnd = spec.duration > 0 && position >= spec.duration - 1.02 / spec.fps
        finished = false
        if let part, atEnd || position < part.lowerBound - 0.02 || position + 1.02 / spec.fps >= part.upperBound { start(from: part.lowerBound); return }
        start(from: atEnd ? 0 : position)
    }

    /// Stop delivering frames and remember where they got to. The decoder is torn down; resuming starts a
    /// new one at that offset, which is the only pause a pipe allows.
    func pause() {
        stop()
    }

    /// Move to a time, keeping the play state — a scrub while playing keeps playing.
    func seek(to seconds: Double) {
        guard let spec else { return }
        let wasPlaying = playing
        stop()
        position = spec.duration > 0 ? min(max(0, seconds), spec.duration) : max(0, seconds)
        finished = false
        start(from: position, paced: wasPlaying)
    }

    func stop() {
        playing = false
        finished = false
        generation += 1
        process?.terminate()
        process = nil
        carry.removeAll()
    }

    private func start(from seconds: Double, paced: Bool = true) {
        guard let spec else { return }
        stop()
        guard let ffmpeg = Tool.find("ffmpeg") else { failure = Toolkit.needsFFmpeg; return }
        let generation = self.generation
        startSeconds = seconds
        delivered = 0
        position = seconds
        // No `transpose` for the display matrix: ffmpeg autorotates by default, so applying the rotation
        // again turned every MotionCam clip a quarter turn the wrong way — the railing ran down the side of
        // the frame. `open` already gave the surface the rotated shape; autorotate fills it.
        //
        // The CST runs after the downscale: a 33³ trilinear lookup on 8.3 MP per frame is not something a
        // preview needs, and the colour it produces at 560 px is the same colour.
        var filters = ["scale=\(spec.width):\(spec.height)"]
        if let look = spec.look, let cube = DirectLogCST.cubeURL(for: look) {
            filters.append("lut3d=\(cube.path)")
        } else if spec.look != nil {
            failure = "the colour transform could not be written to ~/.mcvault/luts"
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        var arguments = ["-v", "error"]
        if paced { arguments += ["-re"] }
        if seconds > 0 { arguments += ["-ss", String(format: "%.3f", seconds)] }
        arguments += ["-i", spec.path, "-vf", filters.joined(separator: ",")]
        if !paced { arguments += ["-frames:v", "1"] }   // paused: the frame asked for, and no more
        arguments += ["-f", "rawvideo", "-pix_fmt", "bgra", "-"]
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        let frameBytes = spec.width * spec.height * 4
        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            Task { @MainActor [weak self] in
                guard let self, generation == self.generation else { return }
                if chunk.isEmpty { return }
                self.carry.append(chunk)
                while self.carry.count >= frameBytes {
                    let slice = self.carry.prefix(frameBytes)
                    let bytes = Data(slice)
                    self.carry.removeFirst(frameBytes)
                    if let image = Self.image(bytes, width: spec.width, height: spec.height) {
                        self.frame = image
                        self.delivered += 1
                        // Of the frame on show, not the one after it.
                        self.position = self.startSeconds + Double(self.delivered - 1) / spec.fps
                        if self.playing, let part = self.part, self.startSeconds < part.upperBound, self.position + 1.02 / spec.fps >= part.upperBound {
                            self.start(from: part.lowerBound)
                            self.onRound?(part.lowerBound)
                            return
                        }
                    }
                }
            }
        }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, generation == self.generation else { return }
                handle.readabilityHandler = nil
                if self.playing, let part = self.part, self.frame != nil, self.startSeconds < part.upperBound {
                    self.start(from: part.lowerBound)   // the out point is the clip's own end
                    self.onRound?(part.lowerBound)
                    return
                }
                self.playing = false
                self.process = nil
                guard paced else { return }
                // The clip plays once through and holds its last frame. Looping silently is not free —
                // a 4K ProRes or CineForm file at 24 fps for as long as the window stays open — and it
                // hides the one fact the strip most needs to say out loud: the clip has finished.
                // `replay()` is the loop, and the person asks for it.
                if self.frame != nil {
                    self.finished = true
                    if spec.duration > 0 { self.position = spec.duration }
                }
            }
        }
        do {
            try process.run()
            self.process = process
            playing = paced
        } catch {
            failure = "ffmpeg could not start: \(error.localizedDescription)"
        }
    }

    private static func image(_ data: Data, width: Int, height: Int) -> NSImage? {
        let space = CGColorSpaceCreateDeviceRGB()
        var mutable = data
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let context = mutable.withUnsafeMutableBytes({ buffer -> CGContext? in
            guard let base = buffer.baseAddress else { return nil }
            return CGContext(data: base, width: width, height: height,
                             bitsPerComponent: 8, bytesPerRow: width * 4,
                             space: space, bitmapInfo: info.rawValue)
        }), let cg = context.makeImage() else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }

    /// The image as decoded, for tests and snapshots.
    var currentImage: NSImage? { frame }
}
