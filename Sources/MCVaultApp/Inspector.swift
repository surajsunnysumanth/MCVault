import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The inspector
//
// Drawn from `design/mockup.html` screens 1, 2 and 6 (`.insp`, `.ic`, `.ich`, `.hero`, `.prev`, `.playo`,
// `.tc`, `.hname`, `.hmeta`, `.fillbtn`, `.btn`, `.stars`, `.labels`, `.flags`, `.flagb`, `.field`,
// `.ledger`, `.attr`, `.attrplate`, `.online`, `.stackp`, `.bulkw`) in `Theme` tokens. Four cards on the
// field — preview, Review, Capture, File — with an offline notice card above them when the disk is
// unplugged. With more than one clip selected the same four cards become the bulk inspector.
//
// The mockup draws the still. The in-pane player it does not draw (design/PORT-NOTES.md): while a clip
// is loaded, the preview card's hero becomes the player, and the player's controls sit under it.

/// The mockup's inspector literals: the CSS writes these as px, not as tokens.
enum InspectorMetrics {
    /// `.insp{gap:10px}`
    static let gap: CGFloat = 10
    /// `.ic{padding:14px 16px}`
    static let padV: CGFloat = 14
    static let padH: CGFloat = 16
    /// `.ich{height:16px;margin-bottom:10px}`
    static let headHeight: CGFloat = 16
    static let headBottom: CGFloat = 10
    /// `.hero{gap:14px}`, `.prev{width:108px;height:144px;border-radius:10px}`
    static let heroGap: CGFloat = 14
    static let previewWidth: CGFloat = 108
    static let previewHeight: CGFloat = 144
    static let previewRadius: CGFloat = 10
    /// `.playo{width:38px;border:1.5px}`, `.playo .i{15px;margin-left:2px}`
    static let disc: CGFloat = 38
    static let discLine: CGFloat = 1.5
    static let discGlyph: CGFloat = 15
    /// `.tc`, `.prev .badge{left:6px;top:6px}`, `.tc{border-radius:4px;line-height:15px}`
    static let artInset: CGFloat = 6
    static let tcRadius: CGFloat = 4
    static let tcHeight: CGFloat = 15
    /// `.badge{border-radius:5px;padding:0 5px;letter-spacing:.06em}`
    static let badgeRadius: CGFloat = 5
    static let badgeTracking: CGFloat = 0.06
    static let badgeWeight: CGFloat = 700
    /// `.hname{line-height:17px}`, `.hmeta{margin-top:4px}`
    static let nameLine: CGFloat = 17
    static let metaTop: CGFloat = 4
    /// `.fillbtn{height:30px;gap:7px}`, `.fillbtn .i{13px}`
    static let fillHeight: CGFloat = 30
    static let fillGap: CGFloat = 7
    static let fillGlyph: CGFloat = 13
    /// `.btn`, `.field{height:28px}`, `.btn{gap:6px;padding:0 8px}`, `.btn .i{14px}`
    static let buttonHeight: CGFloat = 28
    static let buttonGap: CGFloat = 6
    static let buttonPad: CGFloat = 8
    static let buttonGlyph: CGFloat = 14
    /// The strip under the hero: `margin-top:8px;gap:6px`, the rotate buttons `width:62px`.
    static let stripTop: CGFloat = 8
    static let stripGap: CGFloat = 6
    static let rotateWidth: CGFloat = 62
    /// The bulk hero's square buttons: `width:34px`.
    static let squareButton: CGFloat = 34
    /// `.stars{gap:3px}`, `.stars .i{18px}`, the review row `height:24px`
    static let star: CGFloat = 18
    static let starGap: CGFloat = 3
    static let reviewRow: CGFloat = 24
    /// `.labels{gap:7px}`, `.labels span{16px; inset 2px ring}`
    static let label: CGFloat = 16
    static let labelGap: CGFloat = 7
    static let labelRing: CGFloat = 2
    /// `.flags{gap:8px}`, `.flagb{height:32px;gap:7px}`, `.flagb .i{15px}`
    static let flagHeight: CGFloat = 32
    static let flagGlyph: CGFloat = 15
    /// Rows inside a card: `margin-top:10px`; the field row and button rows `gap:8px`.
    static let rowTop: CGFloat = 10
    static let rowGap: CGFloat = 8
    /// `.field{width:118px;padding:0 10px}`, `.field .i{13px}`
    static let tagWidth: CGFloat = 118
    static let fieldPad: CGFloat = 10
    static let fieldGlyph: CGFloat = 13
    /// `.ledger{grid-template-columns:96px 1fr}`, `.ledger div{height:19px}`
    static let ledgerKey: CGFloat = 96
    static let ledgerRow: CGFloat = 19
    /// `.attr{margin-top:12px;padding-top:12px;gap:10px}`, `.attrplate{padding:0 12px}`
    static let attrTop: CGFloat = 12
    static let attrGap: CGFloat = 10
    static let plateInset: CGFloat = 12
    /// The Reveal button: `width:92px`
    static let revealWidth: CGFloat = 92
    /// `.online{gap:5px}`, `.online i{7px}`
    static let onlineGap: CGFloat = 5
    static let onlineDot: CGFloat = 7
    /// `.stackp{width:112px;height:120px}`, `.stackp img{72×96;border-radius:8px}`
    static let stackWidth: CGFloat = 112
    static let stackHeight: CGFloat = 120
    static let stackPoster = CGSize(width: 72, height: 96)
    static let stackRadius: CGFloat = 8
    /// The bulk title: `line-height:28px;margin-top:2px`
    static let bulkTitleLine: CGFloat = 28
    /// `.bulkw{padding:7px 10px;border-radius:10px;gap:6px}`
    static let warnPadV: CGFloat = 7
    static let warnPadH: CGFloat = 10
    static let warnRadius: CGFloat = 10
    /// The player viewport while a clip is loaded: the card's full inner width at 4:3.
    static let playerHeight: CGFloat = 237
    /// The rail's own height, reserved in the idle hero so the transport sits at the same y before
    /// and after play.
    static let timelineHeight: CGFloat = 22
}

// MARK: - Inspector

struct Inspector: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel

    var body: some View {
        // The clips the cards describe: the selection when there is one, else the focused clip. Actions
        // still go through the model, which acts on the whole selection (hidden rows included).
        let selected = model.selectionCount > 1 ? model.selectedClips : []
        let group = selected.count > 1 ? selected : [clip]
        let bulk = InspectorBulk(count: model.selectionCount > 1 ? model.selectionCount : 1, clips: group)
        let offline = Array(Set(group.filter { model.isOffline($0) }.map(\.volume))).sorted()

        ScrollView(.vertical) {
            VStack(spacing: InspectorMetrics.gap) {
                if !offline.isEmpty {
                    OfflineNoticeCard(volumes: offline, bulk: bulk,
                                      offlineCount: group.filter { model.isOffline($0) }.count)
                }
                PreviewCard(clip: clip, model: model, bulk: bulk, offline: !offline.isEmpty)
                ReviewCard(clip: clip, model: model, bulk: bulk)
                CaptureCard(clip: clip, model: model, bulk: bulk)
                FileCard(clip: clip, model: model, bulk: bulk, offline: offline)
            }
        }
        // As in the mockup, no scroll bar; the column still scrolls when the player or tags make it tall.
        .scrollIndicators(.never)
    }
}

/// How many clips the inspector speaks for, and the ones it can see.
struct InspectorBulk {
    /// The selection size (what an action touches), 1 for a single clip.
    let count: Int
    /// The selected clips the current view holds; the focused clip alone when not bulk.
    let clips: [Clip]
    var isBulk: Bool { count > 1 }
}

