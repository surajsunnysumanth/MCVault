import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The browser: title-row toolbar, browser card, filter bar, table
//
// Drawn from `design/mockup.html` screens 1 and 6 (`.toolbar`, `.seg`, `.tog`, `.sw`, `.tbtn`,
// `.search`, `.slider`, `.browser.card`, `.bhead`, `.pager`, `.ghost`, `.filters`, `.chip`, `.addf`,
// `.linkb`, `.th`, `.tr`, `.tfoot`) in `Theme` tokens. Where the CSS writes a literal rather than a
// token, the literal is in `BrowserMetrics`. The toolbar sits on the field with no strip; everything
// below it is one card. A selected row is the `--selection` wash alone: no rail (design/NOTES.md).

/// The mockup's browser literals: the CSS writes these as px, not as tokens.
enum BrowserMetrics {
    /// `.toolbar{top:9px}`; the card starts at 56 = 9 + `--Layout-toolbarHeight` + 9.
    static let toolbarInset: CGFloat = 9
    /// `.seg`, `.tog`, `.tbtn`, `.slider{border-radius:9px}`; `.seg span{border-radius:7px}`
    static let toolRadius: CGFloat = 9
    static let segThumbRadius: CGFloat = 7
    /// `.seg span{padding:0 12px;gap:6px}`, `.seg{padding:2px}`
    static let segPadding: CGFloat = 12
    static let segInset: CGFloat = 2
    /// Toolbar and header glyphs: `.i{width:14px}`
    static let glyph: CGFloat = 14
    /// `.sw{width:28px;height:16px}`, knob 12 inset 2
    static let switchWidth: CGFloat = 28
    static let switchHeight: CGFloat = 16
    static let switchKnob: CGFloat = 12
    /// `.tog{padding:0 10px 0 9px;gap:8px}`, `.tbtn{padding:0 11px;gap:7px}`
    static let togLead: CGFloat = 9
    static let togTrail: CGFloat = 10
    static let tbtnPadding: CGFloat = 11
    static let tbtnGap: CGFloat = 7
    /// `.search{width:300px}`
    static let searchWidth: CGFloat = 300
    /// `.slider .tr{height:4px}`, thumb 16, `.v{width:42px}`
    static let trackHeight: CGFloat = 4
    static let thumb: CGFloat = 16
    static let sliderValueWidth: CGFloat = 42
    /// `.spin{width:14px;border:2px}`
    static let spinLine: CGFloat = 2
    /// `.bhead{padding:18px 24px 0}`
    static let headTop: CGFloat = 18
    static let headSide: CGFloat = 24
    /// The least the header's title is given before the pager and Save view drop to a second row.
    static let titleFloor: CGFloat = 120
    /// `.btitle{font-weight:700;line-height:30px}`, `.eyebrow{line-height:14px}`
    static let titleWeight: CGFloat = 700
    static let titleLine: CGFloat = 30
    static let eyebrowLine: CGFloat = 14
    /// `.bmeta{padding-bottom:4px}`, `.pager{padding-bottom:2px;gap:6px}`
    static let metaDrop: CGFloat = 4
    static let pagerDrop: CGFloat = 2
    /// `.ib`, `.ghost`, `.chip{height:26px}`, `.addf{height:24px}`, `.chip .x{16px}`, `.x .i{10px}`
    static let smallButton: CGFloat = 26
    static let addHeight: CGFloat = 24
    static let chipClose: CGFloat = 16
    static let chipCloseGlyph: CGFloat = 10
    /// `.addf .i{11px}`, `.linkb .i{13px}`, `.th .on .i{12px}`
    static let addGlyph: CGFloat = 11
    static let linkGlyph: CGFloat = 13
    static let sortGlyph: CGFloat = 12
    /// `.chip{padding:0 6px 0 10px}`, `.addf{padding:0 8px 0 6px;gap:3px}`, `.flab{margin:0 2px 0 6px}`
    static let chipLead: CGFloat = 10
    static let addLead: CGFloat = 6
    static let addGap: CGFloat = 3
    /// `.filters{margin:12px 24px 0;height:30px}`
    static let filtersTop: CGFloat = 12
    static let filtersHeight: CGFloat = 30
    /// `.tbl{margin:14px 12px 0}`
    static let tableTop: CGFloat = 14
    static let tableSide: CGFloat = 12
    /// `.th>div,.tr>div{padding:0 8px}`, `.th>div{gap:3px}`
    static let cellPad: CGFloat = 8
    static let headGap: CGFloat = 3
    /// `.tr .fc{padding-left:2px;gap:8px}`, `.grip{width:12px}`, `.pst{height:36px}`
    static let fileLead: CGFloat = 2
    static let fileGap: CGFloat = 8
    static let grip: CGFloat = 12
    static let posterHeight: CGFloat = 36
    /// `.tr.off .pwrap .i{width:13px}`, `.fsub .i{11px}`, `.fsub{margin-top:1px}`
    static let offGlyph: CGFloat = 13
    static let subGlyph: CGFloat = 11
    /// The File header's `padding-left:57px`: lead, grip, gap, poster, gap.
    static var fileHeadLead: CGFloat { fileLead + grip + fileGap + Theme.Layout.rowPosterWidth + fileGap }
    /// `.tfoot{height:34px}`
    static let footHeight: CGFloat = 34
    /// The last column, the row's ⋯ menu.
    static let moreWidth: CGFloat = 28
    /// The window's bottom margin under the dock: 1000 − 40 − 952.
    static let dockBottom: CGFloat = 8

    static func symbol(_ box: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: (box * 0.8).rounded(), weight: weight)
    }
}

// MARK: - Card

/// `.card`: `--card` on a 1 pt `--edge`, `--radius-card`, a 1 px `--cardHighlight` inside the top edge,
/// and `0 1px 2px --shadow` under it.
struct ThemeCard: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        content
            .clipShape(shape)
            .background(shape.fill(Theme.Surface.card).shadow(color: Theme.Surface.shadow, radius: 1, y: 1))
            .overlay(alignment: .top) {
                Rectangle().fill(Theme.Surface.cardHighlight)
                    .frame(height: Theme.Layout.stroke)
                    .padding(.horizontal, Theme.Radius.card / 2)
                    .padding(.top, Theme.Layout.stroke)
            }
            .overlay(shape.strokeBorder(Theme.Surface.edge, lineWidth: Theme.Layout.stroke))
    }
}

/// The toolbar's and header's control well: `--field` inside a 1 pt `--hairline`. Also the inspector's
/// `.btn` and `.field`.
struct FieldWell: ViewModifier {
    var radius: CGFloat = BrowserMetrics.toolRadius
    var fill: Color = Theme.Surface.field
    var edge: Color = Theme.Surface.hairline

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(edge, lineWidth: Theme.Layout.stroke))
    }
}

extension View {
    func themeCard() -> some View { modifier(ThemeCard()) }
    func fieldWell(radius: CGFloat = BrowserMetrics.toolRadius,
                               fill: Color = Theme.Surface.field,
                               edge: Color = Theme.Surface.hairline) -> some View {
        modifier(FieldWell(radius: radius, fill: fill, edge: edge))
    }
}

/// A 12 pt gutter between two panes that resizes one of them. The panes float as cards on the field,
/// so the gutter is the field itself; dragging it does what dragging an `HSplitView` divider did.
/// The drag starts from the width the pane is drawn at and stays inside `range`, which
/// `PaneLayout.dragRange` sets to what fits, so the gutter tracks the pointer; `set` records the
/// result as the pane's remembered width.
struct PaneResizer: View {
    /// The pane's width as drawn now.
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    /// +1 when the pane is to the left of the gutter (dragging right grows it), −1 when to the right.
    let direction: CGFloat
    let set: (CGFloat) -> Void
    @State private var start: CGFloat?
    @State private var cursorPushed = false

