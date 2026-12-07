import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The transfer peek
//
// The status capsule keeps one compact pill per job. A transfer's pill is also a button: click it and a
// graphite popover — the Looks picker's language, Esc or a click away closes it — tells the whole story:
// what is being copied where, the file in flight, one large white bar, the bytes, a measured speed,
// elapsed and remaining time, and Stop. When the batch ends the same peek becomes its summary — bytes,
// time, average speed, copied/skipped/failed — instead of freezing on the last live tick.
//
// Both transfer families feed the same picture: library Copy/Move/Undo/Import (`ClipMover` through
// `MoveUI`) and phone Copy/Offload (`TransferBatch`). Nothing here measures anything; the numbers are the
// batch's own, and the speed is `TransferMeter`'s.

/// Everything the peek draws, from either family, at one instant.
struct TransferPeek: Equatable {
    enum Family: String { case library, phone }
    enum Phase { case live, finished }

    var family: Family
    var phase: Phase
    /// "Copy", "Move", "Offload", "Undo", "Import".
    var mode: String
    var glyph: String
    /// The destination folder's path; nil for Undo, which puts each file back where it came from.
    var destination: String?
    /// Where the files come from, when that is worth saying ("Galaxy S25 Ultra · DCIM + Documents").
    var origin: String?
    var fileName: String?
    var fileBytes: Int64 = 0
    var fileTotal: Int64 = 0
    /// The batch's bytes accounted for so far, and the whole batch.
    var doneBytes: Int64
    var totalBytes: Int64
    /// The file being worked on (1-based) and the batch's file count.
    var fileIndex: Int
    var filesTotal: Int
    /// Smoothed while live; the whole run's average once finished.
    var rate: Double?
    var elapsed: TimeInterval
    var eta: TimeInterval?
    var copied = 0
    var skipped = 0
    var failed = 0
    /// Offload only: files removed from the phone after verifying.
    var removed: Int?
    /// Finished: bytes actually written by the batch.
    var writtenBytes: Int64 = 0
    var stoppable = false
    var stopping = false
    /// One honest sentence the numbers cannot say on their own ("Renamed in place…", "Stopped: …").
    var note: String?

    var fraction: Double {
        if totalBytes > 0 { return min(1, Double(doneBytes) / Double(totalBytes)) }
        return filesTotal == 0 ? 0 : Double(max(0, fileIndex - 1)) / Double(filesTotal)
    }

    var percentText: String {
        if phase == .finished && failed == 0 && totalBytes > 0 && doneBytes >= totalBytes { return "100%" }
        if totalBytes > 0 { return TransferText.percent(doneBytes, of: totalBytes) }
        return "\(Int((fraction * 100).rounded(.down)))%"
    }
}

// MARK: - Building the peek

extension LibraryModel {
    func transferPeek(_ family: TransferPeek.Family, now: Date = Date()) -> TransferPeek? {
        switch family {
        case .library: libraryTransferPeek(now: now)
        case .phone: phoneTransferPeek(now: now)
        }
    }

    /// Library Copy / Move / Undo / Import: the batch in flight, else the last one's summary.
    func libraryTransferPeek(now: Date) -> TransferPeek? {
        if let p = moveProgress, let job = moveJob {
            let renamed = p.copiedBytes == 0 && p.doneBytes > 0 && job.kind != .copy && job.kind != .importing
            return TransferPeek(
                family: .library, phase: .live, mode: job.kind.rawValue, glyph: Self.glyph(job.kind),
                destination: job.destination, origin: job.kind == .undo ? "back to where each file came from" : nil,
                fileName: p.index == 0 ? nil : p.name, fileBytes: p.fileBytes, fileTotal: p.fileTotal,
                doneBytes: p.batchBytes, totalBytes: p.totalBytes, fileIndex: max(1, p.index), filesTotal: p.total,
                rate: renamed ? nil : moveMeter?.bytesPerSecond, elapsed: now.timeIntervalSince(job.startedAt),
                eta: renamed ? nil : moveMeter?.eta(remaining: max(0, p.totalBytes - p.batchBytes)),
                note: renamed ? "Renamed in place on the same disk: nothing to copy." : nil)
        }
        guard let last = lastMove else { return nil }
        let r = last.report
        let kind = last.job?.kind ?? Self.kind(ofTitle: r.title)
        let firstTarget: String? = r.moved.first.flatMap {
            if case .moved(let to) = $0.kind { return (to as NSString).deletingLastPathComponent } else { return nil }
        }
        var peek = TransferPeek(
            family: .library, phase: .finished, mode: kind.rawValue, glyph: Self.glyph(kind),
            destination: last.job?.destination ?? (kind == .undo ? nil : firstTarget),
            origin: kind == .undo ? "back to where each file came from" : nil,
            doneBytes: r.doneBytes, totalBytes: r.totalBytes, fileIndex: r.outcomes.count, filesTotal: r.outcomes.count,
            rate: last.averageRate, elapsed: last.elapsed ?? 0,
            copied: r.moved.count, skipped: r.skipped.count, failed: r.failed.count + r.refusals.count,
            writtenBytes: r.copiedBytes > 0 ? r.copiedBytes : r.doneBytes)
        if r.refused { peek.note = "Refused: nothing was touched. The summary says why." }
        else if r.copiedBytes == 0 && r.doneBytes > 0 && kind != .copy && kind != .importing {
            peek.note = "Renamed in place on the same disk: no data was copied."
        }
        return peek
    }

