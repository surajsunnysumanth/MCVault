import AppKit
import MCRAWCore
import SwiftUI

/// A scrub bar that follows playback and seeks on release.
///
/// Seeking is not free: the decoder streams sequentially, so a seek re-decodes from the start and drops
/// frames to the target (measured 1.9 s to reach frame 60 of a 124-frame clip). Dragging therefore only
/// updates the readout; the seek fires once, when the drag ends.
struct TimelineBar: View {
    @ObservedObject var live: LivePlayerController
    let frameCount: Int
    let fps: Double
    var compact = false
    /// The readout and track colours. The defaults are the player window's (old palette, not yet
    /// migrated); the inspector passes `Theme` tokens.
    var ink: Color = Theme.Text.secondary
    var muted: Color = Theme.Text.tertiary
    var tint: Color = Theme.Accent.text

    @State private var position: Double = 0
    @State private var dragging = false

    private var lastFrame: Double { Double(max(1, frameCount - 1)) }

    var body: some View {
        HStack(spacing: 8) {
            Text(timecode(position)).monospacedDigit()
                .font(.system(size: compact ? 9 : 10, design: .monospaced))
                .foregroundStyle(ink)
                .frame(width: compact ? 42 : 50, alignment: .leading)

            Slider(value: $position, in: 0 ... lastFrame) { editing in
                dragging = editing
                if !editing { live.seek(to: Int(position.rounded())) }
            }
            .controlSize(compact ? .mini : .small)
            .tint(tint)

            Text(timecode(Double(max(0, frameCount - 1)))).monospacedDigit()
                .font(.system(size: compact ? 9 : 10, design: .monospaced))
                .foregroundStyle(muted)
                .frame(width: compact ? 42 : 50, alignment: .trailing)

            Text("f \(Int(position) + 1)/\(max(1, frameCount))").monospacedDigit()
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(muted)
                .frame(width: 74, alignment: .trailing)
        }
        .onChange(of: live.currentFrame) { _, new in
            if !dragging { position = Double(new) }
        }
        .onAppear { position = Double(live.currentFrame) }
    }

    private func timecode(_ frame: Double) -> String {
        let seconds = max(0, frame) / max(1, fps)
        let m = Int(seconds) / 60
        let s = Int(seconds) % 60
        let cs = Int((seconds - floor(seconds)) * 100)
        return String(format: "%d:%02d.%02d", m, s, cs)
    }
}

/// A separate window that plays the clip at native resolution, with its own transport.
///
/// The inspector's preview is deliberately small and cheap; this is for judging focus and detail, so it
/// asks the source for full width instead of the 720 pt preview width. Same colour pipeline, same cube —
/// the only difference is the scale.
@MainActor
final class PlayerWindowController {
    static let shared = PlayerWindowController()
    private var windows: [Int64: NSWindow] = [:]

    func show(clip: Clip, rotation: Int, log: Bool) {
        if let existing = windows[clip.id] {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let live = LivePlayerController()
        live.play(path: clip.path, width: clip.width, height: clip.height,
                  fps: clip.fps ?? 24, frameCount: clip.numFrames, rotation: rotation,
                  log: log, maxWidth: 0)

        let view = PlayerWindowContent(live: live, clip: clip, rotation: rotation, log: log)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = (clip.path as NSString).lastPathComponent
        window.contentView = host
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows[clip.id] = window
    }

    func close(_ id: Int64) {
        windows[id]?.close()
        windows[id] = nil
    }
}

private struct PlayerWindowContent: View {
    @ObservedObject var live: LivePlayerController
    let clip: Clip
    let rotation: Int
    let log: Bool
    /// Native costs real frame rate: measured 8.4 fps at 3000x4000, 16.3 at half width. Native is the
    /// default because that is what the window is for; the half setting is there when smoothness matters
    /// more than pixels.
    @State private var halfSize = false
    @AppStorage(LivePlayerController.mutedKey) private var muted = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                LivePreviewLayerView(displayLayer: live.displayLayer)
                    .allowsHitTesting(false)
                if let err = live.error {
                    DecoderFailureCard(message: err)
                        .padding(Theme.Space.xl)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(Theme.Surface.hairline)
            HStack(spacing: 8) {
                Button { live.togglePlayback() } label: {
                    Image(systemName: live.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11)).frame(width: 26, height: 22)
                }
                .buttonStyle(.plain)
                Button { live.stop() } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 11)).frame(width: 26, height: 22)
                }
                .buttonStyle(.plain)

                TimelineBar(live: live, frameCount: clip.numFrames, fps: clip.fps ?? 24, compact: true)

                Button {
                    halfSize.toggle()
                    live.play(path: clip.path, width: clip.width, height: clip.height,
                              fps: clip.fps ?? 24, frameCount: clip.numFrames, rotation: rotation,
                              log: log, maxWidth: halfSize ? max(320, clip.width / 2) : 0)
                } label: {
                    Text(halfSize ? "HALF" : "FULL")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .frame(width: 38, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.Surface.field))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.Surface.hairline, lineWidth: 1))
                        .foregroundStyle(Theme.Text.primary)
                }
                .buttonStyle(.plain)
                .help(halfSize ? "Half resolution: smoother, 16 fps measured" : "Native resolution: 8 fps measured on a 4000x3000 clip")

                Button { muted.toggle() } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11)).frame(width: 26, height: 22)
                }
                .buttonStyle(.plain)
                .help(muted ? "Sound off. Click to hear the clip's audio" : "Click to mute")

                Text(log ? "LOG" : "REC709")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            .onChange(of: muted) { _, new in live.isMuted = new }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.Surface.sidebar)
        }
        .background(Theme.Surface.page)
    }
}

extension LivePlayerController {
    /// Re-open the same clip with the same settings, used by the pop-out transport.
    func play(clip: Clip, rotation: Int, log: Bool) {
        play(path: clip.path, width: clip.width, height: clip.height,
             fps: clip.fps ?? 24, frameCount: clip.numFrames, rotation: rotation,
             log: log, maxWidth: 0)
    }
}
