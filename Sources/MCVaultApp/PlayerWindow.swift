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

/// The expanded viewer, presented as an Aperture sheet rather than a separate window: any clip in the
/// library, at full size, with ‹ › (or the arrow keys) to step through the view and zoom to see real pixels.
///
/// Every kind of clip gets the same sheet: the picture, and beside it a column with two tabs. Review holds
/// the inspector's own stars, labels, Pick / Reject, tags and note, so a cull can go clip by clip here with
/// P / X / U advancing as they do in the library. Develop holds the grade, for
/// MotionCam raw and for DirectLog in a log MCVault knows.
///
/// A clip Develop can grade plays through the GPU renderer (raw from the engine, DirectLog from ffmpeg), another
/// movie through the frame strip, a still as the photograph. The sheet owns its players and stops them on every exit path and on
/// every step: Close, Escape, ‹ ›, or the sheet being dismissed by the system.
struct ExpandedPlayerSheet: View {
    let request: ExpandedPlayerRequest
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var live = LivePlayerController()
    @StateObject private var movie = MovieFrameStrip()
    @StateObject private var sound = MovieSound()
    @State private var clip: Clip
    @State private var rotation: Int
    @State private var still: NSImage?
    @State private var movieScrub: Double?
    @State private var halfSize = false
    @AppStorage("expandedViewerTab") private var tabChoice = Tab.review.rawValue
    @State private var showLooks = false
    @State private var showExport = false
    @State private var zoom: Double?          // nil: fit; else image pixels per screen pixel (1 = 100%)
    @State private var focus = CGPoint(x: 0.5, y: 0.5)
    /// Mirrors `DevelopState.picking`, so a slider drag does not redraw the whole sheet.
    @State private var picking = false
    @AppStorage(LivePlayerController.mutedKey) private var muted = false

    init(request: ExpandedPlayerRequest, model: LibraryModel) {
        self.request = request
        self.model = model
        _clip = State(initialValue: request.clip)
        _rotation = State(initialValue: request.rotation)
        _zoom = State(initialValue: AppSnapshot.active ? AppSnapshot.expandedZoom : nil)
    }

    enum Tab: String { case review, develop }
    /// `live`: full-resolution frames through the GPU renderer, with a grade.
    private enum Media { case live, movie, still }
    private var media: Media {
        switch clip.format {
        case .still: return .still
        case .directLog, .blackmagic: return clip.logProfile == nil ? .movie : .live
        case .stockMovie: return .movie
        case .mcraw, .mlv: return .live
        }
    }

    private var title: String { (clip.path as NSString).lastPathComponent }

    private var subtitle: String {
        let size = "\(clip.width) × \(clip.height)"
        if media == .still { return "STILL · \(size)" }
        let fps = clip.fps.map { String(format: "%.2f FPS", $0) } ?? "— FPS"
        return "\(clip.kind.rawValue.uppercased()) · \(size) · \(fps) · \(clip.numFrames.formatted()) FR"
    }

    /// MotionCam raw and DirectLog can be developed; everything else is reviewed only.
    private var develops: Bool { clip.canDevelop }

    /// Why Develop is dim for this clip.
    private var noDevelopReason: String {
        switch clip.format {
        case .directLog: return "MCVault has no conversion for \(clip.transfer ?? "this recording's colour"); "
            + "Develop grades DirectLog in ARRI LogC3 and LogC4, Panasonic V-Log, Sony S-Log3 and Apple Log"
        case .blackmagic: return "This clip is in \(clip.transfer ?? "an unnamed colour"); "
            + "Develop grades Blackmagic Camera clips in Samsung Log and Apple Log"
        default: return "Colour tools are for MotionCam raw, DirectLog and Blackmagic Camera log clips"
        }
    }

    /// The tab on show: the last one chosen, as long as this clip has it.
    private var tab: Tab {
        if let forced = AppSnapshot.active ? AppSnapshot.expandedTab.flatMap(Tab.init(rawValue:)) : nil {
            return develops ? forced : .review
        }
        return develops ? (Tab(rawValue: tabChoice) ?? .review) : .review
    }