    var body: some View {
        Color.clear
            .frame(width: Theme.Layout.pageGutter)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside, !cursorPushed { NSCursor.resizeLeftRight.push(); cursorPushed = true }
                if !inside, cursorPushed { NSCursor.pop(); cursorPushed = false }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let origin = start ?? width
                        start = origin
                        set(min(max(origin + direction * drag.translation.width, range.lowerBound), range.upperBound))
                    }
                    .onEnded { _ in start = nil }
            )
    }
}

// MARK: - Toolbar

/// `.toolbar`: on the field in the title row, no strip. View switch, Drill down, tile size (Grid only),
/// then Colour, Refresh and search at the trailing end.
struct Toolbar: View {
    @ObservedObject var model: LibraryModel
    @State private var showColour = false

    /// How far the toolbar has given way to a narrow window, in order: the search field shrinks to its
    /// floor first (inside every step), then Colour drops to its glyph, then Refresh drops its ⌘R hint
    /// (the menu and the tooltip still carry it) and, while busy, its word; then the view switch drops
    /// its words for its glyphs.
    /// No control is ever squeezed: each is drawn at its own size or not in that form at all.
    private enum Fit: CaseIterable { case full, colourGlyph, noRefreshHint, viewGlyphs }

    /// The search field's floor at each step; it grows to the design's 300 whenever there is room.
    private static func searchFloor(_ fit: Fit) -> CGFloat { fit == .viewGlyphs ? 120 : 160 }

    var body: some View {
        // The first form that fits, its search field at the floor; it then grows into what is left.
        ViewThatFits(in: .horizontal) {
            bar(.full)
            bar(.colourGlyph)
            bar(.noRefreshHint)
            bar(.viewGlyphs)
        }
        .frame(height: Theme.Layout.toolbarHeight)
        .padding(.vertical, BrowserMetrics.toolbarInset)
    }

    private func bar(_ fit: Fit) -> some View {
        HStack(spacing: Theme.Space.m) {
            ViewSwitch(mode: $model.mode, words: fit != .viewGlyphs)
                .fixedSize()

            DrillToggle(on: model.drillDown) {
                model.drillDown.toggle(); model.applyFilters()
            }
            .fixedSize()

            if model.mode == .grid {
                TileSizeSlider(value: $model.tileWidth, range: 110 ... 420)
                    .fixedSize()
            }

            Spacer(minLength: 0)

            // The chip is the switch it always looked like: LOG on, REC709 off — for the clip in front, whose
            // transfer it names (an ARRI file is not "Apple Log"). The explanation lives on its context menu,
            // so the primary click does something.
            Button { model.showLog.toggle() } label: {
                HStack(spacing: BrowserMetrics.tbtnGap) {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                        .foregroundStyle(Theme.Accent.text)
                    if fit == .full {
                        Text("Colour").foregroundStyle(Theme.Text.primary)
                        Text(lookName).foregroundStyle(Theme.Text.tertiary)
                    }
                }
                .toolButton()
            }
            .buttonStyle(.plain)
            .fixedSize()
            .popover(isPresented: $showColour, arrowEdge: .bottom) { ColourPanel(model: model) }
            .contextMenu {
                Button("About the colour transform…") { showColour = true }
            }
            .help(fit == .full
                  ? "Colour: \(lookName). Click for \(model.showLog ? "Rec.709" : "the flat image")."
                  : "Preview colour transform: \(lookName)")

            RefreshButton(model: model, compact: fit == .noRefreshHint || fit == .viewGlyphs)
                .fixedSize()

            // Above the spacer in priority: it takes up to the design's 300 before the spacer gets any.
            SearchField(model: model, floor: Self.searchFloor(fit))
                .layoutPriority(1)
        }
    }

    private var lookName: String { model.colourLookName }
}

private extension View {
    /// `.tbtn`
    func toolButton(busy: Bool = false) -> some View {
        self
            .font(Theme.Typography.system(Theme.Typography.callout))
            .lineLimit(1)
            .padding(.horizontal, BrowserMetrics.tbtnPadding)
            .frame(height: Theme.Layout.smallControlHeight)
            .fieldWell(fill: busy ? Theme.Accent.wash : Theme.Surface.field,
                       edge: busy ? Theme.Accent.brandLine : Theme.Surface.hairline)
            .contentShape(Rectangle())
    }
}

/// `.seg`: List / Grid / Calendar, the active one on a raised `--card` thumb.
private struct ViewSwitch: View {
    @Binding var mode: ViewMode
    /// False in a narrow toolbar: the glyphs alone, each named in its tooltip.
    var words = true

    private func glyph(_ m: ViewMode) -> String {
        switch m {
        case .list: "list.bullet"
        case .grid: "square.grid.2x2"
        case .calendar: "calendar"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ViewMode.allCases, id: \.self) { m in
                let on = m == mode
                Button { mode = m } label: {
                    HStack(spacing: Theme.Space.xs) {
                        Image(systemName: glyph(m)).font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                        if words { Text(m.rawValue) }
                    }
                    .font(Theme.Typography.system(Theme.Typography.callout,
                                                  weight: on ? Theme.Typography.weightSemibold
                                                             : Theme.Typography.weightMedium))
                    .foregroundStyle(on ? Theme.Accent.text : Theme.Text.secondary)
                    .padding(.horizontal, BrowserMetrics.segPadding)
                    .frame(maxHeight: .infinity)
                    .background {
                        if on {
                            let thumb = RoundedRectangle(cornerRadius: BrowserMetrics.segThumbRadius, style: .continuous)
                            thumb.fill(Theme.Surface.card)
                                .shadow(color: Theme.Surface.shadow, radius: 1, y: 1)
                                .overlay(thumb.strokeBorder(Theme.Surface.edge, lineWidth: Theme.Layout.stroke))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(words ? "" : m.rawValue)
            }
        }
        .padding(BrowserMetrics.segInset)
        .frame(height: Theme.Layout.smallControlHeight)
        .fieldWell()
    }
}

/// `.tog`: the Drill down switch, with its state in a word as well as the knob.
private struct DrillToggle: View {
    let on: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: "list.bullet.indent")
                    .font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                    .foregroundStyle(Theme.Accent.text)
                Text("Drill down")
                    .font(Theme.Typography.system(Theme.Typography.callout))
                    .foregroundStyle(Theme.Text.secondary)
                SwitchKnob(on: on)
                Text(on ? "On" : "Off")
                    .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightSemibold))
                    .foregroundStyle(Theme.Text.primary)
            }
            .padding(.leading, BrowserMetrics.togLead)
            .padding(.trailing, BrowserMetrics.togTrail)
            .frame(height: Theme.Layout.smallControlHeight)
            .fieldWell()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show every clip beneath the selected folder, not just its direct contents")
    }
}

/// `.sw`: `--fill` with an `--onFill` knob when on; a `--controlEdge` ring and knob when off.
struct SwitchKnob: View {
    let on: Bool

    var body: some View {
        let inset = (BrowserMetrics.switchHeight - BrowserMetrics.switchKnob) / 2
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(on ? Theme.Accent.fill : Theme.Surface.field)
            if !on { Capsule().strokeBorder(Theme.Control.controlEdge, lineWidth: Theme.Layout.stroke) }
            Circle()
                .fill(on ? Theme.Accent.onFill : Theme.Control.controlEdge)
                .frame(width: BrowserMetrics.switchKnob, height: BrowserMetrics.switchKnob)
                .padding(inset)
        }
        .frame(width: BrowserMetrics.switchWidth, height: BrowserMetrics.switchHeight)
    }
}

/// `.slider`: tile size, Grid only. A `--brandLine` fill on a `--hairline` track, the value in points.
private struct TileSizeSlider: View {
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>

