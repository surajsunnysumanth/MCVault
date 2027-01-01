import AppKit
import Combine
import MCRAWCore
import SwiftUI

/// Develop, test build: the selected clip's grade, edited in the inspector and played live.
///
/// The grade compiles to one cube (`GradeCube`) that the preview plays as its look, so what the sliders show
/// is what an export will render. A playing Metal preview swaps the table on the next frame; a paused one
/// re-renders the frame on screen, so changes are applied at most every `pausedInterval` while dragging.
@MainActor
final class DevelopState: ObservableObject {
    @Published private(set) var clipId: Int64?
    @Published private(set) var grade = Grade()
    @Published private(set) var colour: CameraColour?
    /// Holding Before shows the clip without its grade.
    @Published var showBefore = false {
        didSet { if showBefore != oldValue { if showBefore { showLog = false }; push() } }
    }
    /// The player shows the clip flat, as recorded. A way to look at it: nothing is stored.
    @Published var showLog = false {
        didSet { if showLog != oldValue { if showLog { showBefore = false }; push() } }
    }

    /// The grey picker is armed: the next click on the picture sets the white balance.
    @Published private(set) var picking = false
    /// Why the last Auto or pick changed nothing, shown under the control that was used.
    @Published private(set) var problem: (tool: AutoTool, text: String)?

    /// The copied grade, and the clip it came from (for the panel's "copied from" line).
    @Published private(set) var clipboard: Grade?
    @Published private(set) var clipboardSource = ""
    /// Whether a paste carries white balance. Off by default: clips shot under other light need their own.
    @Published var pasteWhiteBalance = false

    private var fingerprint = ""
    /// The clip's own log when it is a DirectLog movie; its grade's table is built for that.
    private(set) var input: DirectLogCST.Profile?
    private weak var model: LibraryModel?
    private var cubeURL: URL?
    private var counter = 0
    private var saveWork: DispatchWorkItem?
    private var posterWork: DispatchWorkItem?
    private var settleWork: DispatchWorkItem?
    private var pushWork: DispatchWorkItem?
    private var lastPush = Date.distantPast
    static let pausedInterval = 0.3

    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-develop", isDirectory: true)

    private var filmWatch: AnyCancellable?

