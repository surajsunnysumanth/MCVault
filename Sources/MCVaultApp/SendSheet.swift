import MCRAWCore
import SwiftUI

// MARK: - The question

/// How RAW clips with a MotionCam link or MOV open in Resolve. Everything else has only one way.
enum OpenAs: String, CaseIterable, Identifiable {
    /// MCRAW OFX on the Color page; on a Fusion node for a clip with a film, which needs one of its own there.
    case grade
    /// MCRAW OFX on a Fusion node, so the Edit page stabilizes the RAW picture.
    case stabilize
    /// Mounted DNG frames, no plug-in.
    case dng

    var id: String { rawValue }
    var title: String {
        switch self { case .grade: "Automatic"; case .stabilize: "Stabilize first"; case .dng: "DNG frames" }
    }
    var detail: String {
        switch self { case .grade: "Color page, or Fusion for film"; case .stabilize: "Fusion page, half speed"; case .dng: "Mounted, no plug-in" }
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

/// The Develop settings a send takes along. A RAW clip with a MotionCam link or MOV has them set in Resolve's own plug-ins;
/// every other RAW or log clip gets MCVault's sliders on a node. Either way they can be changed there.
struct SendStart: Sendable {
    /// The clips with something set in Develop, by id.
    var grades: [Int64: Grade] = [:]
    /// Clips that go as shot.
    var asShot: Set<Int64> = []
    /// Films Resolve could not draw: their plug-in is gone.
    var filmInstalled = true

    /// The grade a clip goes with; nil is as shot.
    func grade(_ clip: Clip) -> Grade? { asShot.contains(clip.id) ? nil : grades[clip.id] }
    /// Whether the clip takes its film along: only MCRAW OFX clips can.
    func film(_ clip: Clip, ofx: Bool) -> Film? { ofx && filmInstalled ? grade(clip)?.activeFilm : nil }

    /// "Vision3 250D · 4550 K · +0.30 EV", and what stays behind.
    func line(_ clip: Clip, ofx: Bool, opensAs: OpenAs, linked: Bool) -> (going: String, staying: String?) {
        guard let g = grade(clip) else { return ("As shot", nil) }
        var bits: [String] = []
        if let f = film(clip, ofx: ofx) { bits.append(f.shortName) }
        if ResolveSend.Develop.hasWhiteBalance(g) {
            bits.append(g.temperature.map { "\(Int($0.rounded()).formatted()) K" } ?? String(format: "Tint %+.0f", g.tint ?? 0))
        }
        if g.exposure != 0 { bits.append(String(format: "%+.2f EV", g.exposure)) }
        if !ofx { bits += ResolveSend.Node.tone(g).filter { $0.0 != 0 }.map { String(format: "%@ %+.0f", $0.1, $0.0) } }
        if bits.count > 4 { bits = bits.prefix(3) + ["\(bits.count - 3) more"] }
        let lost = film(clip, ofx: ofx) == nil ? g.activeFilm?.shortName : nil
        var staying = ResolveSend.Develop.stays(g, film: lost, node: !ofx).map {
            $0.prefix(1).uppercased() + $0.dropFirst() + ($0.contains(" and ") ? " stay" : " stays") + " in MCVault"
        }
        if let lost, staying == "\(lost) stays in MCVault" {
            staying! += clip.kind != .mcraw ? ": only RAW clips can take a film" : !filmInstalled ? ": needs Spektrafilm"
                : !MotionCamMovie.pluginInstalled ? ": needs the MCRAW OFX plug-in"
                : linked && opensAs == .dng ? ": DNG frames have no film" : ": needs a MotionCam link"
        }
        return (bits.isEmpty ? "As shot" : bits.joined(separator: " · "), staying)
    }

    /// Off the main thread: a white balance needs the clip's own colour profile.
    private func shot(_ clip: Clip, _ g: Grade?) -> CameraColour.White? {
        guard let g, clip.kind == .mcraw, ResolveSend.Develop.hasWhiteBalance(g) else { return nil }
        return CameraColour.load(url: URL(fileURLWithPath: clip.path))?.asShot
    }
    func settings(for clip: Clip) -> ResolveSend.Develop? {
        guard let g = grade(clip) else { return nil }
        return ResolveSend.Develop(g, film: film(clip, ofx: true) != nil, asShot: shot(clip, g))
    }
    func node(for clip: Clip, output: ResolveSend.Output?) -> ResolveSend.Node? {
        let g = grade(clip)
        return ResolveSend.Node(for: clip, grade: g, asShot: shot(clip, g), output: output)
    }
}

extension LibraryModel {
    static let sendOutputKey = "sendOutput"

    /// What was set in Develop for `clips`.
    func sendStart(for clips: [Clip]) -> SendStart {
        develop.flushSave()
        let able = clips.filter { $0.canDevelop && !$0.gradeKey.isEmpty }
        let stored = ((try? catalog?.grades(fingerprints: able.map(\.gradeKey))) ?? nil) ?? [:]
        var start = SendStart(filmInstalled: FilmPlugin.status != .missing)
        for clip in able {
            guard let g = stored[clip.gradeKey]?.clamped() else { continue }
            let set = g.activeFilm != nil || g.exposure != 0 || ResolveSend.Develop.hasWhiteBalance(g)
                || ResolveSend.Develop.stays(g) != nil
            if set { start.grades[clip.id] = g }
        }
        return start
    }

    /// Opens the Send window for a clip, or for the selection it is part of.
    func askToSend(_ clip: Clip) {
        let all = selectionCount > 1 && selectedIds.contains(clip.id) ? selectedClips : [clip]
        sendRequest = ResolveSendRequest(clips: all.filter(ClipFormat.sendable))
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
    /// What it was sent with, so a replacement keeps it.
    var start = SendStart()
    var output: ResolveSend.Output?
    var progress = ResolveProgress(stage: "checking mounts")
    var outcome: ResolveSend.Outcome?
    var error: String?

    var finished: Bool { outcome != nil || error != nil }

    /// The plug-in clips that go on the Fusion page: all of them when stabilizing first, else those with a film.
    var fusion: Set<Int64> {
        openAs == .stabilize ? plugin : Set(clips.filter { start.film($0, ofx: plugin.contains($0.id)) != nil }.map(\.id))
    }

    var parts: [ResolveSend.Phase] {
        .init(ResolveSend.Phase.parts(mounts: clips.contains { ClipFormat.sendRoute($0, ofx: plugin) == .dng },
                                      plugin: !plugin.isEmpty, page: fusion.isEmpty ? .color : .fusion))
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
        /// On the timeline and playing, without all of its settings.
        let arrived: Bool
    }

    var problems: [Problem] {
        (outcome?.failures ?? []).enumerated().map { i, f in
            Problem(id: i, clip: clips.first { Self.name($0) == f.name }, name: f.name ?? "A clip",
                    error: f.error ?? "It could not be sent", plugin: f.plugin == true, arrived: f.arrived == true)
        }
    }
    /// The clips that arrived as they should.
    var ready: [Clip] {
        let bad = Set(problems.filter { !$0.arrived }.compactMap { $0.clip?.id })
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
    /// How this send opens the clips with a MotionCam file. It starts on the usual way (Settings) and changes only this one.
    @State private var openAs: OpenAs
    @State private var showsWays = false
    @State private var start: SendStart
    @State private var fromDevelop: Bool
    /// Nil is a finished picture.
    @State private var output: ResolveSend.Output?
    @State private var sent = false

    init(clips: [Clip], model: LibraryModel) {
        self.clips = clips
        self.model = model
        let start = model.sendStart(for: clips)
        _start = State(initialValue: start)
        // What was set in Develop goes along unless turned off here.
        _fromDevelop = State(initialValue: !start.grades.isEmpty)
        _openAs = State(initialValue: model.usualOpenAs)
        _output = State(initialValue: UserDefaults.standard.string(forKey: LibraryModel.sendOutputKey).flatMap(ResolveSend.Output.init))
    }

    /// The clips with a MotionCam file the plug-in can open, and those of them it will.
    private var linked: Set<Int64> {
        MotionCamMovie.pluginInstalled ? Set(clips.map(\.id)).intersection(model.ofxMovies.keys) : []
    }
    private var ofx: Set<Int64> { openAs == .dng ? [] : linked }
    private func route(_ clip: Clip) -> ClipFormat.SendRoute { ClipFormat.sendRoute(clip, ofx: ofx) }

    /// A film makes the picture itself, so it has no other output. Photos and phone movies are finished already.
    private func takesOutput(_ clip: Clip) -> Bool { clip.kind == .mcraw || clip.kind == .mlv || clip.logProfile != nil }
    private var asksOutput: Bool { clips.contains(where: takesOutput) }
    private func film(_ clip: Clip) -> Film? { fromDevelop ? start.film(clip, ofx: ofx.contains(clip.id)) : nil }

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
    private var height: CGFloat { min(tallest, around + 32 + rows) }
    private var tallest: CGFloat { max(700, min(900, (NSScreen.main?.visibleFrame.height ?? 900) - 60)) }
    private var rows: CGFloat { clips.reduce(0) { $0 + SendRow.height(says($1)) } }
    private var least: CGFloat { min(32 + rows, 32 + 2.5 * SendRow.height) }
    /// Everything but the list.
    private var around: CGFloat {
        var h: CGFloat = 243
        if !start.grades.isEmpty { h += 101 }
        if asksOutput { h += 101 }
        if !linked.isEmpty { h += showsWays ? 138 : 68 }
        if clips.contains(where: { ResolveSend.Review($0) != nil }) { h += 36 }
        if InspectorFormat.ratesDiffer(clips) { h += 70 }
        return h
    }

    private var compose: some View {
        let noun = ClipFormat.sendNoun(clips, count: clips.count)
        let frames = clips.reduce(0) { $0 + (model.part(of: $1)?.count ?? $1.videoFrames) }
        let secs = clips.reduce(0.0) { $0 + (model.usedSeconds($1) ?? 0) }
        let formats = ClipFormat.order.compactMap { f -> String? in
            let n = clips.filter { $0.format == f }.count
            return n > 0 ? "\(n) \(ClipFormat.short(f))" : nil
        }
        return VStack(alignment: .leading, spacing: 18) {
            SendHeader(title: "Send \(clips.count) \(noun) to DaVinci Resolve",
                       detail: (formats + ["\(frames.formatted()) fr", String(format: "%.1f s", secs)]).joined(separator: " · "))

            if !start.grades.isEmpty {
                question("What should the clips start with?") {
                    SendPick(title: "As shot", detail: "Nothing from MCVault", on: !fromDevelop) { fromDevelop = false }
                    SendPick(title: "From Develop", detail: "Your adjustments, still editable", on: fromDevelop) { fromDevelop = true }
                }
            }
            if asksOutput {
                question("What should the picture look like?") {
                    SendPick(title: "Finished picture", detail: "Rec.709, ready to watch", on: output == nil) { output = nil }
                    SendPick(title: "Flat for grading", detail: "DaVinci Intermediate", on: output != nil) { output = .davinciIntermediate }
                }
            }

            list(noun).frame(minHeight: least, maxHeight: .infinity, alignment: .top)
            if !linked.isEmpty { ways }
            notes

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
                Button("Send \(clips.count) \(noun)") {
                    sent = model.sendToResolve(clips, newProject: newProject, openAs: openAs, start: fromDevelop ? start : SendStart(), output: output)
                    if sent, asksOutput { UserDefaults.standard.set(output?.rawValue, forKey: LibraryModel.sendOutputKey) }
                    if !sent { dismiss() }
                }
                .buttonStyle(SheetButtonStyle(kind: .send))
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func question<Answers: View>(_ title: String, @ViewBuilder answers: () -> Answers) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SendTitle(title)
            HStack(spacing: 9, content: answers)
        }
    }

    /// How the clips with a MotionCam file open: one line until it is asked for.
    private var ways: some View {
        let n = linked.count, filmed = clips.contains { film($0) != nil }
        let how = switch openAs {
        case .grade: !filmed ? "on the Color page" : n == 1 ? "on the Fusion page, because of the film" : "on the Color page, or Fusion for clips with a film"
        case .stabilize: "on the Fusion page, at half the speed"
        case .dng: "mounted, without the plug-in"
        }
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(n) clip\(n == 1 ? " has" : "s have") a MotionCam file").font(Theme.Typography.system(13))
                    Text("\(openAs.title): \(how)").font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                }
                Spacer(minLength: 0)
                HWWordKey(title: showsWays ? "Done" : "Change") { showsWays.toggle() }
            }
            .padding(.leading, 14).padding(.trailing, 9)
            .frame(height: 50)
            if showsWays {
                HStack(spacing: 9) {
                    ForEach(OpenAs.allCases) { way in
                        SendPick(title: way.title, detail: way.detail, on: openAs == way, small: true) {
                            LibraryModel.log("click: open as \(way.rawValue)"); openAs = way
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 12)
            }
        }
        .screen()
    }

    /// What a clip starts with, and what stays behind; a line each.
    private func says(_ clip: Clip) -> (going: String, staying: String?) {
        guard takesOutput(clip) else { return ("Sent as it is", nil) }
        guard fromDevelop else { return ("As shot", nil) }
        var line = start.line(clip, ofx: ofx.contains(clip.id), opensAs: openAs, linked: linked.contains(clip.id))
        if output != nil, film(clip) != nil { line.staying = [line.staying, "Stays a finished picture: the film makes it"].compactMap { $0 }.joined(separator: ". ") }
        return line
    }

    /// The row's own switch between the two, for a clip that has something to take along.
    private func ownChoice(_ clip: Clip) -> SendRow.Choice? {
        guard fromDevelop, start.grades[clip.id] != nil else { return nil }
        let shot = start.asShot.contains(clip.id)
        return .init(title: shot ? "Use Develop" : "Send as shot") {
            if shot { start.asShot.remove(clip.id) } else { start.asShot.insert(clip.id) }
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

    private func list(_ noun: String) -> some View {
        let mounts = clips.filter { route($0) == .dng }.count
        return VStack(spacing: 0) {
            HStack {
                Text("\(clips.count) \(noun)").font(Theme.Typography.system(12.5, weight: Theme.Typography.weightSemibold))
                Spacer(minLength: 8)
                Text(mounts > 0 ? "\(mounts) mounted as DNG frames first" : "Nothing to mount")
                    .font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(HW.screenRow.opacity(0.55))
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(clips, id: \.id) { clip in
                        SendRow(clip: clip, tag: tag(clip), version: model.posterVersion, part: model.part(of: clip),
                                starts: says(clip), choice: ownChoice(clip))
                    }
                }
            }
            .scrollIndicators(.automatic)
        }
        .frame(maxHeight: 32 + rows)
        .screen()
    }

    /// How a clip travels, in a word.
    private func tag(_ clip: Clip) -> String {
        switch route(clip) {
        case .ofx: "OFX"
        case .dng: "DNG"
        case .movie: "MOVIE"
        case .still: "STILL"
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

/// One answer to a question: what it is, and a line about it.
struct SendPick: View {
    let title: String
    let detail: String
    let on: Bool
    /// Three across instead of two.
    var small = false
    let pick: () -> Void
    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.Typography.system(small ? 13 : 14.5, weight: Theme.Typography.weightSemibold)).lineLimit(1)
                Text(detail).font(Theme.Typography.system(small ? 11.5 : 12)).foregroundStyle(HW.ink2).lineLimit(1)
            }
            .padding(.horizontal, small ? 12 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 56)
        }
        .buttonStyle(SendPickStyle(on: on))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A clip: its picture, name and length, and how it travels or arrived.
private struct SendRow: View {
    static let height: CGFloat = 42
    /// A clip that leaves something behind says so on a line of its own.
    static func height(_ starts: (going: String, staying: String?)?) -> CGFloat { starts?.staying == nil ? height : 56 }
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
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text((clip.path as NSString).lastPathComponent)
                            .font(Theme.Typography.mono(11.5)).truncationMode(.middle)
                        if let starts { Text(starts.going).font(Theme.Typography.system(11.5)).foregroundStyle(HW.ink2).truncationMode(.tail) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let choice { HWWordKey(title: choice.title, height: 26, action: choice.flip) }
                    // A still has no frames of its own; a dash, not a fake "1 FR".
                    Text(clip.kind == .still ? "—" : "\(part?.count ?? clip.numFrames) FR").font(Theme.Typography.mono(11)).foregroundStyle(HW.ink2)
                        .hint(part == nil ? "Frames on the timeline" : "The part between its in and out points, of \(clip.numFrames) frames. All of it is imported, so the edit can be opened up again")
                    Text(tag).font(Theme.Typography.mono(10.5)).tracking(0.6).foregroundStyle(HW.lamp)
                        .frame(minWidth: 66, alignment: .trailing)
                }
                // Under the key and the length, so it has the width to say why.
                if let staying = starts?.staying {
                    Text(staying).font(Theme.Typography.system(11.5)).foregroundStyle(HW.amber).truncationMode(.tail)
                }
            }
        }
        .lineLimit(1)
        .padding(.leading, 6).padding(.trailing, 12)
        .frame(height: Self.height(starts))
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
                       detail: run.replacing ?? (run.plugin.isEmpty ? "To DaVinci Resolve" : "To DaVinci Resolve · \(run.plugin.count) with MCRAW OFX"))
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
        case .plugin: "Add MCRAW OFX on the \(run.fusion.isEmpty ? "Color" : run.fusion == run.plugin ? "Fusion" : "Color and Fusion") page\(run.fusion.isEmpty || run.fusion == run.plugin ? "" : "s")"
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
            else if run.problems.allSatisfy(\.arrived) {
                run.replacing == nil ? "\(ready.count) \(noun) \(ready.count == 1 ? "is" : "are") ready in Resolve"
                                     : "\(ready.count) \(noun) now \(ready.count == 1 ? "opens" : "open") as DNG frames"
            } else { "\(ready.count) of \(run.clips.count) \(ClipFormat.sendNoun(run.clips, count: 2)) \(ready.count == 1 ? "is" : "are") ready in Resolve" }
        return VStack(alignment: .leading, spacing: 18) {
            SendHeader(title: title, detail: run.outcome?.timeline ?? run.replacing ?? "DaVinci Resolve")
            if let error = run.error {
                ApertureNotice(text: Text(error))
            }
            // Trouble first: a long list of what went well must not push it out of sight.
            let lost = run.problems.filter(\.plugin), missing = run.problems.filter { !$0.plugin && !$0.arrived }, unset = run.problems.filter(\.arrived)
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
            if !unset.isEmpty {
                trouble("\(unset.count) clip\(unset.count == 1 ? "" : "s") arrived without all settings", unset) { show(unset) }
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
        case .ofx: run.fusion.contains(clip.id) ? "RAW" : "OFX"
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
