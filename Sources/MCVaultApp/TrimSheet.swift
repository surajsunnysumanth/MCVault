import MCRAWCore
import SwiftUI

/// Trims RAW recordings to their in and out points: writes a smaller `.mcraw` beside each and, when asked, moves the
/// recordings to the Trash once every copy has been checked.

struct TrimRequest: Identifiable {
    let id = UUID()
    let ids: [Int64]
}

extension LibraryModel {
    /// The clips in `ids` that can be trimmed: MotionCam RAW on a connected drive, with an in or an out point.
    func trimmable(_ ids: [Int64]) -> [Clip] {
        guard !marks.isEmpty else { return [] }
        let wanted = Set(ids)
        return allClips.filter { wanted.contains($0.id) && $0.kind == .mcraw && !isOffline($0) && part(of: $0) != nil }
    }
}

@MainActor
final class TrimRun: ObservableObject {
    struct Item: Identifiable {
        let clip: Clip
        let part: ClosedRange<Int>
        var survey: MCRAWTrim.Survey?
        /// Why this one stays as it is.
        var problem: String?
        var id: Int64 { clip.id }
        var name: String { (clip.path as NSString).lastPathComponent }
    }
    struct Outcome {
        var made: [(clip: Clip, copy: URL)] = []
        var was: Int64 = 0, now: Int64 = 0
        /// What went to the Trash, with what was set on it, so it can come back whole.
        var trashed: [(file: FileOps.Moved, set: ClipAnnotations?)] = []
        var problems: [String] = []
        var putBack = false
        var stopped = false
    }
    enum Stage { case choose, working, done(Outcome) }

    @Published var items: [Item]
    @Published var extra = 0.0
    @Published var trash = false
    @Published private(set) var stage = Stage.choose
    @Published private(set) var index = 0
    @Published private(set) var fraction = 0.0
    @Published private(set) var stopping = false
    private let stop = ExportStop()
    private unowned let model: LibraryModel

    init(ids: [Int64], model: LibraryModel) {
        self.model = model
        items = model.trimmable(ids).compactMap { clip in model.part(of: clip).map { Item(clip: clip, part: $0) } }
    }

    var working: Bool { if case .working = stage { true } else { false } }

    /// Reads each recording's layout, so the sizes are its own and one that cannot be trimmed says so before anything starts.
    func survey() async {
        for item in items where item.survey == nil && item.problem == nil {
            let url = URL(fileURLWithPath: item.clip.path)
            let found = await Task.detached(priority: .userInitiated) { Result { try MCRAWTrim.survey(url) } }.value
            guard let i = items.firstIndex(where: { $0.id == item.id }) else { continue }
            switch found {
            case .success(let s) where s.frameBytes.count == LibraryModel.markable(item.clip): items[i].survey = s
            case .success: items[i].problem = "The file has changed since it was scanned. Left as it is."
            case .failure(let e as MCRAWTrim.Failure):
                LibraryModel.log("trim: \(item.name): \(e.localizedDescription)")
                items[i].problem = "Laid out in a way MCVault can’t trim. Left as it is."
            case .failure: items[i].problem = "Could not be read. Left as it is."
            }
        }
    }

    /// The part with the extra at each end, as far as the recording goes.
    func cut(_ item: Item) -> ClosedRange<Int> {
        let n = LibraryModel.markable(item.clip), e = Int((extra * (item.clip.fps ?? 24)).rounded())
        return max(0, item.part.lowerBound - e) ... min(n - 1, item.part.upperBound + e)
    }
    func whole(_ item: Item) -> Bool { cut(item).count == LibraryModel.markable(item.clip) }
    func size(_ item: Item) -> Int64 {
        item.survey?.bytes(cut(item)) ?? Int64(Double(item.clip.fileSize) * Double(cut(item).count) / Double(max(1, LibraryModel.markable(item.clip))))
    }
    var going: [Item] { items.filter { $0.problem == nil && !whole($0) } }
    var ready: Bool { !going.isEmpty && items.allSatisfy { $0.survey != nil || $0.problem != nil } && blocked == nil }

