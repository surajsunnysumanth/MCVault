import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The inspector: an instrument panel
//
// Aperture (`design/overhaul/aperture/01-grid.html`, `04-bulk.html`). One clip: a viewfinder preview (crop
// marks, centre cross, dashed safe area, OSD corners for format, fps, timecode and ISO), a lens-barrel ruler
// generated from the clip's real frame count and fps with an orange playhead, the transport, then the clip
// tools (rotate, expanded player, DNG still, proxy), the title, four recessed readouts, Review and Organise,
// and only then the mono data list. Pinned below the scroll: orange Send to Resolve labelled with *how* it
// will send, Mount and Reveal; while more of the panel is below the fold, its foot fades and names the next
// block. Several clips: the viewfinder becomes a small true-aspect contact sheet of the selection with the
// same tools under it, and the readouts, Review, Organise, a format table and the actions all speak for the
// selection.
//
// While a clip plays, the viewfinder is the player: the live picture sits inside the same brackets, the
// ruler's playhead follows it and scrubs it, and the transport drives it.

/// The inspector's literals. The phone column and the movie player still read the older names.
enum InspectorMetrics {
    static let gap: CGFloat = 10
    static let padV: CGFloat = 14
    static let padH: CGFloat = 16
    static let headHeight: CGFloat = 16
    static let headBottom: CGFloat = 10
    static let heroGap: CGFloat = 14
    static let previewWidth: CGFloat = 108
    static let previewHeight: CGFloat = 144
    /// The viewfinder is square-cornered: it is a monitor, not a card.
    static let previewRadius: CGFloat = 0
    static let disc: CGFloat = 30
    static let discLine: CGFloat = 1.5
    static let discGlyph: CGFloat = 12
    static let artInset: CGFloat = 6
    static let tcRadius: CGFloat = 4
    static let tcHeight: CGFloat = 15
    static let badgeRadius: CGFloat = 5
    static let badgeTracking: CGFloat = 0.06
    static let badgeWeight: CGFloat = 600
    static let nameLine: CGFloat = 17
    static let metaTop: CGFloat = 4
    static let fillHeight: CGFloat = 32
    static let fillGap: CGFloat = 8
    static let fillGlyph: CGFloat = 13
    static let buttonHeight: CGFloat = 32
    static let buttonGap: CGFloat = 8
    static let buttonPad: CGFloat = 10
    static let buttonGlyph: CGFloat = 14
    static let stripTop: CGFloat = 8
    static let stripGap: CGFloat = 8
    static let rotateWidth: CGFloat = 62
    static let squareButton: CGFloat = 32
    static let star: CGFloat = 20
    static let starGap: CGFloat = 3
    static let reviewRow: CGFloat = 24
    /// `.labels button{12px;border-radius:3px}`
    static let label: CGFloat = 12
    static let labelGap: CGFloat = 8
    static let labelRing: CGFloat = 2
    static let flagHeight: CGFloat = 32
    static let flagGlyph: CGFloat = 13
    static let rowTop: CGFloat = 10
    static let rowGap: CGFloat = 8
    static let tagWidth: CGFloat = 118
    static let fieldPad: CGFloat = 10
    static let fieldGlyph: CGFloat = 13
    static let ledgerKey: CGFloat = 104
    static let ledgerRow: CGFloat = 22
    static let attrTop: CGFloat = 12
    static let attrGap: CGFloat = 10
    static let plateInset: CGFloat = 12
    static let revealWidth: CGFloat = 100
    static let onlineGap: CGFloat = 5
    static let onlineDot: CGFloat = 6
    static let stackWidth: CGFloat = 112
    static let stackHeight: CGFloat = 120
    static let stackPoster = CGSize(width: 72, height: 96)
    static let stackRadius: CGFloat = 2
    static let bulkTitleLine: CGFloat = 28
    static let warnPadV: CGFloat = 9
    static let warnPadH: CGFloat = 12
    static let warnRadius: CGFloat = 8
    /// `.vf{height:240px}`: the viewfinder, idle or playing.
    static let playerHeight: CGFloat = 240
    static let timelineHeight: CGFloat = 22
    /// `.barrel{height:46px}`, `.transport{height:48px}`
    static let barrelHeight: CGFloat = 46
    static let transportHeight: CGFloat = 48
    /// `.ititle{padding:16px 20px 14px}`, `.data`/`.blk{padding:… 20px}`
    static let side: CGFloat = 20
}

// MARK: - Inspector

struct Inspector: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    @State private var sendRequest: ResolveSendRequest?
    /// The block the More cue brings up, or nil when the panel ends inside the scroll area.
    @State private var more: String?

    var body: some View {
        // The clips the panel describes: the selection when there is one, else the focused clip. Actions
        // still go through the model, which acts on the whole selection (hidden rows included).
        let selected = model.selectionCount > 1 ? model.selectedClips : []
        let group = selected.count > 1 ? selected : [clip]
        let bulk = InspectorBulk(count: model.selectionCount > 1 ? model.selectionCount : 1, clips: group)
        let offline = Array(Set(group.filter { model.isOffline($0) }.map(\.volume))).sorted()

        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        if bulk.isBulk {
                            BulkPanel(clip: clip, model: model, bulk: bulk, offline: offline)
                        } else {
                            ClipPanel(clip: clip, model: model, offline: offline)
                        }
                    }
                    .padding(.bottom, 16)
                    .inspectorSection(InspectorScroll.content)
                }
                .scrollIndicators(.never)
                .coordinateSpace(name: InspectorScroll.space)
                .background(GeometryReader { g in
                    Color.clear.preference(key: InspectorSectionsKey.self,
                                           value: [InspectorScroll.viewport: CGRect(origin: .zero, size: g.size)])
                })
                // Only the answer is kept (which block is next below the fold, or none), so scrolling
                // re-renders the panel only when that answer changes, not on every pixel.
                .onPreferenceChange(InspectorSectionsKey.self) { frames in
                    let next = InspectorScroll.next(below: frames)
                    if next != more { more = next }
                }
                .overlay(alignment: .bottom) {
                    if let more {
                        ScrollCue(target: more) {
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo(more, anchor: more == InspectorScroll.content ? .bottom : .top)
                            }
                        }
                    }
                }
            }

            ActionsDock(clip: clip, model: model, bulk: bulk, offline: !offline.isEmpty) { clips in
                sendRequest = ResolveSendRequest(clips: clips)
            }
        }
        .sheet(item: $sendRequest) { request in
            ResolveSendSheet(clips: request.clips, model: model).apertureSheet()
        }
    }
}

// MARK: Below the fold

/// The scrolling half of the inspector, by name: where its blocks sit, so the panel can say what is under
/// the pinned dock instead of ending at a hard edge that looks like the bottom.
enum InspectorScroll {
    static let space = "inspectorScroll"
    /// The whole scrolling column; scrolling to it with a bottom anchor reaches the foot.
    static let content = "content"
    /// The scroll view's own frame, reported beside the blocks.
    static let viewport = "viewport"
    static let review = "review"
    static let organise = "organise"
    static let details = "details"
    /// The blocks in the order they stand.
    static let order = [review, organise, details]

    /// The block to bring up, or nil when nothing is hidden below. A block counts as hidden while its top
    /// is in the last 60 pt of the viewport or past it — a heading peeking over the dock is not "seen".
    static func next(below frames: [String: CGRect]) -> String? {
        guard let view = frames[viewport], let column = frames[content], view.height > 0,
              column.maxY > view.height + 8 else { return nil }
        return order.first { (frames[$0]?.minY ?? -.infinity) > view.height - 60 } ?? content
    }

    static func label(_ target: String) -> String {
        switch target {
        case review: "Review"
        case organise: "Organise"
        case details: "Details"
        default: "More"
        }
    }
}

/// Frames of the named blocks in the inspector's scroll space.
struct InspectorSectionsKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Names a block of the scrolling inspector: a target for `scrollTo`, and a frame for the More cue.
    fileprivate func inspectorSection(_ name: String) -> some View {
        id(name).background(GeometryReader { g in
            Color.clear.preference(key: InspectorSectionsKey.self,
                                   value: [name: g.frame(in: .named(InspectorScroll.space))])
        })
    }
}

