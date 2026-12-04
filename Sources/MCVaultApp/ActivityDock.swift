import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The activity dock
//
// Drawn from `design/mockup.html`'s `.dock`, `.dsep`, `.job`, `.bar`, `.notice` and `.stopb` in `Theme`
// tokens: a glass bar under the browser and inspector holding what the view adds up to, the selection,
// one pill per job in flight (Refresh, Posters, Mount, Offload or Copy, Move), and at the trailing end
// the notice, then Move summary and Undo move. It replaces the old status strip and carries everything
// that strip did.

enum DockMetrics {
    /// `.dock{gap:14px;padding:0 14px}`; `.dsep{width:1px;height:18px}`
    static let gap: CGFloat = 14
    static let pad: CGFloat = 14
    static let sep: CGFloat = 18
    /// `box-shadow:0 4px 14px var(--shadow)`
    static let shadowRadius: CGFloat = 7
    static let shadowY: CGFloat = 4
    /// `.job{height:26px;padding:0 10px;gap:8px}`, `.i{13px}`, `.fn{max-width:250px}`
    static let job: CGFloat = 26
    static let jobPad: CGFloat = 10
    static let jobGap: CGFloat = 8
    static let jobGlyph: CGFloat = 13
    static let fileMax: CGFloat = 250
    /// `.bar{width:64px;height:4px}`
    static let barWidth: CGFloat = 64
    static let barHeight: CGFloat = 4
    /// `.notice{gap:6px}`, `.i{13px}`; the links `gap:8px`
    static let noticeGap: CGFloat = 6
    static let linkGap: CGFloat = 8
}

