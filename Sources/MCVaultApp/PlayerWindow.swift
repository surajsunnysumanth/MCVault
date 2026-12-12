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
    /// The readout and track colours. The inspector passes `Theme` tokens.
    var ink: Color = Theme.Text.secondary
    var muted: Color = Theme.Text.tertiary
    var tint: Color = Theme.Accent.text
    /// Called while the pointer is dragging, before the exact seek on release.
    var onScrub: ((Int) -> Void)? = nil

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
                if editing { onScrub?(Int(position.rounded())) }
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
        .onChange(of: position) { _, new in
            if dragging { onScrub?(Int(new.rounded())) }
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

/// A pending expanded preview. The sheet is owned by `LibraryView`; the inspector only asks for it.
struct ExpandedPlayerRequest: Identifiable {
    let id = UUID()
    let clip: Clip
    let rotation: Int
}

/// The expanded player, presented as an Aperture sheet rather than a separate window.
///
/// The sheet owns the `LivePlayerController` and stops it on every exit path: Close, Escape, or the sheet
/// being dismissed by the system. That is the fix for the old pop-out window retaining a live decoder and
/// audio after its window had visibly closed.
struct ExpandedPlayerSheet: View {
    let request: ExpandedPlayerRequest
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var live = LivePlayerController()
    @State private var halfSize = false
    @State private var showLooks = false
    @State private var showExport = false
    @AppStorage(LivePlayerController.mutedKey) private var muted = false

    private var clip: Clip { request.clip }

    private var title: String { (clip.path as NSString).lastPathComponent }

    private var subtitle: String {
        let fps = clip.fps.map { String(format: "%.2f FPS", $0) } ?? "— FPS"
        let size = "\(clip.width) × \(clip.height)"
        return "\(clip.kind.rawValue.uppercased()) · \(size) · \(fps) · \(clip.numFrames.formatted()) FR"
    }

    /// MotionCam raw clips get the Develop column beside the picture.
    private var develops: Bool { clip.kind == .mcraw }

    var body: some View {
        HStack(spacing: 0) {
            player
            if develops {
                Rectangle().fill(Theme.Surface.hairline).frame(width: 1)
                DevelopPanel(clip: clip, model: model, develop: model.develop)
                    .frame(width: 280)
                    .padding(.horizontal, 18)
                    .padding(.top, 22)
                    .padding(.bottom, 18)
            }
        }
        .frame(width: develops ? 980 + 317 : 980, height: 800)
        .background(Theme.Surface.sheet)
        .onAppear {
            live.isMuted = muted
            if develops { model.develop.attachSheet(live, clip: clip) }
            start()
        }
        .onChange(of: muted) { _, new in live.isMuted = new }
        .onChange(of: halfSize) { _, _ in start() }
        // The look is app-wide: a change made here, in the toolbar or in the inspector re-renders this
        // player too (live on Metal, or a re-decode of the frame on screen), through the clip's grade.
        .onChange(of: model.activeLook) { _, new in
            live.look = develops ? model.develop.look(for: clip, fallback: new) : new
        }
        .onDisappear {
            model.develop.detachSheet(live)
            live.stop()
        }
    }

    private var player: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                SheetGlyph(symbol: "rectangle.expand.vertical")
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Theme.Typography.display(15))
                        .foregroundStyle(Theme.Text.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    MonoLabel(text: subtitle, size: 10.5, tracking: 0.06)
                }
                Spacer(minLength: 0)
                Button("Close") {
                    live.stop()
                    dismiss()
                }
                .buttonStyle(SheetButtonStyle(kind: .plain))
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)

            if let dng = model.dngNotice, dng.clipID == clip.id {
                DNGNoticeBar(notice: dng) { model.dngNotice = nil }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 10)
            }

            ZStack {
                Color.black
                LivePreviewLayerView(displayLayer: live.displayLayer)
                    .allowsHitTesting(false)
                if let scrub = live.scrubPreview {
                    Image(nsImage: scrub)
                        .resizable()
                        .scaledToFit()
                        .allowsHitTesting(false)
                }
                if let error = live.error {
                    DecoderFailureCard(message: error)
                        .padding(Theme.Space.xl)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 558)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: 1))
            .padding(.horizontal, 22)

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    playerButton(live.isPlaying ? "pause.fill" : "play.fill",
                                 help: live.isPlaying ? "Pause (⌘Y)" : "Play (⌘Y)") {
                        live.togglePlayback()
                    }
                    playerButton("stop.fill", help: "Stop and return to the first frame") {
                        live.stop()
                    }
                    TimelineBar(live: live, frameCount: clip.numFrames, fps: clip.fps ?? 24,
                                compact: false, tint: Theme.Signal.fill,
                                onScrub: { live.previewScrub($0) })
                        .frame(maxWidth: .infinity)
                    playerButton(muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                 help: muted ? "Sound off. Click to hear the clip's audio" : "Click to mute") {
                        muted.toggle()
                    }
                }

                HStack(spacing: 8) {
                    MonoLabel(text: halfSize ? "HALF RESOLUTION" : "NATIVE RESOLUTION",
                              size: 9.5, tracking: 0.08)
                    Text("·").foregroundStyle(Theme.Text.tertiary)
                    lookButton
                    Spacer(minLength: 0)
                    if clip.kind == .mcraw {
                        Button("Export…") { showExport = true }
                            .buttonStyle(SheetButtonStyle(kind: .plain))
                            .disabled(model.isOffline(clip))
                            .help("A graded movie of this clip: Share, Edit or Archive, beside the clip")
                            .popover(isPresented: $showExport, arrowEdge: .top) {
                                ExportOptionsView(count: 1, onExport: {
                                    showExport = false
                                    if live.isPlaying { live.pause() }   // one decoder at a time
                                    model.exportGraded([clip.id])
                                }, onCancel: { showExport = false })
                            }
                        Button("DNG still") {
                            model.exportDNG(clip, frame: live.currentFrame)
                        }
                        .buttonStyle(SheetButtonStyle(kind: .plain))
                        .help(model.develop.grade.isDefault || model.develop.clipId != clip.id
                              ? "Capture the frame on screen as a full-frame DNG next to the clip"
                              : "Capture the frame on screen as a full-frame DNG next to the clip, carrying this grade")
                    }
                    Button(halfSize ? "Full size" : "Half size") {
                        halfSize.toggle()
                    }
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 18)
        }
        .frame(width: 980)
    }

    /// The status row's look, as a borderless mono button that opens the same picker as the toolbar.
    private var lookButton: some View {
        let look = model.activeLook
        let text = model.activeUserLookName.map { "LOOK " + $0 } ?? look.monoName
        return Button { showLooks = true } label: {
            HStack(spacing: 4) {
                MonoLabel(text: text, size: 9.5, tracking: 0.08,
                          ink: look.notice == nil ? Theme.Text.tertiary : Theme.Status.warning)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(look.notice ?? "Look: \(look.name). Click to choose another; playback only.")
        .popover(isPresented: $showLooks, arrowEdge: .top) {
            LookPicker(model: model, showsManage: false) { showLooks = false }
        }
    }

    private func start() {
        live.play(path: clip.path, width: clip.width, height: clip.height,
                  fps: clip.fps ?? 24, frameCount: clip.numFrames, rotation: request.rotation,
                  look: develops ? model.develop.look(for: clip, fallback: model.activeLook) : model.activeLook,
                  maxWidth: halfSize ? max(320, clip.width / 2) : 0)
    }

    private func playerButton(_ glyph: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.Text.primary)
                .frame(width: 32, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.Surface.field))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.Surface.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
