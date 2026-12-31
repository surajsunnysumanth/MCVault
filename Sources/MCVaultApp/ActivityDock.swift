import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The status capsule
//
// Aperture's `.status`: a Smoke capsule floating at the foot of the browser, in mono. It carries everything
// the old activity dock did — what the view adds up to, the pager, the selection, one pill per job in
// flight (Refresh, Posters, Mount, Offload or Copy, Move), the warning or notice, Move summary and Undo —
// and, in the grid, the size slider that sets the contact sheet's row height.

enum DockMetrics {
    /// `.status{gap:14px;padding:0 14px}`
    static let gap: CGFloat = 14
    static let pad: CGFloat = 14
    static let sep: CGFloat = 14
    static let shadowRadius: CGFloat = 7
    static let shadowY: CGFloat = 4
    static let job: CGFloat = 22
    static let jobPad: CGFloat = 8
    static let jobGap: CGFloat = 7
    static let jobGlyph: CGFloat = 11
    static let fileMax: CGFloat = 220
    static let barWidth: CGFloat = 48
    static let barHeight: CGFloat = 2
    static let noticeGap: CGFloat = 6
    static let linkGap: CGFloat = 8
}

struct ActivityDock: View {
    @ObservedObject var model: LibraryModel
    /// The pager, in the views that scroll through clips.
    var pager: TablePager? = nil
    /// Nothing scrolls beneath it (calendar, a page without pictures): the solid twin.
    var solid = false
    /// The transfer whose peek is open ("library" or "phone"), if any.
    @State private var peek: String?

    var body: some View {
        // The design's capsule while it fits; in a narrow browser the jobs drop the file they are on (their
        // tooltips still name it) and their bars, and the move links keep only their glyphs.
        ViewThatFits(in: .horizontal) {
            content(full: true)
            content(full: false)
        }
        .font(Theme.Typography.mono(10.5))
        .tracking(Theme.Typography.tracking(0.05, size: 10.5))
        .foregroundStyle(Theme.Text.secondary)
        .lineLimit(1)
        .padding(.horizontal, DockMetrics.pad)
        .frame(maxWidth: .infinity)
        .frame(height: Theme.Layout.dockHeight)
        .smoke(solid: solid)
    }

    private func content(full: Bool) -> some View {
        HStack(spacing: DockMetrics.gap) {
            totals
                .hint(BuildStamp.text)
            if let pager {
                separator
                PagerControl(pager: pager)
            }
            separator
            selection
            ForEach(jobs) { job in
                if job.id == jobs.first?.id { separator }
                jobView(job, full: full)
                if job.stoppable {
                    if job.id == "export" {
                        StopButton(model: model, action: { model.stopExports() },
                                   isStopping: model.exportRun?.stopping == true,
                                   tip: "Stop the export; the half-written movie is removed and the queue cleared")
                    } else if job.id == "auto" {
                        StopButton(model: model, action: { model.stopAutoGrade() },
                                   isStopping: model.autoRun?.stopping == true,
                                   tip: "Stop here; the clips already done keep their new grade, and Undo Grade Change puts them back")
                    } else {
                        StopButton(model: model)
                    }
                }
            }
            Spacer(minLength: 0)
            trailing(full: full)
            if model.mode == .grid, model.pendingDrive == nil {
                separator
                // The contact sheet's target row height (and, on the phone page, its tile size).
                SizeSlider(value: $model.tileWidth, range: GridMetrics.rowHeightRange)
                    .fixedSize()
            }
        }
    }

    private var separator: some View {
        OSDDivider(height: DockMetrics.sep)
    }

    private func strong(_ s: String) -> Text {
        Text(s).fontWeight(.medium).foregroundStyle(Theme.Text.primary)
    }

    // MARK: what the view holds