    /// Why it cannot start as asked.
    var blocked: String? {
        if trash, let one = going.first(where: { model.mount(for: $0.clip) != nil }) {
            return "\(one.name) is mounted as DNG frames. Unmount it first, or keep the recording."
        }
        for (volume, items) in Dictionary(grouping: going, by: \.clip.volume) {
            let folder = URL(fileURLWithPath: items[0].clip.path).deletingLastPathComponent()
            let need = items.reduce(0) { $0 + size($1) }
            if let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity, Int64(free) < need + need / 50 {
                return "\(model.displayVolume(volume)) has \(model.bytes(Int64(free))) free, and the copies need \(model.bytes(need)) before anything is removed."
            }
        }
        return nil
    }

    func cancel() { stopping = true; stop.set(true) }

    func start() async {
        guard ready, !working else { return }
        let jobs = going.map { (clip: $0.clip, range: cut($0), part: $0.part, bytes: size($0)) }, trash = self.trash
        let total = Double(max(1, jobs.reduce(0) { $0 + $1.bytes })), stop = self.stop
        stop.set(false)
        stopping = false; index = 0; fraction = 0; stage = .working
        var out = Outcome(), taken: Set<String> = [], before = 0.0
        for (n, job) in jobs.enumerated() {
            index = n
            let source = URL(fileURLWithPath: job.clip.path), copy = MCRAWTrim.destination(for: source, taken: taken)
            taken.insert(copy.path)
            let start = before / total, share = Double(job.bytes) / total
            LibraryModel.log("trim: \(source.path) frames \(job.range) to \(copy.lastPathComponent)")
            let result = await Task.detached(priority: .userInitiated) { [weak self] in
                var last = Date.distantPast
                return Result { try MCRAWTrim.trim(source, to: copy, frames: job.range) { f in
                    if Date().timeIntervalSince(last) > 0.1 {
                        last = Date()
                        Task { @MainActor in self?.fraction = start + share * f }
                    }
                    return !stop.requested
                } }
            }.value
            before += Double(job.bytes)
            switch result {
            case .success(let r):
                out.made.append((job.clip, copy)); out.was += r.originalBytes; out.now += r.bytes
            case .failure(let e):
                if !stop.requested { out.problems.append("\(source.lastPathComponent) was left as it is. \(e.localizedDescription)") }
                LibraryModel.log("trim failed: \(source.lastPathComponent): \(e.localizedDescription)")
            }
            if stop.requested { break }
        }
        if stop.requested {
            // Nothing has been touched yet but the copies this run made.
            for one in out.made { try? FileManager.default.removeItem(at: one.copy) }
            stage = .done(Outcome(stopped: true))
            return
        }
        finish(&out, jobs: jobs.map { ($0.clip, $0.range, $0.part) }, trash: trash)
        stage = .done(out)
    }

    /// The copies are whole and checked: list them, then let the recordings go.
    private func finish(_ out: inout Outcome, jobs: [(clip: Clip, range: ClosedRange<Int>, part: ClosedRange<Int>)], trash: Bool) {
        guard let catalog = model.catalog else { return }
        model.develop.flushSave()
        var listed: [Clip] = []
        for one in out.made {
            guard let job = jobs.first(where: { $0.clip.id == one.clip.id }) else { continue }
            // With extra at the ends, the part stays marked inside it.
            let marks = ClipMarks(first: job.part.lowerBound - job.range.lowerBound, last: job.part.upperBound - job.range.lowerBound)
            do { try catalog.addCopy(one.copy, of: one.clip, marks: marks.range(of: job.range.count) == nil ? ClipMarks() : marks); listed.append(one.clip) } catch {
                out.problems.append("\(one.copy.lastPathComponent) was made but could not be added to the library, so its recording was kept. \(error.localizedDescription)")
            }
        }
        if trash, !listed.isEmpty {
            if let playing = model.previewClipId ?? model.movieClip?.id, listed.contains(where: { $0.id == playing }) { model.stopPreview() }
            for (clip, moved) in zip(listed, FileOps.trash(listed.map { URL(fileURLWithPath: $0.path) })) {
                guard moved.ok else {
                    out.problems.append("\(moved.source.lastPathComponent) could not be moved to the Trash, so it is still there.")
                    continue
                }
                out.trashed.append((moved, try? catalog.annotations(clipId: clip.id)))
                try? catalog.forget(clipId: clip.id)
            }
            model.lastDelete = out.trashed.map(\.file)
            model.clearSelection()
        }
        model.reload()
        model.generateMissingPosters()
    }