/// The foot of the scroll area while more of the panel is below it: the column fades into the card, and a
/// small mono tab names the next block ("REVIEW ⌄"). Clicking it brings that block up; the fade itself
/// takes no clicks. Gone once the panel is scrolled to its end.
private struct ScrollCue: View {
    let target: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        ZStack(alignment: .bottom) {
            // Mostly opaque by the tab's height, so the tab never sits on legible text.
            LinearGradient(stops: [.init(color: Theme.Surface.card.opacity(0), location: 0),
                                   .init(color: Theme.Surface.card.opacity(0.9), location: 0.55),
                                   .init(color: Theme.Surface.card, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 52)
                .allowsHitTesting(false)
            Button(action: action) {
                HStack(spacing: 5) {
                    MonoLabel(text: InspectorScroll.label(target), size: 9.5, tracking: 0.12,
                              ink: hover ? Theme.Text.primary : Theme.Text.secondary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(hover ? Theme.Text.primary : Theme.Text.tertiary)
                }
                .padding(.horizontal, 10)
                .frame(height: 20)
                .background(Capsule().fill(hover ? Theme.Surface.hover : Theme.Surface.field))
                .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help(target == InspectorScroll.content ? "More below: scroll, or click to go to the end"
                  : "More below: scroll, or click to bring up \(InspectorScroll.label(target))")
            .padding(.bottom, 8)
        }
        .transition(.opacity)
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

// MARK: - Shared pieces (also the phone column's)

extension View {
    /// A block of the phone column, set like the library inspector's: flat on the panel, at its side margins.
    func inspectorBlock() -> some View {
        self
            .padding(.horizontal, InspectorMetrics.side)
            .padding(.top, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A mono eyebrow.
struct Eyebrow: View {
    let text: String
    var ink: Color = Theme.Text.tertiary

    var body: some View {
        MonoLabel(text: text, size: 9.5, tracking: 0.12, ink: ink)
    }
}

/// A group's eyebrow, and a note or status at the trailing end.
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

/// The quiet note at the trailing end of a group's head.
struct HeadNote: View {
    let text: String

    var body: some View {
        MonoLabel(text: text, size: 9.5, tracking: 0.1)
    }
}

/// The phone column's and the movie player's button: Aperture's `.btn`.
struct InspectorButton: View {
    var title: String?
    let glyph: String
    var keys: String?
    var dim = false
    let help: String
    let action: () -> Void

    var body: some View {
        ApertureButton(title: title, glyph: glyph, keys: keys, dim: dim, help: help, action: action)
    }
}

/// The one filled button in a phone group (Offload, Copy): the graphite accent's default — white, with
/// dark ink. Never orange: orange is Send.
struct FillButton: View {
    let title: String
    let glyph: String
    var keys: String?
    var dim = false
    let help: String
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button {
            LibraryModel.log("click: \(glyph) — \(help)")
            action()
        } label: {
            HStack(spacing: InspectorMetrics.fillGap) {
                Image(systemName: glyph).font(.system(size: 12.5, weight: .semibold))
                Text(title).lineLimit(1)
                if let keys { Kbd(keys: keys) }
            }
            .font(Theme.Typography.system(12.5, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(dim ? Theme.Text.tertiary : Color(nsColor: Theme.color("#0c0d0e")))
            .frame(maxWidth: .infinity)
            .frame(height: InspectorMetrics.fillHeight)
            .background(shape.fill(dim ? Theme.Surface.field : Color(nsColor: Theme.color("#f3f4f6"))))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A key and its value: the phone column's ledger, in Aperture's mono.
struct LedgerRow: View {
    let key: String
    let value: String
    var small: String?
    /// A row that reports a problem, drawn in the warning ink instead of the primary one.
    var tone: Color?

    var body: some View {
        DataRow(key: key, value: value, aside: small, tone: tone)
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

/// "Captured with" and the lockup on its plate, as a data row.
private struct Attribution: View {
    var body: some View {
        HStack(spacing: 0) {
            MonoLabel(text: "Captured with")
                .frame(width: InspectorMetrics.ledgerKey, alignment: .leading)
            Group {
                if let lockup = MotionCamLockup.image {
                    Image(nsImage: lockup)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 74)
                } else {
                    Text("MotionCam")
                        .font(Theme.Typography.system(11.5, weight: Theme.Typography.weightSemibold))
                        .foregroundStyle(Theme.Surface.artInk)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.Surface.attributionField))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
            .help("MotionCam Pro — raw video capture")
            .accessibilityLabel("MotionCam Pro — raw video capture")
            Spacer(minLength: 0)
        }
        .frame(height: 30)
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
    static let isoDate = formatter("yyyy-MM-dd HH:mm:ss")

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

    /// The shooting time of day.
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

    /// The unsqueezed picture an anamorphic readout makes: 968×1720 at 3×1 is 2904×1720.
    static func desqueezed(_ clip: Clip) -> String? {
        guard let x = clip.sampleX, let y = clip.sampleY, x > 0, y > 0, x != y else { return nil }
        let w = x > y ? clip.width * x / y : clip.width
        let h = y > x ? clip.height * y / x : clip.height
        return "\(w)×\(h)"
    }

    /// "8.2 MB per frame" — one frame's compressed payload.
    static func payload(_ bytes: Int64) -> String {
        String(format: "%.1f MB per frame", Double(bytes) / 1_000_000)
    }

    /// The exact size in MB set beside the rounded one: "1,268.5 MB".
    static func megabytes(_ bytes: Int64) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 1
        f.maximumFractionDigits = 1
        return (f.string(from: NSNumber(value: Double(bytes) / 1_000_000)) ?? "") + " MB"
    }

    /// A value shared by every clip, or how it differs: "a · b" for a few distinct values, "×n" counts when
    /// `counted`.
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

    /// A camera monitor's timecode on the clip's own base: `00:00:07:20`.
    static func timecode(frame: Int, fps: Double) -> String {
        let base = max(1, Int(fps.rounded()))
        let f = max(0, frame)
        let seconds = f / base
        return String(format: "%02d:%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60, f % base)
    }

    /// `.vf .tl`: what the format is, for the viewfinder's corner.
    static func formatLine(_ clip: Clip) -> String {
        switch clip.format {
        case .mlv: return "MLV" + (sampling(clip).map { " · " + $0.replacingOccurrences(of: " sampling", with: "") } ?? "")
        case .directLog: return "DLOG" + (clip.colourBadge.map { " · " + $0 } ?? "")
        case .blackmagic: return "BMD" + (clip.colourBadge.map { " · " + $0 } ?? "")
        case .mcraw: return "MCRAW" + (clip.lensMM.map { String(format: " · %.0f MM", $0) } ?? "")
        case .stockMovie: return "STOCK CAMERA · MOVIE"
        case .still: return "STOCK CAMERA · STILL"
        }
    }

    /// `.ititle .k`: the long name of the format and what shot it. A stock item names the camera app, the
    /// phone and the file type — never a log curve, because it was not recorded in one.
    static func kindLine(_ clip: Clip) -> String {
        var parts: [String]
        switch clip.format {
        case .mlv: parts = ["Magic Lantern RAW"]
        case .directLog: parts = ["DirectLog"] + [clip.colourBadge].compactMap { $0 }
        case .blackmagic: parts = ["Blackmagic Camera"] + [clip.colourBadge].compactMap { $0 }
        case .mcraw: parts = ["MotionCam RAW"]
        case .stockMovie: parts = ["Stock camera movie", clip.stockOwnerLabel ?? "Unknown app"]
        case .still: parts = ["Stock camera still", clip.stockOwnerLabel ?? "Unknown app"]
        }
        if let device = clip.deviceModel { parts.append(device) }
        // DirectLog's codec belongs here; a stock item's type and codec already head its readouts.
        if clip.format == .directLog || clip.format == .blackmagic, let codec = clip.codec { parts.append(codec) }
        return parts.joined(separator: " · ")
    }

    /// "4000×3000 · 12.0 MP": a still's picture size.
    static func megapixels(_ clip: Clip) -> String? {
        guard clip.width > 0, clip.height > 0 else { return nil }
        return String(format: "%.1f", Double(clip.width * clip.height) / 1_000_000)
    }
}

/// The offline notice: the catalogue still describes the clip, but nothing that needs the file can run.
private struct OfflineNotice: View {
    let volumes: [String]
    let bulk: InspectorBulk
    let offlineCount: Int

    var body: some View {
        let names = volumes.joined(separator: ", ")
        ApertureNotice(text:
            Text(!bulk.isBulk || offlineCount == bulk.clips.count
                 ? "\(names) \(volumes.count == 1 ? "is" : "are") not connected. "
                 : "\(offlineCount) of \(bulk.clips.count) are on \(names), not connected. ")
                .fontWeight(.medium).foregroundStyle(Theme.Text.primary)
            + Text(bulk.isBulk && offlineCount < bulk.clips.count
                   ? "Those stay in the catalogue and can be rated and tagged, but can't play, mount, export or move until the disk is back."
                   : "Still in the catalogue, so it can be rated and tagged, but it can't play, mount, export or move until the disk is back."),
            glyph: "externaldrive.badge.xmark")
    }
}

// MARK: - One clip

private struct ClipPanel: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let offline: [String]

    var body: some View {
        let loaded = model.previewClipId == clip.id ? model.livePreview : nil
        let movie = model.movieClip?.id == clip.id ? clip : nil
        VStack(alignment: .leading, spacing: 0) {
            if clip.kind == .still {
                // A photograph: the picture at the player's height, and nothing that implies a timeline.
                StillHero(clip: clip, model: model, offline: !offline.isEmpty)
            } else if let movie {
                // A DirectLog clip has its own player: nothing is decoded, so it shares no state with the raw one.
                MovieHero(clip: movie, model: model)
                    .padding(.bottom, 12)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
            } else if let live = loaded {
                LiveInstrument(clip: clip, model: model, live: live)
            } else {
                IdleInstrument(clip: clip, model: model, offline: !offline.isEmpty)
            }
            // The clip's tools sit on the instrument they act on — under the transport, above the name —
            // so rotate, the expanded player, a DNG of this frame and a proxy are never a scroll away.
            ToolStrip(clip: clip, model: model, bulk: InspectorBulk(count: 1, clips: [clip]),
                      offline: !offline.isEmpty, loaded: loaded != nil || movie != nil)
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 12)
            title
            if !offline.isEmpty {
                OfflineNotice(volumes: offline, bulk: InspectorBulk(count: 1, clips: [clip]), offlineCount: 1)
                    .padding(.horizontal, InspectorMetrics.side)
                    .padding(.bottom, 12)
            }
            Readouts(items: readouts)
                .padding(.horizontal, InspectorMetrics.side)
            // What a person does to the clip comes before what the header says about it.
            ReviewBlock(clip: clip, model: model, bulk: InspectorBulk(count: 1, clips: [clip]))
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 18)
                .inspectorSection(InspectorScroll.review)
            OrganiseBlock(clip: clip, model: model, bulk: InspectorBulk(count: 1, clips: [clip]),
                          offline: !offline.isEmpty)
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 16)
                .inspectorSection(InspectorScroll.organise)
            details
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 18)
                .inspectorSection(InspectorScroll.details)
        }
    }

    /// `.ititle`: the stem in SF Pro Display with the extension quieter; a long name (a DirectLog file)
    /// in SF Mono 14, wrapped, so the whole of it is legible.
    private var title: some View {
        let name = (clip.path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        let long = stem.count > 12
        return VStack(alignment: .leading, spacing: 7) {
            Group {
                if long {
                    // One line when the name fits at 14 or 12.5 pt (a MotionCam name at the narrow inspector),
                    // so the extension never breaks mid-word; a name too long for either (DirectLog) wraps.
                    let name = Text(stem) + Text(ext.isEmpty ? "" : "." + ext).foregroundStyle(Theme.Text.tertiary)
                    ViewThatFits(in: .horizontal) {
                        name.font(Theme.Typography.mono(14, weight: Theme.Typography.weightMedium))
                            .lineLimit(1).fixedSize()
                        name.font(Theme.Typography.mono(12.5, weight: Theme.Typography.weightMedium))
                            .lineLimit(1).fixedSize()
                        name.font(Theme.Typography.mono(14, weight: Theme.Typography.weightMedium))
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 5)
                } else {
                    (Text(stem) + Text(ext.isEmpty ? "" : "." + ext).foregroundStyle(Theme.Text.tertiary).fontWeight(.medium))
                        .font(Theme.Typography.display(24))
                        .tracking(Theme.Typography.tracking(-0.02, size: 24))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .foregroundStyle(Theme.Text.primary)
            .textSelection(.enabled)
            MonoLabel(text: InspectorFormat.kindLine(clip), size: 10, tracking: 0.1)
            if clip.isStock {
                // The origin, said once and plainly, so a stock file is never read as MotionCam footage.
                HStack(spacing: 7) {
                    StockTag()
                    Text("Stock camera · not a MotionCam recording")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(1)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, InspectorMetrics.side)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    /// `.readouts`: FPS · ISO · LENS (or SAMPLING, or TRANSFER) · DURATION.
    private var readouts: [Readouts.Item] {
        let fps = Readouts.Item(value: clip.fps.map { String(format: "%.2f", $0) } ?? "—", label: "FPS",
                                tone: clip.fps == nil ? .mute : .normal)
        let dur = Readouts.Item(value: InspectorFormat.duration(clip), label: "Duration")
        func item(_ v: String?, _ label: String) -> Readouts.Item {
            Readouts.Item(value: v ?? "—", label: label, tone: v == nil ? .mute : .normal)
        }
        switch clip.format {
        case .directLog, .blackmagic:
            // The badge is "space · transfer" in the short names, or one name when they agree.
            return [fps, item(clip.colourBadge?.components(separatedBy: " · ").last, "Transfer"),
                    item("\(clip.numFrames)", "Frames"), dur]
        case .mlv:
            return [fps, item(clip.iso.map(String.init), "ISO"),
                    item(InspectorFormat.sampling(clip)?.replacingOccurrences(of: " sampling", with: ""), "Sampling"), dur]
        case .mcraw:
            return [fps, item(clip.iso.map(String.init), "ISO"),
                    item(clip.lensMM.map { String(format: "%.0fmm", $0) }, "Lens"), dur]
        case .stockMovie:
            // An ordinary movie: its codec where DirectLog shows its transfer, and frames only when known.
            return [fps, item(clip.codec?.uppercased(), "Codec"),
                    item(clip.numFrames > 0 ? "\(clip.numFrames)" : nil, "Frames"), dur]
        case .still:
            // One picture: what it is and how big, never a rate, a frame count or a length.
            return [item(clip.codec?.uppercased(), "Type"), item(InspectorFormat.megapixels(clip), "MP"),
                    item(model.bytes(clip.fileSize), "Size")]
        }
    }

    /// `.data`: everything the clip header and the file say, compactly.
    @ViewBuilder private var details: some View {
        if clip.isStock { stockDetails } else { motionCamDetails }
    }

    /// A stock item's ledger: what MediaStore and the file say. No shutter, lens, aperture or sensor row (the
    /// catalogue has none of those for it), no frames for a still, and no "Captured with MotionCam" plate.
    private var stockDetails: some View {
        let still = clip.kind == .still
        return VStack(alignment: .leading, spacing: 0) {
            BlockHead(title: "Details")
            DataRow(key: "Shot", value: InspectorFormat.shot(clip))
            DataRow(key: "Source", value: still ? "Stock camera · still" : "Stock camera · movie")
            DataRow(key: "App", value: clip.stockOwnerLabel ?? "Unknown app",
                    aside: clip.sourceApp == nil ? "NOT REPORTED" : nil)
                .help(clip.sourceApp ?? "The phone did not say which app wrote this file")
            DataRow(key: "Resolution", value: model.res(clip))
            if still {
                DataRow(key: "Type", value: clip.codec?.uppercased() ?? "—")
            } else {
                DataRow(key: "Codec", value: clip.codec?.uppercased() ?? "—")
                DataRow(key: "Frame rate", value: clip.fps.map(InspectorFormat.fps) ?? "—")
                if clip.numFrames > 0, let fps = clip.fps {
                    DataRow(key: "Frames", value: "\(clip.numFrames) · \(InspectorFormat.timecode(frame: clip.numFrames, fps: fps))")
                }
                DataRow(key: "Audio", value: InspectorFormat.audio(clip))
            }
            DataRow(key: "Device", value: clip.deviceModel ?? "—")
            DataRow(key: "Size", value: model.bytes(clip.fileSize), aside: InspectorFormat.megabytes(clip.fileSize))
            DataRow(key: "Volume", value: model.displayVolume(clip.volume))
            DataRow(key: "Folder", value: ((clip.path as NSString).deletingLastPathComponent as NSString).lastPathComponent)
        }
    }

    private var motionCamDetails: some View {
        let mount = model.mount(for: clip)
        let fps = clip.fps ?? 24
        return VStack(alignment: .leading, spacing: 0) {
            // Headed like Review and Organise above it: the ledger is a block of its own now, not the tail
            // of the readouts.
            BlockHead(title: "Details")
            if clip.kind == .mcraw, let why = model.lookNotice {
                ApertureNotice(text: Text(why))
                    .padding(.bottom, 8)
            }
            DataRow(key: "Shot", value: InspectorFormat.shot(clip))
            if clip.kind == .mcraw, let look = model.activeUserLookName {
                DataRow(key: "Look", value: look, aside: "PLAYBACK ONLY")
                    .help("Previews play through this look. Posters, DNG stills, proxies and Resolve keep the standard look.")
            }
            DataRow(key: clip.kind == .movie ? "Resolution" : "Sensor", value: model.res(clip))
            if clip.kind == .mlv {
                if let d = InspectorFormat.desqueezed(clip) { DataRow(key: "Desqueeze", value: d) }
                if let zoom = InspectorFormat.resolveZoom(clip) {
                    DataRow(key: "Resolve", value: zoom.uppercased())
                        .help("Clip Inspector → Transform. The DNG's DefaultScale is ignored by Resolve.")
                }
            }
            if clip.kind == .movie, let badge = clip.colourBadge {
                DataRow(key: "Recorded as", value: badge.replacingOccurrences(of: " · ", with: " / "))
            }
            if clip.kind == .movie { DataRow(key: "Codec", value: clip.codec?.uppercased() ?? "—") }
            DataRow(key: "Frames", value: "\(clip.numFrames) · \(InspectorFormat.timecode(frame: clip.numFrames, fps: fps))")
            if clip.format == .blackmagic { DataRow(key: "ISO", value: clip.iso.map(String.init) ?? "—") }
            DataRow(key: "Shutter", value: InspectorFormat.shutter(clip, model: model))
            DataRow(key: "Lens", value: clip.lensMM.map(InspectorFormat.lens) ?? "—")
            DataRow(key: "Aperture", value: clip.aperture.map(InspectorFormat.aperture) ?? "—")
            DataRow(key: "Device", value: clip.deviceModel ?? "—")
            DataRow(key: "Audio", value: InspectorFormat.audio(clip))
            if clip.kind == .mlv, let payload = clip.frameBytes {
                DataRow(key: "Payload", value: InspectorFormat.payload(payload))
                    .help("Mean compressed size of one LJ92 frame, excluding headers and audio")
            }
            DataRow(key: "Size", value: model.bytes(clip.fileSize), aside: InspectorFormat.megabytes(clip.fileSize))
            DataRow(key: "Volume", value: model.displayVolume(clip.volume))
            DataRow(key: "Folder", value: ((clip.path as NSString).deletingLastPathComponent as NSString).lastPathComponent)
            if let note = model.decodeNotes[clip.id] {
                DataRow(key: "Decode", value: note.summary, tone: Theme.Status.warning)
                    .help(note.detail)
            }
            if let mount {
                HStack(spacing: 0) {
                    MonoLabel(text: "Mounted").frame(width: InspectorMetrics.ledgerKey, alignment: .leading)
                    LED(state: .ok).padding(.trailing, 6)
                    Text(mount.detail.uppercased())
                        .font(Theme.Typography.mono(11.5))
                        .foregroundStyle(Theme.Text.primary)
                    Text("  ·  ").font(Theme.Typography.mono(11.5)).foregroundStyle(Theme.Text.tertiary)
                    Button("SHOW IN FINDER") { model.revealMount(mount) }
                        .buttonStyle(.plain)
                        .font(Theme.Typography.mono(10.5))
                        .foregroundStyle(Theme.Text.secondary)
                        .help("Reveal the mounted DNG folder")
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .frame(height: 22)
            }
            if clip.format == .blackmagic {
                DataRow(key: "Captured with", value: "Blackmagic Camera")
            } else {
                Attribution().padding(.top, 2)
            }
        }
    }
}

// MARK: Viewfinder

/// `.vf`: the picture inside the viewfinder's brackets, cross and safe area, with the OSD in its corners.
struct Viewfinder<Picture: View>: View {
    let corners: (tl: String, tr: String, bl: String, br: String)
    var dimmed = false
    /// The safe area and centre cross: for a frame that stands still, not one that is playing.
    var guides = true
    @ViewBuilder var picture: Picture

    var body: some View {
        ZStack {
            Color.black
            picture
            if dimmed { Theme.Surface.artScrim }
            // `.safe`: a dashed safe area at 8% / 6%.
            if guides { GeometryReader { g in
                Rectangle()
                    .strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: g.size.width * 0.88, height: g.size.height * 0.84)
                    .position(x: g.size.width / 2, y: g.size.height / 2)
            } }
            CropMarks(length: 18, weight: 1.5).fill(Color.white.opacity(0.85)).padding(12)
            // `.cross`
            if guides { ZStack {
                Rectangle().fill(Color.white.opacity(0.6)).frame(width: 14, height: 1)
                Rectangle().fill(Color.white.opacity(0.6)).frame(width: 1, height: 14)
            } }
            corner(corners.tl).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 20).padding(.top, 18)
            corner(corners.tr).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, 20).padding(.top, 18)
            corner(corners.bl).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 20).padding(.bottom, 16)
            corner(corners.br).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 20).padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: InspectorMetrics.playerHeight)
        .clipped()
    }

    private func corner(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Theme.Typography.mono(10))
            .tracking(Theme.Typography.tracking(0.08, size: 10))
            .foregroundStyle(Color.white.opacity(0.88))
            .shadow(color: .black, radius: 1, y: 1)
            .lineLimit(1)
    }
}

/// The viewfinder's four corners for a clip at a frame.
@MainActor
private func viewfinderCorners(_ clip: Clip, frame: Int) -> (tl: String, tr: String, bl: String, br: String) {
    let fps = clip.fps ?? 24
    return (InspectorFormat.formatLine(clip),
            clip.fps.map { String(format: "%.2f FPS", $0) } ?? "— FPS",
            InspectorFormat.timecode(frame: frame, fps: fps),
            clip.iso.map { "ISO \($0)" } ?? "\(clip.numFrames) FR")
}

/// `.barrel .ruler`: an engraved frame scale — a tick every few frames, a major tick and a label each
/// second — generated from the clip's frame count and fps, with the orange playhead. Dragging it scrubs a
/// loaded clip; the seek fires on release, because a seek re-decodes from the start.
private struct LensBarrel: View {
    let frames: Int
    let fps: Double
    let position: Int
    /// nil when nothing is loaded: the ruler is a readout, not a control.
    var seek: ((Int) -> Void)? = nil
    @State private var drag: Int?

    var body: some View {
        let n = max(1, frames)
        let shown = drag ?? position
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    let base = max(1, Int(fps.rounded()))
                    // A tick every 4 frames, thinned until ticks stand at least 3 pt apart.
                    var step = 4
                    while CGFloat(step) / CGFloat(n) * size.width < 3 { step *= 2 }
                    // A labelled major tick every second, thinned until labels stand 26 pt apart.
                    var major = base
                    while CGFloat(major) / CGFloat(n) * size.width < 26 { major *= 2 }
                    var f = 0
                    while f <= n {
                        let x = CGFloat(f) / CGFloat(n) * size.width
                        let isMajor = f % major == 0
                        let h: CGFloat = isMajor ? 12 : 6
                        ctx.fill(Path(CGRect(x: x, y: size.height - 12 - h, width: 1, height: h)),
                                 with: .color(isMajor ? Theme.Control.tickMajor : Theme.Control.tick))
                        if isMajor {
                            let label = ctx.resolve(Text("\(f / base)s").font(Theme.Typography.mono(9))
                                .foregroundStyle(Theme.Text.tertiary))
                            // Centred under its tick, but kept inside the barrel at either end.
                            let half = label.measure(in: size).width / 2
                            ctx.draw(label, at: CGPoint(x: min(max(x, half), size.width - half), y: size.height),
                                     anchor: .bottom)
                        }
                        f += step
                    }
                }
                // `.ph`: the playhead, orange — one of the three things orange is for.
                let x = CGFloat(min(shown, n)) / CGFloat(n) * w
                ZStack(alignment: .top) {
                    Rectangle().fill(Theme.Signal.fill).frame(width: 2, height: g.size.height - 6)
                        .shadow(color: .black.opacity(0.4), radius: 0.5)
                    Path { p in
                        p.move(to: .zero); p.addLine(to: CGPoint(x: 10, y: 0)); p.addLine(to: CGPoint(x: 5, y: 6))
                        p.closeSubpath()
                    }
                    .fill(Theme.Signal.fill)
                    .frame(width: 10, height: 6)
                    .offset(y: -2)
                }
                .offset(x: x - 1, y: -4)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    guard seek != nil else { return }
                    drag = Int((min(max(d.location.x / w, 0), 1) * CGFloat(n - 1)).rounded())
                }
                .onEnded { _ in
                    if let target = drag { seek?(target) }
                    drag = nil
                })
        }
        .frame(height: 30)
        .padding(.horizontal, InspectorMetrics.side)
        .padding(.top, 8)
        .frame(height: InspectorMetrics.barrelHeight, alignment: .top)
        .background(LinearGradient(colors: [Theme.dynamic(light: "#ececee", dark: "#111214"), Theme.Surface.card],
                                   startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
        .help(seek == nil ? "Press play to load the clip and scrub" : "Drag to scrub; the frame loads on release")
    }
}

/// `.transport`: play (white disc), stop, the timecode readout, the LOG / 709 look, and sound.
private struct Transport: View {
    let playing: Bool
    let loaded: Bool
    let dim: Bool
    let frame: Int
    let clip: Clip
    @ObservedObject var model: LibraryModel
    /// The LOG | 709 switch. Off for a stock-camera movie: it was not recorded in a log curve, so there is
    /// no flat image and no CST to switch between.
    let showLook: Bool
    let playHelp: String
    let onPlay: () -> Void
    @AppStorage(LivePlayerController.mutedKey) private var muted = false

    var body: some View {
        let fps = clip.fps ?? 24
        HStack(spacing: 6) {
            Button(action: onPlay) {
                // `.play`: a white disc in the dark appearance; the graphite accent inverts in the light one.
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.Surface.page)
                    .offset(x: playing ? 0 : 1)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.Text.primary))
                    .opacity(dim ? 0.25 : 1)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(playHelp)
            stepButton("stop.fill", enabled: loaded, help: loaded ? "Close the player and go back to the still"
                                                                 : "Nothing is loaded until you press play") {
                model.stopPreview()
            }
            (Text(InspectorFormat.timecode(frame: frame, fps: fps))
             + Text(" / " + InspectorFormat.timecode(frame: clip.numFrames, fps: fps)).foregroundStyle(Theme.Text.tertiary))
                .font(Theme.Typography.mono(10.5))
                .foregroundStyle(Theme.Text.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.leading, 4)
            Spacer(minLength: 2)
            if showLook { lut.fixedSize() }
            stepButton(muted ? "speaker.slash" : "speaker.wave.2", enabled: true,
                       help: muted ? "Sound is off for previews. Click to hear the clip's audio"
                                   : "Previews play their sound. Click to mute") {
                muted.toggle()
            }
            .onChange(of: muted) { _, new in model.livePreview?.isMuted = new }
        }
        .padding(.horizontal, 18)
        .frame(height: InspectorMetrics.transportHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
    }

    /// `.lut`: LOG | 709 — the flat image as recorded, or the developed look a "Ready to post" proxy bakes.
    /// While a user look plays neither is lit; the look itself is named in the data and the toolbar (a third
    /// segment here was tried and cost the timecode its total at the default inspector width).
    private var lut: some View {
        HStack(spacing: 0) {
            ForEach([PreviewLook.log, .standard], id: \.self) { which in
                let on = model.previewLook == which
                let log = which == .log
                Button { if !on { model.previewLook = which } } label: {
                    Text(log ? "LOG" : "709")
                        .font(Theme.Typography.mono(10))
                        .tracking(Theme.Typography.tracking(0.08, size: 10))
                        .foregroundStyle(on ? Theme.Text.primary : Theme.Text.tertiary)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(on ? Theme.Surface.hover : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(log ? "LOG: the flat image, as recorded" : "REC709: the developed look a “Ready to post” proxy bakes")
            }
        }
        .padding(2)
        .fieldWell(radius: 6)
    }

    private func stepButton(_ glyph: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.Text.secondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.3)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }
}

/// The idle instrument: the poster in the viewfinder, the ruler at frame 1, the transport ready.
private struct IdleInstrument: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let offline: Bool

    var body: some View {
        VStack(spacing: 0) {
            Viewfinder(corners: viewfinderCorners(clip, frame: 0), dimmed: offline) {
                Poster(id: clip.id, version: model.posterVersion, fit: true, matte: .black)
            }
            .overlay(alignment: .top) {
                // The poster stays Standard; the tag says the chosen look is armed and arrives with Play.
                if !offline, clip.kind == .mcraw, let look = model.activeUserLookName {
                    Text("LOOK \(look.uppercased()) · PLAYBACK")
                        .font(Theme.Typography.mono(9.5))
                        .tracking(Theme.Typography.tracking(0.08, size: 9.5))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .smoke(solid: true, radius: 5)
                        .padding(.top, 40)
                        .padding(.horizontal, 60)
                        .help("Posters show the standard look; press Play to see this look")
                }
            }
            .overlay {
                if offline {
                    Image(systemName: "externaldrive.badge.xmark")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.Status.warning)
                        .offset(y: 26)
                }
            }
            .onTapGesture(count: 2) { if !offline { model.preview(clip) } }
            LensBarrel(frames: clip.numFrames, fps: clip.fps ?? 24, position: 0)
            Transport(playing: false, loaded: false, dim: offline || clip.kind == .mlv, frame: 0, clip: clip,
                      model: model, showLook: !clip.isStock,
                      playHelp: offline ? "\(clip.volume) is not connected"
                          : clip.kind == .mlv ? "MLV plays in Resolve — mount it as a DNG sequence first"
                          : "Play this clip here (⌘Y)") {
                model.preview(clip)
            }
        }
    }
}

/// A stock still in the inspector: the picture, letterboxed in the player's own fixed box so the panel keeps
/// its shape between a still and a clip, with the crop marks and two quiet corners. No ruler, no transport,
/// no timecode, no safe area or centre cross: those describe a moving picture, and this is one frame.
private struct StillHero: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let offline: Bool

    var body: some View {
        ZStack {
            Color.black
            Poster(id: clip.id, version: model.posterVersion, fit: true, matte: .black)
            if offline { Theme.Surface.artScrim }
            CropMarks(length: 18, weight: 1.5).fill(Color.white.opacity(0.85)).padding(12)
            corner(InspectorFormat.formatLine(clip))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 20).padding(.top, 18)
            corner(model.res(clip))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, 20).padding(.top, 18)
            corner(clip.stockOwnerLabel ?? "Unknown app")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 20).padding(.bottom, 16)
            corner(InspectorFormat.timeOfDay(clip) ?? "—")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 20).padding(.bottom, 16)
            if offline {
                Image(systemName: "externaldrive.badge.xmark")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.Status.warning)
                    .offset(y: 26)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: InspectorMetrics.playerHeight)
        .clipped()
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
        .help("\((clip.path as NSString).lastPathComponent) · stock camera still")
    }

    private func corner(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Theme.Typography.mono(10))
            .tracking(Theme.Typography.tracking(0.08, size: 10))
            .foregroundStyle(Color.white.opacity(0.88))
            .shadow(color: .black, radius: 1, y: 1)
            .lineLimit(1)
    }
}