    /// "9 OF 1,166 · 49.6 GB · 1,584 FR", or on the phone, "21 ON PHONE · 23.18 GB".
    private var totals: Text {
        if model.selectedPhone != nil {
            // MotionCam's figure, as it always was; the stock source in view is its own clause.
            let tally = PhoneGallery.tally(model.phoneVisibleClips)
            // Photos alone, or the camera roll alone: no "0 ON PHONE" in front of it.
            if tally.motionCam == 0, tally.stock > 0 {
                return strong("\(tally.stock)") + Text(" STOCK · \(model.bytes(tally.stockBytes).uppercased())")
            }
            let stock = tally.stock > 0 ? Text(" · ") + strong("\(tally.stock)") + Text(" STOCK") : Text("")
            return strong("\(tally.motionCam)") + Text(" ON PHONE · \(model.bytes(tally.motionCamBytes).uppercased())") + stock
        }
        // In Calendar the Day filter is the selection, not the view: the totals are the working view's.
        let shown = model.mode == .calendar ? model.dayScope : model.clips
        let frames = shown.reduce(0) { $0 + $1.videoFrames }
        let bytes = model.bytes(shown.reduce(0) { $0 + $1.fileSize }).uppercased()
        if model.mode == .calendar {
            return strong(shown.count.formatted()) + Text(" CLIPS · \(bytes) · \(frames.formatted()) FR")
        }
        return strong(shown.count.formatted()) + Text(" OF \(model.allClips.count.formatted()) · \(bytes) · \(frames.formatted()) FR")
    }

    /// "1 SELECTED", "7 SELECTED · 1,361 FR · 56.7 s", "NONE SELECTED"; in Calendar, the picked day.
    private var selection: Text {
        if model.selectedPhone != nil {
            let n = model.phoneSelection.count
            return n == 0 ? Text("NONE SELECTED") : strong("\(n)") + Text(" SELECTED")
        }
        if model.mode == .calendar {
            guard let day = model.filterDay else { return Text("NO DAY PICKED") }
            let n = model.clips.count
            return Text("DAY ") + strong(CalendarFormat.short.string(from: day).uppercased())
                + Text(" · \(n) CLIP\(n == 1 ? "" : "S")")
        }
        let n = model.selectionCount
        if n == 0 { return Text("NONE SELECTED") }
        if n == 1 { return strong("1") + Text(" SELECTED") }
        let chosen = model.selectedClips
        let frames = chosen.reduce(0) { $0 + $1.videoFrames }
        let secs = chosen.reduce(0.0) { $0 + ($1.durationS ?? 0) }
        return strong("\(n)") + Text(" SELECTED · \(frames.formatted()) FR · " + String(format: "%.1f s", secs))
    }

    // MARK: jobs

