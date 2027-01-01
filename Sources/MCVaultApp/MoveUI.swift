import AppKit
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import MCRAWCore

/// A finished move/undo/import batch, as presented in the summary sheet and the transfer peek.
struct MoveSummary: Identifiable {
    let id = UUID()
    let report: ClipMover.Report
    /// What ran and where to, and how long it took. Absent for a summary built without running a batch.
    var job: MoveJob?
    var elapsed: TimeInterval?

    /// Bytes streamed over the whole run: nil for a run of renames, or one too short to divide.
    var averageRate: Double? {
        guard let elapsed, elapsed >= 0.5, report.copiedBytes > 0 else { return nil }
        return Double(report.copiedBytes) / elapsed
    }
}

/// A library batch's identity, for the peek: the verb the person chose and the folder it writes into.
struct MoveJob: Equatable {
    enum Kind: String { case copy = "Copy", move = "Move", undo = "Undo", importing = "Import" }
    let kind: Kind
    /// The destination folder; nil for Undo, which puts each file back where it came from.
    let destination: String?
    let startedAt: Date
}

// MARK: - Model

extension LibraryModel {
    /// The clips an action applies to: the whole selection, or just `clip` when it was right-clicked
    /// outside the selection. Display order, so a batch runs in the order the user sees.
    func actionIds(for clip: Clip? = nil) -> [Int64] {
        if let clip, !selectedIds.contains(clip.id) { return [clip.id] }
        let ids = selectedIds.isEmpty ? Set(selection.map { [$0] } ?? []) : selectedIds
        return clips.map(\.id).filter(ids.contains)
    }

    /// Ask for a folder, then move. `start` pre-points the panel (a volume row drop uses it).
    func chooseMoveDestination(for ids: [Int64], start: URL? = nil) { chooseDestination(.move, for: ids, start: start) }

    /// Ask for a folder, then copy. Same panel as a move; the source is left alone.
    func chooseCopyDestination(for ids: [Int64], start: URL? = nil) { chooseDestination(.copy, for: ids, start: start) }

    private func chooseDestination(_ kind: MoveJob.Kind, for ids: [Int64], start: URL?) {
        guard !ids.isEmpty, moveProgress == nil else { return }
        let wanted = Set(ids), paths = allClips.filter { wanted.contains($0.id) && $0.format == .mcraw }.map(\.path)
        Task { @MainActor in
            let found = await Task.detached(priority: .userInitiated) { ClipCompanions.Tally(ofRaw: paths) }.value
            guard moveProgress == nil else { return }
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "\(kind.rawValue) Here"
            panel.message = "\(kind.rawValue) \(ids.count) clip\(ids.count == 1 ? "" : "s") to…"
            panel.directoryURL = start ?? allClips.first { $0.id == ids[0] }
                .map { URL(fileURLWithPath: $0.path).deletingLastPathComponent() }
            if !found.isEmpty {
                let view = NSHostingView(rootView: CompanionChoice(kind: kind, found: found))
                view.setFrameSize(view.fittingSize)
                panel.accessoryView = view
                panel.isAccessoryViewDisclosed = true
            }
            panel.begin { response in
                guard response == .OK, let url = panel.url else { return }
                Task { @MainActor in kind == .copy ? self.copy(ids, to: url) : self.move(ids, to: url) }
            }
        }
    }

    /// The originals stay, so nothing needs stopping: the preview keeps reading its own file.
    func copy(_ ids: [Int64], to folder: URL) {
        guard !ids.isEmpty else { return }
        let along = CompanionChoice.chosen(.copy)
        runBatch(.copy, destination: folder.path, total: ids.count) { catalog, progress in
            ClipMover.copy(clipIds: ids, to: folder, catalog: catalog, along: along, progress: progress)
        }
    }

    /// `ids` dropped on a folder go without a question, with what was last chosen for a move.
    func move(_ ids: [Int64], to folder: URL) {
        guard !ids.isEmpty else { return }
        // The preview decoder holds the file open; a cross-volume move would leave it reading a deleted inode.
        if let playing = previewClipId, ids.contains(playing) { stopPreview() }
        let along = CompanionChoice.chosen(.move)
        runBatch(.move, destination: folder.path, total: ids.count) { catalog, progress in
            ClipMover.move(clipIds: ids, to: folder, catalog: catalog, along: along, progress: progress)
        }
    }

    func undoLastMove() {
        if previewClipId != nil { stopPreview() }
        runBatch(.undo, destination: nil, total: 1) { catalog, progress in
            ClipMover.undoLast(catalog: catalog, progress: progress)
        }
    }

    func importFiles(_ urls: [URL], into folder: URL) {
        runBatch(.importing, destination: folder.path, total: urls.count) { catalog, progress in
            ClipMover.importFiles(urls, into: folder, catalog: catalog, progress: progress)
        }
    }