// MARK: - Shared pieces

extension View {
    /// `.card.ic`. The CSS border sits outside the padding (`box-sizing:border-box` on a height:auto card),
    /// so the stroke is added to it; `ThemeCard` draws its edge inside the frame.
    func inspectorCard() -> some View {
        self
            .padding(.vertical, InspectorMetrics.padV + Theme.Layout.stroke)
            .padding(.horizontal, InspectorMetrics.padH + Theme.Layout.stroke)
            .frame(maxWidth: .infinity, alignment: .leading)
            .themeCard()
    }
}

/// `.eyebrow`, at `--secondary` as `.ich .eyebrow` sets it.
struct Eyebrow: View {
    let text: String
    var ink: Color = Theme.Text.secondary

    var body: some View {
        Text(text)
            .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightSemibold))
            .tracking(Theme.Typography.tracking(Theme.Typography.trackingEyebrow, size: Theme.Typography.caption))
            .textCase(.uppercase)
            .foregroundStyle(ink)
            .lineLimit(1)
    }
}

/// `.ich`: the card's eyebrow, and a note or status at the trailing end.
struct CardHead<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Eyebrow(text: title)
            Spacer(minLength: 0)
            trailing
        }
        .frame(height: InspectorMetrics.headHeight)
        .padding(.bottom, InspectorMetrics.headBottom)
    }
}

/// The `.t3` caption at the trailing end of a card head.
struct HeadNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Typography.system(Theme.Typography.caption))
            .foregroundStyle(Theme.Text.tertiary)
            .lineLimit(1)
    }
}