    private var jobs: [DockJob] {
        var list: [DockJob] = []
        if model.refreshing {
            let parts = model.refreshStatus.components(separatedBy: " · ")
            let counted = parts.first?.contains("/") == true
            list.append(DockJob(id: "refresh", glyph: "arrow.clockwise", label: "Refresh",
                                detail: counted ? parts[0] : (model.refreshStatus.isEmpty ? "listing…" : model.refreshStatus),
                                file: counted && parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : nil,
                                fraction: counted ? model.refreshProgress : nil, spinning: !counted))
        }
        if model.rotatingCount > 0 {
            let total = max(model.rotatingTotal, model.rotatingCount)
            let at = total - model.rotatingCount + 1
            list.append(DockJob(id: "posters", glyph: "arrow.clockwise", label: "Posters", detail: "rotating \(at)/\(total)",
                                fraction: Double(at - 1) / Double(total)))
        } else if model.posterBackfillRunning {
            list.append(DockJob(id: "posters", glyph: "photo", label: "Posters", detail: "rendering missing posters",
                                spinning: true))
        }
        if let send = model.resolveProgress {
            list.append(DockJob(id: "resolve", glyph: "arrow.right.square", label: "Resolve", detail: send.detail,
                                file: send.isWaitingForMacOS ? nil : send.item, fraction: send.fraction, spinning: send.fraction == nil))
        } else if let run = model.sendRun, run.error != nil || !run.problems.isEmpty {
            // A send with something to put right stays until the next one, so its sheet is one click away.
            list.append(DockJob(id: "resolve", glyph: "exclamationmark.triangle", label: "Resolve",
                                detail: run.error != nil ? "not sent" : "\(run.problems.count) to check", tone: .warning))
        }
        if model.mountingCount > 0 {
            if let p = model.mountProgress {
                list.append(DockJob(id: "mount", glyph: "externaldrive.badge.plus", label: "Mount",
                                    detail: p.isWaitingForMacOS ? "choose Allow if macOS asks" : "mounting \(p.done)/\(p.total)",
                                    file: p.isWaitingForMacOS ? nil : p.file,
                                    fraction: p.isWaitingForMacOS ? nil : p.fraction, spinning: p.isWaitingForMacOS))
            } else {
                list.append(DockJob(id: "mount", glyph: "externaldrive.badge.plus", label: "Mount",
                                    detail: "\(model.mountingCount) as DNG sequence\(model.mountingCount == 1 ? "" : "s")",
                                    spinning: true))
            }
        }
        if model.unmountingCount > 0 {
            list.append(DockJob(id: "unmount", glyph: "eject", label: "Unmount",
                                detail: "\(model.unmountingCount) sequence\(model.unmountingCount == 1 ? "" : "s")",
                                spinning: true))
        }
        if let b = model.transferBatch {
            if b.running {
                // The two facts worth a glance — how far, how fast — and the file; the peek has the rest.
                let shown = b.shownBytes
                list.append(DockJob(id: TransferPeek.Family.phone.rawValue,
                                    glyph: b.mode == .offload ? "trash" : "doc.on.doc",
                                    label: b.mode == .offload ? "Offload" : "Copy",
                                    detail: Self.glance(shown, b.totalBytes, rate: b.meter.bytesPerSecond,
                                                        count: "\(b.done)/\(b.files.count)"),
                                    file: b.currentName,
                                    fraction: b.totalBytes > 0 ? Double(shown) / Double(b.totalBytes) : nil,
                                    stoppable: true, peek: .phone))
            } else if let r = b.report {
                // The finished batch stays as a pill until the next one, so its summary is one click away.
                let trouble = r.failed > 0 || r.stopped
                var detail = "\(r.copied + r.skipped) of \(b.files.count) · \(model.bytes(r.bytes))"
                detail += r.failed > 0 ? " · \(r.failed) failed" : (r.stopped ? " · stopped" : " · done")
                list.append(DockJob(id: TransferPeek.Family.phone.rawValue,
                                    glyph: trouble ? "exclamationmark.triangle" : "checkmark",
                                    label: b.mode == .offload ? "Offload" : "Copy",
                                    detail: detail, tone: trouble ? .warning : .ok, peek: .phone))
            }
        }
        if let e = model.exportRun {
            let more = e.queued > 0 ? " · \(e.queued) more" : ""
            list.append(DockJob(id: "export", glyph: "film", label: "Export",
                                detail: e.total > 0 ? "\(e.done)/\(e.total)\(more)" : "\(e.done) frames\(more)",
                                file: e.name, fraction: e.total > 0 ? Double(e.done) / Double(e.total) : nil,
                                spinning: e.total <= 0, stoppable: true))
        }
        if let a = model.autoRun {
            list.append(DockJob(id: "auto", glyph: "wand.and.stars", label: "Auto", detail: "\(a.done + 1)/\(a.total)",
                                file: a.name, fraction: Double(a.done) / Double(max(1, a.total)), stoppable: true))
        }
        if let p = model.moveProgress {
            let kind = model.moveJob?.kind ?? .move
            let renamed = p.copiedBytes == 0 && p.doneBytes > 0
            list.append(DockJob(id: TransferPeek.Family.library.rawValue, glyph: "arrow.right.doc.on.clipboard",
                                label: kind.rawValue,
                                detail: p.index == 0 ? "preparing…"
                                    : Self.glance(p.batchBytes, p.totalBytes,
                                                  rate: renamed ? nil : model.moveMeter?.bytesPerSecond,
                                                  count: "\(p.index)/\(p.total)"),
                                file: p.index == 0 ? nil : p.name,
                                fraction: p.batchFraction, peek: .library))
        } else if let last = model.lastMove {
            list.append(Self.moveDone(last.report))
        }
        return list
    }

    /// "41% · 38.2 MB/s"; before there is a speed, "41% · 3/7".
    private static func glance(_ part: Int64, _ whole: Int64, rate: Double?, count: String) -> String {
        guard whole > 0 else { return count }
        let percent = TransferText.percent(part, of: whole)
        return rate.map { "\(percent) · \(TransferText.rate($0))" } ?? "\(percent) · \(count)"
    }