/// The live instrument: the player in the viewfinder, the ruler following and scrubbing it.
private struct LiveInstrument: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    @ObservedObject var live: LivePlayerController

    var body: some View {
        VStack(spacing: 0) {
            // A fixed viewport, never an aspect-driven one: every ratio letterboxes inside the same box (the
            // layer uses .resizeAspect), so an open-gate source cannot push the panel past the window.
            Viewfinder(corners: viewfinderCorners(clip, frame: live.currentFrame)) {
                ZStack {
                    LivePreviewLayerView(displayLayer: live.displayLayer)
                        .allowsHitTesting(false)
                    if let scrub = live.scrubPreview {
                        Image(nsImage: scrub)
                            .resizable()
                            .scaledToFit()
                            .allowsHitTesting(false)
                    }
                    if let err = live.error {
                        DecoderFailureCard(message: err)
                            .padding(Theme.Space.m)
                            .allowsHitTesting(false)
                    }
                }
            }
            LensBarrel(frames: clip.numFrames, fps: clip.fps ?? 24, position: live.currentFrame) { frame in
                live.seek(to: frame)
            }
            Transport(playing: live.isPlaying, loaded: true, dim: false, frame: live.currentFrame, clip: clip,
                      model: model, showLook: !clip.isStock,
                      playHelp: live.isPlaying ? "Pause on this frame (⌘Y)" : "Play from this frame (⌘Y)") {
                model.preview(clip)
            }
        }
    }
}

