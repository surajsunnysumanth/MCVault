import AVFoundation
import AppKit
import MCRAWCore
import SwiftUI

/// Sound for a preview whose frames come from `MovieFrameStrip`.
///
/// The frame pipeline decodes video only, so the audio track that `AVPlayer` used to play beside it would
/// simply be gone — and a director's take without the words in it is not a preview. The track is extracted
/// once per clip into a small AAC file beside the app's cache and played alongside, started at the same
/// offset as the frames.
///
/// Fail-soft by design: a clip with no audio, or an extraction that fails, leaves the picture playing.
@MainActor
final class MovieSound: ObservableObject {
    private var player: AVAudioPlayer?
    private var owner = ""

    @Published var isMuted: Bool = UserDefaults.standard.bool(forKey: LivePlayerController.mutedKey) {
        didSet { player?.volume = isMuted ? 0 : 1 }
    }

    /// Extract (or reuse) the clip's audio and start it at `seconds`. `offset` matches the frames, so a
    /// resumed preview keeps picture and sound together.
    func play(path: String, seconds: Double) {
        stop()
        owner = path
        guard MovieSound.fileSize(at: path) > 0 else { return }
        let wanted = path
        Task { @MainActor in
            let audio = await Task.detached(priority: .utility) { MovieSound.extract(from: wanted) }.value
            // The preview moved on while the track was being made: do not start a stale one.
            guard let audio, owner == wanted else { return }
            guard let player = try? AVAudioPlayer(contentsOf: audio) else { return }
            self.player = player
            player.volume = isMuted ? 0 : 1
            player.currentTime = max(0, min(seconds, player.duration))
            player.play()
        }
    }

    func pause() { player?.pause() }
    func resume() { player?.play() }
    func seek(to seconds: Double) {
        guard let player else { return }
        player.currentTime = max(0, min(seconds, player.duration))
    }
    func stop() {
        player?.stop()
        player = nil
    }