    /// The clip as the library holds it now, so a flag or tag set here shows at once.
    private var current: Clip { model.clips.first { $0.id == clip.id } ?? clip }

    /// The side column's width, the same for every kind of clip so stepping never resizes the sheet.
    private static let columnWidth: CGFloat = 280

    private var index: Int? { model.clips.firstIndex { $0.id == clip.id } }
    private var previous: Clip? { index.flatMap { $0 > 0 ? model.clips[$0 - 1] : nil } }
    private var next: Clip? { index.flatMap { $0 + 1 < model.clips.count ? model.clips[$0 + 1] : nil } }

    var body: some View {
        HStack(spacing: 0) {
            player
            Rectangle().fill(Theme.Surface.hairline).frame(width: 1)
            column
                .frame(width: Self.columnWidth)
                .padding(.horizontal, 18)
                .padding(.top, 22)
                .padding(.bottom, 18)
        }
        .frame(width: 980 + Self.columnWidth + 37, height: 800)
        .background(Theme.Surface.sheet)
        .modifier(ViewerKeys { key in
            switch key {
            case .cull(let action): cull(action)
            case .previous: step(to: previous)
            case .next: step(to: next)
            case .zoom: zoom = zoom == nil ? 1 : nil
            }
        })
        .onAppear {
            live.isMuted = muted
            sound.isMuted = muted
            // Review acts on the selection: make it this clip and only this one.
            if model.selection != clip.id || model.selectedIds.count > 1 { model.selectOnly(clip.id) }
            open()
        }
        .onChange(of: muted) { _, new in live.isMuted = new; sound.isMuted = new }
        .onChange(of: halfSize) { _, _ in if media == .live { start() } }
        // The look is app-wide: a change made here, in the toolbar or in the inspector re-renders this
        // player too (live on Metal, or a re-decode of the frame on screen), through the clip's grade.
        .onChange(of: model.activeLook) { _, new in
            if media == .live { live.look = develops ? model.develop.look(for: clip, fallback: new, inDevelop: true) : new }
        }
        .onChange(of: model.showLog) { _, _ in if media == .movie { openMovie(at: movie.position) } }
        .onReceive(model.develop.$picking) { picking = $0 }
        .onChange(of: tabChoice) { _, _ in model.develop.setPicking(false) }
        .onDisappear { close() }
    }

    // MARK: side column