    var body: some View {
        let width = Theme.Layout.sliderWidth
        let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "square.grid.3x3").font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                .foregroundStyle(Theme.Text.secondary)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Surface.hairline).frame(height: BrowserMetrics.trackHeight)
                Capsule().fill(Theme.Accent.brandLine)
                    .frame(width: max(0, fraction * width), height: BrowserMetrics.trackHeight)
                Circle()
                    .fill(Theme.Text.primary)
                    .overlay(Circle().strokeBorder(Theme.Control.controlEdge, lineWidth: Theme.Layout.stroke))
                    .shadow(color: Theme.Surface.shadow, radius: 1.5, y: 1)
                    .frame(width: BrowserMetrics.thumb, height: BrowserMetrics.thumb)
                    .offset(x: fraction * width - BrowserMetrics.thumb / 2)
            }
            .frame(width: width, height: BrowserMetrics.thumb)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let t = min(max(drag.location.x / width, 0), 1)
                value = (range.lowerBound + t * (range.upperBound - range.lowerBound)).rounded()
            })
            Image(systemName: "square.grid.2x2").font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                .foregroundStyle(Theme.Text.secondary)
            Text("\(Int(value)) pt")
                .foregroundStyle(Theme.Text.secondary)
                .frame(width: BrowserMetrics.sliderValueWidth, alignment: .leading)
        }
        .font(Theme.Typography.system(Theme.Typography.caption))
        .padding(.horizontal, Theme.Space.s + Theme.Space.hair)
        .frame(height: Theme.Layout.smallControlHeight)
        .fieldWell()
        .help("Tile size")
    }
}

/// `.tbtn` / `.tbtn.busy`: Refresh ⌘R, and while it runs, how far it has got.
private struct RefreshButton: View {
    @ObservedObject var model: LibraryModel
    /// True in a narrow toolbar: the ⌘R hint goes (the menu item and the tooltip still say it), and
    /// while busy the button shows the count alone ("18/27"); the dock's Refresh pill names the job.
    var compact = false

    /// "18/27" out of the model's "18/27 · file.mcraw"; nothing while it is still listing the volumes.
    private var progress: String? {
        guard let head = model.refreshStatus.components(separatedBy: " · ").first,
              head.contains("/") else { return nil }
        return head
    }

    var body: some View {
        // New folders and clips land on disk from offloads, Finder copies and card readers; this is the
        // only way to make the app notice without restarting it. Not `.disabled` while busy: that would
        // dim the progress; `refreshLibrary()` already ignores a second press.
        Button { model.refreshLibrary() } label: {
            HStack(spacing: BrowserMetrics.tbtnGap) {
                if model.refreshing {
                    Spinner()
                    Text(compact ? (progress ?? "…") : progress.map { "Refreshing \($0)" } ?? "Refreshing…")
                        .foregroundStyle(Theme.Accent.text)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                        .foregroundStyle(Theme.Accent.text)
                    Text("Refresh").foregroundStyle(Theme.Text.primary)
                }
                if !compact { KeyHint(keys: "⌘R") }
            }
            .toolButton(busy: model.refreshing)
        }
        .buttonStyle(.plain)
        .help("Index new clips and folders on every mounted volume (⌘R)")
    }
}

/// `.spin`: a `--hairline` ring with a `--brandLine` half on its top-right.
struct Spinner: View {
    var size: CGFloat = BrowserMetrics.glyph
    var line: CGFloat = BrowserMetrics.spinLine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        ZStack {
            Circle().stroke(Theme.Surface.hairline, lineWidth: line)
            Circle().trim(from: 0, to: 0.5)
                .stroke(Theme.Accent.brandLine, lineWidth: line)
                .rotationEffect(.degrees(turning ? 225 : -135))
        }
        .padding(line / 2)
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turning = true }
        }
    }
}

/// `.search`
private struct SearchField: View {
    @ObservedObject var model: LibraryModel
    /// The narrowest the field is drawn; it grows to the design's `.search{width:300px}` when there is room.
    var floor: CGFloat = BrowserMetrics.searchWidth

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "magnifyingglass")
                .font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                .foregroundStyle(Theme.Text.tertiary)
            TextField("", text: $model.search,
                      prompt: Text("Search file, lens, device, folder").foregroundStyle(Theme.Text.tertiary))
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.Text.primary)
                // A field below its 300 ends the prompt in an ellipsis rather than mid-letter.
                .lineLimit(1)
                .truncationMode(.tail)
                .onSubmit { model.applyFilters() }
                .onChange(of: model.search) { model.applyFilters() }
        }
        .font(Theme.Typography.system(Theme.Typography.callout))
        .padding(.horizontal, Theme.Space.m)
        .frame(minWidth: floor, idealWidth: floor, maxWidth: BrowserMetrics.searchWidth)
        .frame(height: Theme.Layout.smallControlHeight)
        .fieldWell(radius: Theme.Radius.input)
    }
}

// MARK: - Colour panel

struct ColourPanel: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("LOOK")
                .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightSemibold))
                .tracking(Theme.Typography.tracking(Theme.Typography.trackingEyebrow, size: Theme.Typography.caption))
                .foregroundStyle(Theme.Text.tertiary)

            Text("Standard")
                .font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightSemibold))
                .foregroundStyle(Theme.Text.primary)

            Text("REC709 develops Apple Log / Rec.2020 with a filmic shoulder — a viewing look built from "
                 + "the same transform as Resolve's, but not identical to a raw decode. LOG is the flat image.")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("REC709 is what a “Ready to post” proxy bakes. For work that has to match the original, "
                 + "bake “Matches the raw” and grade there.")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 262)
    }
}

// MARK: - Browser card

/// Where the list's first visible row is, so the header's pager can say "1–16 of 33" and step a
/// page at a time. Held, not observed, by the card: only the pager and the table read it.
@MainActor
final class TablePager: ObservableObject {
    @Published private(set) var first = 0
    @Published private(set) var last = 0
    @Published private(set) var count = 0
    /// A row the table should bring to the top; it clears this once it has.
    @Published var target: Int?

    private var offset: CGFloat = 0
    private var viewport: CGFloat = 0
    /// The scrolled content's rows: their pitch, items per row, the space above the first row, and the
    /// gap under the last one that does not need to be on screen. The list is one 42 pt row per clip;
    /// the grid sets its own with `layout`.
    private var pitch: CGFloat = Theme.Layout.rowHeight
    private var perRow = 1
    private var lead: CGFloat = 0
    private var slack: CGFloat = 0

    func layout(pitch: CGFloat, perRow: Int, lead: CGFloat = 0, slack: CGFloat = 0) {
        guard pitch > 0, perRow > 0 else { return }
        guard pitch != self.pitch || perRow != self.perRow || lead != self.lead || slack != self.slack else { return }
        self.pitch = pitch; self.perRow = perRow; self.lead = lead; self.slack = slack
        update()
    }

    func update(offset: CGFloat? = nil, viewport: CGFloat? = nil, count: Int? = nil) {
        if let offset { self.offset = max(0, offset) }
        if let viewport { self.viewport = viewport }
        let n = count ?? self.count
        let rows = (n + perRow - 1) / perRow
        let top = max(0, self.offset - lead)
        let fr = min(max(0, Int((top / pitch).rounded())), max(0, rows - 1))
        // Rows wholly on screen; at least the first, so a short viewport still names a row.
        let bottom = self.offset + self.viewport - lead + slack
        let lr = min(rows, max(fr + 1, Int((bottom / pitch).rounded(.down))))
        let f = min(fr * perRow, max(0, n - 1))
        let l = min(n, lr * perRow)
        if f != first { first = f }
        if l != last { last = l }
        if n != self.count { self.count = n }
    }

    var canGoBack: Bool { first > 0 }
    var canGoForward: Bool { last < count }
    func back() { target = max(0, first - max(1, last - first)) }
    func forward() { target = min(last, max(0, count - 1)) }
}

/// Rows that outlived their files. Hidden from the browser — a library that lists what a disk does not have
/// is worse than one that says so — and this is where it says so, with the two ways out.
struct MissingBanner: View {
    @ObservedObject var model: LibraryModel