// MARK: - Tools, review, organise

/// The clip tools that are not the transport: rotate the poster, capture a DNG, open the full-size window,
/// make a proxy. In bulk: play the focused clip, rotate every poster, make proxies.
private struct ToolStrip: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let bulk: InspectorBulk
    let offline: Bool
    let loaded: Bool

    /// Why the raw-only tools are not available for this clip, in its own terms.
    private var noRawReason: String? {
        switch clip.format {
        case .mcraw, .mlv: return nil
        case .directLog: return "DirectLog has no raw frame to export — the development is baked in"
        case .blackmagic: return "A Blackmagic Camera clip has no raw frames — it is an ordinary movie"
        case .stockMovie: return "A stock camera movie has no raw frames — it is an ordinary movie"
        case .still: return "A stock camera still is one photograph — there are no raw frames"
        }
    }

    var body: some View {
        if !bulk.isBulk, clip.kind == .still {
            // A still keeps what applies to a picture: turning its poster and opening it large. No DNG
            // still or proxy, because each of those is about frames it does not have.
            HStack(spacing: 6) {
                ApertureButton(title: "Left", glyph: "arrow.counterclockwise", help: "Rotate poster left (⌘[)") {
                    model.rotateSelection(turns: -1)
                }
                ApertureButton(title: "Right", glyph: "arrow.clockwise", help: "Rotate poster right (⌘])") {
                    model.rotateSelection(turns: 1)
                }
                expand
            }
        } else {
            tools
        }
    }

    private var tools: some View {
        let movie = !clip.hasRawFrames
        let leftHelp = bulk.isBulk ? "Rotate the \(bulk.count) posters a quarter turn left (⌘[)" : "Rotate poster left (⌘[)"
        let rightHelp = bulk.isBulk ? "Rotate the \(bulk.count) posters a quarter turn right (⌘])" : "Rotate poster right (⌘])"
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                ApertureButton(title: "Left", glyph: "arrow.counterclockwise",
                               help: leftHelp) {
                    model.rotateSelection(turns: -1)
                }
                ApertureButton(title: "Right", glyph: "arrow.clockwise",
                               help: rightHelp) {
                    model.rotateSelection(turns: 1)
                }
                if bulk.isBulk {
                    proxy
                } else {
                    expand
                }
            }
            HStack(spacing: 6) {
                if bulk.isBulk {
                    // ⌘Y plays the focused clip — the one last clicked — so the button says that. Its own row:
                    // it is the one tool here that does not act on the whole selection, and at the narrow
                    // inspector it would otherwise lose its name beside the rotate buttons.
                    ApertureButton(title: loaded ? "Playing" : "Play focused", glyph: "play.fill", keys: "⌘Y",
                                   dim: offline || loaded, help: "Play the focused clip here, in the inspector") {
                        model.preview(clip)
                    }
                } else {
                    // Raw-only actions on a DirectLog clip: no sensor frame survives capture, so a DNG export and a
                    // "matches the raw" proxy have nothing to work from, and the expanded player is the raw player's.
                    ApertureButton(title: "DNG still", glyph: "camera", dim: offline || movie,
                                   help: noRawReason ?? "Capture this frame as a full-frame DNG") { model.exportDNG(clip) }
                    proxy
                }
            }
        }
    }

    /// The expanded viewer, the same button in the same place for every kind of clip.
    private var expand: some View {
        ApertureButton(glyph: "arrow.up.left.and.arrow.down.right", dim: offline,
                       help: "Open large to review and cull: ‹ › step through the clips, P / X flag, zoom to 100%") {
            model.openPlayerWindow(clip)
        }
    }

    private var proxy: some View {
        let movie = !clip.hasRawFrames
        let readyHelp = clip.isStock ? "A stock camera file is already edit-ready — there is no proxy to bake"
                       : clip.format == .blackmagic ? "A Blackmagic Camera file is already edit-ready — there is no proxy to bake"
                                     : "A DirectLog file is already edit-ready — there is no proxy to bake"
        return ApertureButton(title: "Proxy", glyph: "film.stack", dim: !bulk.isBulk && movie,
                              help: bulk.isBulk ? "Build proxies for these \(bulk.count) clips (⇧⌘P)"
                                  : movie ? readyHelp
                                  : "Make a proxy — ready to post, or matching the raw (⇧⌘P)") {
            model.showProxy = true
        }
    }
}