    func attach(_ model: LibraryModel) {
        self.model = model
        // The plug-in stopped, went or came back: a clip with a film is drawn again, and so are the thumbnails.
        filmWatch = FilmShelf.shared.$status.map(Self.canDraw).removeDuplicates().dropFirst().sink { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.grade.finish == .film { self.fillFilm(); self.push() }
                self.model?.refreshGradedPosters()
            }
        }
    }

    static func canDraw(_ s: FilmPlugin.Status) -> Bool {
        switch s { case .installed, .ready: true; case .missing, .stopped: false }
    }

    /// Puts this clip on a film stock, or on another one with the settings it has.
    func choose(_ film: Film) {
        showBefore = false
        showLog = false
        update { $0.film = $0.film?.changed(to: film) ?? film; $0.finish = .film }
    }

    func choose(look id: String) {
        showBefore = false
        showLog = false
        update { $0.lookID = id; $0.finish = .look }
    }

    /// What gives this clip its colour, with the library's look filled in for a clip that has no choice of its own.
    var finish: Grade.Finish { grade.finish ?? (model?.activeLook.userID == nil ? .standard : .look) }
    var lookID: String? { grade.finish == .look ? grade.lookID : model?.activeLook.userID }

    func choose(_ finish: Grade.Finish) {
        showBefore = false
        showLog = false
        let usable = model?.userLooks.first(where: \.isSelectable)?.id
        update { g in
            if finish == .look, g.lookID == nil { g.lookID = lookID ?? usable }
            g.finish = finish
        }
        if finish == .film { FilmShelf.shared.load(); fillFilm() }
    }

    /// Film chosen for the first time starts on a stock, as soon as the plug-in has said what it has.
    func fillFilm() {
        guard grade.finish == .film, grade.film == nil, let c = FilmShelf.shared.status.catalogue else { return }
        let all = FilmCatalogue.Shelf.allCases.flatMap { c.films(on: $0) }
        guard let film = all.first(where: { $0.stock == "Kodak Portra 400" }) ?? all.first else { return }
        update { $0.film = film }
    }

    func setLookStrength(_ v: Double) {
        let id = lookID
        update { $0.lookStrength = v; $0.lookID = id; $0.finish = .look }
    }

    /// The frame on screen and its light, for the pictures of film stocks.
    var frameSource: (tap: FrameTap, frame: Int, grade: Grade, colour: CameraColour?, input: DirectLogCST.Profile?)? {
        sheetPlayer.map { ($0.tap, $0.currentFrame, grade, colour, input) }
    }

    /// Loads the clip's stored grade and camera profile. Cheap: one catalogue row and the container header.
    func load(_ clip: Clip) {
        guard clip.id != clipId else { return }
        flushSave()
        clipId = clip.id
        fingerprint = clip.gradeKey
        input = clip.logProfile
        showBefore = false
        picking = false
        problem = nil
        grade = ((try? model?.catalog?.grade(fingerprint: clip.gradeKey)) ?? nil) ?? Grade()
        colour = clip.kind == .mcraw ? CameraColour.load(url: URL(fileURLWithPath: clip.path)) : nil
    }

    /// The look a preview of `clip` should start with: its grade when it has one, else the app's look.
    /// `inDevelop`: the player beside the Develop panel, which shows the grade's starting point (the raw
    /// base) even before anything is changed, so the first slider move does not jump.
    func look(for clip: Clip, fallback: ResolvedLook, inDevelop: Bool = false) -> ResolvedLook {
        guard clip.canDevelop else { return fallback }
        if clip.id != clipId { load(clip) }
        if inDevelop, showLog { return flat }
        if !inDevelop, fallback.source == .log { return libraryLog }
        guard !showBefore, inDevelop || !grade.followsLibrary else { return plain(fallback) }
        return makeLook(fallback: fallback) ?? plain(fallback)
    }

    /// The clip without its grade. The app's looks are Apple Log tables, wrong for a DirectLog movie's own
    /// log, so a movie shows its plain conversion instead.
    private func plain(_ fallback: ResolvedLook) -> ResolvedLook {
        input.flatMap(ResolvedLook.directLog) ?? (fallback.source == .log ? .standard : fallback)
    }

    /// The recording's own values, untouched.
    private var flat: ResolvedLook { ResolvedLook.flatLog() ?? .log }
    /// The library's LOG, for raw as it has always played (`StillLook`).
    private var libraryLog: ResolvedLook { input == nil ? .log : flat }

    func copy(_ grade: Grade, from name: String) {
        clipboard = grade
        clipboardSource = name
    }

    /// Another path wrote this clip's grade (a paste or an undo): show and play the stored one.
    func reloadIfShowing(fingerprints: Set<String>) {
        guard clipId != nil, fingerprints.contains(fingerprint) else { return }
        saveWork?.cancel()
        saveWork = nil
        grade = ((try? model?.catalog?.grade(fingerprint: fingerprint)) ?? nil) ?? Grade()
        push()
    }

    /// The clip open in the expanded player, if any: Copy and Paste in the menu act on it first.
    var sheetClip: Int64? { sheetPlayer == nil ? nil : sheetClipId }

    func update(_ change: (inout Grade) -> Void) {
        var g = grade
        change(&g)
        g = g.clamped()
        guard g != grade else { return }
        grade = g
        scheduleSave()
        pushThrottled()
    }

    // MARK: auto

    enum AutoTool { case white, exposure }

    /// Arms or puts away the grey picker. The clip pauses first: nobody can aim at a moving grey.
    func setPicking(_ on: Bool) {
        guard picking != on else { return }
        problem = nil
        if on { sheetPlayer?.hold() }
        picking = on
    }

    func pickGrey(at point: CGPoint) {
        guard picking else { return }
        judge(.white, exact: true) { frame, _, colour, input in
            guard let p = frame.average(at: point.x, point.y) else { throw AutoGrade.Failure.nothingNeutral }
            let w = try AutoGrade.white(grey: p, colour: colour, input: input)
            return { $0.temperature = w.temperature; $0.tint = w.tint }
        }
    }

    func autoWhite() {
        setPicking(false)
        judge(.white) { frame, _, colour, input in
            let w = try AutoGrade.white(of: frame, colour: colour, input: input)
            return { $0.temperature = w.temperature; $0.tint = w.tint }
        }
    }

    func autoExposure() {
        judge(.exposure) { frame, grade, colour, input in
            let ev = try AutoGrade.exposure(of: frame, grade: grade, colour: colour, input: input)
            return { $0.exposure = ev }
        }
    }

    /// Reads the frame on screen off the main thread and applies what `work` makes of it. A failure leaves the
    /// grade alone and says why; a picker stays armed for another try.
    private func judge(_ tool: AutoTool, exact: Bool = false,
                       _ work: @escaping @Sendable (FrameSample, Grade, CameraColour?, DirectLogCST.Profile?) throws -> (inout Grade) -> Void) {
        problem = nil
        guard let player = sheetPlayer, let id = clipId else { return }
        let tap = player.tap, shown = exact ? player.currentFrame : nil
        let (grade, colour, input) = (self.grade, self.colour, self.input)
        Task { @MainActor [weak self] in
            let answer = await Task.detached(priority: .userInitiated) { () -> Result<(inout Grade) -> Void, Error>? in
                guard let frame = tap.sample(frame: shown) else { return nil }
                return Result { try work(frame, grade, colour, input) }
            }.value
            guard let self, self.clipId == id else { return }
            switch answer {
            case .success(let change):
                self.picking = false
                // The sliders should show what changed, not the ungraded Before.
                self.showBefore = false
                self.update(change)
            case .failure(let error):
                self.problem = (tool, (error as? AutoGrade.Failure)?.description ?? "\(error)")
            case nil:
                self.problem = (tool, "This frame is still loading. Try again in a moment.")
            }
        }
    }

    func reset() {
        problem = nil
        showLog = false
        // Standard, also while the library plays a look.
        let standard: Grade.Finish? = model?.activeLook.userID == nil ? nil : .standard
        update { $0 = Grade(); $0.finish = standard }
    }

    /// The look changed in the Look Library: rebuild with the new one.
    func lookChanged() { push() }

    // MARK: applying

    /// The expanded player showing this clip, registered by the sheet while it is open.
    private weak var sheetPlayer: LivePlayerController?
    var playerForSnapshot: LivePlayerController? { sheetPlayer }
    private var sheetClipId: Int64?

    func attachSheet(_ player: LivePlayerController, clip: Clip) {
        if clip.id != sheetClipId { FilmShelf.shared.forget() }
        load(clip)
        sheetPlayer = player
        sheetClipId = clip.id
    }

    func detachSheet(_ player: LivePlayerController) {
        guard sheetPlayer === player else { return }
        flushSave()
        picking = false
        sheetPlayer = nil
        sheetClipId = nil
    }

    /// Every player currently showing the clip being developed.
    private var players: [LivePlayerController] {
        guard let model, let id = clipId else { return [] }
        var out: [LivePlayerController] = []
        if let sheetPlayer, sheetClipId == id { out.append(sheetPlayer) }
        if model.previewClipId == id, let inline = model.livePreview { out.append(inline) }
        return out
    }

    private func pushThrottled() {
        let playing = players.contains { $0.isPlaying }
        if playing { push(); return }
        pushWork?.cancel()
        let wait = max(0, Self.pausedInterval - Date().timeIntervalSince(lastPush))
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.push() } }
        pushWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// While dragging: the 33³ draft, fast to build. Once the sliders rest: 65³, the table an export uses.
    private func push(final: Bool = false) {
        let targets = players
        guard let model, !targets.isEmpty else { return }
        lastPush = Date()
        let fallback = model.activeLook
        let size = final ? GradeCube.finalSize : GradeCube.draftSize
        let developing = showBefore ? plain(fallback) : (makeLook(fallback: fallback, size: size) ?? plain(fallback))
        for player in targets {
            // The Develop player always shows the grade; the library's own preview only a stored one.
            if player === sheetPlayer { player.look = showLog ? flat : developing }
            else { player.look = fallback.source == .log ? libraryLog : grade.followsLibrary ? plain(fallback) : developing }
        }
        settleWork?.cancel()
        guard !final, !showBefore, !showLog else { return }
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.push(final: true) } }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Builds the 33³ table and writes it under a fresh name: the renderers cache tables by path.
    private func makeLook(fallback: ResolvedLook, size: Int = GradeCube.finalSize) -> ResolvedLook? {
        var lookCube: CubeFile?
        // A film takes the place of a look; what plays where it cannot be drawn is the standard one.
        let g = grade.resolved(library: fallback.userID)
        if let id = g.lookID {
            let look = id == fallback.userID ? fallback : ResolvedLook.resolve(.user(id), library: model?.lookLibrary)
            if look.userID != nil, let url = look.cubeURL() { lookCube = try? LookTableCache.table(for: url) }
        }
        let (cube, local) = GradeRender.make(grade: g, colour: colour, look: lookCube, size: size, input: input)
        let film = g.film.flatMap { FilmShelf.shared.trouble(with: $0) == nil ? GradeRender.film(grade: g, colour: colour, size: size, input: input) : nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        counter += 1
        let url = Self.directory.appendingPathComponent("grade-\(ProcessInfo.processInfo.processIdentifier)-\(counter).cube")
        guard (try? cube.text().write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        if let old = cubeURL {
            // Kept one step behind: a paused preview may still be reading the previous file.
            let stale = old
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                LookTableCache.evict(stale)
                try? fm.removeItem(at: stale)
            }
        }
        cubeURL = url
        return ResolvedLook(source: .user(id: "grade-\(counter)", cube: url), name: "Grade", local: local, film: film)
    }

    // MARK: storing

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.flushSave() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func flushSave() {
        saveWork?.cancel()
        saveWork = nil
        guard !fingerprint.isEmpty, let model, let catalog = model.catalog else { return }
        guard (try? catalog.setGrade(grade, fingerprint: fingerprint)) != nil else { return }
        let graded = !grade.isDefault
        if graded != model.gradedFingerprints.contains(fingerprint) {
            if graded { model.gradedFingerprints.insert(fingerprint) } else { model.gradedFingerprints.remove(fingerprint) }
        }
        // The thumbnail follows once the sliders have rested: one poster render, not one per drag step.
        posterWork?.cancel()
        let fp = fingerprint
        let work = DispatchWorkItem { [weak model] in Task { @MainActor in model?.refreshGradedPosters(only: [fp]) } }
        posterWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }
}

