import AVFoundation
import AppKit
import MCRAWCore
import SwiftUI

/// Plays a DirectLog movie. No engine, no decode chain: the file already is a movie, so AVFoundation
/// presents it straight from disk at whatever size the view gives it.
@MainActor
final class MoviePlayerController: NSObject, ObservableObject {
    let player = AVPlayer()
    let displayLayer = AVPlayerLayer()

    @Published private(set) var isPlaying = false
    @Published private(set) var currentSeconds: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var error: String?

    var isMuted: Bool = UserDefaults.standard.bool(forKey: LivePlayerController.mutedKey) {
        didSet { player.isMuted = isMuted }
    }

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var path = ""

    override init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = NSColor.black.cgColor
        super.init()
        displayLayer.player = player
        player.isMuted = isMuted
        // 20 Hz is enough for a scrubber that moves once per frame at 24 fps, and cheap.
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentSeconds = time.seconds.isFinite ? time.seconds : 0
                if let item = self.player.currentItem {
                    let d = item.duration.seconds
                    self.duration = d.isFinite ? d : 0
                }
            }
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    func play(path: String) {
        stop()
        self.path = path
        error = nil
        let item = AVPlayerItem(url: URL(fileURLWithPath: path))
        player.replaceCurrentItem(with: item)
        // A six-second take is easier to judge repeating than stopped, the same as the raw preview.
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                self.player.seek(to: .zero)
                self.player.play()
            }
        }
        player.play()
        isPlaying = true
    }

    func togglePlayback() {
        isPlaying ? pause() : resume()
    }

    func pause() {
        guard isPlaying else { return }
        player.pause()
        isPlaying = false
    }

    func resume() {
        guard !isPlaying else { return }
        if duration > 0, currentSeconds >= duration - 0.05 { player.seek(to: .zero) }
        player.play()
        isPlaying = true
    }

    func seek(to seconds: Double) {
        let target = min(max(0, seconds), max(0, duration))
        currentSeconds = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        isPlaying = false
        currentSeconds = 0
        duration = 0
    }
}

/// Hosts an `AVPlayerLayer`. Same rules as the raw preview's host: the view must not eat clicks aimed at
/// the transport above it, and the layer is resized in `layout`.
struct MovieLayerView: NSViewRepresentable {
    let displayLayer: AVPlayerLayer

    func makeNSView(context: Context) -> Host { Host(displayLayer: displayLayer) }
    func updateNSView(_ nsView: Host, context: Context) {}

    final class Host: NSView {
        private let playerLayer: AVPlayerLayer

        init(displayLayer: AVPlayerLayer) {
            self.playerLayer = displayLayer
            super.init(frame: .zero)
            wantsLayer = true
            layer = CALayer()
            layer?.masksToBounds = true
            layer?.backgroundColor = NSColor.black.cgColor
            displayLayer.removeFromSuperlayer()
            layer?.addSublayer(displayLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override var isFlipped: Bool { true }
        /// Transparent to the pointer, like the raw preview's host.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            playerLayer.frame = bounds
        }
    }
}

/// The hero for a DirectLog clip: the movie at the card's width, a scrubber, and the transport the raw
/// preview carries minus everything that only makes sense for a container — there is no LOG/REC709 split to
/// offer, because the development is already baked into the file. Instead the chip names what was recorded,
/// which is the only thing about its colour that is permanently true.
struct MoviePlayerBlock: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    @ObservedObject var player: MoviePlayerController
    @AppStorage(LivePlayerController.mutedKey) private var muted = false
    @State private var scrub: Double?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: InspectorMetrics.previewRadius, style: .continuous)
        VStack(alignment: .leading, spacing: InspectorMetrics.stripTop) {
            ZStack {
                Theme.Surface.art
                MovieLayerView(displayLayer: player.displayLayer)
                    .allowsHitTesting(false)
                if let err = player.error {
                    DecoderFailureCard(message: err).padding(Theme.Space.m).allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: InspectorMetrics.playerHeight)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.Surface.edge, lineWidth: Theme.Layout.stroke))

            HStack(spacing: 8) {
                Text(timecode(player.currentSeconds))
                    .font(Theme.Typography.mono(Theme.Typography.micro)).monospacedDigit()
                    .foregroundStyle(Theme.Text.secondary)
                    .frame(width: 46, alignment: .leading)
                Slider(value: Binding(get: { scrub ?? player.currentSeconds },
                                      set: { scrub = $0 })) { editing in
                    if !editing, let target = scrub {
                        player.seek(to: target)
                        scrub = nil
                    }
                }
                .controlSize(.mini)
                .tint(Theme.Accent.text)
                Text(timecode(player.duration))
                    .font(Theme.Typography.mono(Theme.Typography.micro)).monospacedDigit()
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(width: 46, alignment: .trailing)
                Text("f \(Int((player.currentSeconds * (clip.fps ?? 24)).rounded())) / \(max(1, clip.numFrames))")
                    .font(Theme.Typography.mono(Theme.Typography.micro)).monospacedDigit()
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(width: 78, alignment: .trailing)
            }

            HStack(spacing: InspectorMetrics.stripGap) {
                InspectorButton(glyph: player.isPlaying ? "pause.fill" : "play.fill", keys: nil, dim: false,
                                help: player.isPlaying ? "Pause (⌘Y)" : "Play from here (⌘Y)") {
                    player.togglePlayback()
                }
                .frame(width: InspectorMetrics.squareButton)
                InspectorButton(glyph: "stop.fill", help: "Close the player and go back to the still") {
                    model.stopPreview()
                }
                .frame(width: InspectorMetrics.squareButton)
                Spacer(minLength: 0)
                // Not a button: nothing here converts a baked development back to 709, and a control that
                // cannot act is worse than a label that tells the truth.
                if let badge = clip.colourBadge {
                    Text(badge)
                        .font(Theme.Typography.mono(Theme.Typography.micro))
                        .foregroundStyle(Theme.Text.secondary)
                        .padding(.horizontal, Theme.Space.s)
                        .frame(height: InspectorMetrics.squareButton - 10)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                            .fill(Theme.Surface.field))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                            .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
                        .help("Recorded as \(clip.colorSpace ?? "?") / \(clip.transfer ?? "?"). DirectLog bakes the development in at capture, so this app cannot re-develop it.")
                }
                InspectorButton(glyph: muted ? "speaker.slash" : "speaker.wave.2",
                                help: muted ? "Sound off for previews" : "Click to mute") {
                    muted.toggle()
                }
                .frame(width: InspectorMetrics.squareButton)
                .onChange(of: muted) { _, new in player.isMuted = new }
            }
        }
    }

    private func timecode(_ seconds: Double) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d.%02d", Int(s) / 60, Int(s) % 60, Int((s - floor(s)) * 100))
    }
}