    nonisolated private static func fileSize(at path: String) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// The clip's audio as an AAC file, cached by path, size and mtime so an edited file is not served stale.
    nonisolated static func extract(from path: String) -> URL? {
        let fm = FileManager.default
        let size = fileSize(at: path)
        guard size > 0 else { return nil }
        let mtime = ((try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in path.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        let folder = VaultPaths.dataRoot.appendingPathComponent("preview-audio", isDirectory: true)
        let file = folder.appendingPathComponent(String(format: "%016llx-%lld-%lld.m4a", hash, size, Int64(mtime)))
        if fm.fileExists(atPath: file.path) { return file }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Tool.locate("ffmpeg"))
        process.arguments = ["-v", "error", "-y", "-i", path, "-vn", "-ac", "2", "-c:a", "aac", "-b:a", "128k",
                             file.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0, fileSize(at: file.path) > 0 else {
            try? fm.removeItem(at: file)
            return nil
        }
        return file
    }
}

/// The hero for a DirectLog clip: the movie at the card's width, a scrubber, and the transport — over the
/// same frame pipeline the phone column uses, so CineForm and APV play here too, and the CST is available.
///
/// This replaced an `AVPlayerLayer`, which showed black for two of the four codecs and could not be captured
/// by a snapshot, and with it the "DirectLog bakes its development in" note — that note is now the
/// LOG/REC709 switch it promised could not exist.
struct MovieHero: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let clock: PlayClock
    @StateObject private var player = MovieFrameStrip()
    @StateObject private var sound = MovieSound()
    @State private var scrubbing: Double?
    /// The display matrix, read once when the hero appears: a metadata read, not a decode.
    @State private var rotation = 0

    /// The CST, for a DirectLog recording only. A stock-camera movie was not recorded in a log curve: it plays
    /// as it is, whatever its name or stream tags happen to say.
    private var look: DirectLogCST.Profile? {
        guard !model.showLog, !clip.isStock else { return nil }
        return DirectLogCST.profile(filename: (clip.path as NSString).lastPathComponent,
                                    colorSpace: clip.colorSpace, transfer: clip.transfer)
    }
    private var duration: Double { clip.durationS ?? max(0, Double(clip.numFrames) / max(1, clip.fps ?? 24)) }
    private var fps: Double { clip.fps ?? 24 }

    var body: some View {
        let frame = Int(((scrubbing ?? player.position) * fps).rounded())
        VStack(alignment: .leading, spacing: 0) {
            Viewfinder(corners: viewfinderCorners(clip, frame: frame), guides: player.frame == nil && player.failure == nil) {
                if let image = player.frame {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .allowsHitTesting(false)
                } else if let failure = player.failure {
                    DecoderFailureCard(message: failure).padding(Theme.Space.m)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            DotRuler(frames: max(clip.numFrames, Int(duration * fps)), fps: fps, position: frame,
                     scrub: { scrubbing = Double($0) / fps },
                     seek: duration <= 0 ? nil : { frame in
                         let target = Double(frame) / fps
                         player.seek(to: target)
                         sound.seek(to: target)
                         if player.playing { sound.resume() }
                         scrubbing = nil
                     },
                     part: model.part(of: clip), mark: { f, first in model.mark(clip, first ? .start(f) : .end(f)) })
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 10)
            Transport(playing: player.playing, ended: player.finished, loaded: true, enabled: true, clip: clip, model: model,
                      playHelp: player.playing ? "Pause (⌘Y)" : player.finished ? "Play again (⌘Y)" : "Play from here (⌘Y)",
                      muted: sound.isMuted, onMute: { sound.isMuted.toggle() }) { togglePlayback() }
        }
        .onChange(of: frame, initial: true) { _, new in clock.frame = new }
        .onChange(of: model.part(of: clip)) { _, new in player.part = Self.seconds(new, fps) }
        .onAppear {
            player.part = Self.seconds(model.part(of: clip), fps)
            player.onRound = { [weak sound] in sound?.play(path: clip.path, seconds: $0) }
            model.movieFrame = { [weak player] in Int(((player?.position ?? 0) * fps).rounded()) }
            model.movieSeek = { [weak player, weak sound] in player?.seek(to: Double($0) / fps); sound?.seek(to: Double($0) / fps) }
            let url = URL(fileURLWithPath: clip.path)
            // The display matrix, from the file: a stock movie is read by AVFoundation, a DirectLog one by
            // its own indexer (a stock movie copied out of `Stock/<day>/` has no marker for the scanner).
            rotation = clip.isStock ? (StockCamera.movieFacts(url: url)?.rotation ?? 0)
                                    : ((try? Scanner.indexOne(url: url))?.rotation ?? 0)
            player.open(path: clip.path, width: clip.width, height: clip.height, rotation: rotation,
                        fps: fps, duration: duration, look: look)
            sound.play(path: clip.path, seconds: player.part?.lowerBound ?? 0)
        }
        .onChange(of: model.showLog) { _, _ in
            player.open(path: clip.path, width: clip.width, height: clip.height, rotation: rotation,
                        fps: fps, duration: duration, look: look)
        }
        // ⌘Y on a clip that is already loaded (App.swift bumps this): the model cannot reach this player.
        .onChange(of: model.movieToggleToken) { _, _ in togglePlayback() }
        .onDisappear {
            player.stop()
            sound.stop()
            model.movieFrame = nil
            model.movieSeek = nil
            clock.frame = 0
        }
    }

    /// A part in seconds, to the end of its last frame.
    static func seconds(_ part: ClosedRange<Int>?, _ fps: Double) -> ClosedRange<Double>? {
        part.map { Double($0.lowerBound) / fps ... Double($0.upperBound + 1) / fps }
    }

    private func togglePlayback() {
        player.toggle()
        if player.playing {
            sound.play(path: clip.path, seconds: player.position)
        } else {
            sound.pause()
        }
    }
}