    /// File work runs off the main thread on its own catalogue connection (sqlite connections are not
    /// shared across threads); the window's connection just reloads when the batch is done.
    private func runBatch(_ kind: MoveJob.Kind, destination: String?, total: Int,
                          _ work: @escaping @Sendable (Catalog, @escaping (ClipMover.Progress) -> Void) -> ClipMover.Report) {
        guard moveProgress == nil, let dbURL = catalog?.url else { return }
        let job = MoveJob(kind: kind, destination: destination, startedAt: Date())
        moveProgress = ClipMover.Progress(index: 0, total: total, name: "", fileFraction: 0)
        moveJob = job
        moveMeter = TransferMeter(startedAt: job.startedAt)
        Task { @MainActor in
            let report = await Task.detached(priority: .userInitiated) { () -> ClipMover.Report in
                guard let catalog = try? Catalog(url: dbURL) else {
                    return ClipMover.Report(title: "Move", outcomes: [ClipMover.Outcome(
                        clipId: 0, name: dbURL.lastPathComponent, kind: .refused("cannot open the catalogue"))], refused: true)
                }
                let throttle = ProgressThrottle()
                return work(catalog) { p in
                    guard throttle.shouldPost(p) else { return }
                    let at = Date()
                    Task { @MainActor in
                        // A tick that lands after the batch has ended must not bring the live state back.
                        guard self.moveJob == job else { return }
                        self.moveProgress = p
                        self.moveMeter?.record(bytes: p.copiedBytes, at: at)
                    }
                }
            }.value
            moveProgress = nil
            moveJob = nil
            moveMeter = nil
            moveSummary = MoveSummary(report: report, job: job, elapsed: Date().timeIntervalSince(job.startedAt))
            lastMove = moveSummary
            notice = report.summary
            canUndoMove = ClipMover.canUndo()
            reload()
        }
    }

    // MARK: drops

    /// URLs dropped on a folder row: clips already in the catalogue are moved there; `.mcraw` files that
    /// are not (dragged in from Finder) are copied in and indexed.
    func drop(_ urls: [URL], ontoFolder folder: String) -> Bool {
        let (known, unknown) = partition(urls)
        guard !known.isEmpty || !unknown.isEmpty else { return false }
        let target = URL(fileURLWithPath: folder)
        if !known.isEmpty { move(known, to: target) }
        else { importFiles(unknown, into: target) }
        return true
    }

    /// A volume row names a disk, not a folder, so the drop opens the chooser on that disk's clip folder
    /// rather than guessing where on it the files should land.
    func drop(_ urls: [URL], ontoVolume volume: String) -> Bool {
        let (known, _) = partition(urls)
        guard !known.isEmpty else { return false }
        chooseMoveDestination(for: known, start: clipFolder(onVolume: volume))
        return true
    }

    /// Files dropped on the grid or list from Finder: copy into the selected folder (or ask), then index.
    func dropImport(_ urls: [URL]) -> Bool {
        let (_, unknown) = partition(urls)
        guard !unknown.isEmpty else { return false }
        if let folder = selectedFolder {
            importFiles(unknown, into: URL(fileURLWithPath: folder))
            return true
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Import Here"
        panel.message = "Copy \(unknown.count) clip\(unknown.count == 1 ? "" : "s") into…"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in self.importFiles(unknown, into: url) }
        }
        return true
    }

    private func partition(_ urls: [URL]) -> (known: [Int64], unknown: [URL]) {
        let byPath = Dictionary(allClips.map { ($0.path, $0.id) }, uniquingKeysWith: { a, _ in a })
        var known: [Int64] = [], unknown: [URL] = []
        for url in urls where url.isFileURL && url.pathExtension.lowercased() == "mcraw" {
            if let id = byPath[url.path] { known.append(id) } else { unknown.append(url) }
        }
        return (known, unknown)
    }

    /// Deepest folder holding every clip on the volume.
    func clipFolder(onVolume volume: String) -> URL? {
        let dirs = allClips.filter { $0.volume == volume }
            .map { ($0.path as NSString).deletingLastPathComponent.split(separator: "/").map(String.init) }
        guard var common = dirs.first else { return nil }
        for d in dirs.dropFirst() {
            common = Array(zip(common, d).prefix { $0 == $1 }.map(\.0))
        }
        return URL(fileURLWithPath: "/" + common.joined(separator: "/"))
    }

    func dragFiles(_ ids: [Int64]) -> [ClipFile] {
        let wanted = Set(ids)
        return allClips.filter { wanted.contains($0.id) }
            .map { ClipFile(id: $0.id, url: URL(fileURLWithPath: $0.path)) }
    }
}

/// Posts progress at most ~10 times a second, plus every clip change, so a fast copy does not flood the
/// main actor.
private final class ProgressThrottle: @unchecked Sendable {
    private var last = Date.distantPast
    private var index = -1

    func shouldPost(_ p: ClipMover.Progress) -> Bool {
        let now = Date()
        guard p.index != index || now.timeIntervalSince(last) > 0.1 || p.fileFraction >= 1 else { return false }
        index = p.index
        last = now
        return true
    }
}

// MARK: - Drag and drop

/// One clip's file, as handed to Finder (or to our own sidebar) in a drag.
struct ClipFile: Transferable {
    let id: Int64
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.url)
    }
}