/// `.btn`: `--field` on a `--hairline`, `--text` glyph, `--primary` label, an optional shortcut hint.
/// `dim` is `.btn.dis`: legible, but plainly not available right now.
struct InspectorButton: View {
    var title: String?
    let glyph: String
    var keys: String?
    var dim = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button {
            LibraryModel.log("click: \(glyph) — \(help)")
            action()
        } label: {
            HStack(spacing: InspectorMetrics.buttonGap) {
                Image(systemName: glyph)
                    .font(BrowserMetrics.symbol(InspectorMetrics.buttonGlyph))
                    .foregroundStyle(dim ? Theme.Text.tertiary : Theme.Accent.text)
                if let title {
                    Text(title)
                        .foregroundStyle(dim ? Theme.Text.tertiary : Theme.Text.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if let keys { KeyHint(keys: keys) }
            }
            .font(Theme.Typography.system(Theme.Typography.callout))
            .padding(.horizontal, InspectorMetrics.buttonPad)
            .frame(maxWidth: .infinity)
            .frame(height: InspectorMetrics.buttonHeight)
            .fieldWell(radius: Theme.Radius.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// `.fillbtn`: the one filled button per card, `--fill` with `--onFill` ink and a `--fillHighlight`
/// line inside its top edge.
struct FillButton: View {
    let title: String
    let glyph: String
    var keys: String?
    var dim = false
    let help: String
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        Button {
            LibraryModel.log("click: \(glyph) — \(help)")
            action()
        } label: {
            HStack(spacing: InspectorMetrics.fillGap) {
                Image(systemName: glyph)
                    .font(BrowserMetrics.symbol(InspectorMetrics.fillGlyph))
                Text(title).lineLimit(1)
                if let keys {
                    KeyHint(keys: keys, ink: dim ? Theme.Text.tertiary : Theme.Accent.onFill,
                            edge: dim ? Theme.Surface.hairline : Theme.Accent.fillHighlight)
                }
            }
            .font(Theme.Typography.system(Theme.Typography.callout, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(dim ? Theme.Text.tertiary : Theme.Accent.onFill)
            .frame(maxWidth: .infinity)
            .frame(height: InspectorMetrics.fillHeight)
            .background {
                if dim {
                    shape.fill(Theme.Surface.field)
                        .overlay(shape.strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
                } else {
                    shape.fill(Theme.Accent.fill)
                        .shadow(color: Theme.Surface.shadow, radius: 1, y: 1)
                        .overlay(alignment: .top) {
                            Rectangle().fill(Theme.Accent.fillHighlight)
                                .frame(height: Theme.Layout.stroke)
                                .padding(.horizontal, Theme.Radius.control / 2)
                        }
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// `.ledger`: a 96 pt key column in `--tertiary`, the value in `--primary`, 19 pt rows. `small` is the
/// `.ledger .v small` aside, in caption mono `--tertiary`.
struct LedgerRow: View {
    let key: String
    let value: String
    var small: String?
    /// A row that reports a problem, drawn in the warning ink instead of the primary one.
    var tone: Color?

    var body: some View {
        HStack(spacing: 0) {
            Text(key)
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: InspectorMetrics.ledgerKey, alignment: .leading)
            (Text(value).foregroundStyle(tone ?? Theme.Text.primary)
             + Text(small.map { " " + $0 } ?? "")
                .font(Theme.Typography.mono(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.tertiary))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(Theme.Typography.system(Theme.Typography.callout).monospacedDigit())
        .frame(height: InspectorMetrics.ledgerRow)
    }
}

/// The MotionCam lockup, `brand/lockup-horizontal.png`, used unmodified (design/FEATURE-COVERAGE.md N4).
/// Read from the bundle's Resources, as `AppMark` reads the icon: one copy of the artwork, never redrawn.
/// When the file is not there the plate says the name in plain text instead of imitating the mark.
enum MotionCamLockup {
    static let fileName = "lockup-horizontal"

    static let image: NSImage? = {
        if let url = Bundle.main.url(forResource: fileName, withExtension: "png"),
           let image = NSImage(contentsOf: url) { return image }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let candidates = [
            executable.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Resources/\(fileName).png"),
            executable.deletingLastPathComponent().appendingPathComponent("\(fileName).png"),
        ]
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let image = NSImage(contentsOf: url) { return image }
        }
        return nil
    }()
}

/// `.attr`: a hairline, "Captured with" and the lockup on its `--attributionField` plate.
private struct Attribution: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
            HStack(spacing: InspectorMetrics.attrGap) {
                Text("Captured with")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.secondary)
                Group {
                    if let lockup = MotionCamLockup.image {
                        Image(nsImage: lockup)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: Theme.Layout.brandWidth)
                    } else {
                        Text("MotionCam")
                            .font(Theme.Typography.system(Theme.Typography.callout,
                                                          weight: Theme.Typography.weightSemibold))
                            .foregroundStyle(Theme.Surface.artInk)
                            .frame(width: Theme.Layout.brandWidth)
                    }
                }
                .padding(.horizontal, InspectorMetrics.plateInset)
                .frame(height: Theme.Layout.attributionHeight)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .fill(Theme.Surface.attributionField))
                .help("MotionCam Pro — raw video capture")
                .accessibilityLabel("MotionCam Pro — raw video capture")
            }
            .padding(.top, InspectorMetrics.attrTop)
        }
        .padding(.top, InspectorMetrics.attrTop)
    }
}

/// Wraps its children onto as many rows as they need; the tag chips.
private struct FlowLayout: Layout {
    var spacing: CGFloat = Theme.Space.xs

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            for (index, x) in row.items {
                subviews[index].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y),
                                      proposal: .unspecified)
            }
        }
    }

    private struct Row { var items: [(Int, CGFloat)] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            var row = rows[rows.count - 1]
            let x = row.items.isEmpty ? 0 : row.width + spacing
            row.items.append((index, x))
            row.width = x + size.width
            row.height = max(row.height, size.height)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// Formatting the inspector needs beyond the model's table helpers.
@MainActor
enum InspectorFormat {
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.dateFormat = pattern
        return f
    }

    static let longDate = formatter("EEE d MMM yyyy")
    static let shortDate = formatter("d MMM yyyy")
    static let time = formatter("HH:mm:ss")

    /// "Sat 21 Nov 2026 · 15:15:21"
    static func shot(_ clip: Clip) -> String {
        guard let t = clip.shotAt else { return "—" }
        let date = Date(timeIntervalSince1970: t)
        return "\(longDate.string(from: date)) · \(time.string(from: date))"
    }

    /// "1 Aug 2026 · 18:32:37–18:33:42" on one day, "1 Aug 2026 – 3 Aug 2026" across days.
    static func shotRange(_ clips: [Clip]) -> String {
        let times = clips.compactMap(\.shotAt).sorted()
        guard let first = times.first, let last = times.last else { return "—" }
        let a = Date(timeIntervalSince1970: first), b = Date(timeIntervalSince1970: last)
        if Calendar.current.isDate(a, inSameDayAs: b) {
            let span = first == last ? time.string(from: a) : "\(time.string(from: a))–\(time.string(from: b))"
            return "\(shortDate.string(from: a)) · \(span)"
        }
        return "\(shortDate.string(from: a)) – \(shortDate.string(from: b))"
    }

    /// The `.tc` on the poster: the shooting time of day.
    static func timeOfDay(_ clip: Clip) -> String? {
        clip.shotAt.map { time.string(from: Date(timeIntervalSince1970: $0)) }
    }

    static func duration(_ clip: Clip) -> String {
        clip.durationS.map { String(format: "%.1f s", $0) } ?? "—"
    }

    static func fps(_ value: Double) -> String { String(format: "%.2f fps", value) }

    static func lens(_ mm: Double) -> String { String(format: "%.1f mm", mm) }

    static func aperture(_ f: Double) -> String { String(format: "f/%.1f", f) }

    static func shutter(_ clip: Clip, model: LibraryModel) -> String {
        let s = model.shutter(clip)
        return s.hasPrefix("1/") ? s + " s" : s
    }

    static func audio(_ clip: Clip) -> String {
        guard clip.hasAudio, let channels = clip.audioChannels else { return "None" }
        let rate = clip.audioRate.map { String(format: " · %g kHz", Double($0) / 1000) } ?? ""
        return "\(channels) ch\(rate)"
    }

    /// "3×1 sampling" — the readout shape that makes an MLV frame anamorphic. nil when the header did not
    /// report sampling, or when it is 1×1 (nothing to unsqueeze).
    static func sampling(_ clip: Clip) -> String? {
        guard let x = clip.sampleX, let y = clip.sampleY, x > 0, y > 0, x != y else { return nil }
        return "\(x)×\(y) sampling"
    }

    /// The instruction Resolve needs, because it ignores the DNG's `DefaultScale`. "Zoom X 3.000, Zoom Y 1.000".
    static func resolveZoom(_ clip: Clip) -> String? {
        guard let x = clip.sampleX, let y = clip.sampleY, x > 0, y > 0, x != y else { return nil }
        let (zx, zy) = x > y ? (Double(x) / Double(y), 1.0) : (1.0, Double(y) / Double(x))
        return String(format: "Zoom X %.3f, Zoom Y %.3f", zx, zy)
    }

    /// "8.2 MB per frame" — one frame's compressed payload.
    static func payload(_ bytes: Int64) -> String {
        String(format: "%.1f MB per frame", Double(bytes) / 1_000_000)
    }

    /// The exact size in MB the File ledger sets beside the rounded one: "1,268.5 MB".
    static func megabytes(_ bytes: Int64) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 1
        f.maximumFractionDigits = 1
        return (f.string(from: NSNumber(value: Double(bytes) / 1_000_000)) ?? "") + " MB"
    }

    /// A value shared by every clip, or how it differs: "21 – 50" for numbers, "a · b" for a few
    /// distinct values, "×n" counts when `counted`.
    static func distinct(_ values: [String], counted: Bool = false) -> String {
        guard !values.isEmpty else { return "—" }
        var order: [String] = []
        var counts: [String: Int] = [:]
        for v in values {
            if counts[v] == nil { order.append(v) }
            counts[v, default: 0] += 1
        }
        if order.count == 1 { return order[0] }
        if counted {
            return order.sorted { counts[$0]! > counts[$1]! }.map { "\($0) ×\(counts[$0]!)" }.joined(separator: " · ")
        }
        return order.joined(separator: " · ")
    }

    static func range(_ values: [Int]) -> String {
        guard let lo = values.min(), let hi = values.max() else { return "—" }
        return lo == hi ? "\(lo)" : "\(lo) – \(hi)"
    }
}

// MARK: - Offline notice

/// Above the cards while a clip's disk is unplugged: the catalogue still describes it, but nothing that
/// needs the file can run. `.bulkw`'s amber vocabulary on a card.
private struct OfflineNoticeCard: View {
    let volumes: [String]
    let bulk: InspectorBulk
    let offlineCount: Int

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        let names = volumes.joined(separator: ", ")
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Image(systemName: "externaldrive.badge.xmark")
                .font(BrowserMetrics.symbol(SidebarMetrics.plateGlyph))
                .foregroundStyle(Theme.Status.warning)
                .frame(width: SidebarMetrics.plate, height: SidebarMetrics.plate)
                .background(RoundedRectangle(cornerRadius: SidebarMetrics.plateRadius, style: .continuous)
                    .fill(Theme.Status.warningWash))
                .overlay(RoundedRectangle(cornerRadius: SidebarMetrics.plateRadius, style: .continuous)
                    .strokeBorder(Theme.Status.warningEdge, lineWidth: Theme.Layout.stroke))
            VStack(alignment: .leading, spacing: Theme.Space.hair) {
                Text(!bulk.isBulk || offlineCount == bulk.clips.count
                     ? "\(names) \(volumes.count == 1 ? "is" : "are") not connected"
                     : "\(offlineCount) of \(bulk.clips.count) are on \(names), not connected")
                    .font(Theme.Typography.system(Theme.Typography.callout, weight: Theme.Typography.weightSemibold))
                    .foregroundStyle(Theme.Status.warning)
                Text(bulk.isBulk && offlineCount < bulk.clips.count
                     ? "Those stay in the catalogue and can be rated and tagged, but can't play, mount, "
                       + "export or move until the disk is back."
                     : "Still in the catalogue, so it can be rated and tagged, but it can't play, mount, "
                       + "export or move until the disk is back.")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, InspectorMetrics.padV + Theme.Layout.stroke)
        .padding(.horizontal, InspectorMetrics.padH + Theme.Layout.stroke)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Theme.Status.warningWash))
        .overlay(shape.strokeBorder(Theme.Status.warningEdge, lineWidth: Theme.Layout.stroke))
    }
}

// MARK: - Preview card