    /// The finished move ("Move 3 clips → VAULT · done"), amber when anything failed.
    private static func moveDone(_ r: ClipMover.Report) -> DockJob {
        let n = r.moved.count
        let trouble = r.refused || !r.failed.isEmpty
        var detail = "\(n) clip\(n == 1 ? "" : "s")"
        if let first = r.moved.first, case .moved(let to) = first.kind { detail += " → " + place(to) }
        if r.refused { detail = "refused, nothing moved" }
        else if !r.failed.isEmpty { detail += " · \(r.failed.count) failed" }
        else { detail += " · done" }
        return DockJob(id: TransferPeek.Family.library.rawValue,
                       glyph: trouble ? "exclamationmark.triangle" : "checkmark", label: r.title,
                       detail: detail, tone: trouble ? .warning : .ok, peek: .library)
    }

    // MARK: the peek

    /// A transfer's pill is a button that opens its peek; every other job is just a pill.
    @ViewBuilder
    private func jobView(_ job: DockJob, full: Bool) -> some View {
        if let family = job.peek {
            Button { peek = job.id } label: {
                JobPill(job: job, full: full, hint: true)
            }
            .buttonStyle(.plain)
            .popover(isPresented: Binding(get: { peek == job.id }, set: { if !$0 { peek = nil } }),
                     arrowEdge: .top) {
                TransferPeekPanel(model: model, family: family) { peek = nil }
            }
            // A popover cannot open in an offscreen window, so `--peek` draws the same panel where the popover
            // would stand: above its pill, centred on it.
            .overlay(alignment: .bottom) {
                if AppSnapshot.active, AppSnapshot.peekFamily == family {
                    TransferPeekPanel(model: model, family: family)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                        .fixedSize()
                        .offset(y: -(DockMetrics.job + 18))
                        .allowsHitTesting(false)
                }
            }
        } else if job.id == "resolve", model.sendRun != nil {
            Button { model.showsSendRun = true } label: { JobPill(job: job, full: full, hint: true) }
                .buttonStyle(.plain)
        } else {
            JobPill(job: job, full: full)
        }
    }

    /// A destination as the user names it: the volume for `/Volumes/VAULT/…`, else the folder.
    private static func place(_ path: String) -> String {
        let parts = path.split(separator: "/")
        if parts.count > 1, parts[0] == "Volumes" { return String(parts[1]) }
        return ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
    }

    // MARK: notice and links

    @ViewBuilder
    private func trailing(full: Bool) -> some View {
        if let probe = model.decodeProbeProgress {
            notice("Checking decode · \(probe.done) of \(probe.total)", glyph: "speedometer",
                   tone: Theme.Text.secondary)
        } else if let warning = warning {
            notice(warning, glyph: "exclamationmark.triangle", tone: Theme.Status.warning)
        } else if let notice = model.notice {
            // A refused unmount used to arrive with a tick beside it, which read as success.
            self.notice(notice,
                        glyph: model.noticeIsProblem ? "exclamationmark.triangle" : "checkmark",
                        tone: model.noticeIsProblem ? Theme.Status.warning : Theme.Text.primary)
        }
        if model.lastMove != nil || (model.canUndoMove && model.moveProgress == nil) {
            HStack(spacing: DockMetrics.linkGap) {
                if let last = model.lastMove {
                    let copied = last.report.title.hasPrefix("Copy")
                    CapsuleLink(title: full ? (copied ? "Copy summary" : "Move summary") : "", glyph: "doc.text",
                                help: copied ? "Copy summary: what the last copy did, clip by clip"
                                             : "Move summary: what the last move did, clip by clip") {
                        model.moveSummary = last
                    }
                }
                if model.canUndoMove && model.moveProgress == nil {
                    let copied = model.lastMove?.report.title.hasPrefix("Copy") ?? false
                    CapsuleLink(title: full ? (copied ? "Undo copy" : "Undo move") : "", glyph: "arrow.uturn.backward",
                                help: copied ? "Undo copy: delete the files the last copy created"
                                             : "Undo move: put the last move's clips back where they were") {
                        model.undoLastMove()
                    }
                }
            }
        }
    }

