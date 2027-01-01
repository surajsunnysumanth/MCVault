import MCRAWCore
import SwiftUI

// MARK: - The question

/// How RAW clips open in Resolve. One question in place of two technical ones (plug-in or DNG, then which page):
/// what a person can do with the clip there depends on where the RAW comes in.
enum OpenAs: String, CaseIterable, Identifiable {
    /// MCRAW OFX on the Color page.
    case grade
    /// MCRAW OFX on a Fusion node, so the Edit page stabilizes the RAW picture.
    case stabilize
    /// Mounted DNG frames, no plug-in.
    case dng

    var id: String { rawValue }
    var title: String {
        switch self { case .grade: "Grade"; case .stabilize: "Stabilize, then grade"; case .dng: "DNG frames" }
    }
    var detail: String {
        switch self { case .grade: "Color page"; case .stabilize: "Fusion page"; case .dng: "No plug-in" }
    }
    var note: String {
        switch self {
        case .grade: "Nothing to mount. The fastest to render."
        case .stabilize: "Nothing to mount. Renders at about half the speed of Grade."
        case .dng: "Mounts the clips first. Works without the plug-in."
        }
    }
    /// The stop the RAW opens at, and what each stop can do.
    var opensAt: Int { switch self { case .grade: 3; case .stabilize: 1; case .dng: 0 } }
    var stops: [String] {
        switch self {
        case .grade: ["Preview", "Preview", "Stabilize: no effect", "RAW opens here"]
        case .stabilize: ["Preview", "RAW opens here", "Stabilize works", "Grade"]
        case .dng: ["RAW opens here", "Passes through", "Stabilize works", "Grade"]
        }
    }
}

extension LibraryModel {
    /// Where a send starts: the saved answer, or DNG frames while MCRAW OFX is not installed. The saved one stays.
    var usualOpenAs: OpenAs { MotionCamMovie.pluginInstalled ? openAs : .dng }

    /// The two saved settings behind the question, as its answer.
    var openAs: OpenAs {
        get { !sendsWithOFX ? .dng : ofxPage == .fusion ? .stabilize : .grade }
        set {
            sendsWithOFX = newValue != .dng
            if newValue != .dng { ofxPage = newValue == .stabilize ? .fusion : .color }
        }
    }
}

// MARK: - What the clips start with

/// The Develop settings a send takes along. Resolve's plug-ins have a film, a white balance and an exposure of their own,
/// so these can be set there and changed later; nothing else in Develop has a counterpart.
struct SendStart: Sendable {
    enum Part: String, CaseIterable, Identifiable {
        case film, whiteBalance, exposure
        var id: String { rawValue }
        var title: String { switch self { case .film: "Film"; case .whiteBalance: "White balance"; case .exposure: "Exposure" } }
    }

    /// The clips with something to take along, by id.
    var grades: [Int64: Grade] = [:]
    /// Parts turned off for every clip, and clips that go as shot.
    var off: Set<Part> = []
    var asShot: Set<Int64> = []
    /// Films Resolve could not draw: their plug-in is gone.
    var filmInstalled = true

    func has(_ part: Part, _ grade: Grade) -> Bool {
        switch part {
        case .film: grade.activeFilm != nil && filmInstalled
        case .whiteBalance: ResolveSend.Develop.hasWhiteBalance(grade)
        case .exposure: grade.exposure != 0
        }
    }
    func uses(_ part: Part, _ clip: Clip) -> Bool {
        guard !off.contains(part), !asShot.contains(clip.id), let g = grades[clip.id] else { return false }
        return has(part, g)
    }
    /// Whether the clip has any of the three.
    func offers(_ clip: Clip) -> Bool { grades[clip.id].map { g in Part.allCases.contains { has($0, g) } } ?? false }

    /// "Vision3 250D · 4550 K · +0.30 EV", and what stays behind.
    func line(_ clip: Clip) -> (going: String, staying: String?) {
        guard let g = grades[clip.id] else { return ("As shot", nil) }
        var bits: [String] = []
        if uses(.film, clip), let f = g.activeFilm { bits.append(f.shortName) }
        if uses(.whiteBalance, clip) {
            bits.append(g.temperature.map { "\(Int($0.rounded())) K" } ?? String(format: "tint %+.0f", g.tint ?? 0))
        }
        if uses(.exposure, clip) { bits.append(String(format: "%+.2f EV", g.exposure)) }
        let lost = asShot.contains(clip.id) ? nil : ResolveSend.Develop.stays(g, film: filmInstalled ? nil : g.activeFilm?.shortName)
        return (bits.isEmpty ? "As shot" : bits.joined(separator: " · "), lost)
    }

    /// Off the main thread: a white balance needs the clip's own colour profile.
    func settings(for clip: Clip) -> ResolveSend.Develop? {
        guard let g = grades[clip.id], !asShot.contains(clip.id) else { return nil }
        let white = uses(.whiteBalance, clip)
        return ResolveSend.Develop(g, film: uses(.film, clip), whiteBalance: white, exposure: uses(.exposure, clip),
                                   asShot: white ? CameraColour.load(url: URL(fileURLWithPath: clip.path))?.asShot : nil)
    }
}

