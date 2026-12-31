import AppKit
import MCRAWCore
import SwiftUI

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
    /// The frame under the pointer while the ruler is dragged; the seek waits for the release.
    @State private var scrub: Int?
    @State private var halfSize = false
    @AppStorage("expandedViewerTab") private var tabChoice = Tab.review.rawValue
    @State private var showExport = false
    @State private var trimming: TrimRequest?
    @State private var zoom: Double?          // nil: fit; else image pixels per screen pixel (1 = 100%)
    @State private var focus = CGPoint(x: 0.5, y: 0.5)
    /// Mirrors `DevelopState.picking`, so a slider drag does not redraw the whole sheet.
    @State private var picking = false
    /// Whether the picture is shown flat, or before its grade. Mirrored for the same reason.
    @State private var flat = false
    @State private var before = false
    /// Whether the film has one of its slow effects on.
    @State private var filmEffects = false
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
        case .mcraw, .mcrawMovie, .mlv: return .live
        }
    }

    private var title: String { (clip.path as NSString).lastPathComponent }

    private var subtitle: String {
        let size = "\(clip.width) × \(clip.height)"
        if media == .still { return "Still · \(size)" }
        return "\(clip.kind.rawValue.uppercased()) · \(size) · \(clip.numFrames.formatted()) frames"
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
            // The seam between the two halves of the body.
            HStack(spacing: 0) {
                Rectangle().fill(HW.line).frame(width: 1)
                Rectangle().fill(HW.catchlight).frame(width: 1)
            }
            column
                .frame(width: Self.columnWidth)
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 16)
        }
        .frame(width: 980 + Self.columnWidth + 38, height: 800)
        .modifier(ViewerKeys { key in
            switch key {
            case .cull(let action): cull(action)
            case .previous: step(to: previous)
            case .next: step(to: next)
            case .zoom: zoom = zoom == nil ? 1 : nil
            case .mark(let key): mark(key)
            }
        })
        .onAppear {
            live.isMuted = muted
            sound.isMuted = muted
            // The library on Log opens on Log.
            flat = model.previewLook == .log
            model.develop.showLog = flat
            // Review acts on the selection: make it this clip and only this one.
            if model.selection != clip.id || model.selectedIds.count > 1 { model.selectOnly(clip.id) }
            open()
        }
        .onChange(of: muted) { _, new in live.isMuted = new; sound.isMuted = new }
        .onChange(of: halfSize) { _, _ in if media == .live { live.resize(maxWidth: playWidth) } }
        // The look is app-wide: a change made here, in the toolbar or in the inspector re-renders this
        // player too (live on Metal, or a re-decode of the frame on screen), through the clip's grade.
        .onChange(of: model.activeLook) { _, _ in if media == .live { live.look = liveLook } }
        .onChange(of: flat) { _, _ in if media == .live, !develops { live.look = liveLook } }
        .onReceive(model.develop.$showLog) { flat = $0 }
        .onReceive(model.develop.$showBefore) { before = $0 }
        .onChange(of: model.showLog) { _, _ in if media == .movie { openMovie(at: movie.position) } }
        .onReceive(model.develop.$picking) { picking = $0 }
        .onReceive(model.develop.$grade.combineLatest(FilmShelf.shared.$status).map { g, _ in g.activeFilm }) { filmChanged($0) }
        .onChange(of: part) { _, new in
            live.range = new
            movie.part = MovieHero.seconds(new, fps)
        }
        .onChange(of: tabChoice) { _, _ in model.develop.setPicking(false) }
        .onDisappear { close(); model.develop.showLog = false }
    }

    private func filmChanged(_ film: Film?) {
        let shown = film.flatMap { FilmShelf.shared.trouble(with: $0) == nil ? $0 : nil }
        live.fullWhenPaused = shown != nil
        let effects = shown?.hasEffects ?? false
        guard filmEffects != effects else { return }
        filmEffects = effects
        if effects { halfSize = true }   // none of them keeps up at full size
    }

    // MARK: side column

    private var column: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewerTabs(develop: model.develop, tab: tab, develops: develops, reason: noDevelopReason) { tabChoice = $0.rawValue }
            switch tab {
            case .review:
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        // The title already counts the frames.
                        DotReadouts(items: Readouts.of(current).filter { $0.label != "Frames" })
                        ReviewBlock(clip: current, model: model, bulk: InspectorBulk(count: 1, clips: [current]),
                                    headed: false)
                        cullingHint
                    }
                }
            case .develop:
                DevelopPanel(clip: clip, model: model, develop: model.develop, half: halfSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The keys, where somebody culling looks for them.
    private var cullingHint: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Keyboard").font(Theme.Typography.system(13, weight: Theme.Typography.weightMedium)).foregroundStyle(HW.ink2)
                .padding(.leading, 4)
                .padding(.bottom, 2)
            ForEach([(["P"], "Pick, then the next clip"), (["X"], "Reject, then the next clip"),
                     (["U"], "Clear the flag"), (["←", "→"], "Previous or next clip"), (["Z"], "Real pixels, or the whole picture"),
                     (["I", "O"], "Mark the in or out point"), (["⇧", "I"], "Go to the in point; ⇧O to the out")],
                    id: \.1) { keys, what in
                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        ForEach(keys, id: \.self) { key in
                            Text(key).font(Theme.Typography.system(11)).foregroundStyle(HW.ink)
                                .frame(width: 19, height: 19)
                                .background(KeyFace(radius: 4).padding(1))
                        }
                    }
                    .frame(width: 44, alignment: .leading)
                    Text(what).font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                }
                .padding(.leading, 4)
                .accessibilityElement(children: .combine)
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
        scrub = nil
        focus = CGPoint(x: 0.5, y: 0.5)
        model.click(target)   // the library follows, and an inline preview of another clip stops
        open()
    }

    private func open() {
        if AppSnapshot.active { model.viewerMark = { mark($0) } }
        live.range = part
        movie.part = MovieHero.seconds(part, fps)
        movie.onRound = { [weak sound] in sound?.play(path: clip.path, seconds: $0) }
        switch media {
        case .live:
            if develops { model.develop.attachSheet(live, clip: clip) }
            if AppSnapshot.active, AppSnapshot.armPicker { model.develop.setPicking(true) }
            if FileManager.default.fileExists(atPath: clip.path) { start() }
        case .movie:
            openMovie(at: movie.part?.lowerBound ?? 0)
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

    /// Of the picture as it is shown, so an upright clip is halved from its short side.
    private var playWidth: Int { halfSize ? max(320, (rotation % 180 == 0 ? clip.width : clip.height) / 2) : 0 }

    private func start() {
        live.play(path: clip.path, width: clip.width, height: clip.height,
                  fps: clip.fps ?? 24, frameCount: clip.numFrames, rotation: rotation,
                  look: liveLook,
                  maxWidth: playWidth, input: clip.logProfile)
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
            HStack(spacing: 8) {
                titleScreen
                HWKey(icon: .prev, name: "Previous clip", keys: "←", iconSize: 16, width: 38, height: 36) { step(to: previous) }
                    .disabled(previous == nil)
                HWKey(icon: .next, name: "Next clip", keys: "→", iconSize: 16, width: 38, height: 36) { step(to: next) }
                    .disabled(next == nil)
                Button("Close") {
                    close()
                    dismiss()
                }
                .buttonStyle(SheetButtonStyle(kind: .plain))
                .keyboardShortcut(picking ? nil : .cancelAction)   // Escape puts the picker away first
                .padding(.leading, 6)
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 12)

            if let dng = model.dngNotice, dng.clipID == clip.id {
                DNGNoticeBar(notice: dng) { model.dngNotice = nil }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 10)
            }

            ZoomStage(pixels: pixelSize, zoom: $zoom, focus: $focus,
                      pick: picking && media == .live ? { model.develop.pickGrey(at: $0) } : nil) { viewer }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(HW.screenEdge, lineWidth: 1))
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.11)).offset(y: 1))
                .overlay(alignment: .top) { if picking { pickerHint.padding(10) } }
                .overlay(alignment: .topLeading) { if media == .live, flat || before { viewTag(flat ? "LOG" : "BEFORE").padding(12).allowsHitTesting(false) } }
                .padding(.horizontal, 22)

            VStack(spacing: 10) {
                if media != .still { timeline }
                controls
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .frame(width: 980)
    }

    // MARK: title

    /// What is open, in the colour of where it is, and its place in the view.
    private var titleScreen: some View {
        let name = (title as NSString).deletingPathExtension, colour = model.lineColour(clip.volume)
        return HStack(spacing: 12) {
            if DotFont.canShow(name) {
                DotText(text: DotFont.fitted(name, room: 190), pitch: 2.2, colour: colour)
            } else {
                Text(name).font(Theme.Typography.mono(14, weight: 600)).foregroundStyle(colour).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Text(subtitle).font(Theme.Typography.mono(10.5)).foregroundStyle(HW.lampDim).lineLimit(1).layoutPriority(1)
            if let index {
                HStack(spacing: 2) {
                    DotText(text: "\(index + 1)", pitch: 2.2, ghosts: false)
                    DotText(text: "/\(model.clips.count)", pitch: 2.2, colour: HW.lampDim, ghosts: false)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .screen()
        .hint(Hint(title: title, detail: model.displayVolume(clip.volume)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(subtitle)" + (index.map { ", clip \($0 + 1) of \(model.clips.count)" } ?? ""))
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: time

    private var fps: Double { clip.fps ?? 24 }
    private var frameCount: Int { media == .movie ? max(clip.numFrames, Int(movieDuration * fps)) : clip.numFrames }
    private var frame: Int {
        scrub ?? (media == .movie ? Int((movie.position * fps).rounded()) : live.currentFrame)
    }

    private var timeline: some View {
        HStack(spacing: 8) {
            DotText(text: InspectorFormat.timecode(frame: frame, fps: fps), pitch: 3.2)
                .padding(.horizontal, 10)
                .frame(height: 46)
                .screen(radius: 7)
                .hint(Hint(title: "Frame \((min(frame, max(0, frameCount - 1)) + 1).formatted()) of \(max(1, frameCount).formatted())"))
            DotRuler(frames: frameCount, fps: fps, position: frame,
                     scrub: { new in
                         scrub = new
                         if media == .live { live.previewScrub(new) }
                     },
                     seek: media == .movie && movieDuration <= 0 ? nil : { seek(to: $0) },
                     part: part, mark: { f, first in model.mark(clip, first ? .start(f) : .end(f)) })
        }
    }

    private var part: ClosedRange<Int>? { model.part(of: clip) }

    private func mark(_ key: MarkKey) {
        switch key {
        case .markIn: model.mark(clip, .start(frame))
        case .markOut: model.mark(clip, .end(frame))
        case .goIn: seek(to: part?.lowerBound ?? 0)
        case .goOut: seek(to: part?.upperBound ?? max(0, frameCount - 1))
        case .clear: model.mark(clip, .clear)
        }
    }

    /// In, Out and Clear, and how much of the clip they leave.
    private var markKeys: some View {
        HStack(spacing: 6) {
            HWWordKey(title: "In", help: "Mark the in point at this frame (I)", height: 30) { mark(.markIn) }
            HWWordKey(title: "Out", help: "Mark the out point at this frame (O)", height: 30) { mark(.markOut) }
            if let part {
                HWWordKey(title: "Clear", help: "Use the whole clip again (⌥X)", height: 30) { mark(.clear) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(format: "%.1f s", Double(part.count) / fps)).foregroundStyle(HW.lamp)
                    Text(String(format: "of %.1f s", Double(frameCount) / fps)).foregroundStyle(HW.ink2)
                }
                .font(Theme.Typography.mono(10.5))
                .fixedSize()
                .hint("The marked part, \(part.count.formatted()) frames. Playback, export and Resolve use this part. The file is not cut")
                if clip.kind == .mcraw {
                    HWWordKey(title: "Trim…", help: "Make a smaller RAW of just this part", height: 30) {
                        live.pause()
                        trimming = TrimRequest(ids: [clip.id])
                    }
                    .disabled(model.isOffline(clip) || model.moveProgress != nil || model.offloadRunning)
                    .sheet(item: $trimming) { request in
                        TrimSheet(ids: request.ids, model: model) { gone in
                            // The viewer has nothing to show once its recording is in the Trash.
                            if gone.contains(clip.path) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { dismiss() } }
                        }
                        .apertureSheet()
                    }
                }
            }
        }
        .padding(.leading, 6)
    }

    private func seek(to target: Int) {
        if media == .live {
            live.seek(to: target)
        } else {
            movie.seek(to: Double(target) / fps)
            sound.seek(to: Double(target) / fps)
            if movie.playing { sound.resume() }
        }
        scrub = nil
    }

    // MARK: keys

    private var controls: some View {
        HStack(spacing: 6) {
            switch media {
            case .live:
                playKey(playing: live.isPlaying, ended: false) { live.togglePlayback() }
                HWKey(icon: .stop, name: "Stop", help: "Stop and return to the first frame", cap: .round, iconSize: 14, height: 36) {
                    live.pause()
                    live.seek(to: part?.lowerBound ?? 0)   // paused, so it rests on the frame it finds
                }
                soundKey
                logKey.padding(.leading, 8)
                markKeys
            case .movie:
                playKey(playing: movie.playing, ended: movie.finished) {
                    if movie.finished { movie.replay(); sound.play(path: clip.path, seconds: movie.part?.lowerBound ?? 0); return }
                    movie.toggle()
                    if movie.playing { sound.play(path: clip.path, seconds: movie.position) } else { sound.pause() }
                }
                soundKey
                if !clip.marksKey.isEmpty { markKeys }
            case .still:
                EmptyView()
            }
            Spacer(minLength: 8)
            if media == .live { resolutionPicker }
            zoomPicker
            if develops || clip.kind == .mcraw {
                HStack(spacing: 0) {
                    if clip.kind == .mcraw {
                        HWKey(icon: .still, name: "Save a DNG still",
                              help: model.develop.grade.isDefault || model.develop.clipId != clip.id
                                  ? "The frame on screen as a full-frame DNG, saved where Settings says"
                                  : "The frame on screen as a full-frame DNG carrying this grade, saved where Settings says",
                              tone: .tileStill, width: 48) { model.exportDNG(clip, frame: live.currentFrame) }
                            .disabled(model.isOffline(clip))
                    }
                    if develops {
                        HWKey(icon: .movie, name: "Export a graded movie",
                              help: "Share, Edit or Archive, saved where Settings says", tone: .tile, width: 48) { showExport = true }
                            .disabled(model.isOffline(clip))
                            .popover(isPresented: $showExport, arrowEdge: .top) {
                                ExportOptionsView(count: 1, marked: model.markedSummary([clip.id]), onExport: { markedOnly in
                                    showExport = false
                                    live.pause()   // one decoder at a time
                                    model.exportGraded([clip.id], markedOnly: markedOnly)
                                }, onCancel: { showExport = false })
                            }
                    }
                }
                .padding(3)
                .glass()
                .screen()
                .padding(.leading, 4)
            }
        }
        .frame(height: 44)
    }

    private func playKey(playing: Bool, ended: Bool, action: @escaping () -> Void) -> some View {
        HWKey(icon: playing ? .pause : ended ? .refresh : .play, name: playing ? "Pause" : ended ? "Play again" : "Play", keys: "⌘Y",
              tone: .time, cap: .round, on: playing, iconSize: 18, height: 40, action: action)
    }

    private var soundKey: some View {
        HWKey(icon: .sound, name: muted ? "Sound is off" : "Sound is on",
              help: muted ? "Click to hear the clip's audio" : "Click to mute", cap: .round, iconSize: 16, height: 36, struck: muted) { muted.toggle() }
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

    /// Full or half decode resolution. Half decodes a quarter of the pixels, for smoother playback on a long
    /// clip; 100% then means a pixel of the half-size picture.
    private var resolutionPicker: some View {
        ApertureSegmented(options: [(false, "Full"), (true, "Half")], selection: $halfSize, segmentWidth: 44)
            .hint(Hint(title: "Decode size", detail: halfSize ? "Half resolution: smoother on a long clip"
                           : "Every pixel. Half is smoother on a long clip"))
    }

    private var zoomPicker: some View {
        ApertureSegmented(options: [(Double?.none, "Fit"), (1, "100%"), (2, "200%"), (4, "400%")], selection: $zoom, segmentWidth: 46)
            .hint(Hint(title: "Zoom", keys: "Z", detail: "100% shows real pixels. Drag to look around; double-click the picture to go in and out"))
    }

    /// Over the picture while the grey picker is armed: what to click, and the way out.
    private var pickerHint: some View {
        HStack(spacing: 10) {
            HWIconView(icon: .dropper, size: 15)
            Text("Click something white or grey")
                .font(Theme.Typography.system(12))
            Button { model.develop.setPicking(false) } label: { Text("Cancel").font(Theme.Typography.system(12)).padding(.horizontal, 9) }
                .buttonStyle(HWKeyStyle(height: 24))
                .keyboardShortcut(.cancelAction)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .screen()
    }

    /// The clip flat, as recorded. A view, not a look: nothing about the clip changes.
    private var logKey: some View {
        HWWordKey(title: "Log", help: flat ? "Back to the clip's colour" : "See the flat picture, as recorded. Only a way to look at it", on: flat, height: 32) {
            model.develop.showLog.toggle()
        }
    }

    /// Over the picture while it is not the clip as it will be exported.
    private func viewTag(_ text: String) -> some View {
        DotText(text: text, pitch: 2, ghosts: false).padding(.horizontal, 10).frame(height: 28).screen()
            .accessibilityLabel(text == "LOG" ? "Showing the flat log picture" : "Showing the clip before its grade")
    }

    /// What the live player shows now.
    private var liveLook: ResolvedLook {
        develops ? model.develop.look(for: clip, fallback: model.activeLook, inDevelop: true)
            : flat ? ResolvedLook.flatLog() ?? .log : model.activeLook.source == .log ? .standard : model.activeLook
    }
}

/// REVIEW and DEVELOP, in lamps. Develop is dark for a clip it cannot grade, and says why. The right end says
/// whether the clip has been developed.
private struct ViewerTabs: View {
    @ObservedObject var develop: DevelopState
    let tab: ExpandedPlayerSheet.Tab
    let develops: Bool
    let reason: String
    let choose: (ExpandedPlayerSheet.Tab) -> Void

    var body: some View {
        HStack(spacing: 4) {
            stop(.review, "REVIEW", enabled: true, help: Hint(title: "Review", detail: "Rating, label, Pick and Reject, tags and a note"))
            stop(.develop, "DEVELOP", enabled: develops,
                 help: Hint(title: "Develop", detail: develops ? "White balance, tone and colour for this clip" : reason))
            Spacer(minLength: 0)
            if develops {
                Text(develop.grade.isDefault ? "As shot" : "Edited")
                    .font(Theme.Typography.mono(10.5))
                    .foregroundStyle(develop.grade.isDefault ? HW.lampDim : HW.accent)
            }
        }
        .padding(.leading, 5)
        .padding(.trailing, 11)
        .frame(height: 40)
        .screen()
    }

    private func stop(_ which: ExpandedPlayerSheet.Tab, _ word: String, enabled: Bool, help: Hint) -> some View {
        let on = tab == which
        return Button { choose(which) } label: {
            VStack(spacing: 5) {
                DotText(text: word, pitch: 2, colour: on ? HW.lamp : HW.lampDim, ghosts: false)
                Rectangle().fill(on ? HW.lamp : HW.lampTrack.opacity(0.5)).frame(height: 2)
            }
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .hint(help)
        .accessibilityLabel(word.capitalized)
        .accessibilityAddTraits(on ? .isSelected : [])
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
