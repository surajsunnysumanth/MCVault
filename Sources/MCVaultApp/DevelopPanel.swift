import AppKit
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
        didSet { if showBefore != oldValue { push() } }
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

    func attach(_ model: LibraryModel) { self.model = model }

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
        guard !showBefore, inDevelop || !grade.isDefault else { return plain(fallback) }
        return makeLook(fallback: fallback) ?? plain(fallback)
    }

    /// The clip without its grade. The app's looks are Apple Log tables, wrong for a DirectLog movie's own
    /// log, so a movie shows its plain conversion instead.
    private func plain(_ fallback: ResolvedLook) -> ResolvedLook {
        input.flatMap(ResolvedLook.directLog) ?? fallback
    }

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
        update { $0 = Grade() }
    }

    /// The look changed in the Look Library: rebuild with the new one.
    func lookChanged() { push() }

    // MARK: applying

    /// The expanded player showing this clip, registered by the sheet while it is open.
    private weak var sheetPlayer: LivePlayerController?
    private var sheetClipId: Int64?

    func attachSheet(_ player: LivePlayerController, clip: Clip) {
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
            player.look = (player === sheetPlayer || !grade.isDefault) ? developing : plain(fallback)
        }
        settleWork?.cancel()
        guard !final, !showBefore else { return }
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.push(final: true) } }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Builds the 33³ table and writes it under a fresh name: the renderers cache tables by path.
    private func makeLook(fallback: ResolvedLook, size: Int = GradeCube.finalSize) -> ResolvedLook? {
        var lookCube: CubeFile?
        var g = grade
        if fallback.userID != nil, let url = fallback.cubeURL() {
            lookCube = try? LookTableCache.table(for: url)
            g.lookID = fallback.userID
        } else {
            g.lookID = nil
        }
        let (cube, local) = GradeRender.make(grade: g, colour: colour, look: lookCube, size: size, input: input)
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
        return ResolvedLook(source: .user(id: "grade-\(counter)", cube: url), name: "Grade", local: local)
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
    /// False under the expanded viewer's tabs, which already say "Develop" and whether it is edited.
    var titled = true

    var body: some View {
        let g = develop.grade
        let asShotK = develop.colour?.asShot.temperature ?? 6500
        let asShotTint = develop.colour?.asShot.tint ?? 0
        VStack(alignment: .leading, spacing: 0) {
            if titled {
                HStack {
                    MonoLabel(text: "Develop", size: 10, tracking: 0.12, ink: Theme.Text.secondary)
                    Spacer()
                    MonoLabel(text: g.isDefault ? "As shot" : "Edited", size: 9.5, tracking: 0.1,
                              ink: g.isDefault ? Theme.Text.tertiary : Theme.Text.primary)
                }
                .padding(.bottom, 6)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    section("White balance") {
                        smallButton("Pick grey", glyph: "eyedropper", on: develop.picking,
                                    help: "Then click something white or grey in the picture, and the colour is set so that it has no tint") {
                            develop.setPicking(!develop.picking)
                        }
                        smallButton("Auto", help: "Set temperature and tint from what looks grey in this frame. A starting point: adjust it from there") {
                            develop.autoWhite()
                        }
                    }
                    if let p = develop.problem, p.tool == .white { warning(p.text) }
                    row("Temperature", value: g.temperature ?? asShotK, range: 2000 ... 12000, step: 50,
                        text: { String(format: "%.0f K", $0) }, isDefault: g.temperature == nil,
                        reset: { develop.update { $0.temperature = nil } }) { v in develop.update { $0.temperature = v } }
                    row("Tint", value: g.tint ?? asShotTint, range: -150 ... 150, step: 1,
                        text: { String(format: "%+.0f", $0) }, isDefault: g.tint == nil,
                        reset: { develop.update { $0.tint = nil } }) { v in develop.update { $0.tint = v } }
                    note(develop.input != nil
                         ? "Recorded in the phone's white balance: temperature shifts from a nominal 6500 K, not a raw value."
                         : develop.colour == nil
                         ? "No camera profile in this clip: temperature shifts from a nominal 6500 K."
                         : String(format: "As shot %.0f K, tint %+.0f. A raw white balance: exact in a DNG export.",
                                  asShotK, asShotTint))

                    section("Light") {
                        smallButton("Auto", help: "Set Exposure from how bright this frame is. A starting point: adjust it from there") {
                            develop.autoExposure()
                        }
                    }
                    if let p = develop.problem, p.tool == .exposure { warning(p.text) }
                    basePicker(g)
                    slider("Exposure", \.exposure, range: Grade.exposureRange, step: 0.05, format: "%+.2f EV")
                    slider("Contrast", \.contrast)
                    slider("Highlights", \.highlights)
                    slider("Shadows", \.shadows)
                    slider("Whites", \.whites)
                    slider("Blacks", \.blacks)

                    note("Highlights, Shadows and Clarity work region by region, like Lightroom's: "
                         + "texture inside a sky or a shadow keeps its contrast.")

                    section("Presence")
                    slider("Clarity", \.clarity)
                    slider("Vibrance", \.vibrance)
                    slider("Saturation", \.saturation)

                    section("Clipped highlights")
                    Toggle(isOn: Binding(get: { g.neutraliseClipped > 0 },
                                         set: { on in develop.update { $0.neutraliseClipped = on ? 1 : 0 } })) {
                        Text(g.base == .raw ? "Neutralise clipped colour" : "Neutralise when pulled down")
                            .font(Theme.Typography.system(Theme.Typography.caption))
                            .foregroundStyle(develop.colour == nil && develop.input == nil ? Theme.Text.tertiary : Theme.Text.secondary)
                    }
                    .toggleStyle(HWSwitchStyle())
                    .disabled(develop.colour == nil && develop.input == nil)
                    .hint(develop.input != nil
                          ? "Takes the purple cast out of blown skies and lamps. DirectLog keeps no sensor data, so it goes by colour: turn it off for a bright magenta light"
                          : g.base == .raw
                          ? "Takes the purple cast out of areas the sensor clipped, which the raw base shows instead of cutting to white"
                          : "Takes the purple cast out of clipped skies and lamps while Exposure, Highlights or Whites pull them down")

                    if let name = model.activeLook.userID.flatMap({ model.lookLibrary.look(id: $0)?.shortName }) {
                        section("Look · \(name)")
                        row("Strength", value: g.lookStrength * 100, range: 0 ... 100, step: 1,
                            text: { String(format: "%.0f%%", $0) }, isDefault: g.lookStrength == 1,
                            reset: { develop.update { $0.lookStrength = 1 } }) { v in develop.update { $0.lookStrength = v / 100 } }
                    }

                    section("Copy and paste")
                    if let source = develop.clipboard.map({ _ in develop.clipboardSource }) {
                        note("Copied from \(source).")
                    } else {
                        note("Copy this grade, then paste it here on another clip or on a selection in the library "
                             + "(right-click, or ⇧⌘V).")
                    }
                    Toggle(isOn: $develop.pasteWhiteBalance) {
                        Text("Paste white balance too")
                            .font(Theme.Typography.system(Theme.Typography.caption))
                            .foregroundStyle(Theme.Text.secondary)
                    }
                    .toggleStyle(HWSwitchStyle())
                    .padding(.top, 4)
                    .hint("Off: each clip keeps its own white balance. On: the copied temperature and tint go too")

                    if let log = develop.input {
                        section("Log movie")
                        note("Graded from the \(log.transferName) file as recorded. There is no raw data left for a DNG still.")
                    } else {
                        section("DNG still")
                        note("A DNG still carries this grade: white balance and exposure as raw tags every developer reads, "
                             + "the other sliders as Lightroom / Camera Raw settings. The raw data is untouched.")
                    }
                }
                .padding(.bottom, 8)
            }

            HStack(spacing: 8) {
                ApertureButton(title: "Copy", glyph: "doc.on.doc", dim: g.isDefault,
                               help: "Copy this clip's grade (⇧⌘C)") { model.copyGrade(from: clip) }
                ApertureButton(title: "Paste", glyph: "doc.on.clipboard", dim: develop.clipboard == nil,
                               help: "Paste the copied grade onto this clip (⇧⌘V)") { model.pasteGrade(to: [clip.id]) }
            }
            .padding(.top, 10)
            HStack(spacing: 8) {
                ApertureButton(title: "Before", glyph: develop.showBefore ? "eye.slash" : "eye",
                               on: develop.showBefore, dim: false,
                               help: "Show the clip as the library shows it ungraded: the standard look (click again to return)") {
                    develop.showBefore.toggle()
                }
                ApertureButton(title: "Reset", glyph: "arrow.counterclockwise", dim: g.isDefault,
                               help: "Back to as shot") { develop.reset() }
            }
            .padding(.top, 8)
        }
    }

    /// Raw: the standard look with a highlight shoulder, everything the camera recorded inside display
    /// white. Standard: Resolve's conversion, clipping 2.5 stops over grey.
    private func basePicker(_ g: Grade) -> some View {
        HStack {
            Text("Base")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.secondary)
            Spacer()
            ApertureSegmented(options: [(Grade.Base.raw, "Raw"), (Grade.Base.standard, "Standard")],
                              selection: Binding(get: { g.base }, set: { b in develop.update { $0.base = b } }),
                              height: 24, segmentWidth: 72)
        }
        .padding(.vertical, 3)
        .hint("Raw: highlights roll off gently, so everything the camera recorded stays visible. "
              + "Standard: Apple Log to Rec.709 as Resolve shows it, clipping 2.5 stops over grey")
    }

    private func section(_ title: String) -> some View { section(title) { EmptyView() } }

    private func section<Tools: View>(_ title: String, @ViewBuilder tools: () -> Tools) -> some View {
        HStack(spacing: 6) {
            MonoLabel(text: title, size: 9, tracking: 0.12, ink: Theme.Text.tertiary)
            Spacer(minLength: 0)
            tools()
        }
        .padding(.top, 14)
        .padding(.bottom, 4)
    }

    private func smallButton(_ title: String, glyph: String? = nil, on: Bool = false, help: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let glyph { Image(systemName: glyph).font(.system(size: 9.5)) }
                Text(title).font(Theme.Typography.system(10.5))
            }
            .foregroundStyle(on ? Theme.Surface.sheet : Theme.Text.primary)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(on ? Theme.Text.primary : Theme.Surface.field))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.Surface.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hint(help)
    }

    private func warning(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.system(10.5))
            .foregroundStyle(Theme.Status.warning)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 4)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.system(10.5))
            .foregroundStyle(Theme.Text.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
    }

    private func slider(_ label: String, _ key: WritableKeyPath<Grade, Double>,
                        range: ClosedRange<Double> = Grade.toneRange, step: Double = 1,
                        format: String = "%+.0f") -> some View {
        let v = develop.grade[keyPath: key]
        return row(label, value: v, range: range, step: step,
                   text: { $0 == 0 ? "0" : String(format: format, $0) }, isDefault: v == 0,
                   reset: { develop.update { $0[keyPath: key] = 0 } }) { new in develop.update { $0[keyPath: key] = new } }
    }

    private func row(_ label: String, value: Double, range: ClosedRange<Double>, step: Double,
                     text: @escaping (Double) -> String, isDefault: Bool, reset: @escaping () -> Void,
                     set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 1) {
            HStack {
                Text(label)
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.secondary)
                    .onTapGesture(count: 2, perform: reset)
                Spacer()
                Text(text(value))
                    .font(Theme.Typography.mono(11))
                    .foregroundStyle(isDefault ? Theme.Text.tertiary : Theme.Text.primary)
                    .onTapGesture(count: 2, perform: reset)
            }
            .hint("Double-click to reset")
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) },
                                  set: { set(($0 / step).rounded() * step) }),
                   in: range)
                .controlSize(.small)
        }
        .padding(.vertical, 2)
    }
}