    private var column: some View {
        VStack(alignment: .leading, spacing: 0) {
            tabBar
                .padding(.bottom, 14)
            switch tab {
            case .review:
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ReviewBlock(clip: current, model: model, bulk: InspectorBulk(count: 1, clips: [current]),
                                    headed: false)
                        cullingHint
                            .padding(.top, 18)
                    }
                }
            case .develop:
                DevelopPanel(clip: clip, model: model, develop: model.develop, titled: false)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// REVIEW · DEVELOP, as mono tabs with the chosen one underlined. Develop is plainly there but dim for a
    /// clip it cannot grade yet, and says why.
    private var tabBar: some View {
        HStack(spacing: 16) {
            tabButton(.review, title: "Review", enabled: true,
                      help: "Rating, label, Pick / Reject, tags and a note")
            tabButton(.develop, title: "Develop", enabled: develops,
                      help: develops ? "White balance, tone and colour for this clip"
                          : noDevelopReason)
            Spacer(minLength: 0)
            if tab == .develop {
                let g = model.develop.grade
                MonoLabel(text: g.isDefault ? "As shot" : "Edited", size: 9.5, tracking: 0.1,
                          ink: g.isDefault ? Theme.Text.tertiary : Theme.Text.primary)
            } else {
                MonoLabel(text: ReviewBlock(clip: current, model: model,
                                            bulk: InspectorBulk(count: 1, clips: [current])).headline,
                          size: 9.5, tracking: 0.1)
            }
        }
        .frame(height: 22)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
    }

    private func tabButton(_ which: Tab, title: String, enabled: Bool, help: String) -> some View {
        let on = tab == which
        return Button { tabChoice = which.rawValue } label: {
            MonoLabel(text: title, size: 10, tracking: 0.12,
                      ink: on ? Theme.Text.primary : enabled ? Theme.Text.secondary : Theme.Text.tertiary.opacity(0.6))
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if on { Rectangle().fill(Theme.Text.primary).frame(height: 1.5) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    /// The keys, where somebody culling looks for them.
    private var cullingHint: some View {
        VStack(alignment: .leading, spacing: 6) {
            MonoLabel(text: "Keys", tracking: 0.12)
            ForEach([("P", "Pick, then the next clip"), ("X", "Reject, then the next clip"),
                     ("U", "Clear the flag"), ("← →", "Previous / next clip"), ("Z", "100% / fit")], id: \.0) { key, what in
                HStack(spacing: 10) {
                    Text(key)
                        .font(Theme.Typography.mono(10))
                        .foregroundStyle(Theme.Text.secondary)
                        .frame(width: 34, alignment: .leading)
                    Text(what)
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                }
            }
        }
    }

    /// One culling keystroke: flag this clip as the library would, then follow the library to the clip after.
    private func cull(_ action: Culling.Action) {
        model.selectOnly(clip.id)
        model.flagAndAdvance(action)
        guard let next = model.selection, next != clip.id,
              let target = model.clips.first(where: { $0.id == next }) else { return }
        step(to: target)
    }

    // MARK: stepping

    private func step(to target: Clip?) {
        guard let target else { return }
        close()
        clip = target
        rotation = model.catalog?.playbackRotation(for: target) ?? 0
        zoom = nil
        focus = CGPoint(x: 0.5, y: 0.5)
        model.click(target)   // the library follows, and an inline preview of another clip stops
        open()
    }

    private func open() {
        switch media {
        case .live:
            if develops { model.develop.attachSheet(live, clip: clip) }
            if AppSnapshot.active, AppSnapshot.armPicker { model.develop.setPicking(true) }
            if FileManager.default.fileExists(atPath: clip.path) { start() }
        case .movie:
            openMovie(at: 0)
        case .still:
            loadStill()
        }
    }

    private func close() {
        model.develop.detachSheet(live)
        live.stop()
        movie.stop()
        sound.stop()
        still = nil
    }

    private func start() {
        live.play(path: clip.path, width: clip.width, height: clip.height,
                  fps: clip.fps ?? 24, frameCount: clip.numFrames, rotation: rotation,
                  look: develops ? model.develop.look(for: clip, fallback: model.activeLook, inDevelop: true) : model.activeLook,
                  maxWidth: halfSize ? max(320, clip.width / 2) : 0, input: clip.logProfile)
    }

    /// The CST for a DirectLog recording, unless LOG is showing; a stock movie plays as recorded.
    private var movieLook: DirectLogCST.Profile? {
        guard !model.showLog, !clip.isStock else { return nil }
        return DirectLogCST.profile(filename: title, colorSpace: clip.colorSpace, transfer: clip.transfer)
    }
    private var movieDuration: Double { clip.durationS ?? max(0, Double(clip.numFrames) / max(1, clip.fps ?? 24)) }

    private func openMovie(at seconds: Double) {
        let url = URL(fileURLWithPath: clip.path)
        let turn = clip.isStock ? (StockCamera.movieFacts(url: url)?.rotation ?? 0)
                                : ((try? Scanner.indexOne(url: url))?.rotation ?? 0)
        movie.maxEdge = MovieFrameStrip.expandedTarget
        movie.open(path: clip.path, width: clip.width, height: clip.height, rotation: turn,
                   fps: clip.fps ?? 24, duration: movieDuration, look: movieLook)
        if seconds > 0 { movie.seek(to: seconds) }
        sound.play(path: clip.path, seconds: seconds)
    }

    /// The photograph at full resolution (up to 8192 px on the long side), upright.
    private func loadStill() {
        let path = clip.path, id = clip.id
        Task { @MainActor in
            let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                             kCGImageSourceCreateThumbnailWithTransform: true,
                                             kCGImageSourceThumbnailMaxPixelSize: 8192]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
            if clip.id == id { still = image }
        }
    }

    // MARK: layout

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
                HStack(spacing: 4) {
                    playerButton("chevron.left", help: "Previous clip (←)", disabled: previous == nil) { step(to: previous) }
                    if let index {
                        MonoLabel(text: "\(index + 1) / \(model.clips.count)", size: 9.5, tracking: 0.06)
                            .frame(minWidth: 64)
                    }
                    playerButton("chevron.right", help: "Next clip (→)", disabled: next == nil) { step(to: next) }
                }
                Button("Close") {
                    close()
                    dismiss()
                }
                .buttonStyle(SheetButtonStyle(kind: .plain))
                .keyboardShortcut(picking ? nil : .cancelAction)   // Escape puts the picker away first
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)

            if let dng = model.dngNotice, dng.clipID == clip.id {
                DNGNoticeBar(notice: dng) { model.dngNotice = nil }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 10)
            }

            ZoomStage(pixels: pixelSize, zoom: $zoom, focus: $focus,
                      pick: picking && media == .live ? { model.develop.pickGrey(at: $0) } : nil) { viewer }
                .frame(maxWidth: .infinity)
                .frame(height: 558)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.Surface.hairline, lineWidth: 1))
                .overlay(alignment: .topTrailing) { zoomBadge.padding(10) }
                .overlay(alignment: .top) { if picking { pickerHint.padding(10) } }
                .padding(.horizontal, 22)

            VStack(spacing: 10) {
                transport
                HStack(spacing: 8) {
                    statusLine
                    Spacer(minLength: 0)
                    if media == .live { resolutionPicker }
                    zoomButton
                    if develops {
                        Button("Export…") { showExport = true }
                            .buttonStyle(SheetButtonStyle(kind: .plain))
                            .disabled(model.isOffline(clip))
                            .help("A graded movie of this clip: Share, Edit or Archive, saved where Settings says")
                            .popover(isPresented: $showExport, arrowEdge: .top) {
                                ExportOptionsView(count: 1, onExport: {
                                    showExport = false
                                    if live.isPlaying { live.pause() }   // one decoder at a time
                                    model.exportGraded([clip.id])
                                }, onCancel: { showExport = false })
                            }
                    }
                    if clip.kind == .mcraw {
                        Button("DNG still") {
                            model.exportDNG(clip, frame: live.currentFrame)
                        }
                        .buttonStyle(SheetButtonStyle(kind: .plain))
                        .help(model.develop.grade.isDefault || model.develop.clipId != clip.id
                              ? "Capture the frame on screen as a full-frame DNG, saved where Settings says"
                              : "Capture the frame on screen as a full-frame DNG carrying this grade, saved where Settings says")
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 18)
        }
        .frame(width: 980)
    }

    @ViewBuilder private var viewer: some View {
        switch media {
        case .live:
            ZStack {
                if !FileManager.default.fileExists(atPath: clip.path) {
                    Poster(id: clip.id, version: model.posterVersion, fit: true, matte: .black)
                } else {
                    LivePreviewLayerView(displayLayer: live.displayLayer)
                }
                if let scrub = live.scrubPreview {
                    Image(nsImage: scrub).resizable().scaledToFit()
                }
                if let error = live.error {
                    DecoderFailureCard(message: error).padding(Theme.Space.xl)
                }
            }
            .allowsHitTesting(false)
        case .movie:
            ZStack {
                if let frame = movie.frame {
                    Image(nsImage: frame).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else if let failure = movie.failure {
                    DecoderFailureCard(message: failure).padding(Theme.Space.xl)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .allowsHitTesting(false)
        case .still:
            ZStack {
                if let still {
                    Image(nsImage: still).resizable().interpolation(zoom ?? 0 > 1 ? .none : .high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Poster(id: clip.id, version: model.posterVersion, fit: true, matte: .black)
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// The picture's size in its own pixels, upright: what 100% is measured against.
    private var pixelSize: CGSize {
        switch media {
        case .live:
            let turned = rotation % 180 != 0
            let w = turned ? clip.height : clip.width, h = turned ? clip.width : clip.height
            let k = halfSize ? 0.5 : 1.0
            return CGSize(width: max(1, Double(w) * k), height: max(1, Double(h) * k))
        case .movie:
            if let f = movie.frame { return f.size }
            return CGSize(width: max(1, clip.width), height: max(1, clip.height))
        case .still:
            if let s = still { return s.size }
            return CGSize(width: max(1, clip.width), height: max(1, clip.height))
        }
    }

    @ViewBuilder private var transport: some View {
        switch media {
        case .live:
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
                muteButton
            }
        case .movie:
            HStack(spacing: 10) {
                playerButton(movie.playing ? "pause.fill" : (movie.finished ? "arrow.clockwise" : "play.fill"),
                             help: movie.playing ? "Pause" : "Play") {
                    if movie.finished { movie.replay(); sound.play(path: clip.path, seconds: 0); return }
                    movie.toggle()
                    if movie.playing { sound.play(path: clip.path, seconds: movie.position) } else { sound.pause() }
                }
                Slider(value: Binding(get: { movieScrub ?? movie.position }, set: { movieScrub = $0 }),
                       in: 0 ... max(0.1, movieDuration)) { editing in
                    guard !editing, let target = movieScrub else { return }
                    movie.seek(to: target)
                    sound.seek(to: target)
                    if movie.playing { sound.resume() }
                    movieScrub = nil
                }
                .controlSize(.small)
                .tint(Theme.Signal.fill)
                Text(String(format: "%.1f / %.1f s", movieScrub ?? movie.position, movieDuration))
                    .font(.system(size: 10, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(width: 96, alignment: .trailing)
                muteButton
            }
        case .still:
            HStack { Spacer() }.frame(height: 30)
        }
    }

    private var muteButton: some View {
        playerButton(muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                     help: muted ? "Sound off. Click to hear the clip's audio" : "Click to mute") {
            muted.toggle()
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch media {
        case .live:
            lookButton
        case .movie:
            MonoLabel(text: "\(Int(pixelSize.width))×\(Int(pixelSize.height)) PREVIEW"
                      + (clip.isStock ? "" : (model.showLog ? " · LOG" : " · REC709")), size: 9.5, tracking: 0.08)
        case .still:
            MonoLabel(text: still == nil ? "LOADING…" : "\(Int(pixelSize.width))×\(Int(pixelSize.height))",
                      size: 9.5, tracking: 0.08)
        }
    }

    /// Full or half decode resolution. Half decodes a quarter of the pixels, for smoother playback on a long
    /// clip; 100% then means a pixel of the half-size picture.
    private var resolutionPicker: some View {
        ApertureSegmented(options: [(false, "Full"), (true, "Half")], selection: $halfSize)
            .help(halfSize ? "Decoding at half resolution: smoother on a long clip"
                           : "Decoding every pixel. Half is smoother on a long clip")
    }

    private var zoomButton: some View {
        Button(zoom == nil ? "100%" : "Fit") {
            zoom = zoom == nil ? 1 : nil
        }
        .buttonStyle(SheetButtonStyle(kind: .plain))
        .help(zoom == nil ? "See real pixels: 100%, then drag to look around (Z, or double-click the picture)"
                          : "Back to the whole picture (Z)")
    }

    /// Over the picture while the grey picker is armed: what to click, and the way out.
    private var pickerHint: some View {
        HStack(spacing: 10) {
            Image(systemName: "eyedropper").font(.system(size: 11))
            Text("Click something white or grey")
                .font(Theme.Typography.system(12))
            Button("Cancel") { model.develop.setPicking(false) }
                .buttonStyle(.plain)
                .font(Theme.Typography.system(12))
                .foregroundStyle(.white.opacity(0.7))
                .keyboardShortcut(.cancelAction)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Capsule().fill(Color.black.opacity(0.75)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
    }

    @ViewBuilder private var zoomBadge: some View {
        if let zoom {
            Menu {
                ForEach([1.0, 2.0, 4.0], id: \.self) { z in
                    Button("\(Int(z * 100))%") { self.zoom = z }
                }
                Button("Fit") { self.zoom = nil }
            } label: {
                MonoLabel(text: "\(Int(zoom * 100))%", size: 9.5, tracking: 0.08, ink: .white)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.6)))
        }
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

    private func playerButton(_ glyph: String, help: String, disabled: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? Theme.Text.tertiary : Theme.Text.primary)
                .frame(width: 32, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.Surface.field))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.Surface.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }
}

/// A picture that fits its frame, or sits at a real-pixel zoom (1 = one image pixel per screen pixel) and is
/// dragged around. Double-click toggles between fit and 100% at the point clicked.
struct ZoomStage<Content: View>: View {
    let pixels: CGSize
    @Binding var zoom: Double?
    /// The image point (0…1 on each axis) at the centre of the frame.
    @Binding var focus: CGPoint
    /// Set while the grey picker is armed: a click picks that point instead of zooming.
    var pick: ((CGPoint) -> Void)?
    @ViewBuilder let content: () -> Content
    @Environment(\.displayScale) private var displayScale
    @State private var dragFrom: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let fit = min(geo.size.width / pixels.width, geo.size.height / pixels.height)
            let perPixel = zoom.map { $0 / displayScale } ?? fit
            let size = CGSize(width: pixels.width * perPixel, height: pixels.height * perPixel)
            let f = clamped(focus, size: size, frame: geo.size)
            content()
                .frame(width: size.width, height: size.height)
                .position(x: geo.size.width / 2 + (0.5 - f.x) * size.width,
                          y: geo.size.height / 2 + (0.5 - f.y) * size.height)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    if let p = PicturePoint.at(tap.location, frame: geo.size, size: size, focus: f) { pick?(p) }
                }, including: pick != nil ? .all : .subviews)
                .gesture(SpatialTapGesture(count: 2).onEnded { tap in
                    if zoom == nil {
                        // The point under the pointer comes to the middle at 100%.
                        let ox = (geo.size.width - size.width) / 2, oy = (geo.size.height - size.height) / 2
                        focus = CGPoint(x: min(1, max(0, (tap.location.x - ox) / size.width)),
                                        y: min(1, max(0, (tap.location.y - oy) / size.height)))
                        zoom = 1
                    } else {
                        zoom = nil
                        focus = CGPoint(x: 0.5, y: 0.5)
                    }
                }, including: pick == nil ? .all : .subviews)
                .simultaneousGesture(DragGesture(minimumDistance: 2).onChanged { drag in
                    guard zoom != nil else { return }
                    let start = dragFrom ?? f
                    if dragFrom == nil { dragFrom = f }
                    focus = clamped(CGPoint(x: start.x - drag.translation.width / size.width,
                                            y: start.y - drag.translation.height / size.height),
                                    size: size, frame: geo.size)
                }.onEnded { _ in dragFrom = nil })
                .onContinuousHover { phase in
                    switch phase {
                    case .active: (pick != nil ? NSCursor.crosshair : zoom != nil ? .openHand : .arrow).set()
                    case .ended: NSCursor.arrow.set()
                    }
                }
        }
        .clipped()
    }

    /// Keeps the picture covering the frame: no dragging it off into black.
    private func clamped(_ p: CGPoint, size: CGSize, frame: CGSize) -> CGPoint {
        func axis(_ v: CGFloat, _ content: CGFloat, _ view: CGFloat) -> CGFloat {
            guard content > view else { return 0.5 }
            let half = view / 2 / content
            return min(1 - half, max(half, v))
        }
        return CGPoint(x: axis(p.x, size.width, frame.width), y: axis(p.y, size.height, frame.height))
    }
}