    /// Phone Copy / Offload: the batch in flight, else the last one's summary.
    func phoneTransferPeek(now: Date) -> TransferPeek? {
        guard let b = transferBatch else { return nil }
        let device = offloadDevices.first { $0.serial == b.serial }.map(LibraryModel.phoneName) ?? "Phone"
        let roots = b.sourceRoots.map(AndroidOffload.sourceName)
        let origin = roots.isEmpty ? device : "\(device) · \(roots.joined(separator: " + "))"
        let copied = b.resultsSoFar.filter { $0.outcome == .copied }.count
        let skipped = b.resultsSoFar.filter { $0.outcome == .skipped }.count
        if b.running {
            return TransferPeek(
                family: .phone, phase: .live, mode: b.mode == .offload ? "Offload" : "Copy",
                glyph: b.mode == .offload ? "trash" : "doc.on.doc", destination: b.destination.path, origin: origin,
                fileName: b.currentName, fileBytes: b.currentBytes, fileTotal: b.currentSize,
                doneBytes: b.shownBytes, totalBytes: b.totalBytes,
                fileIndex: min(b.files.count, b.done + 1), filesTotal: b.files.count,
                rate: b.meter.bytesPerSecond, elapsed: b.elapsed(at: now), eta: b.eta,
                copied: copied, skipped: skipped, failed: b.failed,
                removed: b.mode == .offload ? b.removed : nil,
                stoppable: true, stopping: b.stopRequested,
                note: b.stopRequested ? "Stopping after this file; nothing is deleted mid-file." : nil)
        }
        let r = b.report
        var peek = TransferPeek(
            family: .phone, phase: .finished, mode: b.mode == .offload ? "Offload" : "Copy",
            glyph: b.mode == .offload ? "trash" : "doc.on.doc", destination: b.destination.path, origin: origin,
            doneBytes: b.doneBytes, totalBytes: b.totalBytes, fileIndex: b.files.count, filesTotal: b.files.count,
            rate: b.averageRate(at: now), elapsed: b.elapsed(at: now),
            copied: r?.copied ?? copied, skipped: r?.skipped ?? skipped, failed: r?.failed ?? b.failed,
            removed: b.mode == .offload ? b.removed : nil, writtenBytes: r?.bytes ?? b.transferredBytes)
        if let r, r.stopped { peek.note = "Stopped: \(b.files.count - r.results.count) not attempted." }
        else if (r?.failed ?? 0) > 0, b.mode == .offload { peek.note = "Files that failed stayed on the phone." }
        return peek
    }

    private static func glyph(_ kind: MoveJob.Kind) -> String {
        switch kind {
        case .copy: "doc.on.doc"
        case .move: "arrow.right.doc.on.clipboard"
        case .undo: "arrow.uturn.backward"
        case .importing: "square.and.arrow.down"
        }
    }

    private static func kind(ofTitle title: String) -> MoveJob.Kind {
        if title.hasPrefix("Copy") { return .copy }
        if title.hasPrefix("Undo") { return .undo }
        if title.hasPrefix("Import") { return .importing }
        return .move
    }

    /// "SYNTH_VAULT › Footage" for `/Volumes/SYNTH_VAULT/Footage`; the last two folders elsewhere.
    static func placeName(_ path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        if parts.count >= 2, parts[0] == "Volumes" {
            return parts.count > 2 ? "\(parts[1]) › \(parts.last!)" : parts[1]
        }
        return parts.suffix(2).joined(separator: " › ")
    }
}