/// `.blk#review`: stars, labels, Pick and Reject, tags and the note. In bulk it applies to the selection
/// and says where the selection disagrees. The expanded viewer's Review tab shows the same block.
struct ReviewBlock: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let bulk: InspectorBulk
    /// False under the expanded viewer's Review tab, which carries the summary itself.
    var headed = true
    @State private var showNewTag = false
    @State private var newTagText = ""

    /// The six labels, in order, as the catalogue names them.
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
            if headed {
                BlockHead(title: bulk.isBulk ? "Review · applies to \(bulk.count)" : "Review",
                          note: summary(rating: rating, label: label, flag: flag))
            }

            HStack(spacing: 0) {
                stars(rating)
                Spacer(minLength: Theme.Space.s)
                labels(label)
            }
            .frame(height: InspectorMetrics.reviewRow)

            // Culling flags, separate from stars: a pick is "keep this", a reject is "drop it".
            HStack(spacing: InspectorMetrics.rowGap) {
                ApertureButton(title: bulk.isBulk ? "Pick \(bulk.count)" : "Pick", glyph: flag == 1 ? "flag.fill" : "flag",
                               keys: "P", on: flag == 1, tint: flag == 1 ? Theme.Status.ok : nil,
                               help: flag == 1 ? "Picked — click to clear" : "Pick — keep this clip (P)") {
                    model.setFlag(flag == 1 ? 0 : 1)
                }
                ApertureButton(title: bulk.isBulk ? "Reject \(bulk.count)" : "Reject",
                               glyph: flag == -1 ? "xmark.circle.fill" : "xmark.circle",
                               keys: "X", on: flag == -1, tint: flag == -1 ? Theme.Status.error : nil,
                               help: flag == -1 ? "Rejected — click to clear" : "Reject — mark for dropping (X)") {
                    model.setFlag(flag == -1 ? 0 : -1)
                }
            }
            .padding(.top, 12)

            let tags = currentTags
            if !tags.isEmpty {
                FlowLayout {
                    ForEach(tags, id: \.self) { tag in tagChip(tag) }
                }
                .padding(.top, InspectorMetrics.rowTop)
            }

            HStack(spacing: InspectorMetrics.rowGap) {
                OutlineButton(title: bulk.isBulk ? "Add tag to \(bulk.count)…" : "Add tag…", glyph: "tag",
                              help: bulk.isBulk ? "Tag all \(bulk.count) clips" : "Tag this clip") {
                    let vocabulary = model.tagCounts.prefix(24).map { entry in
                        (label: "\(entry.tag)  (\(entry.count))", pick: { model.addTag(entry.tag) })
                    }
                    PopupMenu.show(Array(vocabulary), then: [(label: "New Tag…", pick: { showNewTag = true })])
                }
                if !bulk.isBulk { notes }
            }
            .padding(.top, 8)
        }
        .alert("New tag", isPresented: $showNewTag) {
            TextField("tag", text: $newTagText)
            Button("Cancel", role: .cancel) { newTagText = "" }
            Button("Add") { model.addTag(newTagText); newTagText = "" }
        } message: {
            Text("Applied to the whole selection. Tags are lowercase and comma-free.")
        }
    }

    /// The block's summary line, for a header drawn elsewhere.
    var headline: String {
        summary(rating: shared(\.rating) ?? 0, label: shared(\.label) ?? nil, flag: shared(\.flag) ?? 0)
    }

    /// `UNRATED · NO LABEL`, `3★ · PICKED · RED`; in bulk, `ALL UNRATED · MIXED FLAGS · NO LABELS`.
    private func summary(rating: Int, label: String?, flag: Int) -> String {
        let all = bulk.isBulk ? "All " : ""
        let ratingsDiffer = shared(\.rating) == nil
        let flagsDiffer = shared(\.flag) == nil
        let labelsDiffer = shared(\.label) == nil
        var parts: [String] = []
        parts.append(ratingsDiffer ? "Mixed ratings" : rating > 0 ? "\(all)\(rating)★" : "\(all)unrated")
        if flagsDiffer { parts.append("Mixed flags") } else if flag != 0 { parts.append("\(all)\(flag == 1 ? "picked" : "rejected")") }
        parts.append(labelsDiffer ? "Mixed labels" : label.map { $0 } ?? (bulk.isBulk ? "No labels" : "No label"))
        return parts.joined(separator: " · ")
    }

    /// `.stars`: five stars, the set ones white. Clicking the set rating again clears it.
    private func stars(_ rating: Int) -> some View {
        HStack(spacing: InspectorMetrics.starGap) {
            ForEach(1 ... 5, id: \.self) { star in
                Button {
                    model.setRating(rating == star ? 0 : star)
                } label: {
                    Image(systemName: "star.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(star <= rating ? Theme.Text.primary : Theme.Control.starOff)
                        .frame(width: InspectorMetrics.star, height: InspectorMetrics.star)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(rating == star ? "Clear the rating" : "\(star) star\(star == 1 ? "" : "s") (\(star))")
            }
        }
    }

    /// `.labels`: six 12 pt squares at 35% at rest; the set one full, with a ring.
    private func labels(_ current: String?) -> some View {
        HStack(spacing: InspectorMetrics.labelGap) {
            ForEach(Self.labels, id: \.name) { entry in
                let on = current == entry.name
                Button {
                    model.setLabel(on ? nil : entry.name)
                } label: {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(entry.colour.opacity(on ? 1 : 0.35))
                        .frame(width: InspectorMetrics.label, height: InspectorMetrics.label)
                        .padding(on ? 3 : 0)
                        .overlay {
                            if on {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(entry.colour, lineWidth: 1)
                            }
                        }
                        .padding(on ? -3 : 0)
                        .contentShape(Rectangle())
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

    /// `.tok`: a tag on the clip, in mono; × removes it.
    private func tagChip(_ tag: String) -> some View {
        Button { model.removeTag(tag) } label: {
            HStack(spacing: 5) {
                Text(tag.uppercased())
                    .font(Theme.Typography.mono(10))
                    .tracking(Theme.Typography.tracking(0.06, size: 10))
                    .foregroundStyle(Theme.Text.primary)
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.Surface.field))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color(nsColor: Theme.color("#34363b")), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(bulk.isBulk ? "Remove \(tag) from the \(bulk.count) clips" : "Remove \(tag)")
    }

    /// "Add a note…": the note itself, saved as it is typed.
    private var notes: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.Text.tertiary)
            TextField("", text: Binding(get: { clip.notes ?? "" }, set: { model.setNotes($0) }),
                      prompt: Text("Add a note…").foregroundStyle(Theme.Text.tertiary))
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.Text.primary)
        }
        .font(Theme.Typography.system(12))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 28)
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
    }
}