extension LibraryModel {
    static let sendOutputKey = "sendOutput"

    /// What `clips` could start with in Resolve: only RAW clips that go with MCRAW OFX have settings to set.
    func sendStart(for clips: [Clip]) -> SendStart {
        develop.flushSave()
        let raw = clips.filter { ofxMovies[$0.id] != nil && !$0.gradeKey.isEmpty }
        let stored = ((try? catalog?.grades(fingerprints: raw.map(\.gradeKey))) ?? nil) ?? [:]
        var start = SendStart(filmInstalled: FilmPlugin.status != .missing)
        for clip in raw { if let g = stored[clip.gradeKey]?.clamped() { start.grades[clip.id] = g } }
        return start
    }
}

// MARK: - A send under way or done

/// One send, from the key press to its result, kept until the next one so its sheet can be closed and opened again.
struct SendRun: Identifiable {
    let id = UUID()
    let clips: [Clip]
    let openAs: OpenAs
    /// The clips that go with MCRAW OFX.
    let plugin: Set<Int64>
    /// The timeline a replacement goes into; nil for a send of its own.
    var replacing: String?
    var progress = ResolveProgress(stage: "checking mounts")
    var outcome: ResolveSend.Outcome?
    var error: String?

    var finished: Bool { outcome != nil || error != nil }

    var parts: [ResolveSend.Phase] {
        .init(ResolveSend.Phase.parts(mounts: clips.contains { ClipFormat.sendRoute($0, ofx: plugin) == .dng },
                                      plugin: !plugin.isEmpty, page: openAs == .stabilize ? .fusion : .color))
    }

    /// How far through the parts it is, for the bar.
    var fraction: Double {
        let now = ResolveSend.Phase(stage: progress.stage), done = parts.filter { $0.rawValue < now.rawValue }.count
        return (Double(done) + (parts.contains(now) ? progress.fraction ?? 0 : 0)) / Double(max(1, parts.count))
    }

    static func name(_ clip: Clip) -> String { ((clip.path as NSString).lastPathComponent as NSString).deletingPathExtension }

    struct Problem: Identifiable {
        let id: Int
        let clip: Clip?
        let name: String
        let error: String
        /// On the timeline, but without its RAW.
        let plugin: Bool
    }

    var problems: [Problem] {
        (outcome?.failures ?? []).enumerated().map { i, f in
            Problem(id: i, clip: clips.first { Self.name($0) == f.name }, name: f.name ?? "A clip",
                    error: f.error ?? "It could not be sent", plugin: f.plugin == true)
        }
    }
    /// The clips that arrived as they should.
    var ready: [Clip] {
        let bad = Set(problems.compactMap { $0.clip?.id })
        return clips.filter { !bad.contains($0.id) }
    }
    /// Clips on the timeline without their RAW whose own can be mounted in their place.
    var replaceable: [Clip] { problems.filter(\.plugin).compactMap(\.clip).filter { $0.kind == .mcraw } }
}

// MARK: - The sheet

/// A pending Send: the clips the button spoke for when it was pressed.
struct ResolveSendRequest: Identifiable {
    let id = UUID()
    let clips: [Clip]
}

/// The sheet the Send key opens: how the clips open in Resolve, what goes, and where. It stays while the send runs
/// and then says what arrived; it can be closed at any time, and the capsule at the foot of the browser goes on.
struct ResolveSendSheet: View {
    let clips: [Clip]
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var newProject = false
    /// How this send opens. It starts on the usual way (Settings) and changes only this one.
    @State private var openAs: OpenAs

    init(clips: [Clip], model: LibraryModel) {
        self.clips = clips
        self.model = model
        let start = model.sendStart(for: clips)
        // What was set in Develop goes along unless turned off here. Somebody who sends DNG frames has no plug-in to set.
        let usual = model.usualOpenAs, from = usual != .dng && clips.contains(where: start.offers)
        let film = from && usual == .grade && clips.contains { start.uses(.film, $0) }
        _start = State(initialValue: start)
        _fromDevelop = State(initialValue: from)
        _openAs = State(initialValue: film ? .stabilize : usual)
        _changed = State(initialValue: film ? Self.filmNeedsFusion : nil)
        _output = State(initialValue: UserDefaults.standard.string(forKey: LibraryModel.sendOutputKey).flatMap(ResolveSend.Output.init))
    }

    private static let filmNeedsFusion = "Changed to Stabilize, then grade: a film can only be set on the Fusion page."

    /// The Develop settings that can go along, and whether they do. A film needs a node of its own, which only the Fusion
    /// page lets a send add, so the two answers move each other.
    @State private var start: SendStart
    @State private var fromDevelop: Bool
    /// Why the other answer just changed.
    @State private var changed: String?

    /// What the plug-in puts out for clips without a film; nil is its own finished picture.
    @State private var output: ResolveSend.Output?