extension TransferBatch {
    /// The results recorded so far, in file order.
    var resultsSoFar: [AndroidOffload.FileResult] { (0 ..< files.count).compactMap { result(at: $0) } }
    /// The size of the file being pulled.
    var currentSize: Int64 { current.map { files[$0].size } ?? 0 }
}

// MARK: - Drawing it

/// The peek, ticking once a second while live so elapsed time moves even between progress ticks.
struct TransferPeekPanel: View {
    @ObservedObject var model: LibraryModel
    let family: TransferPeek.Family
    var onClose: () -> Void = {}

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let peek = model.transferPeek(family, now: context.date) {
                TransferPeekView(peek: peek, model: model, onClose: onClose)
            } else {
                Text("No transfer yet")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
                    .padding(16)
                    .frame(width: TransferPeekView.width)
                    .background(Theme.Surface.sheet)
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

struct TransferPeekView: View {
    static let width: CGFloat = 368
    let peek: TransferPeek
    @ObservedObject var model: LibraryModel
    var onClose: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            rule
            if peek.phase == .live { live } else { finished }
            rule
            stats
            if let note = peek.note {
                Text(note)
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(peek.failed > 0 || peek.stopping ? Theme.Status.warning : Theme.Text.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            buttons.padding(.top, 14)
        }
        .lineLimit(1)
        .tracking(0)
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
        .background(Theme.Surface.sheet)
        .environment(\.colorScheme, .dark)
    }

    private var rule: some View {
        Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke).padding(.vertical, 12)
    }

    // MARK: header — mode and destination

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: peek.phase == .finished ? (peek.failed > 0 ? "exclamationmark.triangle" : "checkmark")
                                                          : peek.glyph)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(peek.phase == .finished && peek.failed > 0 ? Theme.Status.warning : Theme.Text.primary)
                MonoLabel(text: peek.phase == .live ? peek.mode : "\(peek.mode) · \(peek.failed > 0 ? "finished" : "done")",
                          size: 10, tracking: 0.12, ink: Theme.Text.primary)
                Spacer(minLength: 8)
                MonoLabel(text: peek.phase == .live ? "File \(peek.fileIndex) of \(peek.filesTotal)"
                                                    : "\(peek.filesTotal) file\(peek.filesTotal == 1 ? "" : "s")",
                          size: 9.5, tracking: 0.1)
            }
            Text(peek.destination.map { "→ " + LibraryModel.placeName($0) } ?? "→ original folders")
                .font(Theme.Typography.system(13, weight: Theme.Typography.weightSemibold))
                .foregroundStyle(Theme.Text.primary)
                .truncationMode(.middle)
                .help(peek.destination ?? "Each file goes back to the folder it was moved from")
            if let path = peek.destination {
                Text(path)
                    .font(Theme.Typography.mono(10))
                    .foregroundStyle(Theme.Text.tertiary)
                    .truncationMode(.middle)
            }
            if let origin = peek.origin {
                Text("from " + origin)
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.secondary)
                    .truncationMode(.tail)
            }
        }
    }

    // MARK: body — the file, the bar, the percent

    private var live: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                MonoLabel(text: "Now", size: 9, tracking: 0.12)
                Text(peek.fileName ?? "preparing…")
                    .font(Theme.Typography.mono(11.5))
                    .foregroundStyle(peek.fileName == nil ? Theme.Text.tertiary : Theme.Text.primary)
                    .truncationMode(.middle)
                    .help(peek.fileName ?? "")
                Spacer(minLength: 0)
            }
            if peek.fileTotal > 0 {
                HStack(spacing: 8) {
                    ProgressTrack(fraction: Double(peek.fileBytes) / Double(peek.fileTotal), height: 2)
                    Text("\(model.bytesPair(peek.fileBytes, peek.fileTotal))")
                        .font(Theme.Typography.mono(10))
                        .foregroundStyle(Theme.Text.tertiary)
                        .monospacedDigit()
                        .fixedSize()
                }
                .padding(.top, 7)
            }
            bar.padding(.top, 14)
        }
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: 0) {
            MonoLabel(text: "Last transfer", size: 9, tracking: 0.12)
            bar.padding(.top, 12)
        }
    }

    /// One large white bar, the percent big beside the bytes.
    private var bar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressTrack(fraction: peek.phase == .finished && peek.failed == 0 && peek.totalBytes == 0 ? 1 : peek.fraction,
                          height: 8)
            HStack(alignment: .firstTextBaseline) {
                Text(peek.percentText)
                    .font(Theme.Typography.mono(24))
                    .foregroundStyle(Theme.Text.primary)
                    .monospacedDigit()
                Spacer(minLength: 8)
                // The bytes are in the footer; beside the percent, how the files stand.
                Text(fileTally)
                    .font(Theme.Typography.mono(11))
                    .foregroundStyle(Theme.Text.secondary)
                    .monospacedDigit()
            }
        }
    }

    // MARK: footer — bytes, speed, time

    @ViewBuilder private var stats: some View {
        if peek.phase == .live {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    stat("Written", model.bytesPair(peek.doneBytes, peek.totalBytes))
                    stat("Speed", TransferText.rate(peek.rate))
                }
                GridRow {
                    stat("Elapsed", TransferText.duration(peek.elapsed))
                    stat("Remaining", peek.eta.map(TransferText.duration) ?? "—")
                }
            }
        } else {
            // The summary's numbers are short, so three abreast; the file counts get the full width.
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    stat("Written", model.bytes(peek.writtenBytes), width: 96)
                    stat("Avg speed", TransferText.rate(peek.rate), width: 96)
                    stat("Elapsed", TransferText.duration(peek.elapsed), width: 96)
                }
                GridRow {
                    stat("Files", filesLine, tone: peek.failed > 0 ? Theme.Status.warning : Theme.Text.primary, width: nil)
                        .gridCellColumns(3)
                }
            }
        }
    }

    /// "3 landed · 4 queued" while live; "8 of 8 landed" once finished.
    private var fileTally: String {
        let landed = peek.copied + peek.skipped
        if peek.phase == .finished { return "\(landed) of \(peek.filesTotal) landed" }
        let queued = max(0, peek.filesTotal - peek.fileIndex)
        // The phone batch reports each file's outcome as it lands; a library batch only says which file it
        // is on, so its count is of files finished, whatever became of them.
        let done = peek.family == .phone ? landed : max(0, peek.fileIndex - 1)
        var parts = ["\(done) done"]
        if peek.failed > 0 { parts.append("\(peek.failed) failed") }
        parts.append("\(queued) queued")
        return parts.joined(separator: " · ")
    }

    private var filesLine: String {
        var parts = ["\(peek.copied) copied"]
        if peek.skipped > 0 { parts.append("\(peek.skipped) skipped") }
        parts.append("\(peek.failed) failed")
        if let removed = peek.removed, removed > 0 { parts.append("\(removed) off phone") }
        return parts.joined(separator: " · ")
    }

    private func stat(_ key: String, _ value: String, tone: Color = Theme.Text.primary,
                      width: CGFloat? = 140) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            MonoLabel(text: key, size: 9, tracking: 0.12)
            Text(value)
                .font(Theme.Typography.mono(12))
                .foregroundStyle(tone)
                .monospacedDigit()
                .truncationMode(.middle)
        }
        .frame(minWidth: width, alignment: .leading)
    }

    // MARK: buttons

    private var buttons: some View {
        HStack(spacing: 8) {
            if peek.stoppable { StopButton(model: model) }
            if peek.phase == .finished { detailsButton }
            Spacer(minLength: 0)
            Button("Close", action: onClose)
                .buttonStyle(SheetButtonStyle())
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc). The transfer carries on.")
        }
    }

    @ViewBuilder private var detailsButton: some View {
        switch peek.family {
        case .library:
            if let last = model.lastMove {
                Button("Details…") {
                    onClose()
                    // The popover has to be gone before a sheet can attach to the window.
                    DispatchQueue.main.async { model.moveSummary = last }
                }
                .buttonStyle(SheetButtonStyle())
                .help("Every clip in the batch and what happened to it")
            }
        case .phone:
            if let b = model.transferBatch, let report = b.report, model.selectedPhone == b.serial {
                Button("Details…") {
                    onClose()
                    DispatchQueue.main.async {
                        model.transferSummary = TransferSummary(origin: .browser, mode: b.mode, report: report)
                    }
                }
                .buttonStyle(SheetButtonStyle())
                .help("Every file in the batch, which folder it came from, and what happened to it")
            }
        }
    }
}