/// `ORGANISE`: Move and Copy, with their shortcuts.
private struct OrganiseBlock: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let bulk: InspectorBulk
    let offline: Bool

    var body: some View {
        let busy = model.moveProgress != nil
        VStack(alignment: .leading, spacing: 0) {
            BlockHead(title: "Organise", note: clip.kind == .mlv || bulk.clips.contains { $0.kind == .mlv }
                      ? "MLV filed under a dated folder" : nil)
            HStack(spacing: 8) {
                ApertureButton(title: bulk.isBulk ? "Move \(bulk.count) to…" : "Move to…", glyph: "arrow.right.to.line",
                               keys: "⇧⌘M", dim: offline || busy,
                               help: busy ? "A move is already running" : "Move to another folder or volume (⇧⌘M)") {
                    guard !busy else { return }
                    model.chooseMoveDestination(for: model.actionIds(for: clip))
                }
                ApertureButton(title: bulk.isBulk ? "Copy \(bulk.count) to…" : "Copy to…", glyph: "plus.square.on.square",
                               keys: "⇧⌘D", dim: offline || busy,
                               help: busy ? "A file operation is already running" : "Copy to another folder or volume (⇧⌘D)") {
                    guard !busy else { return }
                    model.chooseCopyDestination(for: model.actionIds(for: clip))
                }
            }
            if bulk.isBulk {
                MonoLabel(text: "Or drag the selection onto a volume or folder", size: 9.5, tracking: 0.08)
                    .padding(.top, 8)
            }
        }
    }
}

// MARK: - Bulk