// MARK: - The panel

/// The Develop column of the expanded player: one clip's grade, beside the picture it changes.
struct DevelopPanel: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    @ObservedObject var develop: DevelopState
    /// Whether the player shows this clip at half size.
    var half = false
    @ObservedObject private var shelf = FilmShelf.shared

    var body: some View {
        let g = develop.grade
        let asShotK = develop.colour?.asShot.temperature ?? 6500
        let asShotTint = develop.colour?.asShot.tint ?? 0
        let noColour = develop.colour == nil && develop.input == nil
        let filmed = g.activeFilm.map { shelf.trouble(with: $0) == nil } ?? false
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    ColourGroup(half: half, model: model, develop: develop, shelf: shelf) { label, value, range, rest, step, text, set in
                        row(label, value: value, range: range, origin: rest, step: step, text: text,
                            isDefault: abs(value - rest) < step / 2, reset: { set(rest) }, set: set)
                    }

                    group("White balance") {
                        HWKey(icon: .dropper, name: "Pick grey",
                              help: "Then click something white or grey in the picture, and the colour is set so that it has no tint",
                              on: develop.picking, iconSize: 15, width: 32, height: 24) { develop.setPicking(!develop.picking) }
                        HWKey(icon: .auto, name: "Auto white balance",
                              help: "Set temperature and tint from what looks grey in this frame. A starting point: adjust it from there",
                              iconSize: 15, width: 32, height: 24) { develop.autoWhite() }
                    } rows: {
                        row("Temperature", value: g.temperature ?? asShotK, range: 2000 ... 12000, origin: asShotK, step: 50,
                            ends: (HW.time, HW.amber), text: { String(format: "%.0f K", $0) }, isDefault: g.temperature == nil,
                            reset: { develop.update { $0.temperature = nil } }) { v in develop.update { $0.temperature = v } }
                        row("Tint", value: g.tint ?? asShotTint, range: -150 ... 150, origin: asShotTint, step: 1,
                            ends: (HW.pick, Color(nsColor: Theme.color("#ff6fd0"))),
                            text: { String(format: "%+.0f", $0) }, isDefault: g.tint == nil,
                            reset: { develop.update { $0.tint = nil } }) { v in develop.update { $0.tint = v } }
                    } note: {
                        if let p = develop.problem, p.tool == .white { warning(p.text) }
                        Text(develop.input != nil
                             ? "Recorded in the phone's white balance: temperature shifts from a nominal 6500 K, not a raw value."
                             : develop.colour == nil
                             ? "No camera profile in this clip: temperature shifts from a nominal 6500 K."
                             : String(format: "As shot %.0f K, tint %+.0f. A raw white balance: exact in a DNG export.",
                                      asShotK, asShotTint))
                    }

                    group("Light") {
                        HWKey(icon: .auto, name: "Auto exposure",
                              help: "Set Exposure from how bright this frame is. A starting point: adjust it from there",
                              iconSize: 15, width: 32, height: 24) { develop.autoExposure() }
                    } rows: {
                        slider("Exposure", \.exposure, range: Grade.exposureRange, step: 0.05, format: "%+.2f EV")
                        slider("Contrast", \.contrast)
                        slider("Highlights", \.highlights)
                        if !filmed { brightAreas(g) }   // the film has a shoulder of its own
                        slider("Shadows", \.shadows)
                        slider("Whites", \.whites)
                        slider("Blacks", \.blacks)
                    } note: {
                        if let p = develop.problem, p.tool == .exposure { warning(p.text) }
                        Text(filmed ? "These change the light before it reaches the film. Film softens bright areas itself."
                             : g.base == .raw ? "Soft keeps detail in skies and lamps."
                             : "Clipped cuts bright areas to white, as Resolve does. They can turn pink.")
                    }

                    group("Presence") {} rows: {
                        slider("Clarity", \.clarity)
                        slider("Vibrance", \.vibrance)
                        slider("Saturation", \.saturation)
                        toggle(g.base == .raw || filmed ? "Neutralise clipped colour" : "Neutralise when pulled down",
                               Binding(get: { g.neutraliseClipped > 0 },
                                       set: { on in develop.update { $0.neutraliseClipped = on ? 1 : 0 } }))
                            .disabled(noColour)
                            .hint(develop.input != nil
                                  ? "Takes the purple cast out of blown skies and lamps. DirectLog keeps no sensor data, so it goes by colour: turn it off for a bright magenta light"
                                  : g.base == .raw
                                  ? "Takes the purple cast out of areas the sensor clipped, which Soft shows instead of cutting to white"
                                  : "Takes the purple cast out of clipped skies and lamps while Exposure, Highlights or Whites pull them down")
                    } note: {}

                    group("Copy and paste") {} rows: {
                        toggle("Paste white balance too", $develop.pasteWhiteBalance)
                            .hint("Off: each clip keeps its own white balance. On: the copied temperature and tint go too")
                    } note: {
                        Text(develop.clipboard != nil ? "Copied from \(develop.clipboardSource)."
                             : "Copy this grade, then paste it on another clip here, or on a selection in the library.")
                    }

                    Text(develop.input.map { "Graded from the \($0.transferName) file as recorded. There is no raw data left for a DNG." }
                         ?? "A still saves the picture you see. Its DNG keeps the raw data and carries white balance and exposure for every "
                         + "developer, and the other sliders for Lightroom and Camera Raw. A DNG cannot hold a film or a LUT.")
                        .font(Theme.Typography.system(11.5))
                        .foregroundStyle(HW.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                .padding(.bottom, 8)
            }

            HStack(spacing: 6) {
                HWKey(icon: .gcopy, name: "Copy grade", short: "Copy", keys: "⇧⌘C",
                      help: g.isDefault ? "Nothing to copy: this clip is as shot" : "Copy this clip's grade", height: 34, named: true) { model.copyGrade(from: clip) }
                    .disabled(g.isDefault)
                HWKey(icon: .gpaste, name: "Paste grade", short: "Paste", keys: "⇧⌘V",
                      help: develop.clipboard == nil ? "Copy a grade first" : "Paste the copied grade onto this clip", height: 34, named: true) { model.pasteGrade(to: [clip.id]) }
                    .disabled(develop.clipboard == nil)
                HWKey(icon: .split, name: develop.showBefore ? "Show the grade" : "Show before", short: "Before",
                      help: "The clip as the library shows it ungraded. Click again to return", on: develop.showBefore, height: 34, named: true) {
                    develop.showBefore.toggle()
                }
                HWKey(icon: .reset, name: "Reset", short: "Reset",
                      help: g.isDefault ? "Nothing to reset: this clip is as shot" : "Back to as shot", height: 34, named: true) { develop.reset() }
                    .disabled(g.isDefault)
            }
        }
    }

    /// Soft (`Base.raw`): a highlight shoulder, everything the camera recorded inside display white. Clipped
    /// (`Base.standard`): Resolve's conversion, clipping 2.5 stops over grey.
    private func brightAreas(_ g: Grade) -> some View {
        HStack {
            Text("Bright areas").font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink)
            Spacer()
            ApertureSegmented(options: [(Grade.Base.raw, "Soft"), (Grade.Base.standard, "Clipped")],
                              selection: Binding(get: { g.base }, set: { b in develop.update { $0.base = b } }),
                              height: 26, segmentWidth: 72)
        }
        .padding(.vertical, 2)
        .hint("Soft: bright areas roll off gently, so everything the camera recorded stays visible. "
              + "Clipped: Apple Log to Rec.709 as Resolve shows it, cut to white 2.5 stops over grey")
    }

    /// A named screen of controls, its own keys beside the name.
    private func group<Tools: View, Rows: View, Note: View>(_ title: String, @ViewBuilder tools: () -> Tools,
                                                            @ViewBuilder rows: () -> Rows,
                                                            @ViewBuilder note: () -> Note) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Text(title).font(Theme.Typography.system(13, weight: Theme.Typography.weightMedium)).foregroundStyle(HW.ink2)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                tools()
            }
            .padding(.leading, 4)
            VStack(spacing: 6) { rows() }
                .padding(.horizontal, 11)
                .padding(.vertical, 10)
                .screen()
            VStack(alignment: .leading, spacing: 4) { note() }
                .font(Theme.Typography.system(11.5))
                .foregroundStyle(HW.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private func toggle(_ title: String, _ on: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink).accessibilityHidden(true)
            Spacer(minLength: 6)
            Toggle("", isOn: on).toggleStyle(HWSwitchStyle()).accessibilityLabel(title)
        }
        .frame(minHeight: 24)
    }

    private func warning(_ text: String) -> some View { Text(text).foregroundStyle(HW.amber) }

    private func slider(_ label: String, _ key: WritableKeyPath<Grade, Double>,
                        range: ClosedRange<Double> = Grade.toneRange, step: Double = 1,
                        format: String = "%+.0f") -> some View {
        let v = develop.grade[keyPath: key]
        return row(label, value: v, range: range, origin: 0, step: step,
                   text: { $0 == 0 ? "0" : String(format: format, $0) }, isDefault: v == 0,
                   reset: { develop.update { $0[keyPath: key] = 0 } }) { new in develop.update { $0[keyPath: key] = new } }
    }

    private func row(_ label: String, value: Double, range: ClosedRange<Double>, origin: Double, step: Double,
                     ends: (Color, Color)? = nil, text: (Double) -> String, isDefault: Bool, reset: @escaping () -> Void,
                     set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label).font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink).lineLimit(1)
                Spacer(minLength: 6)
                DotText(text: text(value), pitch: 1.6, colour: isDefault ? HW.lampDim : HW.lamp, ghosts: false)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: reset)
            .hint("Double-click to reset")
            .accessibilityHidden(true)
            LampSlider(label: label, value: value, range: range, origin: origin, step: step, text: text(value),
                       ends: ends, reset: reset, set: set)
        }
    }
}