struct ActivityDock: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous)
        // The design's dock while it fits; in a narrow window the jobs drop the file they are on (their
        // tooltips still name it) and their bars (their counts say the same), and the move links keep
        // only their glyphs, before anything else gives way.
        ViewThatFits(in: .horizontal) {
            content(full: true)
            content(full: false)
        }
        .font(Theme.Typography.system(Theme.Typography.callout))
        .foregroundStyle(Theme.Text.secondary)
        .lineLimit(1)
        .padding(.horizontal, DockMetrics.pad)
        .frame(maxWidth: .infinity)
        .frame(height: Theme.Layout.dockHeight)
        .background(
            shape.fill(Theme.Glass.glassFill)
                .shadow(color: Theme.Surface.shadow, radius: DockMetrics.shadowRadius, y: DockMetrics.shadowY)
        )
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.Glass.glassHighlight)
                .frame(height: Theme.Layout.stroke)
                .padding(.horizontal, Theme.Radius.input / 2)
                .padding(.top, Theme.Layout.stroke)
        }
        .overlay(shape.strokeBorder(Theme.Glass.glassLine, lineWidth: Theme.Layout.stroke))
    }

    private func content(full: Bool) -> some View {
        HStack(spacing: DockMetrics.gap) {
            totals
                .help(BuildStamp.text)
            separator
            selection
            ForEach(jobs) { job in
                if job.id == jobs.first?.id { separator }
                JobPill(job: job, full: full)
                if job.stoppable { StopButton(model: model) }
            }
            Spacer(minLength: 0)
            trailing(full: full)
        }
    }

    private var separator: some View {
        Rectangle().fill(Theme.Surface.hairline).frame(width: Theme.Layout.stroke, height: DockMetrics.sep)
    }

    private func strong(_ s: String) -> Text {
        Text(s).fontWeight(.semibold).foregroundStyle(Theme.Text.primary)
    }

    // MARK: what the view holds

    /// "33 clips · 49.60 GB · 6,210 frames", or on the phone, "21 on phone · 23.18 GB".
    private var totals: Text {
        if model.selectedPhone != nil {
            let shown = model.phoneVisibleClips
            return strong("\(shown.count)") + Text(" on phone · \(model.bytes(shown.reduce(0) { $0 + $1.size }))")
        }
        // In Calendar the Day filter is the selection, not the view: the totals are the working view's.
        let shown = model.mode == .calendar ? model.dayScope : model.clips
        let n = shown.count
        let frames = shown.reduce(0) { $0 + $1.numFrames }
        return strong("\(n) clip\(n == 1 ? "" : "s")")
            + Text(" · \(model.bytes(shown.reduce(0) { $0 + $1.fileSize })) · \(frames.formatted()) frames")
    }

    /// "1 selected", "3 selected · 2.45 GB", "None selected"; with a day picked in Calendar, "Day filter · 21 clips".
    private var selection: Text {
        if model.selectedPhone != nil {
            let n = model.phoneSelection.count
            return n == 0 ? Text("None selected") : strong("\(n)") + Text(" selected")
        }
        if model.mode == .calendar, model.filterDay != nil {
            return Text("Day filter · ") + strong("\(model.clips.count)") + Text(" clips")
        }
        let n = model.selectionCount
        if n == 0 { return Text("None selected") }
        if n == 1 { return strong("1") + Text(" selected") }
        let bytes = model.selectedClips.reduce(Int64(0)) { $0 + $1.fileSize }
        return strong("\(n)") + Text(" selected · \(model.bytes(bytes))")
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
        if model.mountingCount > 0 {
            list.append(DockJob(id: "mount", glyph: "externaldrive.badge.plus", label: "Mount",
                                detail: "\(model.mountingCount) as DNG sequence\(model.mountingCount == 1 ? "" : "s")",
                                spinning: true))
        }
        if model.offloadRunning, let b = model.transferBatch {
            let shown = b.doneBytes + b.currentBytes
            list.append(DockJob(id: "offload", glyph: b.mode == .offload ? "trash" : "doc.on.doc",
                                label: b.mode == .offload ? "Offload" : "Copy",
                                detail: "\(b.done)/\(b.files.count) · \(model.bytesPair(shown, b.totalBytes))",
                                fraction: b.totalBytes > 0 ? Double(shown) / Double(b.totalBytes) : nil,
                                stoppable: true))
        }
        if let p = model.moveProgress {
            list.append(DockJob(id: "move", glyph: "arrow.right.doc.on.clipboard", label: "Move",
                                detail: p.index == 0 ? "preparing…" : "\(p.index)/\(p.total)",
                                file: p.index == 0 ? nil : p.name,
                                fraction: p.total == 0 ? 0 : (Double(max(0, p.index - 1)) + p.fileFraction) / Double(p.total)))
        } else if let last = model.lastMove {
            list.append(Self.moveDone(last.report))
        }
        return list
    }

    /// The finished move as an `--okWash` pill ("Move 3 clips → VAULT · done"), amber when anything failed.
    private static func moveDone(_ r: ClipMover.Report) -> DockJob {
        let n = r.moved.count
        let trouble = r.refused || !r.failed.isEmpty
        var detail = "\(n) clip\(n == 1 ? "" : "s")"
        if let first = r.moved.first, case .moved(let to) = first.kind { detail += " → " + place(to) }
        if r.refused { detail = "refused, nothing moved" }
        else if !r.failed.isEmpty { detail += " · \(r.failed.count) failed" }
        else { detail += " · done" }
        return DockJob(id: "moved", glyph: trouble ? "exclamationmark.triangle" : "checkmark", label: r.title,
                       detail: detail, tone: trouble ? .warning : .ok)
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
                        tone: model.noticeIsProblem ? Theme.Status.warning : Theme.Accent.text)
        }
        if model.selectedPhone == nil, jobs.count <= 1, warning == nil {
            // `.dsep` between the notice and the remark; with no notice there is nothing to separate.
            if model.notice != nil { separator }
            Text(model.drillDown ? "Drill down on · showing everything beneath" : "Drill down off · direct children only")
                .foregroundStyle(Theme.Text.tertiary)
                .layoutPriority(-1)
        }
        if model.lastMove != nil || (model.canUndoMove && model.moveProgress == nil) {
            HStack(spacing: DockMetrics.linkGap) {
                if let last = model.lastMove {
                    let copied = last.report.title.hasPrefix("Copy")
                    LinkButton(title: full ? (copied ? "Copy summary" : "Move summary") : "", lead: "doc.text",
                               help: copied ? "Copy summary: what the last copy did, clip by clip"
                                            : "Move summary: what the last move did, clip by clip") {
                        model.moveSummary = last
                    }
                }
                if model.canUndoMove && model.moveProgress == nil {
                    let copied = model.lastMove?.report.title.hasPrefix("Copy") ?? false
                    LinkButton(title: full ? (copied ? "Undo copy" : "Undo move") : "", lead: "arrow.uturn.backward",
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
        return "\(who) not connected · \(offline.count) clip\(offline.count == 1 ? "" : "s") readable, not playable"
    }

    private func notice(_ text: String, glyph: String, tone: Color) -> some View {
        HStack(spacing: DockMetrics.noticeGap) {
            Image(systemName: glyph).font(BrowserMetrics.symbol(DockMetrics.jobGlyph))
            Text(text).truncationMode(.middle)
        }
        .font(Theme.Typography.system(Theme.Typography.caption))
        .foregroundStyle(tone)
        .help(text)
    }
}

/// One job, as `.job` draws it.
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
}

/// `.job`: `--wash` capsule, glyph, the job's name in `--primary`, its count, the file in mono, a bar.
private struct JobPill: View {
    let job: DockJob
    /// False in a narrow dock: the file goes (the tooltip carries it) and so does the bar.
    var full = true

    var body: some View {
        HStack(spacing: DockMetrics.jobGap) {
            if job.spinning {
                Spinner(size: DockMetrics.jobGlyph, line: PhoneMetrics.pillSpinLine)
            } else {
                Image(systemName: job.glyph).font(BrowserMetrics.symbol(DockMetrics.jobGlyph))
            }
            Text(job.label)
                .fontWeight(.semibold)
                .foregroundStyle(job.tone == .running ? Theme.Text.primary : ink)
            Text(job.detail)
            if full, let file = job.file {
                Text(file)
                    .font(Theme.Typography.mono(Theme.Typography.micro))
                    .foregroundStyle(Theme.Text.secondary)
                    .truncationMode(.middle)
                    // `max-width:250px`: the name's own width up to 250, cut in the middle past it. A
                    // flexible frame alone would take all 250 whenever it is offered them.
                    .frame(maxWidth: DockMetrics.fileMax, alignment: .leading)
                    .fixedSize()
            }
            if full, let f = job.fraction {
                ProgressTrack(fraction: f, height: DockMetrics.barHeight).frame(width: DockMetrics.barWidth)
            }
        }
        .font(Theme.Typography.system(Theme.Typography.caption))
        .foregroundStyle(ink)
        .lineLimit(1)
        .padding(.horizontal, DockMetrics.jobPad)
        .frame(height: DockMetrics.job)
        .background(Capsule().fill(wash))
        .help(job.file.map { "\(job.label) \(job.detail) · \($0)" } ?? "")
        .layoutPriority(1)
    }

    private var ink: Color {
        switch job.tone {
        case .running: Theme.Accent.text
        case .ok: Theme.Status.ok
        case .warning: Theme.Status.warning
        }
    }
    private var wash: Color {
        switch job.tone {
        case .running: Theme.Accent.wash
        case .ok: Theme.Status.okWash
        case .warning: Theme.Status.warningWash
        }
    }
}