    private var usesFilm: Bool { fromDevelop && clips.contains { start.uses(.film, $0) } }
    /// Moves to the Fusion page when a film has come along.
    private func makeRoomForFilm() {
        if usesFilm, openAs != .stabilize { openAs = .stabilize; changed = Self.filmNeedsFusion }
    }
    private func choose(fromDevelop on: Bool) {
        changed = nil
        fromDevelop = on
        makeRoomForFilm()
        if on, openAs == .dng {
            openAs = .grade
            changed = "Changed to Grade: Develop settings need the plug-in."
        }
    }
    private func choose(_ way: OpenAs) {
        changed = nil
        if way == .dng, fromDevelop {
            fromDevelop = false
            changed = "Changed to As shot: Develop settings can’t go along with DNG frames."
        } else if way == .grade, usesFilm {
            start.off.insert(.film)
            changed = "Film turned off: it can only be set on the Fusion page."
        }
        openAs = way
    }
    /// Asked only when there is something to choose.
    private var offersDevelop: Bool { MotionCamMovie.pluginInstalled && clips.contains(where: start.offers) }

    /// Clips with no link or MOV: sent as DNG frames, or left out.
    @State private var leaveOut = false
    @State private var sent = false

    var body: some View {
        Group {
            if sent, model.sendRun != nil { SendRunView(model: model, close: { dismiss() }) } else { compose }
        }
        .padding(.top, 20)
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .frame(width: 648, height: sent && model.sendRun != nil ? 600 : height, alignment: .top)
        .foregroundStyle(HW.ink)
    }

    /// Tall enough for what it lists, up to what the screen has room for; past that the list scrolls.
    private var height: CGFloat { min(tallest, around + listed) }
    private var tallest: CGFloat { max(700, min(900, (NSScreen.main?.visibleFrame.height ?? 900) - 60)) }
    /// The list with every clip in it, and the least of it worth showing.
    private var listed: CGFloat { CGFloat(Set(clips.map(\.format)).count) * 32 + CGFloat(clips.count) * SendRow.height }
    private var least: CGFloat { min(listed, 32 + 2.5 * SendRow.height) }
    /// Everything but the list.
    private var around: CGFloat {
        let asks = clips.contains { model.ofxMovies[$0.id] != nil }
        let unpaired = asks && openAs != .dng
            && clips.contains { $0.kind == .mcraw && model.ofxMovies[$0.id] == nil }
        var h: CGFloat = asks ? 500 : 250
        if unpaired { h += 32 + 41 }
        if asks, offersDevelop { h += fromDevelop ? 189 : 101 }
        if asks, asksOutput { h += 101 }
        if asks, openAs != .dng, !MotionCamMovie.pluginInstalled { h += 70 }
        if clips.contains(where: { ResolveSend.Review($0) != nil }) { h += 36 }
        if InspectorFormat.ratesDiffer(clips) { h += 70 }
        return h
    }