    private var title: String {
        model.missingHere == 1 ? "1 clip is no longer on this disk"
                               : "\(model.missingHere) clips are no longer on this disk"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Theme.Status.warning)
            Text(title)
                .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightSemibold))
            Text("Deleted or moved outside MCVault. Refresh the disk to pick up anything still there.")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.tertiary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(model.showMissing ? "Hide" : "Show") {
                model.showMissing.toggle()
                model.applyFilters()
            }
            .buttonStyle(.plain)
            Button("Remove from Library…") {
                model.missingRemoval = MissingRemoval(volume: model.selectedVolume, clips: model.missingHere)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, 7)
        .background(Theme.Status.warning.opacity(0.10))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.Status.warning.opacity(0.25)).frame(height: 1)
        }
    }
}

/// `.browser.card`: the query as a title, the filter bar as a sentence of chips, then the view.
struct BrowserCard: View {
    @ObservedObject var model: LibraryModel
    @State private var pager = TablePager()
    @State private var showSave = false
    @State private var newViewName = ""

    var body: some View {
        VStack(spacing: 0) {
            if let drive = model.pendingDrive {
                // A drive that is not in the library has no clips to filter, so it gets a page instead of a
                // header, a filter bar and an empty table.
                DriveIntro(name: model.displayVolume(drive),
                           scanned: model.scannedEmpty.contains(drive),
                           scanning: model.scanningVolume == drive,
                           progress: model.refreshProgress,
                           failure: model.driveScanFailure?.volume == drive
                               ? model.driveScanFailure?.message : nil,
                           onRefresh: { model.catalogueDrive(drive) })
            } else if model.selectedPhone != nil {
                PhoneBrowserView(model: model)
            } else {
                header
                if model.missingHere > 0 { MissingBanner(model: model) }
                FilterBar(model: model)
                // The calendar draws every clip but the Day filter's, so a picked day with nothing on it
                // still shows the month to pick another from.
                if model.mode == .calendar ? model.dayScope.isEmpty : model.clips.isEmpty {
                    EmptyState(onChooseFolder: { model.catalogueFolder() })
                } else {
                    switch model.mode {
                    case .list: ClipTable(model: model, pager: pager)
                    case .grid: ClipGrid(model: model, pager: pager)
                    case .calendar: CalendarView(model: model)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .themeCard()
        .alert("Save view", isPresented: $showSave) {
            TextField("Collection name", text: $newViewName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.saveCurrentView(named: newViewName) }
        } message: {
            Text("Stores the current filters, sort order and view mode.")
        }
    }

    /// The eyebrow names where the clips come from; the title names what they are.
    private var scope: (eyebrow: String, title: String) {
        // Alias first: a renamed location must read the same in the eyebrow as it does in the sidebar.
        if let folder = model.selectedFolder {
            return (model.volumeName(forFolder: folder).map(model.displayVolume) ?? "Folder",
                    (folder as NSString).lastPathComponent)
        }
        if let volume = model.selectedVolume { return ("Location", model.displayVolume(volume)) }
        return ("Library", model.filterFlag == 1 ? "Picks" : "All clips")
    }

    /// `.bhead`. The calendar's title is the month, at `--type-display` on a 40 pt line (screen 4).
    private var header: some View {
        let calendar = model.mode == .calendar
        let titleSize = calendar ? Theme.Typography.display : Theme.Typography.title
        return HeaderRows(spacing: Theme.Space.l, rowGap: Theme.Space.s, titleFloor: BrowserMetrics.titleFloor) {
            VStack(alignment: .leading, spacing: 0) {
                Text(calendar ? "Calendar · \(scope.title)" : scope.eyebrow + (model.drillDown ? " · drill down" : ""))
                    .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightSemibold))
                    .tracking(Theme.Typography.tracking(Theme.Typography.trackingEyebrow, size: Theme.Typography.caption))
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.Text.tertiary)
                    .lineLimit(1)
                    .frame(height: BrowserMetrics.eyebrowLine)
                Text(calendar ? CalendarFormat.month.string(from: model.calendarMonth) : scope.title)
                    .font(Theme.Typography.system(titleSize, weight: BrowserMetrics.titleWeight))
                    .tracking(Theme.Typography.tracking(Theme.Typography.trackingDisplay, size: titleSize))
                    .foregroundStyle(Theme.Text.primary)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(height: calendar ? CalendarMetrics.titleLine : BrowserMetrics.titleLine)
            }

            meta
                .font(Theme.Typography.system(Theme.Typography.body))
                .foregroundStyle(Theme.Text.secondary)
                .lineLimit(1)
                .padding(.bottom, BrowserMetrics.metaDrop)

            HStack(alignment: .bottom, spacing: Theme.Space.l) { headerControls }
        }
        .padding(.horizontal, BrowserMetrics.headSide)
        .padding(.top, BrowserMetrics.headTop)
    }

    /// The header's trailing controls: the pager (and the grid's sort, or the calendar's months), then Save view.
    @ViewBuilder private var headerControls: some View {
        switch model.mode {
        case .list:
            PagerControl(pager: pager).padding(.bottom, BrowserMetrics.pagerDrop)
        case .grid:
            PagerControl(pager: pager).padding(.bottom, BrowserMetrics.pagerDrop)
            SortButton(model: model)
        case .calendar:
            MonthStepper(model: model).padding(.bottom, BrowserMetrics.pagerDrop)
        }

        Button {
            newViewName = ""
            showSave = true
        } label: {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "bookmark")
                    .font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                    .foregroundStyle(Theme.Accent.text)
                Text("Save view").foregroundStyle(Theme.Text.primary)
            }
            .font(Theme.Typography.system(Theme.Typography.callout))
            .padding(.horizontal, Theme.Space.s + Theme.Space.hair)
            .frame(height: BrowserMetrics.smallButton)
            .fieldWell(radius: Theme.Radius.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Save the current filters, sort and view as a named collection")
    }

    /// `.bmeta`: how many match, or in the calendar, how many clips the month holds and on how many days.
    private var meta: Text {
        if model.mode == .calendar {
            let days = ShootingDays(model.dayScope).inMonth(model.calendarMonth)
            let n = days.values.reduce(0) { $0 + $1.count }
            return Text("\(n)").fontWeight(.semibold).foregroundStyle(Theme.Text.primary)
                + Text(" clip\(n == 1 ? "" : "s") on \(days.count) shooting day\(days.count == 1 ? "" : "s")")
        }
        return Text("\(model.clips.count)").fontWeight(.semibold).foregroundStyle(Theme.Text.primary)
            + Text(" of \(model.allClips.count) match")
    }
}

/// `.bhead`: the title block, the count beside it, and the controls at the far end, bottom-aligned,
/// `spacing` apart. On one row while the title still gets `titleFloor` (or all it needs, if less) —
/// past that it truncates in the middle, as it always has. A narrower card gives way a row at a time:
/// the controls drop to a second row (right-aligned), then the count joins them there, then each has a
/// row of its own. Nothing is pushed out of the card.
struct HeaderRows: Layout {
    var spacing: CGFloat
    var rowGap: CGFloat
    var titleFloor: CGFloat

    private struct Plan { var frames: [CGRect]; var size: CGSize }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        plan(subviews, width: proposal.width).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, plan(subviews, width: bounds.width).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func plan(_ subviews: Subviews, width: CGFloat?) -> Plan {
        guard subviews.count == 3 else { return Plan(frames: [], size: .zero) }
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let (t, m, c) = (ideal[0], ideal[1], ideal[2])
        let natural = t.width + spacing + m.width + spacing + c.width
        let w = width.map { $0.isFinite ? $0 : natural } ?? natural
        let full = max(w, c.width)
        let titleMin = min(t.width, titleFloor)
        var frames = Array(repeating: CGRect.zero, count: 3)
        var y: CGFloat = 0