    /// A problem first; else, when the view holds clips on an unplugged disk, that.
    private var warning: String? {
        if let p = model.problems.first { return p }
        guard model.selectedPhone == nil else { return nil }
        let offline = model.clips.filter { model.isOffline($0) }
        guard !offline.isEmpty else { return nil }
        let volumes = Set(offline.map(\.volume)).sorted()
        let who = volumes.count == 1 ? volumes[0] : "\(volumes.count) volumes"
        return "\(who) offline · \(offline.count) readable, not playable"
    }

    private func notice(_ text: String, glyph: String, tone: Color) -> some View {
        HStack(spacing: DockMetrics.noticeGap) {
            Image(systemName: glyph).font(.system(size: 10.5))
            Text(text.uppercased()).truncationMode(.middle)
        }
        .foregroundStyle(tone)
        .layoutPriority(-1)
        .hint(text)
    }
}

/// A link in the capsule: mono, white on hover.
private struct CapsuleLink: View {
    let title: String
    let glyph: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: glyph).font(.system(size: 10))
                if !title.isEmpty { Text(title.uppercased()) }
            }
            .foregroundStyle(hover ? Theme.Text.primary : Theme.Text.secondary)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .hint(help)
    }
}

/// One job, as the capsule draws it.
struct DockJob: Identifiable {
    enum Tone { case running, ok, warning }
    let id: String
    let glyph: String
    let label: String
    var detail: String
    var file: String?
    var fraction: Double?
    var spinning = false
    var stoppable = false
    var tone: Tone = .running
    /// A transfer: clicking the pill opens its peek.
    var peek: TransferPeek.Family?
}

/// A job: a faint white capsule, glyph, the job's name, its count, the file, a 2 pt white bar.
private struct JobPill: View {
    let job: DockJob
    /// False in a narrow capsule: the file goes (the tooltip carries it) and so does the bar.
    var full = true
    /// The pill opens a peek: a chevron says so, and it lifts under the pointer.
    var hint = false
    @State private var hover = false

    var body: some View {
        HStack(spacing: DockMetrics.jobGap) {
            if job.spinning {
                Spinner(size: DockMetrics.jobGlyph, line: 1.5)
            } else {
                Image(systemName: job.glyph).font(.system(size: 10))
            }
            Text(job.label.uppercased())
                .fontWeight(.medium)
                .foregroundStyle(job.tone == .running ? Theme.Text.primary : ink)
            Text(job.detail.uppercased())
            if full, let file = job.file {
                Text(file)
                    .foregroundStyle(Theme.Text.tertiary)
                    .truncationMode(.middle)
                    .frame(maxWidth: DockMetrics.fileMax, alignment: .leading)
                    .fixedSize()
            }
            if full, let f = job.fraction {
                ProgressTrack(fraction: f, height: DockMetrics.barHeight).frame(width: DockMetrics.barWidth)
            }
            if hint {
                Image(systemName: "chevron.up").font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(hover ? Theme.Text.primary : Theme.Text.tertiary)
            }
        }
        .foregroundStyle(ink)
        .lineLimit(1)
        .padding(.horizontal, DockMetrics.jobPad)
        .frame(height: DockMetrics.job)
        .background(Capsule().fill(wash))
        .overlay(Capsule().strokeBorder(Color.white.opacity(hint && hover ? 0.16 : 0), lineWidth: Theme.Layout.stroke))
        .contentShape(Capsule())
        .onHover { if hint { hover = $0 } }
        .hint(hint ? "\(job.label) \(job.detail)\(job.file.map { " · \($0)" } ?? "") — click for speed, bytes and time left"
                   : job.file.map { "\(job.label) \(job.detail) · \($0)" } ?? "")
        .layoutPriority(1)
    }

    private var ink: Color {
        switch job.tone {
        case .running: Theme.Text.secondary
        case .ok: Theme.Status.ok
        case .warning: Theme.Status.warning
        }
    }
    private var wash: Color {
        switch job.tone {
        case .running: Color.white.opacity(0.07)
        case .ok: Theme.Status.okWash
        case .warning: Theme.Status.warningWash
        }
    }
}