    private var compose: some View {
        let raw = clips.filter { $0.kind == .mcraw }
        let asks = raw.contains { model.ofxMovies[$0.id] != nil }
        let unpaired = asks && openAs != .dng ? raw.filter { model.ofxMovies[$0.id] == nil } : []
        let skipped = leaveOut ? Set(unpaired.map(\.id)) : []
        let going = clips.filter { !skipped.contains($0.id) }
        let noun = ClipFormat.sendNoun(clips, count: clips.count)
        let goingNoun = ClipFormat.sendNoun(going, count: going.count)
        let frames = clips.reduce(0) { $0 + (model.part(of: $1)?.count ?? $1.videoFrames) }
        let secs = clips.reduce(0.0) { $0 + (model.usedSeconds($1) ?? 0) }
        let formats = ClipFormat.order.compactMap { f -> String? in
            let n = clips.filter { $0.format == f }.count
            return n > 0 ? "\(n) \(ClipFormat.short(f))" : nil
        }
        return VStack(alignment: .leading, spacing: 18) {
            SendHeader(title: "Send \(clips.count) \(noun) to DaVinci Resolve",
                       detail: (formats + ["\(frames.formatted()) fr", String(format: "%.1f s", secs)]).joined(separator: " · "))

            Scrolling(when: around + least > tallest) {
            if asks, offersDevelop { startChoice(going) }
            if asks {
                VStack(alignment: .leading, spacing: 10) {
                    SendTitle("How should the clips open in Resolve?")
                    HStack(spacing: 9) {
                        ForEach(OpenAs.allCases) { way in
                            OpenAsKey(way: way, on: openAs == way, without: !fromDevelop ? nil : way == .dng ? "as shot only" : way == .grade && usesFilm ? "no film" : nil) { choose(way) }
                        }
                    }
                    OpenAsLine(way: openAs, opens: opens(going), note: changed)
                }
                if asksOutput { outputChoice }
                if !MotionCamMovie.pluginInstalled, openAs != .dng {
                    ApertureNotice(text: Text("The MCRAW OFX plug-in is not installed. ").fontWeight(.medium)
                        .foregroundStyle(Theme.Text.primary)
                        + Text("Without it Resolve shows only the preview movie. Install it from MotionCam, then restart Resolve."))
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                list(unpaired: unpaired)
                if !unpaired.isEmpty {
                    HStack(spacing: 9) {
                        Text("Make links in MotionCam's app, or:")
                            .font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink2)
                        Spacer(minLength: 0)
                        SendChoice(title: "Send them as DNG", on: !leaveOut) { leaveOut = false }
                        SendChoice(title: "Leave them out", on: leaveOut) { leaveOut = true }
                    }
                }
            }
            .frame(minHeight: least, maxHeight: .infinity, alignment: .top)

            notes
            }

            VStack(alignment: .leading, spacing: 9) {
                SendTitle("Where it goes")
                let names = LibraryModel.resolveNames(newProject: newProject, at: Date())
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(newProject ? "New project, with a new timeline" : "New timeline in the project open in Resolve")
                            .font(Theme.Typography.system(13))
                        Text(newProject ? names.project : names.timeline)
                            .font(Theme.Typography.mono(10.5)).foregroundStyle(HW.ink2).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    HWWordKey(title: newProject ? "Open project instead" : "New project instead") { newProject.toggle() }
                }
                .padding(.leading, 14).padding(.trailing, 9)
                .frame(height: 50)
                .screen()
                .hint("The clips go in the bin \(names.bin). Named at the minute of sending")
            }

            HStack(spacing: 10) {
                Text("Resolve must be open").font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                    .keyboardShortcut(.cancelAction)
                Button("Send \(going.count) \(goingNoun)") {
                    sent = model.sendToResolve(going, newProject: newProject, openAs: openAs, start: fromDevelop ? start : nil, output: output)
                    if sent, asksOutput { UserDefaults.standard.set(output?.rawValue, forKey: LibraryModel.sendOutputKey) }
                    if !sent { dismiss() }
                }
                .buttonStyle(SheetButtonStyle(kind: .send))
                .keyboardShortcut(.defaultAction)
                .disabled(going.isEmpty)
            }
        }
    }

    /// What the RAW stop says once Develop settings go along; nil keeps the usual words.
    private func opens(_ going: [Clip]) -> String? {
        guard fromDevelop else { return nil }
        if going.contains(where: { start.uses(.film, $0) }) { return "RAW and film" }
        return going.contains { start.uses(.whiteBalance, $0) || start.uses(.exposure, $0) } ? "RAW, adjusted" : nil
    }

    /// Asked when the plug-in makes the picture of any clip. A film makes its own.
    private var asksOutput: Bool {
        openAs != .dng && clips.contains { model.ofxMovies[$0.id] != nil && !(fromDevelop && start.uses(.film, $0)) }
    }

    private var outputChoice: some View {
        VStack(alignment: .leading, spacing: 10) {
            SendTitle(usesFilm ? "What should clips without a film look like?" : "What should the picture look like?")
            HStack(spacing: 9) {
                SendPick(title: "Finished picture", detail: "Rec.709, ready to watch", on: output == nil) { output = nil }
                SendPick(title: "DaVinci Intermediate", detail: "Flat, for grading in Resolve", on: output != nil) { output = .davinciIntermediate }
            }
        }
    }

    private func startChoice(_ going: [Clip]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SendTitle("What should the clips start with?")
            HStack(spacing: 9) {
                SendPick(title: "As shot", detail: "Nothing from MCVault, plug-in defaults", on: !fromDevelop) { choose(fromDevelop: false) }
                SendPick(title: "From Develop", detail: "Your film, white balance and exposure", on: fromDevelop) { choose(fromDevelop: true) }
            }
            if fromDevelop {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 9) {
                        ForEach(SendStart.Part.allCases) { part in
                            let n = clips.filter { c in start.grades[c.id].map { start.has(part, $0) } ?? false }.count
                            SendTick(title: part.title, count: n, on: !start.off.contains(part) && n > 0) {
                                changed = nil
                                if start.off.remove(part) == nil { start.off.insert(part) }
                                makeRoomForFilm()
                            }
                            .disabled(n == 0)
                        }
                    }
                    Text("You can still change these in Resolve. Contrast, LUTs and other Develop changes stay in MCVault.")
                        .font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12).padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .screen()
            }
        }
    }

    /// The row's own switch between the two, for a clip that has something to take along.
    private func ownChoice(_ clip: Clip) -> SendRow.Choice? {
        guard fromDevelop, start.offers(clip) else { return nil }
        let shot = start.asShot.contains(clip.id)
        return .init(title: shot ? "Use Develop" : "Send as shot") {
            changed = nil
            if shot { start.asShot.remove(clip.id) } else { start.asShot.insert(clip.id) }
            makeRoomForFilm()
        }
    }

    /// What else to know before sending, a line each.
    @ViewBuilder private var notes: some View {
        let reviewed = clips.filter { ResolveSend.Review($0) != nil }
        if !reviewed.isEmpty {
            Text("Picks, labels, tags, ratings and notes go with \(reviewed.count == clips.count ? "the clips" : "\(reviewed.count) of them").")
                .font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                .hint("Picks arrive as green flags and rejects as red, labels as clip colours"
                      + (reviewed.contains { $0.label?.lowercased() == "red" } ? " (red as pink, its nearest)" : "")
                      + ", tags and ratings as keywords, and notes as comments. Anything already set on a clip in Resolve is kept")
        }
        if InspectorFormat.ratesDiffer(clips) {
            let fps = InspectorFormat.distinct(clips.compactMap(\.fps).map { String(format: "%.2f", $0) }, counted: true)
            ApertureNotice(text: Text("Frame rates differ: ").fontWeight(.medium).foregroundStyle(Theme.Text.primary)
                + Text(fps + ". Check the timeline rate in Resolve after sending."))
        }
    }

    private func list(unpaired: [Clip]) -> some View {
        let ofx = openAs == .dng ? [] : Set(model.ofxMovies.keys), waiting = Set(unpaired.map(\.id))
        let rest = clips.filter { !waiting.contains($0.id) }
        func route(_ r: ClipFormat.SendRoute) -> [Clip] { rest.filter { ClipFormat.sendRoute($0, ofx: ofx) == r } }
        let page = (openAs == .dng ? model.ofxPage == .fusion : openAs == .stabilize) ? "Fusion page" : "Color page"
        // What needs an answer comes first, so a long list cannot hide it.
        let groups: [(title: String, note: String, clips: [Clip])] = [
            ("No MotionCam file yet", "The plug-in needs a link or MOV", unpaired),
            ("Open with MCRAW OFX", page, route(.ofx)),
            ("DNG frames", "Mounted, then imported", route(.dng)),
            ("Movies", "Imported as they are", route(.movie)),
            ("Stills", "One second each on the timeline", route(.still)),
        ].filter { !$0.clips.isEmpty }
        return ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(groups, id: \.title) { group in
                    HStack {
                        Text("\(group.title) · \(group.clips.count)")
                            .font(Theme.Typography.system(12.5, weight: Theme.Typography.weightSemibold))
                        Spacer(minLength: 8)
                        Text(group.note).font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(HW.screenRow.opacity(0.55))
                    // Keyed by group too: a lazy row that moves to another group would keep its old tag.
                    ForEach(group.clips.map { (key: "\(group.title)/\($0.id)", clip: $0) }, id: \.key) { _, clip in
                        SendRow(clip: clip, tag: waiting.contains(clip.id) ? (leaveOut ? "LEFT OUT" : "DNG") : tag(clip, ofx: ofx),
                                version: model.posterVersion, part: model.part(of: clip),
                                starts: fromDevelop && ofx.contains(clip.id) ? start.line(clip) : nil, choice: ownChoice(clip))
                            .opacity(leaveOut && waiting.contains(clip.id) ? 0.5 : 1)
                    }
                }
            }
        }
        .scrollIndicators(.automatic)
        .fixedSize(horizontal: false, vertical: false)
        .frame(maxHeight: CGFloat(groups.count) * 32 + CGFloat(clips.count) * SendRow.height)
        .screen()
    }

    /// How a clip travels, in a word.
    private func tag(_ clip: Clip, ofx: Set<Int64>) -> String {
        switch ClipFormat.sendRoute(clip, ofx: ofx) {
        case .ofx: model.ofxMovies[clip.id].map { $0.kind == .container ? "MOV" : "LINK" } ?? "MOV"
        case .dng: "DNG" + (InspectorFormat.resolveZoom(clip).map { " · " + $0.components(separatedBy: ",")[0].uppercased() } ?? "")
        case .movie: "MOVIE" + (clip.codec.map { " · " + $0.uppercased() } ?? "")
        case .still: "STILL" + (clip.codec.map { " · " + $0.uppercased() } ?? "")
        }
    }
}