        /// One row: `leading` (subview, width) left to right, the controls at the right if `controls`,
        /// everything on the row's bottom edge.
        func row(_ leading: [(Int, CGFloat)], controls: Bool = false) {
            let sized = leading.map { i, wd in
                (i, CGSize(width: max(0, wd), height: subviews[i].sizeThatFits(ProposedViewSize(width: max(0, wd), height: nil)).height))
            }
            let h = max(sized.map(\.1.height).max() ?? 0, controls ? c.height : 0)
            var x: CGFloat = 0
            for (i, size) in sized {
                frames[i] = CGRect(x: x, y: y + h - size.height, width: size.width, height: size.height)
                x += size.width + spacing
            }
            if controls { frames[2] = CGRect(x: full - c.width, y: y + h - c.height, width: c.width, height: c.height) }
            y += h + rowGap
        }

        if w >= titleMin + spacing + m.width + spacing + c.width {
            row([(0, min(t.width, w - (2 * spacing + m.width + c.width))), (1, m.width)], controls: true)
        } else if w >= titleMin + spacing + m.width {
            row([(0, min(t.width, w - spacing - m.width)), (1, m.width)])
            row([], controls: true)
        } else if w >= m.width + spacing + c.width {
            row([(0, min(t.width, w))])
            row([(1, m.width)], controls: true)
        } else {
            row([(0, min(t.width, w))])
            row([(1, min(m.width, w))])
            row([], controls: true)
        }
        return Plan(frames: frames, size: CGSize(width: full, height: y - rowGap))
    }
}

/// `.ghost` with `i-sortd`: the grid's sort, since it has no column headers to click. "File, newest"
/// in the mockup; the app says the column and the direction the table footer would.
private struct SortButton: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        Button {
            PopupMenu.show(SortKey.libraryColumns.map { key in
                let title = key == model.sortKey
                    ? "\(key.label) — \(key.order(ascending: !model.sortAscending))"
                    : key.label
                return (title, { model.toggleSort(key) })
            })
        } label: {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: model.sortAscending ? "arrow.up" : "arrow.down")
                    .font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                    .foregroundStyle(Theme.Accent.text)
                Text("\(model.sortKey.label), \(model.sortKey.order(ascending: model.sortAscending).replacingOccurrences(of: " first", with: ""))")
                    .foregroundStyle(Theme.Text.primary)
            }
            .font(Theme.Typography.system(Theme.Typography.callout))
            .padding(.horizontal, Theme.Space.s + Theme.Space.hair)
            .frame(height: BrowserMetrics.smallButton)
            .fieldWell(radius: Theme.Radius.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Sort the grid")
    }
}

/// The calendar's `.pager`: ‹ Today ›, a month at a time.
private struct MonthStepper: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            step("chevron.left", help: "Previous month") { shift(-1) }
            Button { model.calendarMonth = LibraryModel.monthStart(Date()) } label: {
                Text("Today")
                    .font(Theme.Typography.system(Theme.Typography.callout))
                    .foregroundStyle(Theme.Text.primary)
                    .padding(.horizontal, Theme.Space.s + Theme.Space.hair)
                    .frame(height: BrowserMetrics.smallButton)
                    .fieldWell(radius: Theme.Radius.control)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Show this month")
            step("chevron.right", help: "Next month") { shift(1) }
        }
    }

    private func shift(_ months: Int) {
        model.calendarMonth = Calendar.current.date(byAdding: .month, value: months, to: model.calendarMonth)
            ?? model.calendarMonth
    }

    /// `.ib`
    private func step(_ glyph: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph)
                .font(BrowserMetrics.symbol(BrowserMetrics.glyph, weight: .semibold))
                .foregroundStyle(Theme.Text.secondary)
                .frame(width: BrowserMetrics.smallButton, height: BrowserMetrics.smallButton)
                .fieldWell(radius: Theme.Radius.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// `.pager`: ‹ 1–16 of 33 ›. The table still scrolls; the chevrons step it a screenful at a time.
private struct PagerControl: View {
    @ObservedObject var pager: TablePager

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            step("chevron.left", enabled: pager.canGoBack, help: "Previous page") { pager.back() }
            (Text(pager.count == 0 ? "0" : "\(pager.first + 1)–\(pager.last)")
                .fontWeight(.bold)
                .foregroundStyle(Theme.Text.primary)
             + Text(" of \(pager.count)"))
                .monospacedDigit()
                .fixedSize()
            step("chevron.right", enabled: pager.canGoForward, help: "Next page") { pager.forward() }
        }
        .font(Theme.Typography.system(Theme.Typography.callout))
        .foregroundStyle(Theme.Text.secondary)
    }

    /// `.ib`
    private func step(_ glyph: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph)
                .font(BrowserMetrics.symbol(BrowserMetrics.glyph, weight: .semibold))
                .foregroundStyle(enabled ? Theme.Text.secondary : Theme.Surface.edge)
                .frame(width: BrowserMetrics.smallButton, height: BrowserMetrics.smallButton)
                .fieldWell(radius: Theme.Radius.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(enabled)
        .help(help)
    }
}

// MARK: - Filters

/// `.filters`: the active filters as chips (click the chip to change it, × to drop it), then
/// "Refine" and one dashed pill per filter not yet in use, then Clear filters.
struct FilterBar: View {
    @ObservedObject var model: LibraryModel

    /// One of the eight filters, reduced to what the bar draws.
    private struct Spec: Identifiable {
        let name: String
        /// The active value as the chip reads it; nil when the filter is "any".
        let value: String?
        let options: [(label: String, pick: () -> Void)]
        let clear: () -> Void
        var id: String { name }
    }

    private var specs: [Spec] {
        let m = model
        func set(_ change: @escaping () -> Void) -> () -> Void { { change(); m.applyFilters() } }
        return [
            Spec(name: "Device", value: m.filterDevice,
                 options: m.deviceOptions.map { d in (d, set { m.filterDevice = d }) },
                 clear: set { m.filterDevice = nil }),
            Spec(name: "Lens", value: m.filterLens.map { String(format: "%.0f mm", $0) },
                 options: m.lensOptions.map { l in (String(format: "%.0f mm", l), set { m.filterLens = l }) },
                 clear: set { m.filterLens = nil }),
            Spec(name: "Frame rate", value: m.filterFPS.map { String(format: "%.2f fps", $0) },
                 options: m.fpsOptions.map { f in (String(format: "%.2f fps", f), set { m.filterFPS = f }) },
                 clear: set { m.filterFPS = nil }),
            Spec(name: "Resolution", value: m.filterResolution,
                 options: m.resolutionOptions.map { r in (r, set { m.filterResolution = r }) },
                 clear: set { m.filterResolution = nil }),
            Spec(name: "Tag", value: m.filterTag,
                 options: m.tagCounts.prefix(30).map { t in ("\(t.tag)  \(t.count)", set { m.filterTag = t.tag }) },
                 clear: set { m.filterTag = nil }),
            Spec(name: "Rating", value: m.filterMinRating > 0 ? "\(m.filterMinRating)+ ★" : nil,
                 options: (1 ... 5).map { n in (String(repeating: "★", count: n), set { m.filterMinRating = n }) },
                 clear: set { m.filterMinRating = 0 }),
            Spec(name: "Flag", value: m.filterFlag.map { $0 == 1 ? "Picks" : "Rejects" },
                 options: [("Picks", set { m.filterFlag = 1 }), ("Rejects", set { m.filterFlag = -1 })],
                 clear: set { m.filterFlag = nil }),
            // Not a facet with a list of values: a clip either holds a mount or it does not, and the
            // point of the filter is to leave only the rows you can unmount.
            Spec(name: "Mounted", value: m.filterMountedOnly ? "\(m.mountCount)" : nil,
                 options: [("Only mounted", set { m.filterMountedOnly = true })],
                 clear: set { m.filterMountedOnly = false }),
            // Three formats in one library: this is the facet that separates them.
            Spec(name: "Media", value: m.filterKind.map { $0 == .movie ? "DirectLog" : $0 == .mlv ? "MLV" : "RAW" },
                 options: [("RAW (mcraw)", set { m.filterKind = .mcraw }),
                           ("DirectLog", set { m.filterKind = .movie }),
                           ("MLV", set { m.filterKind = .mlv })],
                 clear: set { m.filterKind = nil }),
            // Filter rather than label: the question is "what still needs a proxy", and the answer is a
            // narrowed list you can then select across and bake in one gesture.
            Spec(name: "Proxies", value: m.filterProxy.map { $0 ? "only" : "none" } ?? nil,
                 options: [("Only with a proxy", set { m.filterProxy = true }),
                           ("Only without one", set { m.filterProxy = false })],
                 clear: set { m.filterProxy = nil }),
            // A day is picked in the calendar; there is no list of days to choose from here.
            Spec(name: "Day", value: m.filterDay.map { Self.dayFormat.string(from: $0) },
                 options: [], clear: set { m.filterDay = nil }),
        ]
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM yyyy"
        return f
    }()