/// `04-bulk`: the viewfinder becomes a small contact sheet of the selection, the readouts become CLIPS ·
/// FRAMES · DURATION · FPS (MIXED in sodium when it is), a format table says how each format travels, and
/// everything below applies to the selection.
private struct BulkPanel: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let bulk: InspectorBulk
    let offline: [String]

    var body: some View {
        let clips = bulk.clips
        let frames = clips.reduce(0) { $0 + $1.videoFrames }
        let secs = clips.reduce(0.0) { $0 + ($1.durationS ?? 0) }
        let fpsSet = Array(Set(clips.compactMap(\.fps).map { String(format: "%.2f", $0) })).sorted()
        let kinds = ClipFormat.order.filter { f in clips.contains { $0.format == f } }
        VStack(alignment: .leading, spacing: 0) {
            SelectionSheet(clips: clips, model: model, formats: kinds.count, count: bulk.count)
            // The selection's tools under its contact sheet, as one clip's sit under its viewfinder.
            ToolStrip(clip: clip, model: model, bulk: bulk, offline: !offline.isEmpty,
                      loaded: model.previewClipId == clip.id || model.movieClip?.id == clip.id)
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 12)
            // `.ititle`: "7 clips of 9 shown".
            VStack(alignment: .leading, spacing: 7) {
                (Text("\(bulk.count) clips ")
                 + Text("of \(model.clips.count.formatted()) shown").foregroundStyle(Theme.Text.tertiary).fontWeight(.medium))
                    .font(Theme.Typography.display(24))
                    .tracking(Theme.Typography.tracking(-0.02, size: 24))
                    .foregroundStyle(Theme.Text.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                MonoLabel(text: kinds.map { k in "\(clips.filter { $0.format == k }.count) \(ClipFormat.plural(k))" }
                    .joined(separator: " · ") + (bulk.count > clips.count ? " · \(bulk.count - clips.count) hidden by the view" : ""),
                          size: 10, tracking: 0.1)
            }
            .padding(.horizontal, InspectorMetrics.side)
            .padding(.top, 16)
            .padding(.bottom, 14)

            if !offline.isEmpty {
                OfflineNotice(volumes: offline, bulk: bulk, offlineCount: clips.filter { model.isOffline($0) }.count)
                    .padding(.horizontal, InspectorMetrics.side)
                    .padding(.bottom, 12)
            }

            Readouts(items: [
                .init(value: "\(bulk.count)", label: "Clips"),
                .init(value: frames.formatted(), label: "Frames"),
                .init(value: String(format: "%.1f s", secs), label: "Duration"),
                .init(value: fpsSet.count > 1 ? "MIXED" : (fpsSet.first ?? "—"), label: "FPS",
                      tone: fpsSet.count > 1 ? .warn : (fpsSet.isEmpty ? .mute : .normal)),
            ])
            .padding(.horizontal, InspectorMetrics.side)

            MonoLabel(text: "Actions here apply to all \(bulk.count) clips", size: 9.5,
                      tracking: 0.08, ink: Theme.Status.warning)
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 10)

            ReviewBlock(clip: clip, model: model, bulk: bulk)
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 18)
                .inspectorSection(InspectorScroll.review)

            OrganiseBlock(clip: clip, model: model, bulk: bulk, offline: !offline.isEmpty)
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 16)
                .inspectorSection(InspectorScroll.organise)

            formatTable(kinds)
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 18)
                .inspectorSection(InspectorScroll.details)

            shared
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 12)
        }
    }

    /// `.ftab`: BY FORMAT — clips, frames, fps, resolution and how each format travels.
    private func formatTable(_ kinds: [MediaFormat]) -> some View {
        let clips = bulk.clips
        let routing = ClipFormat.sendSummary(clips)
        let widths: [CGFloat] = [46, 32, 50, 44, 72]
        return VStack(alignment: .leading, spacing: 0) {
            BlockHead(title: "By format", note: routing)
            HStack(spacing: 8) {
                ForEach(Array(["Format", "Clips", "Frames", "FPS", "Res"].enumerated()), id: \.offset) { i, h in
                    MonoLabel(text: h, size: 9, tracking: 0.1)
                        .frame(width: widths[i], alignment: i == 0 ? .leading : .trailing)
                }
                MonoLabel(text: "Sends as", size: 9, tracking: 0.1).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: 22)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
            ForEach(kinds, id: \.self) { kind in
                let group = clips.filter { $0.format == kind }
                let fps = Set(group.compactMap(\.fps).map { String(format: "%.2f", $0) })
                let sample = group.first
                let res = Set(group.map { model.res($0) })
                HStack(spacing: 8) {
                    Text(ClipFormat.short(kind))
                        .font(Theme.Typography.mono(10)).tracking(0.8)
                        .frame(width: widths[0], alignment: .leading)
                    Text("\(group.count)").frame(width: widths[1], alignment: .trailing)
                    // A still has no frames to count; a dash, not a fake "1".
                    Text(kind == .still ? "—" : group.reduce(0) { $0 + $1.videoFrames }.formatted())
                        .foregroundStyle(kind == .still ? Theme.Text.tertiary : Theme.Text.primary)
                        .frame(width: widths[2], alignment: .trailing)
                    Text(fps.count > 1 ? "MIXED" : (fps.first ?? "—"))
                        .foregroundStyle(fps.count > 1 ? Theme.Status.warning : Theme.Text.primary)
                        .frame(width: widths[3], alignment: .trailing)
                    Text(res.count > 1 ? "MIXED" : (res.first ?? "—"))
                        .minimumScaleFactor(0.8)
                        .frame(width: widths[4], alignment: .trailing)
                    Text(sample.map { ClipFormat.sendLabel($0.format) } ?? "—")
                        .font(Theme.Typography.mono(9.5)).tracking(0.8)
                        .foregroundStyle(Theme.Text.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(Theme.Typography.mono(11.5))
                .foregroundStyle(Theme.Text.primary)
                .lineLimit(1)
                .frame(height: 25)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
            }
            DataRow(key: "Size", value: model.bytes(clips.reduce(0) { $0 + $1.fileSize }),
                    aside: bulk.count > clips.count ? "OF \(clips.count) IN VIEW" : nil)
                .padding(.top, 6)
        }
    }

    /// The capture facts the selection shares, or how they differ.
    private var shared: some View {
        let clips = bulk.clips
        return VStack(alignment: .leading, spacing: 0) {
            DataRow(key: "Shot", value: InspectorFormat.shotRange(clips))
            DataRow(key: "Sensor", value: InspectorFormat.distinct(clips.map(model.res)))
            DataRow(key: "Frame rate", value: InspectorFormat.distinct(clips.compactMap(\.fps).map(InspectorFormat.fps)),
                    tone: Set(clips.compactMap(\.fps)).count > 1 ? Theme.Status.warning : nil)
            DataRow(key: "ISO", value: InspectorFormat.range(clips.compactMap(\.iso)))
            DataRow(key: "Shutter", value: InspectorFormat.distinct(clips.map { InspectorFormat.shutter($0, model: model) }))
            DataRow(key: "Lens", value: InspectorFormat.distinct(clips.compactMap(\.lensMM).map(InspectorFormat.lens), counted: true))
            DataRow(key: "Device", value: InspectorFormat.distinct(clips.map { $0.deviceModel ?? "—" }))
        }
    }
}

/// `.stackvf`: the selection as its own small contact sheet — true aspect, scaled to fit the viewfinder —
/// inside the same crop marks.
private struct SelectionSheet: View {
    let clips: [Clip]
    @ObservedObject var model: LibraryModel
    let formats: Int
    let count: Int
    @ObservedObject private var aspects = PosterAspects.shared

    var body: some View {
        let shown = Array(clips.prefix(24))
        let ratios = shown.map { Double(aspects.aspect(for: $0)) }
        GeometryReader { g in
            let maxW = Double(g.size.width - 24), maxH = 200.0
            let layout: (rows: [JustifiedRows.Row], width: Double) = {
                var w = maxW
                var rows = JustifiedRows.layout(aspects: ratios, width: w, target: 80, gap: 3, fillLast: 0.5)
                let h = JustifiedRows.height(of: rows)
                if h > maxH {
                    w *= maxH / h
                    rows = JustifiedRows.layout(aspects: ratios, width: w, target: 80 * maxH / h, gap: 3, fillLast: 0.5)
                }
                return (rows, w)
            }()
            ZStack {
                Color.black
                VStack(spacing: 3) {
                    ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 3) {
                            ForEach(Array(row.items), id: \.self) { i in
                                Poster(id: shown[i].id, version: model.posterVersion, matte: .black)
                                    .frame(width: CGFloat(ratios[i] * row.height), height: CGFloat(row.height))
                                    .clipShape(RoundedRectangle(cornerRadius: 1))
                                    .overlay(RoundedRectangle(cornerRadius: 1).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                            }
                        }
                    }
                }
                CropMarks(length: 18, weight: 1.5).fill(Color.white.opacity(0.85)).padding(12)
                corner("\(count) selected" + (clips.count > shown.count ? " · \(shown.count) shown" : ""))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 20).padding(.top, 18)
                corner("\(formats) format\(formats == 1 ? "" : "s")")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.trailing, 20).padding(.top, 18)
            }
        }
        .frame(height: InspectorMetrics.playerHeight)
        .clipped()
    }

    private func corner(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Theme.Typography.mono(10))
            .tracking(Theme.Typography.tracking(0.08, size: 10))
            .foregroundStyle(Color.white.opacity(0.88))
            .shadow(color: .black, radius: 1, y: 1)
    }
}

// MARK: - Actions

/// The confirmation a DNG still leaves — in the inspector's pinned dock, in view however far the panel is
/// scrolled, and in the expanded player: what was written, where it went, and a way to reveal it.
struct DNGNoticeBar: View {
    let notice: DNGNotice
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(notice.isError ? Theme.Status.warning : Theme.Status.ok)
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.message)
                    .font(Theme.Typography.system(11.5, weight: Theme.Typography.weightMedium))
                    .foregroundStyle(Theme.Text.primary)
                Text(notice.detail)
                    .font(Theme.Typography.mono(9))
                    .foregroundStyle(Theme.Text.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if let url = notice.url {
                Button("Reveal") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .buttonStyle(.plain)
                .font(Theme.Typography.mono(9))
                .foregroundStyle(Theme.Text.secondary)
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.Surface.field))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(notice.isError ? Theme.Status.warningEdge : Theme.Surface.hairline, lineWidth: 1))
    }
}

/// `.actions`: pinned at the foot of the panel. Send to Resolve — the orange one, labelled with how it will
/// send — then Mount (or Unmount) and Reveal.
private struct ActionsDock: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let bulk: InspectorBulk
    let offline: Bool
    let onSend: ([Clip]) -> Void

    var body: some View {
        let all = bulk.isBulk ? bulk.clips : [clip]
        // Every format has a route now: raw as DNG sequences, DirectLog and stock video as movies, stock
        // photos as stills. The button names the routes it will take.
        let clips = all.filter(ClipFormat.sendable)
        let busy = model.resolveSending || model.mountingCount > 0 || model.unmountingCount > 0
        let counts = ClipFormat.sendCounts(clips)
        let routing = ClipFormat.sendRouting(clips, bulk: bulk.isBulk)
        let title = model.resolveSending ? "Sending to Resolve…"
            : clips.count > 1 ? "Send \(clips.count) to Resolve…" : "Send to Resolve…"
        let help: String = {
            if offline { return "The disk is not connected" }
            var parts: [String] = []
            if counts.dng > 0 { parts.append("DNG sequences are mounted and sized") }
            if counts.movie > 0 { parts.append("movies are imported as they are") }
            if counts.still > 0 { parts.append("stills are imported as stills, not DNG sequences") }
            return "Open \(clips.count == 1 ? "this in" : "these in") Resolve: " + parts.joined(separator: ", ")
        }()
        // The clip tools live under the preview now (ClipPanel, BulkPanel); the dock is only the hand-off.
        VStack(spacing: 8) {
            if let dng = model.dngNotice, dng.clipID == clip.id {
                DNGNoticeBar(notice: dng) { model.dngNotice = nil }
            }
            SendButton(title: title, routing: routing,
                       enabled: !(offline || busy || clips.isEmpty),
                       help: help) {
                onSend(clips)
            }
            HStack(spacing: 8) {
                if all.contains(where: \.hasRawFrames) {
                    mountButton(offline: offline)
                }
                ApertureButton(title: bulk.isBulk ? "Reveal \(bulk.count)" : "Reveal", glyph: "folder", dim: offline,
                               help: bulk.isBulk ? "Reveal the \(bulk.count) clips in Finder" : "Reveal in Finder") {
                    if bulk.isBulk { for c in model.selectedClips { model.reveal(c) } } else { model.reveal(clip) }
                }
                .frame(width: all.contains(where: \.hasRawFrames) ? 112 : nil)
            }
        }
        .padding(.horizontal, InspectorMetrics.side)
        .padding(.top, 16)
        .padding(.bottom, 18)
        .background(Theme.Surface.card)
        .overlay(alignment: .top) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
    }

    private func mountButton(offline: Bool) -> some View {
        let clips = bulk.isBulk ? bulk.clips : [clip]
        let raw = clips.filter(\.hasRawFrames)
        let n = raw.count
        let mounted = raw.allSatisfy { model.mount(for: $0) != nil }
        let busy = model.mountingCount > 0 || model.unmountingCount > 0
        let isMLV = raw.allSatisfy { $0.kind == .mlv }
        let title: String
        if model.unmountingCount > 0 { title = "Unmounting…" }
        else if busy { title = "Mounting…" }
        else if mounted {
            title = bulk.isBulk ? "Unmount \(n) DNG" : (isMLV ? "Unmount MLV mount" : "Unmount DNG sequence")
        } else {
            title = bulk.isBulk ? "Mount \(n) as DNG…" : (isMLV ? "Mount as DNG…" : "Mount DNG sequence")
        }
        return ApertureButton(title: title, glyph: mounted ? "eject" : "square.stack.3d.up", on: mounted,
                              dim: offline || busy,
                              help: mounted
                                  ? (isMLV ? "Unmount the MLV folder serving this clip" : "Unmount the DNG sequence")
                                  : (isMLV ? "Serve this MLV clip to Resolve as a DNG sequence"
                                     : bulk.isBulk ? "Mount the \(n) selected clips as DNG sequences"
                                                   : "Mount this clip as a virtual DNG sequence")) {
            guard !busy, !offline else { return }
            if mounted { model.unmountSelection() } else { model.mountSelection() }
        }
    }
}

