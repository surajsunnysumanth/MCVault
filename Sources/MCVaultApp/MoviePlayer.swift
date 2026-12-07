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
    @StateObject private var player = MovieFrameStrip()
    @StateObject private var sound = MovieSound()
    @State private var scrubbing: Double?
    /// The display matrix, read once when the hero appears: a metadata read, not a decode.
    @State private var rotation = 0

    /// The CST, for a DirectLog recording only. A stock-camera movie was not recorded in a log curve: it plays
    /// as it is, with no LOG/REC709 switch, whatever its name or stream tags happen to say.
    private var cst: DirectLogCST.Profile? {
        guard !clip.isStock else { return nil }
        return DirectLogCST.profile(filename: (clip.path as NSString).lastPathComponent,
                                    colorSpace: clip.colorSpace, transfer: clip.transfer)
    }

    private var look: DirectLogCST.Profile? {
        guard !model.showLog, !clip.isStock else { return nil }
        return DirectLogCST.profile(filename: (clip.path as NSString).lastPathComponent,
                                    colorSpace: clip.colorSpace, transfer: clip.transfer)
    }
    private var duration: Double { clip.durationS ?? max(0, Double(clip.numFrames) / max(1, clip.fps ?? 24)) }
    private var fps: Double { clip.fps ?? 24 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: InspectorMetrics.previewRadius, style: .continuous)
        VStack(alignment: .leading, spacing: InspectorMetrics.stripTop) {
            ZStack {
                Theme.Surface.art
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
            .frame(maxWidth: .infinity)
            .frame(height: InspectorMetrics.playerHeight)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.Surface.edge, lineWidth: Theme.Layout.stroke))

            // The picture runs edge to edge like the raw viewfinder; the controls keep the inspector's
            // margin, or the timecode and the sound button are cut by the panel's edges.
            rail.padding(.horizontal, InspectorMetrics.side)
            transport.padding(.horizontal, InspectorMetrics.side)
        }
        .onAppear {
            let url = URL(fileURLWithPath: clip.path)
            // The display matrix, from the file: a stock movie is read by AVFoundation, a DirectLog one by
            // its own indexer (a stock movie copied out of `Stock/<day>/` has no marker for the scanner).
            rotation = clip.isStock ? (StockCamera.movieFacts(url: url)?.rotation ?? 0)
                                    : ((try? Scanner.indexOne(url: url))?.rotation ?? 0)
            player.open(path: clip.path, width: clip.width, height: clip.height, rotation: rotation,
                        fps: fps, duration: duration, look: look)
            sound.play(path: clip.path, seconds: 0)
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
        }
    }

    private func togglePlayback() {
        player.toggle()
        if player.playing {
            sound.play(path: clip.path, seconds: player.position)
        } else {
            sound.pause()
        }
    }

    /// `.rail`: timecode, scrubber, duration, frame number — as the AVPlayer block had.
    private var rail: some View {
        HStack(spacing: 8) {
            Text(timecode(scrubbing ?? player.position))
                .font(Theme.Typography.mono(Theme.Typography.micro)).monospacedDigit()
                .foregroundStyle(Theme.Text.secondary)
                .frame(width: 46, alignment: .leading)
            Slider(value: Binding(get: { scrubbing ?? player.position },
                                  set: { scrubbing = $0 }), in: 0 ... max(0.1, duration)) { editing in
                guard !editing, let target = scrubbing else { return }
                player.seek(to: target)
                sound.seek(to: target)
                if player.playing { sound.resume() }
                scrubbing = nil
            }
            .controlSize(.mini)
            .tint(Theme.Accent.text)
            .disabled(duration <= 0)
            Text(timecode(duration))
                .font(Theme.Typography.mono(Theme.Typography.micro)).monospacedDigit()
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: 46, alignment: .trailing)
            Text("f \(Int(((scrubbing ?? player.position) * fps).rounded())) / \(max(1, clip.numFrames))")
                .font(Theme.Typography.mono(Theme.Typography.micro)).monospacedDigit()
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: 78, alignment: .trailing)
        }
    }

    private var transport: some View {
        HStack(spacing: InspectorMetrics.stripGap) {
            InspectorButton(glyph: player.playing ? "pause.fill" : (player.finished ? "arrow.clockwise" : "play.fill"),
                            keys: nil, dim: false,
                            help: player.playing ? "Pause (⌘Y)" : (player.finished ? "Play again (⌘Y)"
                                                                               : "Play from here (⌘Y)")) {
                togglePlayback()
            }
            .frame(width: InspectorMetrics.squareButton)
            InspectorButton(glyph: "stop.fill", dim: player.frame == nil,
                            help: "Close the player and go back to the still") {
                model.stopPreview()
            }
            .frame(width: InspectorMetrics.squareButton)
            Spacer(minLength: 0)
            // The switch the old note said could not exist: the file is baked, but the transform is not.
            if cst != nil {
                InspectorButton(title: model.showLog ? "LOG" : "REC709", glyph: "circle.lefthalf.filled",
                                help: model.showLog
                                    ? "LOG: the flat image as recorded. Press to develop it."
                                    : "REC709: the CST for this recording. Press for the flat image.") {
                    model.showLog.toggle()
                }
                .frame(width: 96)   // "REC709" with its glyph; 86 cut it to "REC7…"
            } else if let badge = clip.colourBadge {
                Text(badge)
                    .font(Theme.Typography.mono(Theme.Typography.micro))
                    .foregroundStyle(Theme.Text.secondary)
                    .padding(.horizontal, Theme.Space.s)
                    .frame(height: InspectorMetrics.squareButton - 10)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .fill(Theme.Surface.field))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
                    .help("Recorded as \(clip.colorSpace ?? "?") / \(clip.transfer ?? "?") — no transform is written for this one.")
            }
            InspectorButton(glyph: sound.isMuted ? "speaker.slash" : "speaker.wave.2",
                            help: sound.isMuted ? "Sound off for previews" : "Click to mute") {
                sound.isMuted.toggle()
            }
            .frame(width: InspectorMetrics.squareButton)
        }
    }

    private func timecode(_ seconds: Double) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d.%02d", Int(s) / 60, Int(s) % 60, Int((s - floor(s)) * 100))
    }
}