    var body: some View {
        let all = specs
        let active = all.filter { $0.value != nil }
        // One row as in the design while it fits; a card too narrow for every pill wraps them onto a
        // second row rather than cutting the sentence off at the card's edge.
        FlowRows(spacing: Theme.Space.xs, rowHeight: BrowserMetrics.filtersHeight, rowGap: Theme.Space.xxs,
                 trailingGap: 2 * Theme.Space.xs + Theme.Space.xxs) {
            ForEach(active) { chip($0) }

            // `.flab`: "Filter by" when nothing is set yet (screens 2, 3), "Refine" after chips (1, 4, 6).
            Text(active.isEmpty ? "Filter by" : "Refine")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.tertiary)
                .padding(.leading, Theme.Space.xs)
                .padding(.trailing, Theme.Space.hair)

            ForEach(all.filter { $0.value == nil }) { add($0) }

            if !active.isEmpty {
                Button {
                    model.filterDevice = nil; model.filterLens = nil
                    model.filterFPS = nil; model.filterResolution = nil; model.filterDay = nil
                    model.filterTag = nil; model.filterMinRating = 0; model.filterFlag = nil
                    model.filterMountedOnly = false
                    model.filterProxy = nil
                    model.filterKind = nil
                    model.applyFilters()
                } label: {
                    HStack(spacing: Theme.Space.xxs) {
                        Image(systemName: "xmark").font(BrowserMetrics.symbol(BrowserMetrics.linkGlyph, weight: .semibold))
                        Text("Clear filters")
                    }
                    .font(Theme.Typography.system(Theme.Typography.callout, weight: Theme.Typography.weightSemibold))
                    .foregroundStyle(Theme.Accent.text)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .layoutValue(key: FlowRows.Trailing.self, value: true)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, BrowserMetrics.headSide)
        .padding(.top, BrowserMetrics.filtersTop)
    }

    /// `.chip`: `--wash` inside a 1 pt `--brandLine`; the filter's name in `--text`, its value in bold.
    /// Clicking the name or value offers the other values; the × drops the filter.
    private func chip(_ spec: Spec) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Button {
                guard !spec.options.isEmpty else { return }
                PopupMenu.show([("Any \(spec.name.lowercased())", spec.clear)], then: spec.options)
            } label: {
                HStack(spacing: Theme.Space.xs) {
                    Text(spec.name)
                        .font(Theme.Typography.system(Theme.Typography.callout, weight: Theme.Typography.weightMedium))
                        .foregroundStyle(Theme.Accent.text)
                    Text(spec.value ?? "")
                        .font(Theme.Typography.system(Theme.Typography.callout, weight: Theme.Typography.weightSemibold))
                        .foregroundStyle(Theme.Text.primary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(spec.options.isEmpty ? "" : "Change the \(spec.name.lowercased()) filter")

            Button(action: spec.clear) {
                Image(systemName: "xmark")
                    .font(BrowserMetrics.symbol(BrowserMetrics.chipCloseGlyph, weight: .bold))
                    .foregroundStyle(Theme.Text.secondary)
                    .frame(width: BrowserMetrics.chipClose, height: BrowserMetrics.chipClose)
                    .background(Circle().fill(Theme.Surface.card))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Clear the \(spec.name.lowercased()) filter")
        }
        .padding(.leading, BrowserMetrics.chipLead)
        .padding(.trailing, Theme.Space.xs)
        .frame(height: BrowserMetrics.smallButton)
        .background(Capsule().fill(Theme.Accent.wash))
        .overlay(Capsule().strokeBorder(Theme.Accent.brandLine, lineWidth: Theme.Layout.stroke))
        .fixedSize()
    }

    /// `.addf`: a dashed `--controlEdge` pill that offers the filter's values. Day opens the calendar,
    /// which is where a day is picked.
    private func add(_ spec: Spec) -> some View {
        let isDay = spec.name == "Day"
        let empty = !isDay && spec.options.isEmpty
        return Button {
            if isDay { model.mode = .calendar } else if !empty { PopupMenu.show(spec.options) }
        } label: {
            HStack(spacing: BrowserMetrics.addGap) {
                Image(systemName: "plus")
                    .font(BrowserMetrics.symbol(BrowserMetrics.addGlyph, weight: .semibold))
                    .foregroundStyle(Theme.Accent.text)
                Text(spec.name)
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.secondary)
            }
            .padding(.leading, BrowserMetrics.addLead)
            .padding(.trailing, Theme.Space.s)
            .frame(height: BrowserMetrics.addHeight)
            .overlay(Capsule().strokeBorder(Theme.Control.controlEdge,
                                            style: StrokeStyle(lineWidth: Theme.Layout.stroke, dash: [3, 2])))
            .contentShape(Capsule())
            // Nothing to offer yet (no clip has a tag): legible, but plainly not a live control.
            .opacity(empty ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(isDay ? "Pick a day in the calendar"
              : empty ? "No \(spec.name.lowercased()) to filter by yet" : "Filter by \(spec.name.lowercased())")
    }
}

/// Lays its subviews out left to right at their own sizes, `spacing` apart and centred in rows of
/// `rowHeight`, starting a new row when the next one would not fit. A subview marked `Trailing` sits at
/// the right-hand end of the last row (at least `trailingGap` after the others), or of a row of its own.
/// On one row it is the `HStack { … Spacer … trailing }` it replaces.
struct FlowRows: Layout {
    var spacing: CGFloat
    var rowHeight: CGFloat
    var rowGap: CGFloat
    var trailingGap: CGFloat

    struct Trailing: LayoutValueKey { static let defaultValue = false }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(subviews, width: proposal.width ?? .infinity)
        let height = max(rowHeight, frames.map(\.maxY).max() ?? 0)
        let used = frames.map(\.maxX).max() ?? 0
        guard let width = proposal.width, width.isFinite else { return CGSize(width: used, height: height) }
        return CGSize(width: max(width, used), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, arrange(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, row: CGFloat = 0
        func frame(_ x: CGFloat, _ size: CGSize) -> CGRect {
            CGRect(x: x, y: row * (rowHeight + rowGap) + (rowHeight - size.height) / 2,
                   width: size.width, height: size.height)
        }
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if view[Trailing.self] {
                let after = x > 0 ? x - spacing + trailingGap : 0
                if after > 0, after + size.width > width { row += 1 }
                frames.append(frame(width.isFinite ? width - size.width : after, size))
                continue
            }
            if x > 0, x + size.width > width { row += 1; x = 0 }
            frames.append(frame(x, size))
            x += size.width + spacing
        }
        return frames
    }
}

/// A menu of closures, popped up at the pointer. SwiftUI's borderless `Menu` flattens its label to one
/// title on macOS, which would drop a chip's two-tone "Device  Galaxy S25 Ultra"; a plain button that
/// opens this keeps the label exactly as drawn.
@MainActor
enum PopupMenu {
    /// `lead` items, a separator, then `items`; either list may be empty.
    static func show(_ lead: [(label: String, pick: () -> Void)] = [],
                     then items: [(label: String, pick: () -> Void)] = []) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in lead { menu.addItem(ClosureMenuItem(entry.label, entry.pick)) }
        if !lead.isEmpty, !items.isEmpty { menu.addItem(.separator()) }
        for entry in items { menu.addItem(ClosureMenuItem(entry.label, entry.pick)) }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    static func show(_ items: [(label: String, pick: () -> Void)]) { show([], then: items) }

    private final class ClosureMenuItem: NSMenuItem {
        private let handler: () -> Void

        init(_ title: String, _ handler: @escaping () -> Void) {
            self.handler = handler
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError("not used") }

        @objc private func fire() { handler() }
    }
}

// MARK: - Table

/// `.tr .grip`: two columns of three dots. Drawn, because SF Symbols has no 2×3 grip.
private struct GripDots: View {
    var body: some View {
        Canvas { ctx, size in
            let dot: CGFloat = 2, gap: CGFloat = 2
            let w = 2 * dot + gap, h = 3 * dot + 2 * gap
            let x0 = (size.width - w) / 2, y0 = (size.height - h) / 2
            for col in 0 ..< 2 {
                for row in 0 ..< 3 {
                    let r = CGRect(x: x0 + CGFloat(col) * (dot + gap), y: y0 + CGFloat(row) * (dot + gap),
                                   width: dot, height: dot)
                    ctx.fill(Path(ellipseIn: r), with: .foreground)
                }
            }
        }
        .frame(height: BrowserMetrics.grip)
    }
}

/// `.tbl`: nine columns on the card, the active sort in `--text` with an arrow, 42 pt rows with a
/// 27×36 poster, a drag grip and a ⋯ menu, and a footer that says how to select and what the order is.
struct ClipTable: View {
    @ObservedObject var model: LibraryModel
    let pager: TablePager

    /// One spec for header and rows, so the two cannot drift apart.
    private struct Column {
        let key: SortKey
        let title: String
        let width: CGFloat?          // nil = flexible (File)
        let trailing: Bool
    }

    /// The mockup's `grid-template-columns`, with File taking what is left (328 in the mockup). Shot
    /// is 94, not 56: the mockup's Shot held "— / —"; the app's holds the shooting time, and AppKit's
    /// 12 pt "27 Nov 08:55" is 78 pt. To keep File wide enough for a whole 229 pt
    /// `YYMMDD_HHMMSS_VIDEO_117mm.mcraw`, Lens gives up 4 (70 → 66) and Device 8 (124 → 116); they
    /// still hold "117 mm" (47) and "Galaxy S25 Ultra" (95) inside their 8 pt padding.
    private static let columns: [Column] = [
        .init(key: .file, title: "File", width: nil, trailing: false),
        .init(key: .shot, title: "Shot", width: 94, trailing: false),
        .init(key: .duration, title: "Duration", width: 76, trailing: true),
        .init(key: .fps, title: "fps", width: 56, trailing: true),
        .init(key: .resolution, title: "Resolution", width: 92, trailing: false),
        .init(key: .iso, title: "ISO", width: 54, trailing: true),
        .init(key: .shutter, title: "Shutter", width: 74, trailing: false),
        .init(key: .lens, title: "Lens", width: 66, trailing: false),
        .init(key: .device, title: "Device", width: 116, trailing: false),
        .init(key: .size, title: "Size", width: 76, trailing: true),
    ]

    /// The narrowest File is drawn: the poster, grip and padding (57) and about 135 pt of name, which
    /// the middle truncation still reads as `261128_1…63mm.mcraw`.
    static let fileFloor: CGFloat = 200
    /// The table's natural width: every fixed column, the ⋯ column, and File at its floor. Narrower than
    /// this, header and rows scroll sideways together rather than squeezing a column.
    static let naturalWidth: CGFloat =
        columns.compactMap(\.width).reduce(0, +) + BrowserMetrics.moreWidth + fileFloor
    /// The browser card that holds the table at its natural width; `PaneLayout` yields the panes to it.
    static var naturalCardWidth: CGFloat { naturalWidth + 2 * BrowserMetrics.tableSide }

    private struct OffsetKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header and rows in one sideways scroller, so the columns stay under their titles. At or
            // above the natural width it neither scrolls nor shows a bar, and lays out as it always did.
            GeometryReader { box in
                let width = max(box.size.width, Self.naturalWidth)
                let scrolls = width > box.size.width
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        header
                        rows
                    }
                    .frame(width: width, height: box.size.height)
                }
                .scrollDisabled(!scrolls)
                .scrollIndicators(scrolls ? .automatic : .never)
            }
            footer
        }
        .padding(.horizontal, BrowserMetrics.tableSide)
        .padding(.top, BrowserMetrics.tableTop)
    }