// MARK: - Parts

struct SendHeader: View {
    let title: String
    let detail: String
    /// The picture beside it: lines, their colour and weight.
    var marks: [(String, Color, CGFloat)] = [("M14 6V2H2v16h12v-4", HW.lamp, 2), ("M8 10h16M19.5 5.5L24 10l-4.5 4.5", HW.accent, 2)]
    var body: some View {
        HStack(spacing: 14) {
            Canvas { context, _ in
                for (path, colour, weight) in marks {
                    context.stroke(SVGPath.parse(path), with: .color(colour), style: StrokeStyle(lineWidth: weight))
                }
            }
            .frame(width: 26, height: 20)
            .frame(width: 44, height: 44)
            .screen(radius: 9)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.Typography.system(17, weight: Theme.Typography.weightSemibold)).lineLimit(1)
                MonoLabel(text: detail, size: 10.5, tracking: 0.06)
            }
        }
    }
}

/// The questions and the list, in one scrolling column when a small screen has no room for them.
private struct Scrolling<Content: View>: View {
    let when: Bool
    @ViewBuilder let content: () -> Content
    var body: some View {
        if when {
            ScrollView(.vertical) { VStack(alignment: .leading, spacing: 18, content: content).padding(.horizontal, 2) }
        } else {
            VStack(alignment: .leading, spacing: 18, content: content)
        }
    }
}