private struct PreviewCard: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let bulk: InspectorBulk
    let offline: Bool
    @AppStorage(LivePlayerController.mutedKey) private var mutedIdle = false

    var body: some View {
        let loaded = model.previewClipId == clip.id ? model.livePreview : nil
        // A DirectLog clip has its own player: nothing is decoded, so it shares no state with the raw one.
        let movie = model.movieClip?.id == clip.id ? clip : nil
        VStack(alignment: .leading, spacing: 0) {
            if let movie {
                MovieHero(clip: movie, model: model)
            } else if let live = loaded {
                PlayerBlock(clip: clip, model: model, live: live)
            } else if bulk.isBulk {
                bulkHero
            } else {
                singleHero
            }
            if bulk.isBulk {
                bulkWarning.padding(.top, InspectorMetrics.rowTop)
            }
            actionRow(loaded: loaded != nil)
                .padding(.top, bulk.isBulk ? InspectorMetrics.rowTop : InspectorMetrics.stripTop)
        }
        .inspectorCard()
    }

    // MARK: single

    /// `.hero`: the poster with its Play disc, the file name, what it holds, and Play preview.
    private var singleHero: some View {
        // The idle hero is the player's layout with a still in it: full-width viewport, the rail's
        // height reserved, the same transport row. Pressing play fills the viewport rather than swapping
        // the whole block, which is what used to make the panel jump and grow.
        VStack(alignment: .leading, spacing: InspectorMetrics.stripTop) {
            poster(showsDisc: false)
                .frame(maxWidth: .infinity)
                .frame(height: InspectorMetrics.playerHeight)

            // The name and what it holds sit directly under the picture, before the controls: the first
            // question about a still is "which clip is this", not "what does this button do".
            identity

            // The rail is the player's, empty because nothing is playing — so it says what the timeline
            // would say at frame 1, rather than reserving 22 points of nothing.
            idleRail

            HStack(spacing: InspectorMetrics.stripGap) {
                InspectorButton(glyph: "play.fill", keys: nil, dim: offline,
                                help: offline ? "\(clip.volume) is not connected" : "Play this clip here (⌘Y)") {
                    model.preview(clip)
                }
                .frame(width: InspectorMetrics.squareButton)
                InspectorButton(glyph: "stop.fill", help: "Nothing is loaded until you press play") {}
                    .frame(width: InspectorMetrics.squareButton)
                    .disabled(true)
                Spacer(minLength: 0)
                InspectorButton(title: model.showLog ? "LOG" : "REC709", glyph: "circle.lefthalf.filled",
                                help: model.showLog
                                    ? "LOG: the flat image, as recorded. Press play to see it."
                                    : "REC709: the developed look a “Ready to post” proxy bakes.") {
                    model.showLog.toggle()
                }
                .frame(width: 86)
                InspectorButton(glyph: mutedIdle ? "speaker.slash" : "speaker.wave.2",
                                help: mutedIdle ? "Sound is off for previews" : "Previews play their sound") {
                    mutedIdle.toggle()
                }
                .frame(width: InspectorMetrics.squareButton)
                .onChange(of: mutedIdle) { _, new in model.livePreview?.isMuted = new }
            }

        }
    }

    /// The clip's name and what it holds.
    private var identity: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text((clip.path as NSString).lastPathComponent)
                .font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightSemibold))
                .tracking(Theme.Typography.tracking(Theme.Typography.fileTracking, size: Theme.Typography.body))
                .foregroundStyle(Theme.Text.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Text("\(InspectorFormat.duration(clip)) · \(clip.numFrames) frames · \(model.bytes(clip.fileSize))")
                .font(Theme.Typography.system(Theme.Typography.caption).monospacedDigit())
                .foregroundStyle(Theme.Text.secondary)
                .padding(.top, 2)
        }
        .padding(.top, Theme.Space.xxs)
    }

    /// What the timeline will read once a frame is loaded: nothing is scrubbable yet, so the track is drawn
    /// quiet and the help says so. A blank 22-point band read as a layout gap.
    private var idleRail: some View {
        HStack(spacing: 8) {
            Text("0:00.00")
                .font(Theme.Typography.system(Theme.Typography.caption).monospacedDigit())
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: 46, alignment: .leading)
            Capsule()
                .fill(Theme.Surface.field)
                .frame(height: 3)
                .overlay(alignment: .leading) {
                    Capsule().fill(Theme.Text.tertiary).frame(width: 6, height: 3)
                }
            Text(InspectorFormat.duration(clip))
                .font(Theme.Typography.system(Theme.Typography.caption).monospacedDigit())
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: 46, alignment: .trailing)
            Text("f 1/\(max(1, clip.numFrames))")
                .font(Theme.Typography.system(Theme.Typography.caption).monospacedDigit())
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: 78, alignment: .trailing)
        }
        .frame(height: InspectorMetrics.timelineHeight)
        .help("Press play to load the first frame and scrub")
    }

    /// `.prev`: the poster letterboxed on `--art`, the bit-depth badge, the Play disc and the shot time.
    private func poster(showsDisc: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: InspectorMetrics.previewRadius, style: .continuous)
        return ZStack {
            Theme.Surface.art
            Poster(id: clip.id, version: model.posterVersion, fit: true, matte: Theme.Surface.art)
            if offline { Theme.Surface.artScrim }
            if showsDisc {
                Button { model.preview(clip) } label: {
                    Image(systemName: offline ? "externaldrive.badge.xmark" : "play.fill")
                        .opacity(showsDisc ? 1 : 0)
                        .font(BrowserMetrics.symbol(InspectorMetrics.discGlyph))
                        .foregroundStyle(offline ? Theme.Status.warning : Theme.Surface.artInk)
                        .offset(x: offline ? 0 : 1)
                        .frame(width: InspectorMetrics.disc, height: InspectorMetrics.disc)
                        .background(Circle().fill(Theme.Surface.artScrim))
                        .overlay(Circle().strokeBorder(offline ? Theme.Status.warning : Theme.Surface.artInk,
                                                       lineWidth: InspectorMetrics.discLine))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(offline ? "\(clip.volume) is not connected" : "Play this clip here (⌘Y)")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let tc = InspectorFormat.timeOfDay(clip) {
                Text(tc)
                    .font(Theme.Typography.mono(Theme.Typography.micro))
                    .foregroundStyle(Theme.Surface.artInk)
                    .padding(.horizontal, InspectorMetrics.tcRadius)
                    .frame(height: InspectorMetrics.tcHeight)
                    .background(RoundedRectangle(cornerRadius: InspectorMetrics.tcRadius, style: .continuous)
                        .fill(Theme.Surface.artScrim))
                    .padding(InspectorMetrics.artInset)
                    .help("Shot at \(tc)")
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.Surface.edge, lineWidth: Theme.Layout.stroke))
    }

    // MARK: bulk

    /// `.stackp` and "N clips selected": three posters fanned at `--Layout-stackNearOffset`.
    private var bulkHero: some View {
        HStack(alignment: .top, spacing: InspectorMetrics.heroGap) {
            ZStack(alignment: .topLeading) {
                let shown = Array(bulk.clips.prefix(3))
                ForEach(Array(shown.enumerated().reversed()), id: \.element.id) { index, member in
                    Poster(id: member.id, version: model.posterVersion, matte: Theme.Surface.art)
                        .frame(width: InspectorMetrics.stackPoster.width, height: InspectorMetrics.stackPoster.height)
                        .clipShape(RoundedRectangle(cornerRadius: InspectorMetrics.stackRadius, style: .continuous))
                        .background(RoundedRectangle(cornerRadius: InspectorMetrics.stackRadius + 2, style: .continuous)
                            .fill(Theme.Surface.card)
                            .padding(-2)
                            .shadow(color: Theme.Surface.shadow, radius: 5, y: 4))
                        .offset(x: CGFloat(index) * Theme.Layout.stackNearOffset)
                }
            }
            .frame(width: InspectorMetrics.stackWidth, height: InspectorMetrics.stackHeight, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: "Bulk")
                Text("\(bulk.count) clips\nselected")
                    .font(Theme.Typography.system(Theme.Typography.title, weight: BrowserMetrics.titleWeight))
                    .tracking(Theme.Typography.tracking(Theme.Typography.trackingDisplay, size: Theme.Typography.title))
                    .foregroundStyle(Theme.Text.primary)
                    .lineSpacing(InspectorMetrics.bulkTitleLine - Theme.Typography.title * 1.2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.Space.hair)
                Text("\(model.bytes(bulk.clips.reduce(0) { $0 + $1.fileSize })) · "
                     + "\(bulk.clips.reduce(0) { $0 + $1.numFrames }) frames")
                    .font(Theme.Typography.system(Theme.Typography.caption).monospacedDigit())
                    .foregroundStyle(Theme.Text.secondary)
                    .padding(.top, InspectorMetrics.metaTop)
            }
            Spacer(minLength: 0)
        }
    }

    /// `.bulkw`
    private var bulkWarning: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: "exclamationmark.triangle")
                .font(BrowserMetrics.symbol(InspectorMetrics.fieldGlyph))
            Text("Every action below applies to all \(bulk.count) clips at once.")
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightMedium))
        .foregroundStyle(Theme.Status.warning)
        .padding(.vertical, InspectorMetrics.warnPadV)
        .padding(.horizontal, InspectorMetrics.warnPadH)
        .background(RoundedRectangle(cornerRadius: InspectorMetrics.warnRadius, style: .continuous)
            .fill(Theme.Status.warningWash))
        .overlay(RoundedRectangle(cornerRadius: InspectorMetrics.warnRadius, style: .continuous)
            .strokeBorder(Theme.Status.warningEdge, lineWidth: Theme.Layout.stroke))
    }

    // MARK: actions

    /// Single: ⟲ ⌘[, ⟳ ⌘], DNG, expand, proxy. Bulk: Play, ⟲, ⟳, proxy. There is no ⋯ menu: sound and the
    /// look are buttons in the transport below the picture, and mcraw4vulkan is ⌘E — a menu that repeats
    /// controls the panel already shows is one more thing to read.
    @ViewBuilder
    private func actionRow(loaded: Bool) -> some View {
        let rotateLeft = { model.rotateSelection(turns: -1) }
        let rotateRight = { model.rotateSelection(turns: 1) }
        let leftHelp = bulk.isBulk ? "Rotate the \(bulk.count) posters a quarter turn left (⌘[)"
                                   : "Rotate poster left (⌘[)"
        let rightHelp = bulk.isBulk ? "Rotate the \(bulk.count) posters a quarter turn right (⌘])"
                                    : "Rotate poster right (⌘])"
        if bulk.isBulk {
            HStack(spacing: InspectorMetrics.stripGap) {
                if !loaded {
                    // ⌘Y plays the focused clip — the one last clicked — so the button says that.
                    FillButton(title: "Play preview", glyph: "play.fill", keys: "⌘Y", dim: offline,
                               help: "Play the focused clip here, in the inspector") {
                        model.preview(clip)
                    }
                } else {
                    Spacer(minLength: 0)
                }
                InspectorButton(glyph: "arrow.counterclockwise", help: leftHelp, action: rotateLeft)
                    .frame(width: InspectorMetrics.squareButton)
                InspectorButton(glyph: "arrow.clockwise", help: rightHelp, action: rotateRight)
                    .frame(width: InspectorMetrics.squareButton)
                InspectorButton(glyph: "film.stack",
                                help: "Build proxies for these \(bulk.count) clips (⇧⌘P)") {
                    model.showProxy = true
                }
                .frame(width: InspectorMetrics.squareButton)
            }
        } else {
            // The design's strip while the rotate key hints fit whole; in a narrower inspector the buttons
            // drop the hints rather than the buttons themselves. Tooltips keep them.
            ViewThatFits(in: .horizontal) {
                singleStrip(rotateKeys: true, rotateLeft, rotateRight, leftHelp, rightHelp)
                singleStrip(rotateKeys: false, rotateLeft, rotateRight, leftHelp, rightHelp)
            }
        }
    }

    private func singleStrip(rotateKeys: Bool,
                             _ rotateLeft: @escaping () -> Void, _ rotateRight: @escaping () -> Void,
                             _ leftHelp: String, _ rightHelp: String) -> some View {
        let rotate = rotateKeys ? InspectorMetrics.rotateWidth : InspectorMetrics.squareButton
        return HStack(spacing: InspectorMetrics.stripGap) {
            InspectorButton(glyph: "arrow.counterclockwise", keys: rotateKeys ? "⌘[" : nil, help: leftHelp,
                            action: rotateLeft)
                .frame(width: rotate)
            InspectorButton(glyph: "arrow.clockwise", keys: rotateKeys ? "⌘]" : nil, help: rightHelp,
                            action: rotateRight)
                .frame(width: rotate)
            // Raw-only actions on a DirectLog clip: no sensor frame survives capture, so a DNG export and a
            // "matches the raw" proxy have nothing to work from, and the pop-out window is the raw player's.
            let movie = clip.kind == .movie
            InspectorButton(glyph: "camera", keys: nil, dim: offline || movie,
                            help: movie ? "DirectLog has no raw frame to export — the development is baked in"
                                        : "Capture this frame as a full-frame DNG") { model.exportDNG(clip) }
                .frame(width: InspectorMetrics.squareButton)
            InspectorButton(glyph: "arrow.up.left.and.arrow.down.right", keys: nil, dim: offline || movie,
                            help: movie ? "DirectLog plays in this card; the pop-out is the raw player"
                                        : "Open at full resolution in its own window") { model.openPlayerWindow(clip) }
                .frame(width: InspectorMetrics.squareButton)
            InspectorButton(glyph: "film.stack", keys: nil,
                            dim: movie,
                            help: movie ? "A DirectLog file is already edit-ready — there is no proxy to bake"
                                        : "Make a proxy — ready to post, or matching the raw (⇧⌘P)") {
                model.showProxy = true
            }
            .frame(width: InspectorMetrics.squareButton)
        }
    }
}