// MARK: - Send to Resolve

/// A pending Send: the clips the button spoke for when it was pressed.
struct ResolveSendRequest: Identifiable {
    let id = UUID()
    let clips: [Clip]
}

/// `05-send`: the native sheet the Send button opens. It offers the same two choices the confirmation
/// dialog did — the project open in Resolve, or a new one — with the same copy, and sends through the same
/// `sendToResolve`. What it adds is only what it can read: the names the send will use, what goes as a DNG
/// sequence, what as a movie and what as a still, and whether the frame rates differ. The radios and focus use the graphite
/// accent (white dot, white ring); the only orange is Send.
struct ResolveSendSheet: View {
    let clips: [Clip]
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var newProject = false

    var body: some View {
        let dng = clips.filter { ClipFormat.sendRoute($0) == .dng }
        let movies = clips.filter { ClipFormat.sendRoute($0) == .movie }
        let stills = clips.filter { ClipFormat.sendRoute($0) == .still }
        let noun = ClipFormat.sendNoun(clips, count: clips.count)
        let routes = [dng.isEmpty ? nil : "\(dng.count) as DNG sequence\(dng.count == 1 ? "" : "s")",
                      movies.isEmpty ? nil : "\(movies.count) as movie\(movies.count == 1 ? "" : "s")",
                      stills.isEmpty ? nil : "\(stills.count) as still\(stills.count == 1 ? "" : "s")"]
            .compactMap { $0 }
        // Stills add no frames and no running time: a photo is not a frame of video.
        let frames = clips.reduce(0) { $0 + $1.videoFrames }
        let secs = clips.reduce(0.0) { $0 + ($1.durationS ?? 0) }
        let names = LibraryModel.resolveNames(newProject: newProject, at: Date())
        let fps = InspectorFormat.distinct(clips.compactMap(\.fps).map { String(format: "%.2f", $0) }, counted: true)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                SheetGlyph(symbol: "arrow.up.forward.app")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Send \(clips.count) \(noun) to DaVinci Resolve")
                        .font(Theme.Typography.display(15))
                        .foregroundStyle(Theme.Text.primary)
                    MonoLabel(text: (routes + ["\(frames.formatted()) fr", String(format: "%.1f s", secs)])
                                .joined(separator: " · "),
                              size: 10.5, tracking: 0.06)
                }
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    section("Destination") {
                        HStack(spacing: 8) {
                            option("Open project", "Adds a timeline to the project open in Resolve now.", on: !newProject) {
                                newProject = false
                            }
                            option("New project", "Creates a project, then adds the timeline to it.", on: newProject) {
                                newProject = true
                            }
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            nameRow("Project", newProject ? names.project : "The project open in Resolve")
                            nameRow("Timeline", names.timeline)
                            nameRow("Bin", names.bin)
                        }
                        .padding(.top, 10)
                    }

                    section("What will be sent", note: "\(clips.count) \(noun)") {
                        VStack(spacing: 0) {
                            if !dng.isEmpty {
                                group("As DNG sequences", dng.count, "Mounted, then imported. Resolve reads the frames from the mount.")
                                ForEach(dng, id: \.id) { row($0) }
                            }
                            if !movies.isEmpty {
                                group("As movies", movies.count, "The original files, imported as they are.")
                                ForEach(movies, id: \.id) { row($0) }
                            }
                            if !stills.isEmpty {
                                group("As stills", stills.count, "Imported as stills, one second each on the timeline.")
                                ForEach(stills, id: \.id) { row($0) }
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: Theme.color("#141517"))))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.Surface.hairline, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        // The dialog's own words, kept.
                        Text("\(clips.count) \(noun) will be sent: RAW and MLV as DNG sequences, DirectLog and "
                             + "stock video as the movie, and stock photos as stills — not DNG sequences — held for "
                             + "one second at the timeline rate. Resolve must be open.")
                            .font(Theme.Typography.system(12))
                            .foregroundStyle(Theme.Text.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }

                    let reviewed = clips.filter { ResolveSend.Review($0) != nil }
                    if !reviewed.isEmpty {
                        section("Review details", note: "\(reviewed.count) of \(clips.count)") {
                            Text("Picks arrive as green flags and rejects as red, labels as clip colours"
                                 + (reviewed.contains { $0.label?.lowercased() == "red" } ? " (red as pink, its nearest)" : "")
                                 + ", tags and ratings as keywords, and notes as comments. Anything already set on "
                                 + "a clip in Resolve is kept.")
                                .font(Theme.Typography.system(12))
                                .foregroundStyle(Theme.Text.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if Set(clips.compactMap(\.fps)).count > 1 {
                        ApertureNotice(text: Text("Frame rates differ across the selection: ").fontWeight(.medium)
                            .foregroundStyle(Theme.Text.primary)
                            + Text(fps + ". Check the timeline rate in Resolve after sending."))
                            .padding(.top, 16)
                    }
                }
            }
            .scrollIndicators(.never)

            HStack(spacing: 10) {
                MonoLabel(text: "⏎ Send · Esc Cancel", size: 10, tracking: 0.06)
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                    .keyboardShortcut(.cancelAction)
                Button("Send \(clips.count) \(noun.prefix(1).uppercased() + noun.dropFirst())") {
                    model.sendToResolve(clips, newProject: newProject)
                    dismiss()
                }
                .buttonStyle(SheetButtonStyle(kind: .send))
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 18)
        }
        .padding(.top, 20)
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .frame(width: 648, height: 720)
    }

    private func section<Content: View>(_ title: String, note: String? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(Theme.Typography.system(12, weight: Theme.Typography.weightSemibold))
                    .foregroundStyle(Theme.Text.secondary)
                Spacer(minLength: 0)
                if let note { MonoLabel(text: note, size: 10, tracking: 0.08) }
            }
            .padding(.bottom, 8)
            content()
        }
        .padding(.top, 18)
    }

    /// `.opt`: a radio row in the graphite accent — a white dot, never orange.
    private func option(_ title: String, _ detail: String, on: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle().fill(on ? Color(nsColor: Theme.color("#f3f4f6")) : Color(nsColor: Theme.color("#141517")))
                    if !on { Circle().strokeBorder(Theme.Control.controlEdge, lineWidth: 1) }
                    if on { Circle().fill(Color(nsColor: Theme.color("#0c0d0e"))).frame(width: 6, height: 6) }
                }
                .frame(width: 16, height: 16)
                .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Typography.system(13)).foregroundStyle(Theme.Text.primary)
                    Text(detail).font(Theme.Typography.system(11.5)).foregroundStyle(Theme.Text.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(on ? Color(nsColor: Theme.color("#25262a")) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(on ? Color(nsColor: Theme.color("#45474d")) : Theme.Surface.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func nameRow(_ key: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Text(key).font(Theme.Typography.system(12)).foregroundStyle(Theme.Text.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value).font(Theme.Typography.mono(11.5)).foregroundStyle(Theme.Text.primary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .frame(height: 24)
        .help("Named at the minute of sending")
    }

    /// `.sgrp`
    private func group(_ title: String, _ n: Int, _ note: String) -> some View {
        HStack(spacing: 10) {
            (Text(title.uppercased()).foregroundStyle(Theme.Text.primary).fontWeight(.medium) + Text(" · \(n)"))
                .font(Theme.Typography.mono(9.5))
                .tracking(Theme.Typography.tracking(0.1, size: 9.5))
                .foregroundStyle(Theme.Text.secondary)
            Spacer(minLength: 8)
            Text(note).font(Theme.Typography.system(11.5)).foregroundStyle(Theme.Text.tertiary).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Color(nsColor: Theme.color("#18191c")))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
    }

    /// `.srow`: thumbnail, name, frames, fps, and how it travels.
    private func row(_ clip: Clip) -> some View {
        let name = (clip.path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        let how: String = {
            switch clip.format {
            case .mlv: return "DNG" + (InspectorFormat.resolveZoom(clip).map { " · " + $0.components(separatedBy: ",")[0].uppercased() } ?? "")
            case .mcraw: return "DNG"
            case .directLog, .blackmagic, .stockMovie: return "MOVIE" + (clip.codec.map { " · " + $0.uppercased() } ?? "")
            case .still: return "STILL" + (clip.codec.map { " · " + $0.uppercased() } ?? "")
            }
        }()
        let aspect = PosterAspects.shared.aspect(for: clip)
        return HStack(spacing: 10) {
            Poster(id: clip.id, version: model.posterVersion, matte: .black)
                .frame(width: min(40, max(10, aspect * 22)), height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 1))
                .frame(width: 44)
            (Text(stem).foregroundStyle(Theme.Text.primary) + Text(ext.isEmpty ? "" : "." + ext).foregroundStyle(Theme.Text.tertiary))
                .font(Theme.Typography.mono(11.5))
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            // A still has no frames and no rate of its own; a dash, not a fake "1 FR".
            Text(clip.kind == .still ? "—" : "\(clip.numFrames) FR").frame(width: 62, alignment: .trailing)
            Text(clip.fps.map { String(format: "%.2f", $0) } ?? "—").frame(width: 46, alignment: .trailing)
            Text(how)
                .font(Theme.Typography.mono(9.5)).tracking(0.8)
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: 128, alignment: .trailing)
        }
        .font(Theme.Typography.mono(11))
        .foregroundStyle(Theme.Text.secondary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 31)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
    }
}