struct SendTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.Typography.system(13.5, weight: Theme.Typography.weightSemibold)).accessibilityAddTraits(.isHeader)
    }
}

/// A key that stays down when chosen: the chosen one is part of the screen, ringed in white.
struct SendPickStyle: ButtonStyle {
    let on: Bool
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Hovering { hover in
            configuration.label
                .background {
                    if on {
                        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                        shape.fill(HW.screen.shadow(.inner(color: .black, radius: 2.5, y: 2)))
                        shape.strokeBorder(HW.lamp, lineWidth: 1.5)
                    } else {
                        KeyFace(radius: 7, down: configuration.isPressed, enabled: enabled,
                                glow: hover && enabled ? HW.quietGlow : nil)
                    }
                }
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.4)
        }
    }
}

private struct OpenAsKey: View {
    let way: OpenAs
    let on: Bool
    /// What would stay behind this way.
    var without: String?
    let pick: () -> Void
    var body: some View {
        SendPick(title: way.title, detail: way.detail + (without.map { ", " + $0 } ?? ""), on: on) {
            LibraryModel.log("click: open as \(way.rawValue)"); pick()
        }
        .frame(minWidth: way == .stabilize ? 200 : nil)
    }
}

/// One answer to a question: what it is, and a line about it.
struct SendPick: View {
    let title: String
    let detail: String
    let on: Bool
    let pick: () -> Void
    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.Typography.system(14.5, weight: Theme.Typography.weightSemibold)).lineLimit(1)
                Text(detail).font(Theme.Typography.system(12)).foregroundStyle(HW.ink2).lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 56)
        }
        .buttonStyle(SendPickStyle(on: on))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A part that goes along or not, with how many clips have it.
