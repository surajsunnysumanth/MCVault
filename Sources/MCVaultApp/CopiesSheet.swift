import MCRAWCore
import SwiftUI

/// Recordings stored twice: finds each `.mcraw` that is also inside a MotionCam MOV, and the links, and moves the kind that
/// is not wanted to the Trash. A RAW or MOV goes only after the two have been compared in full.

struct CopiesRequest: Identifiable {
    enum Scope { case folder(String), clips([String]) }
    let id = UUID()
    let scope: Scope
    /// Where it looked, for the title.
    let place: String
}

extension LibraryModel {
    func requestCopies(inFolder path: String, named name: String? = nil) {
        copiesRequest = CopiesRequest(scope: .folder(path), place: name ?? (path as NSString).lastPathComponent)
    }
    /// The clips in `ids` with a MOV or a link beside them.
    func requestCopies(_ ids: [Int64]) {
        let wanted = Set(ids), clips = allClips.filter { wanted.contains($0.id) && $0.format == .mcraw && ofxMovies[$0.id] != nil && !isOffline($0) }
        guard !clips.isEmpty else { return }
        copiesRequest = CopiesRequest(scope: .clips(clips.map(\.path)), place: clips.count == 1 ? "1 clip" : "\(clips.count) clips")
    }
}

@MainActor
final class CopiesRun: ObservableObject {
    enum Keep { case raw, movie, both }
    enum Links { case keep, misfits, all }
    struct Outcome {
        var trashed: [FileOps.Moved] = []
        var bytes: Int64 = 0
        var compared = 0
        var problems: [String] = []
        var stopped = false
        var putBack = false
    }
    enum Stage { case looking, choose, working, done(Outcome) }

    let request: CopiesRequest
    @Published private(set) var groups: [RawCopies.Group] = []
    @Published var keep = Keep.raw
    @Published var links = Links.keep
    @Published private(set) var stage = Stage.looking
    @Published private(set) var index = 0
    @Published private(set) var fraction = 0.0
    @Published private(set) var left: TimeInterval?
    @Published private(set) var stopping = false
    private let stop = ExportStop()
    private unowned let model: LibraryModel

    init(_ request: CopiesRequest, model: LibraryModel) {
        self.request = request
        self.model = model
    }

    var working: Bool { if case .working = stage { true } else { false } }

    func look() async {
        guard case .looking = stage else { return }
        let scope = request.scope, stop = self.stop
        let found = await Task.detached(priority: .userInitiated) {
            switch scope {
            case .folder(let path): RawCopies.survey(under: [URL(fileURLWithPath: path)]) { stop.requested }
            case .clips(let paths): RawCopies.survey(raws: paths)
            }
        }.value
        guard !stop.requested else { return }
        groups = found
        if !allPairs.isEmpty { keep = .raw } else { keep = .both }
        links = misfits > 0 ? .misfits : keep == .both ? .all : .keep
        stage = .choose
    }
    /// The window closed while it was still looking.
    func leave() { if !working { stop.set(true) } }

    // MARK: what would happen

    var allPairs: [RawCopies.Group] { groups.filter(\.isPair) }
    func isMounted(_ g: RawCopies.Group) -> Bool { model.mounts.contains { $0.clipPath == g.raw } }
    /// A RAW whose frames are mounted has to stay; its MOV can still go.
    var pairs: [RawCopies.Group] { keep == .both ? [] : keep == .raw ? allPairs : allPairs.filter { !isMounted($0) } }
    var allLinks: [RawCopies.Link] { groups.flatMap(\.links) }
    var misfits: Int { allLinks.filter { $0.misfit != nil }.count }
    /// Links there is a choice about: a RAW that goes takes its own along.
    var openLinks: [RawCopies.Link] {
        let bound = Set(boundLinks.map(\.path))
        return allLinks.filter { !bound.contains($0.path) }
    }
    var looseLinks: [RawCopies.Link] { openLinks.filter { links == .all || links == .misfits && $0.misfit != nil } }
    var boundLinks: [RawCopies.Link] { keep == .movie ? pairs.flatMap(\.links) : [] }
    var now: Int64 { groups.reduce(0) { $0 + $1.rawBytes + $1.movieBytes + $1.links.reduce(0) { $0 + $1.bytes } } }
    var saved: Int64 {
        pairs.reduce(0) { $0 + (keep == .raw ? $1.movieBytes : $1.rawBytes) } + (looseLinks + boundLinks).reduce(0) { $0 + $1.bytes }
    }
    var toCompare: Int64 { pairs.reduce(0) { $0 + $1.rawBytes } }