/// The hero while a clip is loaded in the inspector: the picture at the card's width, its timeline, and
/// the transport the old inspector's icon row carried — play/pause, stop, LOG/REC709, sound.
private struct PlayerBlock: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    @ObservedObject var live: LivePlayerController
    @AppStorage(LivePlayerController.mutedKey) private var muted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: InspectorMetrics.previewRadius, style: .continuous)
        VStack(alignment: .leading, spacing: InspectorMetrics.stripTop) {
            // A fixed viewport, never an aspect-driven one: every ratio letterboxes inside the same box
            // (the layer uses .resizeAspect), so an open-gate source cannot push the pane past the window.
            ZStack {
                Theme.Surface.art
                LivePreviewLayerView(displayLayer: live.displayLayer)
                    .allowsHitTesting(false)
                if let err = live.error {
                    DecoderFailureCard(message: err)
                        .padding(Theme.Space.m)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: InspectorMetrics.playerHeight)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.Surface.edge, lineWidth: Theme.Layout.stroke))

            TimelineBar(live: live, frameCount: clip.numFrames, fps: clip.fps ?? 24, compact: true,
                        ink: Theme.Text.secondary, muted: Theme.Text.tertiary, tint: Theme.Accent.brandLine)

            HStack(spacing: InspectorMetrics.stripGap) {
                // Same square as its neighbours: transport is a row of peers, and a wide labelled Play
                // button made one control look like the point of the panel.
                InspectorButton(glyph: live.isPlaying ? "pause.fill" : "play.fill",
                                keys: nil,
                                dim: false,
                                help: live.isPlaying ? "Pause on this frame (⌘Y)" : "Play from this frame (⌘Y)") {
                    model.preview(clip)
                }
                .frame(width: InspectorMetrics.squareButton)
                InspectorButton(glyph: "stop.fill", help: "Close the player and go back to the still") {
                    model.stopPreview()
                }
                .frame(width: InspectorMetrics.squareButton)
                Spacer(minLength: 0)
                InspectorButton(title: model.showLog ? "LOG" : "REC709", glyph: "circle.lefthalf.filled",
                                help: model.showLog
                                    ? "Playing LOG: the raw, flat image, as the camera recorded it. Click for REC709."
                                    : "Playing REC709: the developed look that a “Ready to post” proxy bakes. Click for LOG.") {
                    model.showLog.toggle()
                }
                .frame(width: 86)
                InspectorButton(glyph: muted ? "speaker.slash" : "speaker.wave.2",
                                help: muted ? "Sound is off for previews. Click to hear the clip's audio"
                                            : "Playing the clip's audio. Click to mute previews") {
                    muted.toggle()
                }
                .frame(width: InspectorMetrics.squareButton)
                .onChange(of: muted) { _, new in model.livePreview?.isMuted = new }
            }

        }
    }
}