    /// Brings the recordings back, with what was set on them. The trimmed clips stay.
    func putBack() {
        guard case .done(var out) = stage, !out.trashed.isEmpty, let catalog = model.catalog else { return }
        let set = Dictionary(out.trashed.map { ($0.file.source.path, $0.set) }, uniquingKeysWith: { a, _ in a })
        out.problems = []
        var left: [(file: FileOps.Moved, set: ClipAnnotations?)] = []
        for (one, back) in zip(out.trashed, FileOps.restore(out.trashed.map(\.file))) {
            guard back.ok, let url = back.destination else {
                out.problems.append("\(one.file.source.lastPathComponent) could not be put back: \(back.error ?? "unknown error")")
                left.append(one)
                continue
            }
            do {
                let id = try catalog.upsert(Scanner.indexOne(url: url))
                if let was = set[url.path] ?? nil { try catalog.setAnnotations(was, clipId: id) }
            } catch { out.problems.append("\(url.lastPathComponent) is back, but not in the library yet. Scan its folder.") }
        }
        out.trashed = left
        out.putBack = left.isEmpty
        model.lastDelete = left.map(\.file)
        model.reload()
        model.generateMissingPosters()
        stage = .done(out)
    }

    /// For snapshots: a stage as it looks, with nothing written.
    func pretend(_ stage: Stage, index: Int = 0, fraction: Double = 0) { self.stage = stage; self.index = index; self.fraction = fraction }
}