    // MARK: rows

    private var rows: some View {
        GeometryReader { outer in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.clips, id: \.id) { clip in
                            row(clip)
                        }
                    }
                    .modifier(ClipDragContainer(model: model))
                    .background(GeometryReader { g in
                        Color.clear.preference(key: OffsetKey.self,
                                               value: -g.frame(in: .named("clipTable")).minY)
                    })
                }
                .coordinateSpace(name: "clipTable")
                // A legacy (always-visible) scroller would sit inside the card's edge; the mockup
                // draws none. The pager says where you are, and the wheel and trackpad still scroll.
                .scrollIndicators(.never)
                .onPreferenceChange(OffsetKey.self) { offset in
                    pager.update(offset: offset, viewport: outer.size.height, count: model.clips.count)
                }
                .onAppear {
                    pager.layout(pitch: Theme.Layout.rowHeight, perRow: 1)
                    pager.update(viewport: outer.size.height, count: model.clips.count)
                }
                .onChange(of: outer.size.height) { pager.update(viewport: outer.size.height) }
                .onChange(of: model.clips.count) { pager.update(count: model.clips.count) }
                .onReceive(pager.$target) { target in
                    guard let target, model.clips.indices.contains(target) else { return }
                    proxy.scrollTo(model.clips[target].id, anchor: .top)
                    pager.target = nil
                }
                // A culling keystroke moves the cursor; keep the row it lands on in view.
                .onChange(of: model.scrollRequest) { _, id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
                    model.scrollRequest = nil
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in model.dropImport(urls) }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 0) {
            ForEach(Self.columns, id: \.key) { col in
                let on = model.sortKey == col.key
                Button { model.toggleSort(col.key) } label: {
                    HStack(spacing: BrowserMetrics.headGap) {
                        Text(col.title.uppercased())
                        if on {
                            Image(systemName: model.sortAscending ? "arrow.up" : "arrow.down")
                                .font(BrowserMetrics.symbol(BrowserMetrics.sortGlyph, weight: .semibold))
                        }
                    }
                    .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
                    .tracking(Theme.Typography.tracking(Theme.Typography.columnTracking, size: Theme.Typography.micro))
                    .foregroundStyle(on ? Theme.Accent.text : Theme.Text.tertiary)
                    .lineLimit(1)
                    .padding(.leading, col.key == .file ? BrowserMetrics.fileHeadLead : BrowserMetrics.cellPad)
                    .padding(.trailing, BrowserMetrics.cellPad)
                    .frame(width: col.width, alignment: col.trailing ? .trailing : .leading)
                    .frame(maxWidth: col.width == nil ? .infinity : nil, alignment: .leading)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Sort by \(col.title)")
            }
            Color.clear.frame(width: BrowserMetrics.moreWidth)
        }
        .frame(height: Theme.Layout.tableHead)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke) }
    }

    private func row(_ clip: Clip) -> some View {
        let selected = model.selectedIds.contains(clip.id)
        let offline = model.isOffline(clip)
        let ink = selected ? Theme.Text.primary : Theme.Text.secondary
        return HStack(spacing: 0) {
            fileCell(clip, selected: selected, offline: offline)
            cell(model.shot(clip), Self.columns[1], ink)
            cell(clip.durationS.map { String(format: "%.1f s", $0) } ?? "—", Self.columns[2], ink)
            cell(clip.fps.map { String(format: "%.2f", $0) } ?? "—", Self.columns[3], ink)
            cell(model.res(clip), Self.columns[4], ink)
            cell(clip.iso.map(String.init) ?? "—", Self.columns[5], ink)
            cell(shutter(clip), Self.columns[6], ink)
            cell(model.lens(clip), Self.columns[7], ink)
            cell(clip.deviceModel ?? "—", Self.columns[8], ink)
            cell(model.bytes(clip.fileSize), Self.columns[9], ink)
            more(clip, selected: selected)
        }
        .frame(height: Theme.Layout.rowHeight)
        .background(selected ? Theme.Accent.selection : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke) }
        .contentShape(Rectangle())
        .highPriorityGesture(TapGesture(count: 2).onEnded { model.preview(clip) })
        .onTapGesture { model.click(clip,
                                    command: NSEvent.modifierFlags.contains(.command),
                                    shift: NSEvent.modifierFlags.contains(.shift)) }
        .modifier(ClipDragSource(clip: clip))
        .contextMenu { ClipContextMenu(clip: clip, model: model) }
    }

    /// `.tr .fc`: grip, poster, name; an offline clip gets a scrim and the drive glyph on its poster
    /// and a `--warning` line saying what it cannot do.
    private func fileCell(_ clip: Clip, selected: Bool, offline: Bool) -> some View {
        let thumb = RoundedRectangle(cornerRadius: Theme.Radius.thumb, style: .continuous)
        return HStack(spacing: BrowserMetrics.fileGap) {
            GripDots()
                .foregroundStyle(selected ? Theme.Text.tertiary : .clear)
                .frame(width: BrowserMetrics.grip)
                .help("Drag onto a volume or folder to move")

            // No chip on the poster: at a 36 pt row it is three pixels of mush. The marker lives beside the
            // name, where there is room for a word.
            Poster(id: clip.id, version: model.posterVersion, matte: Theme.Surface.art, badge: nil)
                .frame(width: Theme.Layout.rowPosterWidth, height: BrowserMetrics.posterHeight)
                .overlay {
                    if offline {
                        ZStack {
                            Theme.Surface.artScrim
                            Image(systemName: "externaldrive.badge.xmark")
                                .font(BrowserMetrics.symbol(BrowserMetrics.offGlyph))
                                .foregroundStyle(Theme.Status.warning)
                        }
                    }
                }
                .clipShape(thumb)
                .overlay(thumb.strokeBorder(Theme.Surface.edge, lineWidth: Theme.Layout.stroke))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Theme.Space.xs) {
                    // Leading, not trailing: the name truncates to fill the column, so a chip after it
                    // gets pushed out of the cell entirely.
                    if model.proxiedIDs.contains(clip.id) {
                        Text("PROXY")
                            .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
                            .foregroundStyle(Theme.Status.badgeInk)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Theme.Status.badgeWash))
                            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .strokeBorder(Theme.Status.badgeEdge, lineWidth: Theme.Layout.stroke))
                            .fixedSize()
                            .help("A proxy is ready for this clip")
                    }
                    Text((clip.path as NSString).lastPathComponent)
                        .font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightMedium))
                        .tracking(Theme.Typography.tracking(Theme.Typography.fileTracking, size: Theme.Typography.body))
                        .foregroundStyle(Theme.Text.primary)
                        .lineLimit(1).truncationMode(.middle)
                }
                if clip.kind == .movie, let badge = clip.colourBadge {
                    // DirectLog: say what it was recorded as, in the row, because the file's own tags say
                    // something else entirely.
                    // Just the colour and the codec: "DirectLog" is the help text's job, and it does not fit.
                    Text("\(badge)\(clip.codec.map { " · \($0.uppercased())" } ?? "")")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(1)
                        .help("DirectLog, recorded as \(clip.colorSpace ?? "?") / \(clip.transfer ?? "?"). "
                              + "The development is baked in at capture, so it plays here with no decoder and no proxy.")
                }
                if offline {
                    HStack(spacing: Theme.Space.xxs) {
                        Image(systemName: "externaldrive.badge.xmark")
                            .font(BrowserMetrics.symbol(BrowserMetrics.subGlyph))
                        Text("\(clip.volume) · Offline · can’t play or move")
                    }
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Status.warning)
                    .lineLimit(1)
                    .help("\(clip.volume) is not connected")
                }
            }
        }
        .padding(.leading, BrowserMetrics.fileLead)
        .padding(.trailing, BrowserMetrics.cellPad)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cell(_ text: String, _ col: Column, _ ink: Color) -> some View {
        Text(text)
            // The mockup's `.screen{font-variant-numeric:tabular-nums}`.
            .font(Theme.Typography.system(Theme.Typography.callout).monospacedDigit())
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, BrowserMetrics.cellPad)
            .frame(width: col.width, alignment: col.trailing ? .trailing : .leading)
    }

    /// The mockup writes a fraction of a second as "1/100 s"; the model's shared formatter (also the
    /// inspector's) writes "1/100", and whole seconds already carry their unit.
    private func shutter(_ clip: Clip) -> String {
        let s = model.shutter(clip)
        return s.hasPrefix("1/") ? s + " s" : s
    }

    /// `.tr .mn`: the row's menu, the same one a right-click opens.
    private func more(_ clip: Clip, selected: Bool) -> some View {
        Menu {
            ClipContextMenu(clip: clip, model: model)
        } label: {
            Image(systemName: "ellipsis")
                .font(BrowserMetrics.symbol(BrowserMetrics.glyph, weight: .semibold))
                .foregroundStyle(selected ? Theme.Accent.text : Theme.Text.tertiary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: BrowserMetrics.moreWidth)
        .help("More actions")
    }

    // MARK: footer

    /// `.tfoot`
    private var footer: some View {
        HStack {
            Text("⌘A selects all \(model.clips.count) · Esc deselects · drag a row onto a volume or folder to move it")
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: Theme.Space.m)
            Text(sortDescription).lineLimit(1).fixedSize()
        }
        .font(Theme.Typography.system(Theme.Typography.caption))
        .foregroundStyle(Theme.Text.tertiary)
        .padding(.horizontal, BrowserMetrics.cellPad)
        .frame(height: BrowserMetrics.footHeight)
    }

    /// "Sorted by Shot, newest first": the column, and the direction in words that suit it.
    private var sortDescription: String {
        "Sorted by \(model.sortKey.label), \(model.sortKey.order(ascending: model.sortAscending))"
    }
}

extension SortKey {
    /// The column's name as the table header and the grid's sort button write it.
    var label: String {
        switch self {
        case .file: "File"; case .shot: "Shot"; case .duration: "Duration"; case .fps: "fps"
        case .resolution: "Resolution"; case .iso: "ISO"; case .shutter: "Shutter"; case .lens: "Lens"
        case .device: "Device"; case .size: "Size"
        }
    }

    /// The direction in words that suit the column: "newest first", "A to Z".
    func order(ascending up: Bool) -> String {
        switch self {
        case .file, .device: up ? "A to Z" : "Z to A"
        case .shot: up ? "oldest first" : "newest first"
        case .duration: up ? "shortest first" : "longest first"
        case .shutter: up ? "fastest first" : "slowest first"
        case .size: up ? "smallest first" : "largest first"
        case .fps, .resolution, .iso, .lens: up ? "lowest first" : "highest first"
        }
    }

    /// The library's sortable columns, in the table's order.
    static let libraryColumns: [SortKey] = [.file, .shot, .duration, .fps, .resolution, .iso, .shutter,
                                            .lens, .device, .size]
}