// MARK: - Review card

private struct ReviewCard: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let bulk: InspectorBulk
    @State private var showNewTag = false
    @State private var newTagText = ""

    /// The six labels, in the mockup's order, as the catalogue names them.
    static let labels: [(name: String, colour: Color)] = [
        ("red", Theme.Status.labelRed),
        ("orange", Theme.Status.labelOrange),
        ("yellow", Theme.Status.labelYellow),
        ("green", Theme.Status.labelGreen),
        ("blue", Theme.Status.labelBlue),
        ("purple", Theme.Status.labelPurple),
    ]

    /// The value every clip shares, or nil when they differ.
    private func shared<T: Equatable>(_ value: (Clip) -> T) -> T? {
        guard let first = bulk.clips.first.map(value) else { return nil }
        return bulk.clips.allSatisfy { value($0) == first } ? first : nil
    }

    var body: some View {
        let rating = shared(\.rating) ?? 0
        let label = shared(\.label) ?? nil
        let flag = shared(\.flag) ?? 0
        VStack(alignment: .leading, spacing: 0) {
            CardHead(title: bulk.isBulk ? "Review · all \(bulk.count)" : "Review") {
                HeadNote(text: summary(rating: rating, label: label))
            }

            HStack(spacing: 0) {
                stars(rating)
                Spacer(minLength: Theme.Space.s)
                labels(label)
            }
            .frame(height: InspectorMetrics.reviewRow)

            // Culling flags, separate from stars: a pick is "keep this", a reject is "drop it".
            HStack(spacing: InspectorMetrics.rowGap) {
                FlagButton(title: "Pick", aside: "keep", glyph: "flag", on: flag == 1,
                           ink: Theme.Status.ok, wash: Theme.Status.okWash, edge: Theme.Status.okEdge,
                           help: flag == 1 ? "Picked — click to clear" : "Pick — keep this clip") {
                    model.setFlag(flag == 1 ? 0 : 1)
                }
                FlagButton(title: "Reject", aside: "drop", glyph: "xmark.circle", on: flag == -1,
                           ink: Theme.Status.error, wash: Theme.Status.errorWash, edge: Theme.Status.errorEdge,
                           help: flag == -1 ? "Rejected — click to clear" : "Reject — mark for dropping") {
                    model.setFlag(flag == -1 ? 0 : -1)
                }
            }
            .padding(.top, InspectorMetrics.rowTop)

            let tags = currentTags
            if !tags.isEmpty {
                FlowLayout {
                    ForEach(tags, id: \.self) { tag in tagChip(tag) }
                }
                .padding(.top, InspectorMetrics.rowTop)
            }

            HStack(spacing: InspectorMetrics.rowGap) {
                addTag
                if !bulk.isBulk { notes }
            }
            .padding(.top, InspectorMetrics.rowTop)
        }
        .inspectorCard()
        .alert("New tag", isPresented: $showNewTag) {
            TextField("tag", text: $newTagText)
            Button("Cancel", role: .cancel) { newTagText = "" }
            Button("Add") { model.addTag(newTagText); newTagText = "" }
        } message: {
            Text("Applied to the whole selection. Tags are lowercase and comma-free.")
        }
    }

    /// "No rating · no label", "3 stars · red label"; in bulk, "None rated" or how the ratings stand.
    private func summary(rating: Int, label: String?) -> String {
        if bulk.isBulk {
            let rated = bulk.clips.filter { $0.rating > 0 }.count
            if rated == 0 { return "None rated" }
            if rating > 0 { return "All \(rating) star\(rating == 1 ? "" : "s")" }
            return "\(rated) of \(bulk.clips.count) rated"
        }
        let stars = rating == 0 ? "No rating" : "\(rating) star\(rating == 1 ? "" : "s")"
        let colour = label.map { "\($0) label" } ?? "no label"
        return "\(stars) · \(colour)"
    }

    /// `.stars`: five 18 pt stars in `--controlEdge`; the set ones filled in `--text`. Clicking the set
    /// rating again clears it.
    private func stars(_ rating: Int) -> some View {
        HStack(spacing: InspectorMetrics.starGap) {
            ForEach(1 ... 5, id: \.self) { star in
                Button {
                    model.setRating(rating == star ? 0 : star)
                } label: {
                    Image(systemName: star <= rating ? "star.fill" : "star")
                        .font(BrowserMetrics.symbol(InspectorMetrics.star + 2))
                        .foregroundStyle(star <= rating ? Theme.Accent.text : Theme.Control.controlEdge)
                        .frame(width: InspectorMetrics.star, height: InspectorMetrics.star)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(rating == star ? "Clear the rating" : "\(star) star\(star == 1 ? "" : "s")")
            }
        }
    }

    /// `.labels`: six 16 pt rings in the label colours; the set one filled. Clicking it again clears it.
    private func labels(_ current: String?) -> some View {
        HStack(spacing: InspectorMetrics.labelGap) {
            ForEach(Self.labels, id: \.name) { entry in
                let on = current == entry.name
                Button {
                    model.setLabel(on ? nil : entry.name)
                } label: {
                    Circle()
                        .fill(on ? entry.colour : Color.clear)
                        .overlay(Circle().strokeBorder(entry.colour, lineWidth: InspectorMetrics.labelRing))
                        .frame(width: InspectorMetrics.label, height: InspectorMetrics.label)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(on ? "\(entry.name.capitalized) — click to clear" : entry.name.capitalized)
            }
        }
    }

    /// The focused clip's tags, or every tag in the selection.
    private var currentTags: [String] {
        var seen = Set<String>()
        return bulk.clips
            .flatMap { ($0.tags ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// A tag on the clip: `--wash` with a `--brandLine` edge, as the filter chips are. × removes it.
    private func tagChip(_ tag: String) -> some View {
        Button { model.removeTag(tag) } label: {
            HStack(spacing: Theme.Space.xxs) {
                Text(tag)
                    .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightMedium))
                    .foregroundStyle(Theme.Accent.text)
                Image(systemName: "xmark")
                    .font(BrowserMetrics.symbol(BrowserMetrics.chipCloseGlyph, weight: .semibold))
                    .foregroundStyle(Theme.Text.secondary)
            }
            .padding(.horizontal, Theme.Space.s)
            .frame(height: SidebarMetrics.miniHeight - Theme.Space.xxs)
            .background(Capsule().fill(Theme.Accent.wash))
            .overlay(Capsule().strokeBorder(Theme.Accent.brandLine, lineWidth: Theme.Layout.stroke))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(bulk.isBulk ? "Remove \(tag) from the \(bulk.count) clips" : "Remove \(tag)")
    }

    /// `.field` "Add tag…": the catalogue's tags to pick from, then New tag….
    private var addTag: some View {
        Button {
            let vocabulary = model.tagCounts.prefix(24).map { entry in
                (label: "\(entry.tag)  (\(entry.count))", pick: { model.addTag(entry.tag) })
            }
            PopupMenu.show(Array(vocabulary), then: [(label: "New Tag…", pick: { showNewTag = true })])
        } label: {
            fieldLabel(glyph: "tag", text: bulk.isBulk ? "Add tag to \(bulk.count)…" : "Add tag…")
        }
        .buttonStyle(.plain)
        .frame(width: bulk.isBulk ? nil : InspectorMetrics.tagWidth)
        .help(bulk.isBulk ? "Tag all \(bulk.count) clips" : "Tag this clip")
    }

    /// `.field` "Add a note…": the note itself, saved as it is typed.
    private var notes: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: "doc.text")
                .font(BrowserMetrics.symbol(InspectorMetrics.fieldGlyph))
                .foregroundStyle(Theme.Accent.text)
            TextField("", text: Binding(get: { clip.notes ?? "" }, set: { model.setNotes($0) }),
                      prompt: Text("Add a note…").foregroundStyle(Theme.Text.tertiary))
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.Text.primary)
        }
        .font(Theme.Typography.system(Theme.Typography.callout))
        .padding(.horizontal, InspectorMetrics.fieldPad)
        .frame(maxWidth: .infinity)
        .frame(height: InspectorMetrics.buttonHeight)
        .fieldWell(radius: Theme.Radius.control)
    }

    private func fieldLabel(glyph: String, text: String) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: glyph)
                .font(BrowserMetrics.symbol(InspectorMetrics.fieldGlyph))
                .foregroundStyle(Theme.Accent.text)
            Text(text)
                .foregroundStyle(Theme.Text.tertiary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(Theme.Typography.system(Theme.Typography.callout))
        .padding(.horizontal, InspectorMetrics.fieldPad)
        .frame(maxWidth: .infinity)
        .frame(height: InspectorMetrics.buttonHeight)
        .fieldWell(radius: Theme.Radius.control)
        .contentShape(Rectangle())
    }
}