struct TrimSheet: View {
    @ObservedObject var model: LibraryModel
    @StateObject private var run: TrimRun
    /// Called as it closes, with the recordings that are no longer there.
    var onClose: (Set<String>) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    init(ids: [Int64], model: LibraryModel, onClose: @escaping (Set<String>) -> Void = { _ in }) {
        self.init(run: TrimRun(ids: ids, model: model), model: model, onClose: onClose)
    }
    init(run: @autoclosure @escaping () -> TrimRun, model: LibraryModel, onClose: @escaping (Set<String>) -> Void = { _ in }) {
        self.model = model
        self.onClose = onClose
        _run = StateObject(wrappedValue: run())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch run.stage {
            case .choose: choose
            case .working: working
            case .done(let out): done(out)
            }
        }
        .padding(.top, 20).padding(.horizontal, 22).padding(.bottom, 18)
        .frame(width: 648)
        .foregroundStyle(HW.ink)
        .interactiveDismissDisabled(run.working)
        .task { await run.survey() }
    }

    private func close() {
        var gone: Set<String> = []
        if case .done(let out) = run.stage { gone = Set(out.trashed.map(\.file.source.path)) }
        onClose(gone)
        dismiss()
    }

    private func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? one : "\(n) \(many)" }

    // MARK: stages

    @ViewBuilder private var choose: some View {
        let going = run.going, one = going.count == 1
        let was = going.reduce(Int64(0)) { $0 + $1.clip.fileSize }, now = going.reduce(Int64(0)) { $0 + run.size($1) }
        TrimHeader(title: "Trim \(run.items.count == 1 ? "this clip" : count(going.count, "1 clip", "clips")) to in and out",
                   detail: "\(going.reduce(0) { $0 + run.cut($1).count }.formatted()) of \(going.reduce(0) { $0 + LibraryModel.markable($1.clip) }.formatted()) fr")
        if !going.isEmpty { TrimSizes(names: ("Now", "Trimmed", run.trash ? "You save" : "You could save"), was: was, now: now, model: model) }
        list
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Extra at each end").font(Theme.Typography.system(13))
                note("Room for transitions and small changes.")
            }
            Spacer()
            ApertureSegmented(options: [(0, "None"), (0.5, "½ s"), (1, "1 s")], selection: $run.extra, segmentWidth: 58)
        }
        VStack(alignment: .leading, spacing: 10) {
            SendTitle("What happens to the \(one ? "recording" : "recordings")?")
            HStack(spacing: 9) {
                SendPick(title: "Keep", detail: one ? "Writes a trimmed copy beside it" : "Writes a trimmed copy beside each", on: !run.trash) { run.trash = false }
                SendPick(title: "Move to Trash", detail: one ? "Only after the copy is checked" : "Only after every copy is checked", on: run.trash) { run.trash = true }
            }
        }
        if run.trash {
            let it = one ? "it" : "them"
            note(Text("Resolve timelines that use the full \(one ? "recording" : "recordings") will lose \(it).").foregroundColor(HW.amber)
                 + Text(going.allSatisfy { $0.clip.format == .mcrawMovie } ? " MCRAW OFX needs a new link or MOV of the trimmed \(one ? "clip" : "clips"), made in MotionCam’s app. DNG frames work at once."
                        : " Links and MOVs made from \(it) stay, but don’t fit the trimmed \(one ? "clip" : "clips"). Make new ones in MotionCam’s app, or send DNG frames."))
        }
        if let why = run.blocked { note(Text(why).foregroundColor(HW.amber)) }
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel") { close() }.buttonStyle(SheetButtonStyle(kind: .plain)).keyboardShortcut(.cancelAction)
            Button("Trim \(count(going.count, "clip", "clips"))") { Task { await run.start() } }
                .buttonStyle(SheetButtonStyle(kind: .send)).keyboardShortcut(.defaultAction)
                .disabled(!run.ready)
        }
    }

    private var list: some View {
        let rows = VStack(spacing: 0) {
            ForEach(run.items) { item in
                TrimRow(item: item, cut: run.cut(item), whole: run.whole(item),
                        size: model.bytes(item.problem == nil && !run.whole(item) ? run.size(item) : item.clip.fileSize))
                    .overlay(alignment: .top) { if item.id != run.items.first?.id { ScreenRule() } }
            }
        }
        return Group {
            if run.items.count > 5 { ScrollView(.vertical) { rows }.frame(height: 5.5 * TrimRow.height) } else { rows }
        }
        .screen()
    }

    @ViewBuilder private var working: some View {
        let jobs = run.going, name = jobs.indices.contains(run.index) ? jobs[run.index].name : ""
        TrimHeader(title: "Trimming \(count(jobs.count, "1 clip", "clips"))", detail: "\(run.index + 1) of \(jobs.count) · copying and checking")
        TrimBar(value: run.fraction).padding(14).screen()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Int(run.fraction * 100)) percent")
        note("\(name). Stopping now leaves every recording as it was.")
        HStack {
            Spacer()
            Button(run.stopping ? "Stopping…" : "Stop") { run.cancel() }
                .buttonStyle(SheetButtonStyle(kind: .plain)).keyboardShortcut(.cancelAction).disabled(run.stopping)
        }
    }

    @ViewBuilder private func done(_ out: TrimRun.Outcome) -> some View {
        let n = out.made.count, gone = out.trashed.count
        TrimHeader(title: out.stopped ? "Stopped" : n == 0 ? "Nothing was trimmed" : "\(count(n, "1 clip", "clips")) trimmed",
                   detail: out.stopped || n == 0 ? "every recording is as it was" : "every frame matches")
        if n > 0 { TrimSizes(names: ("Before", "Now", gone == n ? "In the Trash" : "Smaller by"), was: out.was, now: out.now,
                             free: gone == n ? out.was : nil, model: model) }
        if out.stopped {
            note("The copies made so far were removed.")
        } else if gone > 0 {
            note(gone == 1 ? "The recording is in the Trash. The space comes free when you empty it."
                           : "The \(gone) recordings are in the Trash. The space comes free when you empty it.")
        } else if n > 0 {
            note((out.putBack ? "Put back. " : "") + (n == 1 ? "The recording is still beside the trimmed clip. No space is saved until you remove it."
                                                              : "The recordings are still beside the trimmed clips. No space is saved until you remove them."))
        }
        ForEach(out.problems, id: \.self) { note(Text($0).foregroundColor(HW.amber)) }
        HStack(spacing: 8) {
            Spacer()
            if gone > 0 { Button(gone == 1 ? "Put recording back" : "Put recordings back") { run.putBack() }.buttonStyle(SheetButtonStyle(kind: .plain)) }
            Button("Done") { close() }.buttonStyle(SheetButtonStyle(kind: .send)).keyboardShortcut(.defaultAction)
        }
    }

    private func note(_ s: String) -> some View { note(Text(s)) }
    private func note(_ t: Text) -> some View {
        t.font(Theme.Typography.system(12)).foregroundStyle(HW.ink2).fixedSize(horizontal: false, vertical: true)
    }
}