    // MARK: doing it

    func cancel() { stopping = true; stop.set(true) }

    func start() async {
        guard case .choose = stage, saved > 0, let catalog = model.catalog else { return }
        let pairs = self.pairs, loose = looseLinks, keep = self.keep, total = Double(max(1, toCompare)), stop = self.stop
        stop.set(false)
        stopping = false; index = 0; fraction = 0; left = nil; stage = .working
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Comparing recordings")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        model.stopPreview()
        model.develop.flushSave()
        LibraryModel.log("copies: \(request.place), keep \(keep), \(pairs.count) pairs, \(loose.count) links")
        var out = Outcome(), before: Int64 = 0
        let began = Date()

        /// Moves one file and says whether it went.
        func trash(_ path: String, _ bytes: Int64) -> Bool {
            let moved = FileOps.trash([URL(fileURLWithPath: path)])[0]
            LibraryModel.log("copies: \(path) -> \(moved.destination?.path ?? moved.error ?? "?")")
            if moved.ok { out.trashed.append(moved); out.bytes += bytes }
            else { out.problems.append("\(moved.source.lastPathComponent) could not be moved to the Trash, so it is still there.") }
            return moved.ok
        }

        for link in loose { _ = trash(link.path, link.bytes) }
        for (n, pair) in pairs.enumerated() {
            guard !stop.requested, let raw = pair.raw, let movie = pair.movie else { break }
            index = n
            let name = (raw as NSString).lastPathComponent, start = before
            let result = await Task.detached(priority: .userInitiated) { [weak self] in
                var last = Date.distantPast
                return Result { try RawCopies.compare(raw: URL(fileURLWithPath: raw), movie: movie) { done in
                    if Date().timeIntervalSince(last) > 0.2 {
                        last = Date()
                        let f = Double(start + done) / total, took = last.timeIntervalSince(began)
                        Task { @MainActor in
                            self?.fraction = f
                            // The first seconds say little about the drive.
                            if took > 5, f > 0 { self?.left = took / f * (1 - f) }
                        }
                    }
                    return !stop.requested
                } }
            }.value
            before += pair.rawBytes
            if case .failure(let e) = result {
                if stop.requested { break }
                out.problems.append("\(name) and its MOV were both kept. \(e.localizedDescription)")
                continue
            }
            out.compared += 1
            if keep == .raw {
                if trash(movie.path, pair.movieBytes), let row = try? catalog.clip(path: movie.path) { try? catalog.forget(clipId: row.id) }
                continue
            }
            // The MOV becomes the clip, with everything set on the RAW, before the RAW goes.
            do {
                let row = try catalog.clip(path: raw), new = try row.map { try catalog.addCopy(URL(fileURLWithPath: movie.path), of: $0) }
                guard trash(raw, pair.rawBytes) else {
                    if let new { try catalog.forget(clipId: new) }
                    continue
                }
                if let row { try catalog.forget(clipId: row.id) }
                for link in pair.links { _ = trash(link.path, link.bytes) }
            } catch { out.problems.append("\(name): the library could not be updated. \(error.localizedDescription)") }
        }
        out.stopped = stop.requested
        model.lastDelete = out.trashed
        refresh()
        stage = .done(out)
    }

    private func refresh() {
        model.clearSelection()
        model.reload()
        model.generateMissingPosters()
    }

    func putBack() {
        guard case .done(var out) = stage, !out.trashed.isEmpty, let catalog = model.catalog else { return }
        out.problems = []
        var still: [FileOps.Moved] = []
        for (one, back) in zip(out.trashed, FileOps.restore(out.trashed)) {
            guard back.ok, let url = back.destination else {
                out.problems.append("\(one.source.lastPathComponent) could not be put back: \(back.error ?? "unknown error")")
                still.append(one)
                continue
            }
            do { try catalog.takeBack(url) } catch { out.problems.append("\(url.lastPathComponent) is back, but not in the library yet. Scan its folder.") }
        }
        out.trashed = still
        out.putBack = true
        model.lastDelete = still
        refresh()
        stage = .done(out)
    }

    /// For snapshots: a stage as it looks, with nothing moved.
    func pretend(_ stage: Stage, index: Int = 0, fraction: Double = 0, left: TimeInterval? = nil) {
        self.stage = stage; self.index = index; self.fraction = fraction; self.left = left
    }
}