/// `.flagb`: Pick · keep / Reject · drop. Set, it takes its status wash, edge and ink.
private struct FlagButton: View {
    let title: String
    let aside: String
    let glyph: String
    let on: Bool
    let ink: Color
    let wash: Color
    let edge: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: InspectorMetrics.fillGap) {
                Image(systemName: on ? glyph + ".fill" : glyph)
                    .font(BrowserMetrics.symbol(InspectorMetrics.flagGlyph))
                    .foregroundStyle(ink)
                (Text(title)
                    .font(Theme.Typography.system(Theme.Typography.callout,
                                                  weight: on ? Theme.Typography.weightSemibold : Theme.Typography.weightMedium))
                    .foregroundStyle(on ? ink : Theme.Text.primary)
                 + Text(" · \(aside)")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: InspectorMetrics.flagHeight)
            .fieldWell(radius: Theme.Radius.control,
                       fill: on ? wash : Theme.Surface.field,
                       edge: on ? edge : Theme.Surface.hairline)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Capture card

private struct CaptureCard: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let bulk: InspectorBulk

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHead(title: bulk.isBulk ? "Capture · shared" : "Capture") {
                HeadNote(text: bulk.isBulk ? "ranges where they differ" : "from the clip header")
            }
            if bulk.isBulk { shared } else { single }
            Attribution()
        }
        .inspectorCard()
    }

    /// The header's fields. The mockup's Scene / take and Serial rows have no data behind them — the
    /// catalogue holds neither — so their places go to Aperture and Audio (design/PORT-NOTES.md).
    private var single: some View {
        VStack(alignment: .leading, spacing: 0) {
            LedgerRow(key: "Date", value: InspectorFormat.shot(clip))
            LedgerRow(key: "Sensor buffer", value: model.res(clip))
            LedgerRow(key: "Frame rate", value: clip.fps.map(InspectorFormat.fps) ?? "—")
            LedgerRow(key: "ISO", value: clip.iso.map(String.init) ?? "—")
            LedgerRow(key: "Shutter", value: InspectorFormat.shutter(clip, model: model))
            LedgerRow(key: "Lens", value: clip.lensMM.map(InspectorFormat.lens) ?? "—")
            LedgerRow(key: "Aperture", value: clip.aperture.map(InspectorFormat.aperture) ?? "—")
            LedgerRow(key: "Device", value: clip.deviceModel ?? "—")
            LedgerRow(key: "Audio", value: InspectorFormat.audio(clip))
            // MLV's header carries facts the MotionCam container does not. Only rows the helper actually
            // reports are drawn: the anamorphic squeeze is a parsed readout, not a constant for the card.
            if clip.kind == .mlv, let squeeze = InspectorFormat.sampling(clip) {
                LedgerRow(key: "RAWC", value: squeeze)
                    .help("Sensor readout sampling, reported by the MLV header")
                LedgerRow(key: "Resolve", value: InspectorFormat.resolveZoom(clip) ?? "—")
                    .help("Clip Inspector → Transform. The DNG's DefaultScale is ignored by Resolve.")
            }
            if clip.kind == .mlv, let payload = clip.frameBytes {
                LedgerRow(key: "Frame payload", value: InspectorFormat.payload(payload))
                    .help("Mean compressed size of one LJ92 frame, excluding headers and audio")
            }
        }
    }

    private var shared: some View {
        let clips = bulk.clips
        return VStack(alignment: .leading, spacing: 0) {
            LedgerRow(key: "Date", value: InspectorFormat.shotRange(clips))
            LedgerRow(key: "Sensor buffer", value: InspectorFormat.distinct(clips.map(model.res)))
            LedgerRow(key: "Frame rate", value: InspectorFormat.distinct(clips.compactMap(\.fps).map(InspectorFormat.fps)))
            LedgerRow(key: "ISO", value: InspectorFormat.range(clips.compactMap(\.iso)))
            LedgerRow(key: "Shutter", value: InspectorFormat.distinct(clips.map { InspectorFormat.shutter($0, model: model) }))
            LedgerRow(key: "Lens", value: InspectorFormat.distinct(clips.compactMap(\.lensMM).map(InspectorFormat.lens),
                                                                   counted: true))
            LedgerRow(key: "Device", value: InspectorFormat.distinct(clips.map { $0.deviceModel ?? "—" }))
        }
    }
}

// MARK: - File card