private struct TrimHeader: View {
    let title: String
    let detail: String
    var body: some View {
        SendHeader(title: title, detail: detail, marks: [("M5 2H2v16h3M21 2h3v16h-3", HW.lamp, 2), ("M7 10h12", HW.accent, 3)])
    }
}

/// How much of it stays, as a bar.
struct TrimBar: View {
    var from = 0.0
    let value: Double
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { g in
            Capsule().fill(HW.lampTrack)
            Capsule().fill(HW.main).frame(width: max(3, g.size.width * min(1, max(0, value)))).offset(x: g.size.width * from)
        }
        .frame(height: height)
    }
}

struct TrimSizes: View {
    let names: (String, String, String)
    let was: Int64
    let now: Int64
    /// The third figure, when it is not the difference.
    var free: Int64?
    let model: LibraryModel

    var body: some View {
        VStack(spacing: 13) {
            HStack(alignment: .bottom, spacing: 22) {
                figure(names.0, was)
                Text("→").font(Theme.Typography.system(18)).foregroundStyle(HW.lampDim).padding(.bottom, 2).accessibilityHidden(true)
                figure(names.1, now)
                Spacer()
                figure(names.2, free ?? was - now, trailing: true)
            }
            TrimBar(value: Double(now) / Double(max(1, was))).accessibilityHidden(true)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .screen()
    }

    private func figure(_ name: String, _ bytes: Int64, trailing: Bool = false) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 3) {
            Text(name).font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
            Text(model.bytes(bytes)).font(Theme.Typography.mono(19, weight: Theme.Typography.weightMedium))
                .foregroundStyle(trailing ? HW.accent : HW.lamp).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TrimRow: View {
    static let height: CGFloat = 50
    let item: TrimRun.Item
    let cut: ClosedRange<Int>
    let whole: Bool
    let size: String

    var body: some View {
        let n = Double(max(1, LibraryModel.markable(item.clip)))
        let why = item.problem ?? (whole ? "This much extra is the whole clip. Left as it is." : nil)
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(Theme.Typography.system(13)).lineLimit(1).truncationMode(.middle)
                Text(why ?? "Frames \(cut.lowerBound.formatted()) to \(cut.upperBound.formatted())")
                    .font(Theme.Typography.system(12)).foregroundStyle(why == nil ? HW.ink2 : HW.amber).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if why == nil {
                TrimBar(from: Double(cut.lowerBound) / n, value: Double(cut.count) / n).frame(width: 180).accessibilityHidden(true)
            }
            Text(size).font(Theme.Typography.mono(11)).foregroundStyle(HW.ink2).frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: Self.height)
        .accessibilityElement(children: .combine)
    }
}