/// Makes a tile or row draggable. On macOS 26+ every selected clip travels together; before that SwiftUI
/// can only drag one item, so it is the clip under the pointer.
struct ClipDragSource: ViewModifier {
    let clip: Clip

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.draggable(containerItemID: clip.id)
        } else {
            content.onDrag { NSItemProvider(object: URL(fileURLWithPath: clip.path) as NSURL) }
        }
    }
}

/// Container side of the multi-item drag: maps the dragged ids to their files, and makes dragging any
/// selected clip carry the whole selection.
struct ClipDragContainer: ViewModifier {
    @ObservedObject var model: LibraryModel

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .dragContainer(for: ClipFile.self, itemID: \.id) { ids in model.dragFiles(ids) }
                .dragContainerSelection(model.actionIds())
        } else {
            content
        }
    }
}

/// Sidebar rows that accept dropped clips. While a drag is over one it is drawn as the mockup's
/// `.nav.drop`: a `--wash` fill inside a 1.5 pt `--brandLine` edge, so the target is unambiguous.
struct ClipDropTarget: ViewModifier {
    let onDrop: ([URL]) -> Bool
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        content
            .background(shape.fill(hovering ? Theme.Accent.wash : .clear))
            .overlay(shape.strokeBorder(Theme.Accent.brandLine, lineWidth: hovering ? 1.5 : 0))
            .dropDestination(for: URL.self) { urls, _ in onDrop(urls) } isTargeted: { hovering = $0 }
    }
}

extension View {
    func clipDropTarget(_ onDrop: @escaping ([URL]) -> Bool) -> some View {
        modifier(ClipDropTarget(onDrop: onDrop))
    }
}

// MARK: - What goes along

/// In the folder window, when the clips have links or MOVs from MotionCam's app: whether those go too. Remembered, for a move
/// and a copy apart. On at first, so a link keeps working.
struct CompanionChoice: View {
    let kind: MoveJob.Kind
    let found: ClipCompanions.Tally
    @AppStorage private var links: Bool
    @AppStorage private var movies: Bool

    init(kind: MoveJob.Kind, found: ClipCompanions.Tally) {
        self.kind = kind; self.found = found
        _links = AppStorage(wrappedValue: true, Self.key(kind, "Links"))
        _movies = AppStorage(wrappedValue: true, Self.key(kind, "Movies"))
    }

    private static func key(_ kind: MoveJob.Kind, _ what: String) -> String { "along\(kind.rawValue)\(what)" }

    static func chosen(_ kind: MoveJob.Kind) -> ClipCompanions {
        func on(_ what: String) -> Bool { UserDefaults.standard.object(forKey: key(kind, what)) as? Bool ?? true }
        return ClipCompanions((on("Links") ? [.links] : []) + (on("Movies") ? [.movies] : []))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(kind.rawValue) these along with the clips:")
            if found.links > 0 {
                Toggle("\(found.links) MotionCam link\(found.links == 1 ? "" : "s") (\(size(found.linkBytes)))", isOn: $links)
            }
            if found.movies > 0 {
                Toggle("\(found.movies) MCRAW MOV\(found.movies == 1 ? "" : "s") (\(size(found.movieBytes)))", isOn: $movies)
            }
            if found.links > 0 {
                Text(kind == .copy ? "Without a link or MOV, MCVault sends the copies to Resolve as DNG frames."
                                   : "A link that stays behind stops working.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .fixedSize()
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

// MARK: - Summary sheet

struct MoveSummarySheet: View {
    let summary: MoveSummary
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let r = summary.report
        VStack(alignment: .leading, spacing: 10) {
            Text(r.summary).font(.system(size: 13, weight: .semibold))
            if r.refused {
                Text("Nothing was touched. Resolve these, or leave them out of the selection, and try again.")
                    .font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    section("Refused", r.refusals, Theme.Status.error)
                    section("Failed", r.failed, Theme.Status.error)
                    section("Skipped", r.skipped, Theme.Text.secondary)
                    section(r.verb.capitalized, r.moved, Theme.Status.ok)
                    section("Went along", r.along, Theme.Status.ok)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120, maxHeight: 320)
            HStack {
                if !r.moved.isEmpty && model.canUndoMove && !r.title.hasPrefix("Undo") && !r.title.hasPrefix("Import") {
                    Button(r.title.hasPrefix("Copy") ? "Undo This Copy" : "Undo This Move") {
                        dismiss(); model.undoLastMove()
                    }
                }
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 560)
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [ClipMover.Outcome], _ tint: Color) -> some View {
        if !items.isEmpty {
            Text("\(title.uppercased())  \(items.count)")
                .font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1.2)
                .foregroundStyle(tint).padding(.top, 6)
            ForEach(Array(items.enumerated()), id: \.offset) { _, o in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(o.name).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                    Text(detail(o.kind)).font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(2).truncationMode(.middle)
                }
            }
        }
    }

    private func detail(_ k: ClipMover.Outcome.Kind) -> String {
        switch k {
        case .moved(let to): return "→ " + (to as NSString).deletingLastPathComponent
        case .skipped(let s), .failed(let s), .refused(let s): return s
        }
    }
}