private struct FileCard: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let bulk: InspectorBulk
    let offline: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHead(title: bulk.isBulk ? "File · all \(bulk.count)" : "File") { status }
            if bulk.isBulk { bulkBody } else { singleBody }
        }
        .inspectorCard()
        .confirmationDialog("Send to Resolve", isPresented: Binding(
            get: { resolveSendClips != nil },
            set: { if !$0 { resolveSendClips = nil } }
        ), presenting: resolveSendClips) { clips in
            Button("Send to Open Project") {
                model.sendToResolve(clips, newProject: false)
                resolveSendClips = nil
            }
            Button("Send to New Project…") {
                model.sendToResolve(clips, newProject: true)
                resolveSendClips = nil
            }
            Button("Cancel", role: .cancel) { resolveSendClips = nil }
        } message: { clips in
            Text("\(clips.count) clip\(clips.count == 1 ? "" : "s") will be sent: RAW and MLV as DNG "
                 + "sequences, DirectLog as the movie. Resolve must be open.")
        }
    }

    /// `.online`: a dot and Online in `--ok`, or Offline in `--warning`; in bulk, which disk(s).
    private var status: some View {
        let volumes = Array(Set(bulk.clips.map(\.volume))).sorted()
        let isOffline = !offline.isEmpty
        var text = isOffline ? "Offline" : "Online"
        if bulk.isBulk {
            let named = (isOffline ? offline : volumes).map { model.displayVolume($0) }
            text += " · " + (named.count == 1 ? named[0] : "\(named.count) volumes")
        }
        return HStack(spacing: InspectorMetrics.onlineGap) {
            Circle().frame(width: InspectorMetrics.onlineDot, height: InspectorMetrics.onlineDot)
            Text(text).lineLimit(1)
        }
        .font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightMedium))
        .foregroundStyle(isOffline ? Theme.Status.warning : Theme.Status.ok)
    }

    private var singleBody: some View {
        let mount = model.mount(for: clip)
        let off = !offline.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            LedgerRow(key: "Size", value: model.bytes(clip.fileSize), small: InspectorFormat.megabytes(clip.fileSize))
            LedgerRow(key: "Volume", value: clip.volume)
            LedgerRow(key: "Folder", value: ((clip.path as NSString).deletingLastPathComponent as NSString).lastPathComponent)
            if let note = model.decodeNotes[clip.id] {
                LedgerRow(key: "Decode", value: note.summary, tone: Theme.Status.warning)
                    .help(note.detail)
            }
            if let mount {
                HStack(spacing: 0) {
                    Text("Mounted")
                        .foregroundStyle(Theme.Text.tertiary)
                        .frame(width: InspectorMetrics.ledgerKey, alignment: .leading)
                    Text(mount.detail).foregroundStyle(Theme.Text.primary)
                    Text(" · ").foregroundStyle(Theme.Text.tertiary)
                    Button("Show in Finder") { model.revealMount(mount) }
                        .buttonStyle(.plain)
                        .font(Theme.Typography.system(Theme.Typography.callout, weight: Theme.Typography.weightSemibold))
                        .foregroundStyle(Theme.Accent.text)
                        .help("Reveal the mounted DNG folder")
                    Spacer(minLength: 0)
                }
                .font(Theme.Typography.system(Theme.Typography.callout))
                .frame(height: InspectorMetrics.ledgerRow)
            }

            HStack(spacing: InspectorMetrics.rowGap) {
                if clip.kind != .movie {
                    mountButton(mounted: mount != nil, off: off)
                }
                InspectorButton(title: "Reveal", glyph: "folder", dim: off,
                                help: "Reveal in Finder") { model.reveal(clip) }
                    .frame(width: InspectorMetrics.revealWidth)
            }
            .padding(.top, InspectorMetrics.rowTop)

            sendButton(off: off, clips: [clip])
                .padding(.top, InspectorMetrics.rowGap)

            moveButton(title: "Move to volume…", off: off)
                .padding(.top, InspectorMetrics.rowGap)
            copyButton(off: off)
        }
    }

    private var bulkBody: some View {
        let off = !offline.isEmpty
        let allMounted = bulk.clips.filter { $0.kind != .movie }.allSatisfy { model.mount(for: $0) != nil }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: InspectorMetrics.rowGap) {
                moveButton(title: "Move \(bulk.count) to volume…", off: off)
                InspectorButton(title: "Reveal", glyph: "folder", dim: off,
                                help: "Reveal the \(bulk.count) clips in Finder") {
                    for c in model.selectedClips { model.reveal(c) }
                }
                .frame(width: InspectorMetrics.revealWidth)
            }
            if bulk.clips.contains(where: { $0.kind != .movie }) {
                mountButton(mounted: allMounted, off: off)
                    .padding(.top, InspectorMetrics.rowGap)
            }
            sendButton(off: off, clips: bulk.clips)
                .padding(.top, InspectorMetrics.rowGap)
            Text("Or drag the selection onto a volume or folder in the sidebar.")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, InspectorMetrics.rowGap)
        }
    }

    private func mountButton(mounted: Bool, off: Bool) -> some View {
        let n = bulk.clips.filter { $0.kind != .movie }.count
        let busy = model.mountingCount > 0 || model.unmountingCount > 0
        let isMLV = bulk.clips.filter { $0.kind != .movie }.allSatisfy { $0.kind == .mlv }
        let title: String
        if model.unmountingCount > 0 { title = "Unmounting…" }
        else if busy { title = "Mounting…" }
        else if mounted {
            title = bulk.isBulk ? "Unmount \(n) DNG sequences"
                                : (isMLV ? "Unmount MLV mount" : "Unmount DNG sequence")
        } else {
            title = bulk.isBulk ? "Mount \(n) as DNG sequences"
                                : (isMLV ? "Mount as DNG…" : "Mount DNG sequence")
        }
        return InspectorButton(title: title, glyph: mounted ? "eject" : "square.stack.3d.up", dim: off || busy,
                               help: mounted
                                   ? (isMLV ? "Unmount the MLV folder serving this clip"
                                            : "Unmount the DNG sequence")
                                   : (isMLV
                                        ? "Serve this MLV clip to Resolve as a DNG sequence"
                                        : bulk.isBulk ? "Mount the \(n) selected clips as DNG sequences"
                                                      : "Mount this clip as a virtual DNG sequence")) {
            guard !busy else { return }
            if mounted { model.unmountSelection() } else { model.mountSelection() }
        }
    }

    /// The handoff for every media kind: stills as DNG sequences, DirectLog as the movie it is. The button
    /// opens a two-choice dialog (attached once to the card) for the open project or a fresh one.
    @State private var resolveSendClips: [Clip]?

    private func sendButton(off: Bool, clips: [Clip]) -> some View {
        let busy = model.resolveSending || model.mountingCount > 0 || model.unmountingCount > 0
        let title: String
        if model.resolveSending { title = "Sending to Resolve…" }
        else if clips.count > 1 { title = "Send \(clips.count) to Resolve…" }
        else { title = "Send to Resolve…" }
        return InspectorButton(title: title, glyph: "arrow.up.forward.app", dim: off || busy,
                               help: "Open these clips in Resolve: DNG sequences are mounted and sized, "
                                   + "movies are imported as they are") {
            guard !busy else { return }
            resolveSendClips = clips
        }
    }

    /// The companion to Move: the same destination panel, the source left where it is.
    private func copyButton(off: Bool) -> some View {
        let busy = model.moveProgress != nil
        return InspectorButton(title: "Copy to volume…", glyph: "plus.square.on.square", keys: "⇧⌘D",
                               dim: off || busy,
                               help: busy ? "A file operation is already running"
                                          : "Copy to another folder or volume (⇧⌘D)") {
            model.chooseCopyDestination(for: model.actionIds(for: clip))
        }
        .disabled(busy)
    }

    private func moveButton(title: String, off: Bool) -> some View {
        let moving = model.moveProgress != nil
        return InspectorButton(title: title, glyph: "arrow.right.to.line", keys: "⇧⌘M", dim: off || moving,
                               help: moving ? "A move is already running" : "Move to another volume (⇧⌘M)") {
            model.chooseMoveDestination(for: model.actionIds(for: clip))
        }
        .disabled(moving)
    }
}