private struct SendTick: View {
    let title: String
    let count: Int
    let on: Bool
    let flip: () -> Void
    var body: some View {
        Button(action: flip) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(on ? HW.lamp : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(on ? HW.lamp : HW.lampDim, lineWidth: 1.5))
                    .overlay { if on { Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.black) } }
                    .frame(width: 14, height: 14)
                Text(title).font(Theme.Typography.system(12.5))
                Text("\(count)").font(Theme.Typography.mono(11)).foregroundStyle(HW.ink2)
            }
            .padding(.horizontal, 11).frame(height: 32)
        }
        .buttonStyle(SendPickStyle(on: false))
        .accessibilityLabel("\(title), \(count) clip\(count == 1 ? "" : "s")")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct SendChoice: View {
    let title: String
    let on: Bool
    let pick: () -> Void
    var body: some View {
        Button(action: pick) {
            Text(title).font(Theme.Typography.system(12.5)).padding(.horizontal, 12).frame(height: 32)
        }
        .buttonStyle(SendPickStyle(on: on))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Resolve's order as a line with four stops. The orange stop is where the RAW opens: before it Resolve has only the
/// preview (a dashed, unlit line), after it everything works on the RAW (lit).
private struct OpenAsLine: View {
    let way: OpenAs
    /// In place of the RAW stop's usual words, and of the usual note.
    var opens: String?
    var note: String?
    private var stops: [String] {
        var s = way.stops
        if let opens { s[way.opensAt] = opens }
        return s
    }
    private var words: String { note ?? way.note + (opens == "RAW and film" ? " Film makes it slower again." : "") }
    private static let names = ["MEDIA", "FUSION", "EDIT", "COLOR"]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0 ..< 4, id: \.self) { i in stop(i) }
            }
            .padding(.top, 16).padding(.horizontal, 8)
            Rectangle().fill(HW.screenRow).frame(height: 1).padding(.horizontal, 14).padding(.top, 14)
            Text(words).font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 11)
        }
        .screen()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(zip(Self.names, stops).map { "\($0.capitalized): \($1)" }.joined(separator: ". ") + ". " + words)
    }

    private func stop(_ i: Int) -> some View {
        let lit = i >= way.opensAt, here = i == way.opensAt, warns = way == .grade && i == 2
        return VStack(spacing: 9) {
            DotText(text: Self.names[i], pitch: 2, colour: lit ? HW.lamp : HW.lampDim, ghosts: false)
            HStack(spacing: here ? 5 : 3) {
                track(i > 0, lit: i > way.opensAt)
                ZStack {
                    if here {
                        Circle().fill(HW.main).frame(width: 14, height: 14)
                        Circle().strokeBorder(HW.lamp, lineWidth: 2).frame(width: 22, height: 22)
                    } else if lit {
                        Circle().fill(HW.lamp).frame(width: 13, height: 13)
                    } else {
                        Circle().strokeBorder(HW.lampDim, lineWidth: 2).frame(width: 13, height: 13)
                    }
                }
                track(i < 3, lit: lit)
            }
            .frame(height: 22)
            Text(stops[i])
                .font(Theme.Typography.system(12, weight: here ? Theme.Typography.weightSemibold : Theme.Typography.weightRegular))
                .foregroundStyle(warns ? HW.amber : lit ? HW.lamp : HW.lampDim)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func track(_ shown: Bool, lit: Bool) -> some View {
        Canvas { context, size in
            guard shown else { return }
            var p = Path()
            p.move(to: CGPoint(x: 0, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(p, with: .color(lit ? HW.lamp : HW.lampDim.opacity(0.7)),
                           style: StrokeStyle(lineWidth: lit ? 3 : 2, dash: lit ? [] : [4, 4]))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 3)
    }
}

/// A clip: its picture, name and length, and how it travels or arrived.
private struct SendRow: View {
    static let height: CGFloat = 42
    let clip: Clip
    let tag: String
    let version: Int
    /// The part between its in and out points.
    var part: ClosedRange<Int>?
    /// What it starts with in Resolve, and what of its Develop settings stays behind.
    var starts: (going: String, staying: String?)?
    struct Choice { let title: String; let flip: () -> Void }
    var choice: Choice?

    var body: some View {
        HStack(spacing: 12) {
            Poster(id: clip.id, version: version, matte: .black)
                .frame(width: min(46, max(16, PosterAspects.shared.aspect(for: clip) * 34)), height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .frame(width: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text((clip.path as NSString).lastPathComponent)
                    .font(Theme.Typography.mono(11.5)).truncationMode(.middle)
                if let starts {
                    (Text(starts.going).foregroundStyle(HW.ink2)
                        + Text(starts.staying.map { " · without \($0)" } ?? "").foregroundStyle(HW.amber))
                        .font(Theme.Typography.system(11.5)).truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let choice { HWWordKey(title: choice.title, height: 26, action: choice.flip) }
            // A still has no frames of its own; a dash, not a fake "1 FR".
            Text(clip.kind == .still ? "—" : "\(part?.count ?? clip.numFrames) FR").font(Theme.Typography.mono(11)).foregroundStyle(HW.ink2)
                .hint(part == nil ? "Frames on the timeline" : "The part between its in and out points, of \(clip.numFrames) frames. All of it is imported, so the edit can be opened up again")
            Text(tag).font(Theme.Typography.mono(10.5)).tracking(0.6).foregroundStyle(HW.lamp)
                .frame(minWidth: 66, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.leading, 6).padding(.trailing, 12)
        .frame(height: Self.height)
        .overlay(alignment: .top) { Rectangle().fill(HW.screenRow).frame(height: 1) }
    }
}

// MARK: - While it runs, and after

/// The same sheet once Send is pressed: the parts of the send as they pass, then what arrived.
struct SendRunView: View {
    @ObservedObject var model: LibraryModel
    let close: () -> Void

    var body: some View {
        if let run = model.sendRun {
            if run.finished { result(run) } else { progress(run) }
        }
    }

    // MARK: running

    private func progress(_ run: SendRun) -> some View {
        let now = ResolveSend.Phase(stage: run.progress.stage)
        let noun = ClipFormat.sendNoun(run.clips, count: run.clips.count)
        return VStack(alignment: .leading, spacing: 18) {
            SendHeader(title: run.replacing == nil ? "Sending \(run.clips.count) \(noun)"
                                                   : "Replacing \(run.clips.count) \(noun) with DNG frames",
                       detail: run.replacing ?? (run.plugin.isEmpty ? "To DaVinci Resolve" : "\(run.openAs.title) · \(run.openAs.detail)"))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 3) {
                    ForEach(0 ..< 40, id: \.self) { i in
                        Rectangle().fill(Double(i) < run.fraction * 40 ? HW.lamp : HW.lampTrack).frame(height: 8)
                    }
                }
                .padding(.bottom, 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Int(run.fraction * 100)) percent")
                ForEach(run.parts, id: \.self) { part in
                    row(part, run: run, now: now)
                }
            }
            .padding(16)
            .screen()
            Text(run.progress.isWaitingForMacOS ? LibraryMount.waitingNote + " The send carries on by itself."
                 : "You can hide this and keep working. The bar under your clips shows how far it is.")
                .font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink2)
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                Button("Hide", action: close)
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func row(_ part: ResolveSend.Phase, run: SendRun, now: ResolveSend.Phase) -> some View {
        let done = part.rawValue < now.rawValue, current = part == now
        let name: String = switch part {
        case .mount: "Mount the DNG frames"
        case .importing: "Import into Resolve"
        case .timeline: run.replacing == nil ? "Build the timeline" : "Swap the clips on the timeline"
        case .plugin: "Put the plug-in on the \(run.openAs == .stabilize ? "Fusion" : "Color") page"
        case .check: "Check each clip opened its own RAW"
        case .sound: "Place the sound"
        }
        let count: String = if current, let d = run.progress.done, let t = run.progress.total { "\(d) OF \(t)" }
            else if done { "DONE" } else { "" }
        return HStack(spacing: 12) {
            ZStack {
                if done { Circle().fill(HW.lamp) }
                else if current { Circle().fill(HW.main) }
                else { Circle().strokeBorder(HW.lampDim, lineWidth: 2) }
            }
            .frame(width: 13, height: 13)
            Text(name).font(Theme.Typography.system(13.5)).foregroundStyle(done || current ? HW.lamp : HW.lampDim)
            if current, !run.progress.isWaitingForMacOS, let item = run.progress.item {
                Text(item).font(Theme.Typography.mono(10.5)).foregroundStyle(HW.ink2).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(count).font(Theme.Typography.mono(11)).foregroundStyle(HW.ink2).fixedSize()
        }
        .frame(height: 34)
        .accessibilityElement(children: .combine)
    }

    // MARK: done

    private func result(_ run: SendRun) -> some View {
        let ready = run.ready, noun = ClipFormat.sendNoun(run.clips, count: run.clips.count)
        let title: String = if run.error != nil { run.replacing == nil ? "The clips were not sent" : "The clips were not replaced" }
            else if run.problems.isEmpty {
                run.replacing == nil ? "\(ready.count) \(noun) \(ready.count == 1 ? "is" : "are") ready in Resolve"
                                     : "\(ready.count) \(noun) now \(ready.count == 1 ? "opens" : "open") as DNG frames"
            } else { "\(ready.count) of \(run.clips.count) \(ClipFormat.sendNoun(run.clips, count: 2)) \(ready.count == 1 ? "is" : "are") ready in Resolve" }
        return VStack(alignment: .leading, spacing: 18) {
            SendHeader(title: title, detail: run.outcome?.timeline ?? run.replacing ?? "DaVinci Resolve")
            if let error = run.error {
                ApertureNotice(text: Text(error))
            }
            // Trouble first: a long list of what went well must not push it out of sight.
            let lost = run.problems.filter(\.plugin), missing = run.problems.filter { !$0.plugin }
            if !lost.isEmpty {
                trouble("\(lost.count) clip\(lost.count == 1 ? " does" : "s do") not show \(lost.count == 1 ? "its" : "their") RAW", lost) {
                    if !run.replaceable.isEmpty {
                        HWWordKey(title: "Replace with DNG frames", help: "Mounts the RAW and puts its frames where the movie is on the timeline",
                                  height: 32) { model.replaceInResolve(run) }
                            .disabled(model.resolveSending || model.mountingCount > 0 || model.unmountingCount > 0)
                    }
                    show(lost)
                }
            }
            if !missing.isEmpty {
                trouble("\(missing.count) clip\(missing.count == 1 ? "" : "s") did not arrive", missing) { show(missing) }
            }
            if let review = run.outcome?.reviewFailures, let first = review.first {
                ApertureNotice(text: Text("Resolve did not take some review details for \(review.count) clip\(review.count == 1 ? "" : "s") "
                                          + "(\(first.name ?? "?"): \(first.error ?? "?")). The rest are in place."))
            }
            if run.error == nil, !ready.isEmpty {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(ready, id: \.id) { SendRow(clip: $0, tag: arrived($0, run), version: model.posterVersion) }
                    }
                }
                .frame(maxHeight: CGFloat(ready.count) * 42)
                .screen()
            }
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                Button("Done", action: close)
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    /// Only Fusion says which RAW the plug-in read, so only there is a clip said to show it.
    private func arrived(_ clip: Clip, _ run: SendRun) -> String {
        switch ClipFormat.sendRoute(clip, ofx: run.plugin) {
        case .ofx: run.openAs == .stabilize ? "RAW" : "OFX"
        case .dng: "DNG"
        case .movie: "MOVIE"
        case .still: "STILL"
        }
    }

    private func show(_ problems: [SendRun.Problem]) -> some View {
        let clips = problems.compactMap(\.clip)
        return HWWordKey(title: "Show in library", height: 32) {
            model.clearSelection()
            for (i, clip) in clips.enumerated() { model.click(clip, command: i > 0) }
            close()
        }
        .disabled(clips.isEmpty)
    }

    private func trouble<Keys: View>(_ title: String, _ problems: [SendRun.Problem],
                                     @ViewBuilder keys: () -> Keys) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.Typography.system(14, weight: Theme.Typography.weightSemibold)).foregroundStyle(HW.amber)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(problems) { p in
                        HStack(spacing: 12) {
                            if let clip = p.clip {
                                Poster(id: clip.id, version: model.posterVersion, matte: .black)
                                    .frame(width: 60, height: 45).clipShape(RoundedRectangle(cornerRadius: 3))
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.name).font(Theme.Typography.mono(12)).lineLimit(1).truncationMode(.middle)
                                Text(p.error.prefix(1).uppercased() + p.error.dropFirst() + (p.error.hasSuffix(".") ? "" : "."))
                                    .font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: min(190, CGFloat(problems.count) * 58))
            HStack(spacing: 10) { keys() }
        }
        .padding(14)
        .screen()
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HW.amber, lineWidth: 1))
    }
}

/// The run's sheet on its own, opened again from the capsule after it was hidden.
struct SendRunSheet: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SendRunView(model: model) { dismiss() }
            .padding(.top, 20).padding(.horizontal, 22).padding(.bottom, 18)
            .frame(width: 648, height: 600, alignment: .top)
            .foregroundStyle(HW.ink)
    }
}