struct CopiesSheet: View {
    @ObservedObject var model: LibraryModel
    @StateObject private var run: CopiesRun
    @Environment(\.dismiss) private var dismiss

    init(run: @autoclosure @escaping () -> CopiesRun, model: LibraryModel) {
        self.model = model
        _run = StateObject(wrappedValue: run())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch run.stage {
            case .looking: looking
            case .choose: if run.allPairs.isEmpty, run.allLinks.isEmpty { nothing } else { choose }
            case .working: working
            case .done(let out): done(out)
            }
        }
        .padding(.top, 20).padding(.horizontal, 22).padding(.bottom, 18)
        .frame(width: 648)
        .foregroundStyle(HW.ink)
        .interactiveDismissDisabled(run.working)
        .task { await run.look() }
        .onDisappear { run.leave() }
    }

    private func count(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(one)\(n == 1 ? "" : "s")" }

    // MARK: stages

    @ViewBuilder private var looking: some View {
        header("Looking for duplicates", run.request.place)
        HStack { Spacer(); cancel }
    }

    @ViewBuilder private var nothing: some View {
        header("Nothing is stored twice", run.request.place)
        note("No recording here is both an MCRAW and an MCRAW MOV, and there are no links.")
        ForEach(kept, id: \.self) { note(Text($0).foregroundColor(HW.amber)) }
        HStack { Spacer(); Button("Done") { dismiss() }.buttonStyle(SheetButtonStyle(kind: .send)).keyboardShortcut(.defaultAction) }
    }

    @ViewBuilder private var choose: some View {
        let twice = run.allPairs.count, all = run.allLinks.count
        header(twice == 0 ? count(all, "link") : twice == 1 ? "1 recording is stored twice" : "\(twice.formatted()) recordings are stored twice",
               twice == 0 ? run.request.place : "\(run.request.place) · \(count(all, "link"))")
        if twice > 0 {
            VStack(alignment: .leading, spacing: 10) {
                SendTitle("Which should stay?")
                HStack(spacing: 9) {
                    SendPick(title: "MCRAW", detail: "The original recording", on: run.keep == .raw) { run.keep = .raw }
                    SendPick(title: "MCRAW MOV", detail: "Ready for MCRAW OFX", on: run.keep == .movie) { run.keep = .movie }
                    SendPick(title: "Both", detail: "Only links are removed", on: run.keep == .both) {
                        run.keep = .both
                        if run.links == .keep { run.links = .all }
                    }
                }
            }
        }
        let open = run.openLinks.count, misfits = run.openLinks.filter { $0.misfit != nil }.count
        if open > 0 {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(run.keep == .movie ? "Remove other links" : "Remove links").font(Theme.Typography.system(13))
                    note(misfits == 0 ? "\(count(open, "link")), all with their MCRAW." : "\(misfits.formatted()) of \(open.formatted()) no longer \(misfits == 1 ? "fits" : "fit") an MCRAW.")
                }
                Spacer()
                ApertureSegmented(options: [(CopiesRun.Links.keep, "None")] + (run.misfits > 0 ? [(.misfits, "Unusable")] : []) + [(.all, "All")],
                                  selection: $run.links, segmentWidth: 76)
            }
        }
        TrimSizes(names: ("Now", "After", "You save"), was: run.now, now: run.now - run.saved, model: model)
        facts
        ForEach(kept, id: \.self) { note(Text($0).foregroundColor(HW.amber)) }
        HStack(spacing: 8) {
            if !run.pairs.isEmpty { note("Compares every pair in full first.") }
            Spacer()
            cancel
            Button(run.pairs.isEmpty ? "Move to Trash" : "Compare and move to Trash") { Task { await run.start() } }
                .buttonStyle(SheetButtonStyle(kind: .send)).keyboardShortcut(.defaultAction)
                .disabled(run.saved == 0)
        }
    }

    /// Pairs left alone, and why.
    private var kept: [String] {
        let differ = run.groups.filter(\.differs), mounted = run.keep == .movie ? run.allPairs.filter(run.isMounted) : []
        var out: [String] = []
        if let one = differ.first?.raw {
            out.append(differ.count == 1 ? "\((one as NSString).lastPathComponent) and its MOV are different recordings, so both stay."
                                         : "\(differ.count) MCRAWs are different from the MOVs beside them, so both stay.")
        }
        if let one = mounted.first?.raw {
            out.append(mounted.count == 1 ? "\((one as NSString).lastPathComponent) is mounted as DNG frames, so both stay. Unmount it first."
                                          : "\(mounted.count) MCRAWs are mounted as DNG frames, so both stay. Unmount them first.")
        }
        return out
    }

    private var facts: some View {
        let n = run.pairs.count, links = run.looseLinks.count + run.boundLinks.count
        var going: [String] = []
        if n > 0 { going.append(count(n, run.keep == .raw ? "MOV" : "MCRAW")) }
        if links > 0 { going.append(count(links, "link")) }
        let resolve: String = switch (n > 0, run.keep) {
        case (true, .movie): "MCRAW OFX uses the MOV. Timelines that use the links or DNG frames lose them."
        case (true, _): "Timelines that use the \(links > 0 ? "MOVs or links" : "MOVs") lose them."
        case (false, _): links > 0 ? "Timelines that use the links lose them. New links are made in MotionCam’s app." : "No change"
        }
        return VStack(spacing: 0) {
            fact("Goes to the Trash", Text(going.isEmpty ? "Nothing" : going.joined(separator: " and ")))
            ScreenRule()
            fact("In MCVault", Text(n > 0 && run.keep == .movie ? "Everything works from the MOV. Ratings, tags and grades are kept." : "No change"))
            ScreenRule()
            fact("In Resolve", Text(resolve))
        }
        .screen()
    }
    private func fact(_ name: String, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(name).foregroundStyle(HW.ink2).frame(width: 120, alignment: .leading)
            text.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Theme.Typography.system(12.5))
        .padding(.horizontal, 14).padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var working: some View {
        let n = run.pairs.count
        header("Comparing \(count(n, "pair"))", "\(min(run.index + 1, n)) of \(n)")
        TrimBar(value: run.fraction).padding(14).screen()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Int(run.fraction * 100)) percent")
        note((run.left.map { $0 < 60 ? "Less than a minute left. " : "About \(count(Int(($0 / 60).rounded(.up)), "minute")) left. " } ?? "")
             + "A file goes to the Trash only once its own pair has been compared. You can stop and carry on later.")
        HStack {
            Spacer()
            Button(run.stopping ? "Stopping…" : "Stop") { run.cancel() }
                .buttonStyle(SheetButtonStyle(kind: .plain)).keyboardShortcut(.cancelAction).disabled(run.stopping)
        }
    }

    @ViewBuilder private func done(_ out: CopiesRun.Outcome) -> some View {
        let n = out.trashed.count
        header(out.putBack && n == 0 ? "Everything is back" : n == 0 ? "Nothing was moved" : "\(model.bytes(out.bytes)) moved to the Trash",
               (out.stopped ? "stopped · " : "") + (out.compared > 0 ? "\(count(out.compared, "pair")) compared and the same" : count(n, "file")))
        if n > 0 { note("The space comes free when you empty the Trash. Until then you can put everything back.") }
        if out.stopped, !out.putBack { note("The rest is as it was. Open this window again to carry on.") }
        ForEach(out.problems.prefix(4), id: \.self) { note(Text($0).foregroundColor(HW.amber)) }
        if out.problems.count > 4 { note(Text("And \(out.problems.count - 4) more.").foregroundColor(HW.amber)) }
        HStack(spacing: 8) {
            Spacer()
            if n > 0 { Button("Put back") { run.putBack() }.buttonStyle(SheetButtonStyle(kind: .plain)) }
            Button("Done") { dismiss() }.buttonStyle(SheetButtonStyle(kind: .send)).keyboardShortcut(.defaultAction)
        }
    }

    private var cancel: some View {
        Button("Cancel") { dismiss() }.buttonStyle(SheetButtonStyle(kind: .plain)).keyboardShortcut(.cancelAction)
    }
    private func header(_ title: String, _ detail: String) -> some View {
        SendHeader(title: title, detail: detail, marks: [("M3 1h12v12H3z", HW.lamp, 2), ("M10 7h12v12H10z", HW.accent, 2)])
    }
    private func note(_ s: String) -> some View { note(Text(s)) }
    private func note(_ t: Text) -> some View {
        t.font(Theme.Typography.system(12)).foregroundStyle(HW.ink2).fixedSize(horizontal: false, vertical: true)
    }
}
