import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The browser: toolbar, full-bleed stage, OSD strip, ledger
//
// Aperture (`design/overhaul/aperture/01-grid.html`, `02-list.html`): the toolbar carries the title and
// count, a mode dial, search, the colour look and Refresh. Below it the browser is full-bleed and black,
// with no card and no header block: filters live in a floating OSD strip at the top, and totals, the
// selection, jobs, the offline warning and the size slider in a floating status capsule at the foot. Both
// float in the Smoke material, the only blur in the app, and the pictures scroll beneath them.

/// The browser's literals. The phone pages still read the older names (their header, table and chips).
enum BrowserMetrics {
    static let toolbarInset: CGFloat = 9
    static let toolRadius: CGFloat = 8
    static let segThumbRadius: CGFloat = 6
    static let segPadding: CGFloat = 12
    static let segInset: CGFloat = 2
    static let glyph: CGFloat = 14
    static let switchWidth: CGFloat = 28
    static let switchHeight: CGFloat = 16
    static let switchKnob: CGFloat = 12
    static let togLead: CGFloat = 9
    static let togTrail: CGFloat = 10
    static let tbtnPadding: CGFloat = 10
    static let tbtnGap: CGFloat = 7
    /// `.search{width:250px}`
    static let searchWidth: CGFloat = 250
    static let trackHeight: CGFloat = 2
    static let thumb: CGFloat = 10
    static let sliderValueWidth: CGFloat = 42
    static let spinLine: CGFloat = 2
    static let headTop: CGFloat = 18
    static let headSide: CGFloat = 24
    static let titleFloor: CGFloat = 120
    static let titleWeight: CGFloat = 600
    static let titleLine: CGFloat = 30
    static let eyebrowLine: CGFloat = 14
    static let metaDrop: CGFloat = 4
    static let pagerDrop: CGFloat = 2
    static let smallButton: CGFloat = 26
    static let addHeight: CGFloat = 24
    static let chipClose: CGFloat = 16
    static let chipCloseGlyph: CGFloat = 10
    static let addGlyph: CGFloat = 11
    static let linkGlyph: CGFloat = 13
    static let sortGlyph: CGFloat = 12
    static let chipLead: CGFloat = 10
    static let addLead: CGFloat = 6
    static let addGap: CGFloat = 3
    static let filtersTop: CGFloat = 12
    static let filtersHeight: CGFloat = 30
    static let tableTop: CGFloat = 14
    static let tableSide: CGFloat = 8
    /// `.lrow` cell padding.
    static let cellPad: CGFloat = 4
    static let headGap: CGFloat = 3
    static let fileLead: CGFloat = 2
    static let fileGap: CGFloat = 8
    static let grip: CGFloat = 12
    static let posterHeight: CGFloat = 30
    static let offGlyph: CGFloat = 13
    static let subGlyph: CGFloat = 11
    static var fileHeadLead: CGFloat { 0 }
    static let footHeight: CGFloat = 34
    static let moreWidth: CGFloat = 24
    static let dockBottom: CGFloat = 8

    /// `.osd{left:12px;right:12px;top:9px;height:36px}`
    static let osdInset: CGFloat = 12
    static let osdTop: CGFloat = 9
    static let osdHeight: CGFloat = 36
    /// `.status{bottom:12px;height:34px}`
    static let statusBottom: CGFloat = 12
    static let statusHeight: CGFloat = 34
    /// `.sheet{padding:54px 8px 60px}`: where the pictures start and stop at rest.
    static let sheetTop: CGFloat = 54
    static let sheetBottom: CGFloat = 60
    static let sheetSide: CGFloat = 8
    /// The missing-files banner, under the OSD.
    static let bannerHeight: CGFloat = 34

    static func symbol(_ box: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: (box * 0.8).rounded(), weight: weight)
    }
}

/// How far the floating chrome reaches into the browser, so a scrolling view starts its pictures below the
/// OSD strip and stops them above the status capsule, and the pager counts only what is not under either.
struct ChromeInsets: Equatable {
    var top: CGFloat = BrowserMetrics.sheetTop
    var bottom: CGFloat = BrowserMetrics.sheetBottom
}

private struct ChromeInsetsKey: EnvironmentKey {
    static let defaultValue = ChromeInsets()
}

extension EnvironmentValues {
    var chromeInsets: ChromeInsets {
        get { self[ChromeInsetsKey.self] }
        set { self[ChromeInsetsKey.self] = newValue }
    }
}

// MARK: - Panels

/// What is left of a card in Aperture: a flat `--g2` panel on a hairline, 10 pt radius, no highlight and
/// no shadow. The phone pages and the empty inspector still draw their groups in it.
struct ThemeCard: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        content
            .clipShape(shape)
            .background(shape.fill(Theme.Surface.card))
            .overlay(shape.strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
    }
}

/// A control well: `--g0` inside a 1 pt hairline (`.search`, `.lut`, `.field`).
struct FieldWell: ViewModifier {
    var radius: CGFloat = BrowserMetrics.toolRadius
    var fill: Color = Theme.Surface.page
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
                   fill: Color = Theme.Surface.page,
                   edge: Color = Theme.Surface.hairline) -> some View {
        modifier(FieldWell(radius: radius, fill: fill, edge: edge))
    }
}

/// The hairline between two panes, which is also the handle that resizes one of them. It draws 1 pt and
/// takes the pointer across 7. The drag starts from the width the pane is drawn at and stays inside
/// `range`, which `PaneLayout.dragRange` sets to what fits, so the hairline tracks the pointer; `set`
/// records the result as the pane's remembered width.
struct PaneResizer: View {
    /// The pane's width as drawn now.
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    /// +1 when the pane is to the left of the hairline (dragging right grows it), −1 when to the right.
    let direction: CGFloat
    let set: (CGFloat) -> Void
    @State private var start: CGFloat?
    @State private var cursorPushed = false

    var body: some View {
        Rectangle()
            .fill(Theme.Surface.hairline)
            .frame(width: Theme.Layout.stroke)
            .overlay {
                Color.clear
                    .frame(width: 7)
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
                                set(min(max(origin + direction * drag.translation.width, range.lowerBound),
                                        range.upperBound))
                            }
                            .onEnded { _ in start = nil }
                    )
            }
    }
}

// MARK: - Toolbar

/// `.bar`: the title and count on the left (the sheet is the headline, not the title), the mode dial in
/// the centre, then search, the colour look and Refresh.
struct Toolbar: View {
    @ObservedObject var model: LibraryModel
    @State private var showColour = false
    @State private var showAbout = false

    /// How far the toolbar has given way to a narrow window: the search field shrinks to its floor first
    /// (inside every step), then the colour button drops its words, then the title gives up its count.
    private enum Fit: CaseIterable { case full, compact, minimal }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(.full)
            bar(.compact)
            bar(.minimal)
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(height: Theme.Layout.toolbarHeight)
        .frame(maxWidth: .infinity)
        .background(Theme.Surface.sidebar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
        }
    }

    private func bar(_ fit: Fit) -> some View {
        HStack(spacing: 16) {
            title(count: fit != .minimal)
                .layoutPriority(fit == .minimal ? -1 : 0)
            ToolbarButton(help: "Show every clip beneath the selected folder, not just its direct contents") {
                model.drillDown.toggle()
                model.applyFilters()
            } label: {
                Image(systemName: "list.bullet.indent").font(.system(size: 12.5))
                if fit != .minimal {
                    Text("Drill down")
                        .font(Theme.Typography.system(12.5))
                        .foregroundStyle(Theme.Text.secondary)
                }
                SwitchKnob(on: model.drillDown)
                if fit != .minimal {
                    Text(model.drillDown ? "On" : "Off")
                        .font(Theme.Typography.mono(10, weight: Theme.Typography.weightMedium))
                        .foregroundStyle(model.drillDown ? Theme.Text.primary : Theme.Text.tertiary)
                }
            }
            .fixedSize()
            Spacer(minLength: 0)
            ModeDial(mode: $model.mode)
                .fixedSize()
            Spacer(minLength: 0)
            SearchField(model: model, floor: fit == .full ? 220 : 150)
                .layoutPriority(1)
            Rectangle().fill(Theme.Surface.hairline).frame(width: Theme.Layout.stroke, height: 20)
            colourButton(words: fit == .full)
            RefreshButton(model: model)
                .fixedSize()
        }
    }

    /// `.bar h1` and `.count`.
    private func title(count: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(scopeTitle)
                .font(Theme.Typography.display(15))
                .tracking(Theme.Typography.tracking(-0.01, size: 15))
                .foregroundStyle(Theme.Text.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            if count, let shown = countText {
                shown
                    .font(Theme.Typography.mono(11))
                    .foregroundStyle(Theme.Text.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// The scope as a title: "All clips", "Picks", a volume, or "VAULT › 20251213" for a folder.
    private var scopeTitle: String {
        if let drive = model.pendingDrive { return model.displayVolume(drive) }
        if let serial = model.selectedPhone {
            return model.offloadDevices.first { $0.serial == serial }.map(LibraryModel.phoneName) ?? "Phone"
        }
        if let folder = model.selectedFolder {
            let volume = model.volumeName(forFolder: folder).map(model.displayVolume)
            let name = (folder as NSString).lastPathComponent
            return volume.map { $0 == name ? name : "\($0) › \(name)" } ?? name
        }
        if let volume = model.selectedVolume { return model.displayVolume(volume) }
        return model.filterFlag == 1 ? "Picks" : "All clips"
    }

    /// `<b>9</b> / 1,166`: how many the view shows of the library.
    private var countText: Text? {
        if model.pendingDrive != nil { return Text("NOT CATALOGUED") }
        if model.selectedPhone != nil {
            // MotionCam's count; stock items in view are named apart, never added to it.
            let tally = PhoneGallery.tally(model.phoneVisibleClips)
            let stock = tally.stock > 0 ? Text(" · ") + Text("\(tally.stock)").foregroundStyle(Theme.Text.secondary) + Text(" STOCK")
                                        : Text("")
            return Text("\(tally.motionCam)").foregroundStyle(Theme.Text.secondary) + Text(" ON PHONE") + stock
        }
        let shown = model.mode == .calendar ? model.dayScope.count : model.clips.count
        return Text(shown.formatted()).foregroundStyle(Theme.Text.secondary)
            + Text(" / \(model.allClips.count.formatted())")
    }

    /// `.tb` with `half` and the look in mono — for the clip in front, whose transfer it names (an ARRI file is
    /// not "Apple Log"), or the user look playing on MCRAW. The primary click opens the look picker; the old
    /// explanation lives on the context menu.
    private func colourButton(words: Bool) -> some View {
        ToolbarButton(help: "Look: \(model.colourLookName). Click to choose a look; playback only.") {
            showColour = true
        } label: {
            Image(systemName: "circle.lefthalf.filled").font(.system(size: 12.5))
            if words {
                // Capped: the button is fixed-size, and a long look name would shove the search field aside.
                let name = model.colourLookName
                Text((name.count > 24 ? String(name.prefix(23)) + "…" : name).uppercased())
                    .font(Theme.Typography.mono(11))
                    .tracking(Theme.Typography.tracking(0.04, size: 11))
                    .foregroundStyle(Theme.Text.primary)
            }
        }
        .fixedSize()
        .popover(isPresented: $showColour, arrowEdge: .bottom) {
            LookPicker(model: model) { showColour = false }
        }
        .background(Color.clear.popover(isPresented: $showAbout, arrowEdge: .bottom) { ColourPanel(model: model) })
        .contextMenu {
            Button("Manage Looks…") { model.showLookLibrary = true }
            Button("About the colour transform…") { showAbout = true }
        }
    }
}

/// `.tb`: a quiet toolbar button that lifts to `--g3` under the pointer.
struct ToolbarButton<Label: View>: View {
    var help: String
    let action: () -> Void
    @ViewBuilder var label: Label
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) { label }
                .font(Theme.Typography.system(12.5))
                .foregroundStyle(hover ? Theme.Text.primary : Theme.Text.secondary)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hover ? Theme.Surface.field : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// Refresh ⌘R, and while it runs, how far it has got.
private struct RefreshButton: View {
    @ObservedObject var model: LibraryModel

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
        ToolbarButton(help: "Index new clips and folders on every mounted volume (⌘R)") {
            model.refreshLibrary()
        } label: {
            if model.refreshing {
                Spinner(size: 12, line: 1.5)
                Text(progress ?? "…")
                    .font(Theme.Typography.mono(11))
                    .foregroundStyle(Theme.Text.primary)
            } else {
                Image(systemName: "arrow.clockwise").font(.system(size: 12.5))
            }
        }
    }
}

/// `.sw`: the switch the phone page's options use. White when on, graphite when off.
struct SwitchKnob: View {
    let on: Bool

    var body: some View {
        let inset = (BrowserMetrics.switchHeight - BrowserMetrics.switchKnob) / 2
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(on ? Theme.Text.primary : Theme.Surface.page)
            if !on { Capsule().strokeBorder(Theme.Control.controlEdge, lineWidth: Theme.Layout.stroke) }
            Circle()
                .fill(on ? Theme.Surface.page : Theme.Control.controlEdge)
                .frame(width: BrowserMetrics.switchKnob, height: BrowserMetrics.switchKnob)
                .padding(inset)
        }
        .frame(width: BrowserMetrics.switchWidth, height: BrowserMetrics.switchHeight)
    }
}

/// A hairline ring with a white half turning on it.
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

/// `.search` / `.search.active`: `--g0` on a hairline; with a query, the hairline lifts and a clear button
/// appears.
private struct SearchField: View {
    @ObservedObject var model: LibraryModel
    /// The narrowest the field is drawn; it grows to `.search{width:250px}` (272 active) when there is room.
    var floor: CGFloat = BrowserMetrics.searchWidth

    var body: some View {
        let active = !model.search.isEmpty
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(active ? Theme.Text.secondary : Theme.Text.tertiary)
            TextField("", text: $model.search,
                      prompt: Text("Search file, lens, device, folder").foregroundStyle(Theme.Text.tertiary))
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.Text.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .onSubmit { model.applyFilters() }
                .onChange(of: model.search) { model.applyFilters() }
            if active {
                Button {
                    model.search = ""
                    model.applyFilters()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Theme.Text.tertiary)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Theme.Surface.field))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Clear the search")
            }
        }
        .font(Theme.Typography.system(12.5))
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(minWidth: floor, idealWidth: active ? 272 : BrowserMetrics.searchWidth,
               maxWidth: active ? 272 : BrowserMetrics.searchWidth)
        .frame(height: Theme.Layout.searchHeight)
        .fieldWell(radius: 8, fill: Theme.Surface.page, edge: active ? Theme.Control.scale : Theme.Surface.hairline)
    }
}

// MARK: - Colour panel

struct ColourPanel: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MonoLabel(text: "Look", size: 10, tracking: 0.12)

            Text("Standard")
                .font(Theme.Typography.display(15))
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

// MARK: - Pager

/// Which clips are on screen, so the status capsule can say "1–24 of 312" and step a screenful at a time.
/// Held, not observed, by the browser: only the pager control and the scrolling views read it.
///
/// The rows are given explicitly — where each starts in the clip order, its top and its height — because
/// neither view has a fixed pitch any more: the contact sheet's justified rows hold a varying number of
/// clips at varying heights, and the ledger puts a day heading between groups.
@MainActor
final class TablePager: ObservableObject {
    struct Row: Equatable {
        let start: Int
        let top: CGFloat
        let height: CGFloat
    }

    @Published private(set) var first = 0
    @Published private(set) var last = 0
    @Published private(set) var count = 0
    /// A clip the view should bring to the top; it clears this once it has.
    @Published var target: Int?

    /// The content's y at the top of the visible band (below the OSD), and the band's height.
    private var offset: CGFloat = 0
    private var viewport: CGFloat = 0
    private var rows: [Row] = []

    func layout(rows: [Row]) {
        guard rows != self.rows else { return }
        self.rows = rows
        update()
    }

    func update(offset: CGFloat? = nil, viewport: CGFloat? = nil, count: Int? = nil) {
        if let offset { self.offset = max(0, offset) }
        if let viewport { self.viewport = viewport }
        let n = count ?? self.count
        guard !rows.isEmpty, n > 0 else {
            if first != 0 { first = 0 }
            if last != 0 { last = 0 }
            if n != self.count { self.count = n }
            return
        }
        // The first row at least half on screen; the last row wholly on screen, and at least the first.
        let top = self.offset, bottom = self.offset + self.viewport
        var fr = rows.firstIndex { $0.top + $0.height / 2 >= top } ?? (rows.count - 1)
        fr = min(fr, rows.count - 1)
        var lr = fr
        while lr + 1 < rows.count, rows[lr + 1].top + rows[lr + 1].height <= bottom + 0.5 { lr += 1 }
        let f = min(rows[fr].start, max(0, n - 1))
        let l = min(n, lr + 1 < rows.count ? rows[lr + 1].start : n)
        if f != first { first = f }
        if l != last { last = l }
        if n != self.count { self.count = n }
    }

    var canGoBack: Bool { first > 0 }
    var canGoForward: Bool { last < count }
    func back() { target = max(0, first - max(1, last - first)) }
    func forward() { target = min(last, max(0, count - 1)) }
}

/// `‹ 1–24 › of 312`: the pager, in the status capsule's mono.
struct PagerControl: View {
    @ObservedObject var pager: TablePager

    var body: some View {
        HStack(spacing: 4) {
            step("chevron.left", enabled: pager.canGoBack, help: "Previous screenful") { pager.back() }
            (Text(pager.count == 0 ? "0" : "\(pager.first + 1)–\(pager.last)")
                .foregroundStyle(Theme.Text.primary)
             + Text(" OF \(pager.count.formatted())"))
                .fixedSize()
            step("chevron.right", enabled: pager.canGoForward, help: "Next screenful") { pager.forward() }
        }
    }

    private func step(_ glyph: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(enabled ? Theme.Text.secondary : Theme.Text.tertiary.opacity(0.5))
                .frame(width: 16, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(enabled)
        .help(help)
    }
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
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11))
                .foregroundStyle(Theme.Status.warning)
            Text(title.uppercased())
                .font(Theme.Typography.mono(10.5, weight: Theme.Typography.weightMedium))
                .tracking(Theme.Typography.tracking(0.05, size: 10.5))
                .foregroundStyle(Theme.Status.warning)
            Text("Deleted or moved outside MCVault. Refresh the disk to pick up anything still there.")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.tertiary)
                .lineLimit(1)
            Spacer(minLength: 8)
            OSDButton(key: model.showMissing ? "Hide" : "Show", help: "Show or hide the missing rows") {
                model.showMissing.toggle()
                model.applyFilters()
            }
            OSDButton(key: "Remove from library…", help: "Remove these rows from the library") {
                model.missingRemoval = MissingRemoval(volume: model.selectedVolume, clips: model.missingHere)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: BrowserMetrics.bannerHeight)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Glass.solidFill))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(Theme.Status.warningEdge, lineWidth: Theme.Layout.stroke))
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - The stage

/// `.browser`: full-bleed, black, no card and no header block. The view (contact sheet, ledger or month)
/// fills it; the OSD strip floats at the top and the status capsule at the foot.
struct BrowserCard: View {
    @ObservedObject var model: LibraryModel
    @State private var pager = TablePager()
    @State private var showSave = false
    @State private var newViewName = ""

    /// Nothing scrolls beneath the chrome on these, so the Smoke drops its blur (`.smoke.solid`).
    private var solidChrome: Bool {
        model.mode == .calendar || isEmpty || model.pendingDrive != nil || model.selectedPhone != nil
    }
    private var isEmpty: Bool { model.mode == .calendar ? model.dayScope.isEmpty : model.clips.isEmpty }
    private var library: Bool { model.pendingDrive == nil && model.selectedPhone == nil }

    var body: some View {
        let banner = library && model.missingHere > 0
        let insets = ChromeInsets(top: BrowserMetrics.sheetTop + (banner ? BrowserMetrics.bannerHeight + 6 : 0),
                                  bottom: BrowserMetrics.sheetBottom)
        ZStack(alignment: .top) {
            // Black behind pictures and the month (`--matte`); the ledger sits on `--g0`.
            (model.mode != .list && library && !isEmpty ? Theme.Surface.matte : Theme.Surface.page)
            content
                .environment(\.chromeInsets, insets)
            if library {
                OSDStrip(model: model, solid: solidChrome, onSave: { newViewName = ""; showSave = true })
                    .padding(.horizontal, BrowserMetrics.osdInset)
                    .padding(.top, BrowserMetrics.osdTop)
                if banner {
                    MissingBanner(model: model)
                        .padding(.horizontal, BrowserMetrics.osdInset)
                        .padding(.top, BrowserMetrics.sheetTop)
                }
            }
            ActivityDock(model: model, pager: library && model.mode != .calendar ? pager : nil, solid: solidChrome)
                .padding(.horizontal, BrowserMetrics.osdInset)
                .padding(.bottom, BrowserMetrics.statusBottom)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        // Every view that draws a clip at its true aspect (sheet, ledger thumbnails, the calendar's
        // drawer, the bulk viewfinder, the Send sheet) reads the same cache; read the library's posters once.
        .onAppear { PosterAspects.shared.prime(model.allClips, version: model.posterVersion) }
        .onChange(of: model.allClips.count) { PosterAspects.shared.prime(model.allClips, version: model.posterVersion) }
        .onChange(of: model.posterVersion) { PosterAspects.shared.prime(model.allClips, version: model.posterVersion) }
        .alert("Save view", isPresented: $showSave) {
            TextField("Collection name", text: $newViewName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.saveCurrentView(named: newViewName) }
        } message: {
            Text("Stores the current filters, sort order and view mode.")
        }
    }

    @ViewBuilder private var content: some View {
        if let drive = model.pendingDrive {
            // A drive that is not in the library has no clips to filter, so it gets a page instead.
            DriveIntro(name: model.displayVolume(drive),
                       scanned: model.scannedEmpty.contains(drive),
                       scanning: model.scanningVolume == drive,
                       progress: model.refreshProgress,
                       failure: model.driveScanFailure?.volume == drive
                           ? model.driveScanFailure?.message : nil,
                       onRefresh: { model.catalogueDrive(drive) })
                .padding(.bottom, BrowserMetrics.sheetBottom)
        } else if model.selectedPhone != nil {
            PhoneBrowserView(model: model)
                .padding(.bottom, BrowserMetrics.sheetBottom - BrowserMetrics.statusBottom)
        } else if isEmpty {
            // The calendar draws every clip but the Day filter's, so a picked day with nothing on it still
            // shows the month to pick another from.
            EmptyState(onChooseFolder: { model.catalogueFolder() })
                .padding(.top, BrowserMetrics.sheetTop)
                .padding(.bottom, BrowserMetrics.sheetBottom)
        } else {
            switch model.mode {
            case .list: ClipTable(model: model, pager: pager)
            case .grid: ClipGrid(model: model, pager: pager)
            case .calendar: CalendarView(model: model)
            }
        }
    }
}

/// The phone page's header (title, count, pager): the title block, the count beside it, and the controls
/// at the far end, bottom-aligned, `spacing` apart. On one row while the title still gets `titleFloor`;
/// a narrower box gives way a row at a time. Nothing is pushed out.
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

// MARK: - OSD strip

/// `.osd`: the filters as mono readouts (`FORMAT ALL · DEVICE ALL · LENS ALL · FPS ALL · RATING ANY ·
/// FLAG ANY · + MORE`), then the view's settings at the far end (`SUBFOLDERS ON · SORT SHOT ↓ · SAVE
/// VIEW`, or in the calendar the month). An active filter reads white with a clear ×, never orange.
/// Every filter the old chip bar offered is here: the six the design names inline, the rest under + MORE,
/// and any of those that is set comes inline too so it can be read and cleared.
struct OSDStrip: View {
    @ObservedObject var model: LibraryModel
    var solid = false
    let onSave: () -> Void

    /// One of the eleven filters, reduced to what the strip draws.
    private struct Spec: Identifiable {
        let name: String
        /// The OSD's key for it, shorter than the name.
        let key: String
        let any: String
        /// The active value; nil when the filter is "any".
        let value: String?
        let options: [(label: String, pick: () -> Void)]
        let clear: () -> Void
        /// Drawn inline even when unset.
        let primary: Bool
        var id: String { name }
    }

    private var specs: [Spec] {
        let m = model
        func set(_ change: @escaping () -> Void) -> () -> Void { { change(); m.applyFilters() } }
        return [
            // Several formats in one library: this is the facet that separates them. Stock-camera video and
            // stills are choices of their own, never folded into DirectLog.
            Spec(name: "Media", key: "Format", any: "All",
                 value: m.filterFormat.map(ClipFormat.facet),
                 options: [MediaFormat.mcraw, .directLog, .blackmagic, .mlv, .stockMovie, .still].map { f in
                     (ClipFormat.facet(f), set { m.filterFormat = f })
                 },
                 clear: set { m.filterFormat = nil }, primary: true),
            Spec(name: "Device", key: "Device", any: "All", value: m.filterDevice,
                 options: m.deviceOptions.map { d in (d, set { m.filterDevice = d }) },
                 clear: set { m.filterDevice = nil }, primary: true),
            Spec(name: "Lens", key: "Lens", any: "All", value: m.filterLens.map { String(format: "%.0f mm", $0) },
                 options: m.lensOptions.map { l in (String(format: "%.0f mm", l), set { m.filterLens = l }) },
                 clear: set { m.filterLens = nil }, primary: true),
            Spec(name: "Frame rate", key: "FPS", any: "All", value: m.filterFPS.map { String(format: "%.2f", $0) },
                 options: m.fpsOptions.map { f in (String(format: "%.2f fps", f), set { m.filterFPS = f }) },
                 clear: set { m.filterFPS = nil }, primary: true),
            Spec(name: "Rating", key: "Rating", any: "Any", value: m.filterMinRating > 0 ? "\(m.filterMinRating)+ ★" : nil,
                 options: (1 ... 5).map { n in (String(repeating: "★", count: n), set { m.filterMinRating = n }) },
                 clear: set { m.filterMinRating = 0 }, primary: true),
            Spec(name: "Flag", key: "Flag", any: "Any", value: m.filterFlag.map { $0 == 1 ? "Picks" : "Rejects" },
                 options: [("Picks", set { m.filterFlag = 1 }), ("Rejects", set { m.filterFlag = -1 })],
                 clear: set { m.filterFlag = nil }, primary: true),
            Spec(name: "Resolution", key: "Res", any: "All", value: m.filterResolution,
                 options: m.resolutionOptions.map { r in (r, set { m.filterResolution = r }) },
                 clear: set { m.filterResolution = nil }, primary: false),
            Spec(name: "Tag", key: "Tag", any: "Any", value: m.filterTag,
                 options: m.tagCounts.prefix(30).map { t in ("\(t.tag)  \(t.count)", set { m.filterTag = t.tag }) },
                 clear: set { m.filterTag = nil }, primary: false),
            // Not a facet with a list of values: a clip either holds a mount or it does not, and the
            // point of the filter is to leave only the rows you can unmount.
            Spec(name: "Mounted", key: "Mounted", any: "Any", value: m.filterMountedOnly ? "\(m.mountCount)" : nil,
                 options: [("Only mounted", set { m.filterMountedOnly = true })],
                 clear: set { m.filterMountedOnly = false }, primary: false),
            // Filter rather than label: the question is "what still needs a proxy".
            Spec(name: "Proxies", key: "Proxy", any: "Any", value: m.filterProxy.map { $0 ? "Only" : "None" } ?? nil,
                 options: [("Only with a proxy", set { m.filterProxy = true }),
                           ("Only without one", set { m.filterProxy = false })],
                 clear: set { m.filterProxy = nil }, primary: false),
            // A day is picked in the calendar; there is no list of days to choose from here.
            Spec(name: "Day", key: "Day", any: "Any", value: m.filterDay.map { Self.dayFormat.string(from: $0) },
                 options: [], clear: set { m.filterDay = nil }, primary: false),
        ]
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM"
        return f
    }()

    /// How much of the strip is drawn inline: everything; then only the set filters (the rest in + MORE);
    /// then the settings at the far end lose their keys.
    private enum Fit: CaseIterable { case full, activeOnly, tight }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip(.full)
            strip(.activeOnly)
            strip(.tight)
        }
        .padding(.horizontal, 6)
        .frame(height: BrowserMetrics.osdHeight)
        .frame(maxWidth: .infinity)
        .smoke(solid: solid)
    }

    private func strip(_ fit: Fit) -> some View {
        let all = specs
        let inline = all.filter { fit == .full ? ($0.primary || $0.value != nil) : $0.value != nil }
        let more = all.filter { !inline.map(\.name).contains($0.name) }
        let active = all.contains { $0.value != nil }
        return HStack(spacing: 2) {
            ForEach(inline) { spec in
                OSDButton(key: spec.key, value: spec.value ?? spec.any, active: spec.value != nil,
                          help: spec.value == nil ? "Filter by \(spec.name.lowercased())"
                                                  : "Change the \(spec.name.lowercased()) filter") {
                    open(spec)
                } clear: { spec.clear() }
            }
            if !more.isEmpty {
                OSDButton(key: "+ More", help: "More filters: " + more.map(\.name).joined(separator: ", ")) {
                    PopupMenu.show(more.map { spec in (label: spec.name, pick: { open(spec, deferred: true) }) })
                }
            }
            if active {
                OSDButton(key: "Clear", help: "Clear every filter") { clearAll() }
            }
            Spacer(minLength: 8)
            trailing(fit)
        }
    }

    /// The settings at the far end: the calendar's month, or Subfolders, Sort and Save view.
    @ViewBuilder private func trailing(_ fit: Fit) -> some View {
        if model.mode == .calendar {
            OSDButton(key: "‹", help: "Previous month") { shiftMonth(-1) }
            Text(CalendarFormat.monthShort.string(from: model.calendarMonth).uppercased())
                .font(Theme.Typography.mono(10.5))
                .tracking(Theme.Typography.tracking(0.08, size: 10.5))
                .foregroundStyle(Theme.Text.primary)
                .padding(.horizontal, 6)
                .fixedSize()
            OSDButton(key: "›", help: "Next month") { shiftMonth(1) }
            OSDDivider().padding(.horizontal, 4)
            OSDButton(key: "Today", help: "Show this month") { model.calendarMonth = LibraryModel.monthStart(Date()) }
        } else {
            OSDButton(key: fit == .tight ? "Sub" : "Subfolders", value: model.drillDown ? "On" : "Off",
                      help: "Show every clip beneath the selected folder, not just its direct contents") {
                model.drillDown.toggle(); model.applyFilters()
            }
            OSDDivider().padding(.horizontal, 4)
            OSDButton(key: "Sort", value: "\(fit == .tight ? "" : model.sortKey.title + " ")\(model.sortAscending ? "↑" : "↓")",
                      help: "Sorted by \(model.sortKey.label), \(model.sortKey.order(ascending: model.sortAscending))") {
                PopupMenu.show(SortKey.libraryColumns.map { key in
                    let title = key == model.sortKey
                        ? "\(key.label) — \(key.order(ascending: !model.sortAscending))"
                        : key.label
                    return (title, { model.toggleSort(key) })
                })
            }
            if fit != .tight {
                OSDButton(key: "Save view", help: "Save the current filters, sort and view as a named collection",
                          action: onSave)
            }
        }
    }

    /// Clicking a filter offers its values (with "Any …" first when it is set). Day opens the calendar,
    /// which is where a day is picked.
    private func open(_ spec: Spec, deferred: Bool = false) {
        let show = {
            if spec.name == "Day" { model.mode = .calendar; return }
            guard !spec.options.isEmpty else { return }
            if spec.value != nil {
                PopupMenu.show([("Any \(spec.name.lowercased())", spec.clear)], then: spec.options)
            } else {
                PopupMenu.show(spec.options)
            }
        }
        // From inside + MORE's menu the second menu has to wait for the first to close.
        if deferred { DispatchQueue.main.async(execute: show) } else { show() }
    }

    private func clearAll() {
        model.filterDevice = nil; model.filterLens = nil
        model.filterFPS = nil; model.filterResolution = nil; model.filterDay = nil
        model.filterTag = nil; model.filterMinRating = 0; model.filterFlag = nil
        model.filterMountedOnly = false
        model.filterProxy = nil
        model.filterFormat = nil
        model.applyFilters()
    }

    private func shiftMonth(_ months: Int) {
        model.calendarMonth = Calendar.current.date(byAdding: .month, value: months, to: model.calendarMonth)
            ?? model.calendarMonth
    }
}

/// Lays its subviews out left to right at their own sizes, `spacing` apart and centred in rows of
/// `rowHeight`, starting a new row when the next one would not fit. A subview marked `Trailing` sits at
/// the right-hand end of the last row (at least `trailingGap` after the others), or of a row of its own.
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
/// title on macOS, which would drop an OSD button's two-tone "DEVICE  GALAXY S25 ULTRA"; a plain button
/// that opens this keeps the label exactly as drawn.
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

// MARK: - Ledger

/// `.lhead`, `.lgroup`, `.lrow`: the list as a ledger. Mono columns that align by construction, the full
/// file name (a whole `20260627_200940_1x_awg3_logC3.mov` fits), a true-aspect thumbnail, and, while the
/// list is sorted by Shot, a heading for each shooting day with its sums. The selected row takes the 13%
/// orange wash, an orange name and white crop marks round its thumbnail — the grid's selection language.
/// Hovering a row offers Pick and Reject on the row itself.
struct ClipTable: View {
    @ObservedObject var model: LibraryModel
    let pager: TablePager
    @Environment(\.chromeInsets) private var insets

    /// One spec for header and rows, so the two cannot drift apart.
    struct Column {
        let key: SortKey?
        let title: String
        let width: CGFloat?          // nil = flexible (File)
        let trailing: Bool
    }

    /// `.lhead`/`.lrow`'s `grid-template-columns`, extended to every column the list has always had.
    static let columns: [Column] = [
        .init(key: .file, title: "File", width: nil, trailing: false),
        .init(key: nil, title: "Format", width: 48, trailing: false),
        .init(key: .shot, title: "Shot", width: 90, trailing: false),
        .init(key: .duration, title: "Dur", width: 56, trailing: true),
        .init(key: .fps, title: "FPS", width: 48, trailing: true),
        .init(key: .resolution, title: "Res", width: 78, trailing: true),
        .init(key: .iso, title: "ISO", width: 40, trailing: true),
        .init(key: .shutter, title: "Shutter", width: 58, trailing: true),
        .init(key: .lens, title: "Lens", width: 52, trailing: true),
        .init(key: .device, title: "Device", width: 94, trailing: false),
        .init(key: .size, title: "Size", width: 68, trailing: true),
    ]
    /// `#` and the thumbnail before File.
    static let indexWidth: CGFloat = 34
    static let thumbWidth: CGFloat = 60
    static let rowHeight: CGFloat = Theme.Layout.rowHeight
    static let groupHeight: CGFloat = 40

    /// The narrowest File is drawn (about 25 mono characters, still middle-truncated).
    static let fileFloor: CGFloat = 200
    /// The ledger's natural width: every fixed column, the ⋯ column, and File at its floor. Narrower than
    /// this, header and rows scroll sideways together rather than squeezing a column.
    static let naturalWidth: CGFloat =
        indexWidth + thumbWidth + columns.compactMap(\.width).reduce(0, +) + BrowserMetrics.moreWidth
        + fileFloor + 2 * BrowserMetrics.tableSide
    /// The browser that holds the ledger at its natural width; `PaneLayout` yields the panes to it.
    static var naturalCardWidth: CGFloat { naturalWidth }

    private struct OffsetKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }

    /// A day heading or a clip, in the order the ledger draws them.
    private enum Entry: Identifiable {
        case group(LedgerGroup)
        case row(Clip, index: Int)
        var id: String {
            switch self {
            case .group(let g): "g\(g.key)"
            case .row(let c, _): "c\(c.id)"
            }
        }
    }

    /// Consecutive clips shot on one day, while the ledger is sorted by Shot.
    struct LedgerGroup {
        let key: String
        let day: Date?
        let clips: ArraySlice<Clip>
    }

    private var groups: [LedgerGroup]? {
        guard model.sortKey == .shot else { return nil }
        let cal = Calendar.current
        var out: [LedgerGroup] = []
        var start = 0
        func dayOf(_ c: Clip) -> Date? { c.shotAt.map { cal.startOfDay(for: Date(timeIntervalSince1970: $0)) } }
        let clips = model.clips
        while start < clips.count {
            let day = dayOf(clips[start])
            var end = start + 1
            while end < clips.count, dayOf(clips[end]) == day { end += 1 }
            out.append(LedgerGroup(key: "\(day.map { Int($0.timeIntervalSince1970) } ?? -1)-\(start)",
                                   day: day, clips: clips[start ..< end]))
            start = end
        }
        return out
    }

    private func entries(_ groups: [LedgerGroup]?) -> [Entry] {
        guard let groups else { return model.clips.enumerated().map { .row($0.element, index: $0.offset) } }
        var out: [Entry] = []
        out.reserveCapacity(model.clips.count + groups.count)
        for g in groups {
            out.append(.group(g))
            for (i, c) in zip(g.clips.indices, g.clips) { out.append(.row(c, index: i)) }
        }
        return out
    }

    /// The pager's rows: where each clip row sits, with the day headings counted in.
    private func pagerRows(_ groups: [LedgerGroup]?) -> [TablePager.Row] {
        var rows: [TablePager.Row] = []
        rows.reserveCapacity(model.clips.count)
        var y = Self.headHeight
        if let groups {
            for g in groups {
                y += Self.groupHeight
                for i in g.clips.indices {
                    rows.append(.init(start: i, top: y, height: Self.rowHeight))
                    y += Self.rowHeight
                }
            }
        } else {
            for i in model.clips.indices {
                rows.append(.init(start: i, top: y, height: Self.rowHeight))
                y += Self.rowHeight
            }
        }
        return rows
    }

    static let headHeight: CGFloat = Theme.Layout.tableHead

    var body: some View {
        let groups = groups
        GeometryReader { box in
            let width = max(box.size.width, Self.naturalWidth)
            let scrolls = width > box.size.width
            ScrollView(.horizontal) {
                rows(groups, band: box.size.height - insets.top - insets.bottom)
                    .frame(width: width, height: box.size.height)
            }
            .scrollDisabled(!scrolls)
            .scrollIndicators(scrolls ? .automatic : .never)
        }
        .background(Theme.Surface.page)
    }

    // MARK: rows

    private func rows(_ groups: [LedgerGroup]?, band: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: []) {
                    header
                    ForEach(entries(groups)) { entry in
                        switch entry {
                        case .group(let g): groupHead(g)
                        case .row(let clip, let index):
                            ClipLedgerRow(clip: clip, index: index, model: model)
                        }
                    }
                    footer
                }
                .padding(.horizontal, BrowserMetrics.tableSide)
                .modifier(ClipDragContainer(model: model))
                .background(GeometryReader { g in
                    Color.clear.preference(key: OffsetKey.self, value: g.frame(in: .named("clipTable")).minY)
                })
            }
            // The OSD and status capsule float over the ledger; the rows start below one and stop above
            // the other at rest, and scroll beneath both.
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: insets.top) }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: insets.bottom) }
            .scrollIndicators(.never)
            .onPreferenceChange(OffsetKey.self) { minY in
                pager.update(offset: insets.top - minY, viewport: band, count: model.clips.count)
            }
            .onAppear {
                pager.layout(rows: pagerRows(groups))
                pager.update(viewport: band, count: model.clips.count)
            }
            .onChange(of: band) { pager.update(viewport: band) }
            .onChange(of: model.clips.map(\.id)) {
                pager.layout(rows: pagerRows(self.groups))
                pager.update(count: model.clips.count)
            }
            .onChange(of: model.sortKey) { pager.layout(rows: pagerRows(self.groups)) }
            .onReceive(pager.$target) { target in
                guard let target, model.clips.indices.contains(target) else { return }
                proxy.scrollTo("c\(model.clips[target].id)", anchor: .top)
                pager.target = nil
            }
            // A culling keystroke or an arrow moves the cursor; keep the row it lands on in view.
            .onChange(of: model.scrollRequest) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo("c\(id)", anchor: .center) }
                model.scrollRequest = nil
            }
        }
        .coordinateSpace(name: "clipTable")
        .dropDestination(for: URL.self) { urls, _ in model.dropImport(urls) }
    }

    // MARK: header

    /// `.lhead`: mono 9.5, the sorted column in white with its arrow.
    private var header: some View {
        HStack(spacing: 0) {
            Text("#").frame(width: Self.indexWidth, alignment: .leading).padding(.leading, 4)
            Color.clear.frame(width: Self.thumbWidth)
            ForEach(Array(Self.columns.enumerated()), id: \.offset) { _, col in
                let on = col.key != nil && model.sortKey == col.key
                let title = col.title.uppercased() + (on ? (model.sortAscending ? " ↑" : " ↓") : "")
                Group {
                    if let key = col.key {
                        Button { model.toggleSort(key) } label: {
                            Text(title)
                                .foregroundStyle(on ? Theme.Text.primary : Theme.Text.tertiary)
                                .frame(maxWidth: .infinity, alignment: col.trailing ? .trailing : .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Sort by \(col.title)")
                    } else {
                        Text(title).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, BrowserMetrics.cellPad)
                .frame(width: col.width)
                .frame(maxWidth: col.width == nil ? .infinity : nil)
            }
            Color.clear.frame(width: BrowserMetrics.moreWidth)
        }
        .font(Theme.Typography.mono(9.5))
        .tracking(Theme.Typography.tracking(0.1, size: 9.5))
        .foregroundStyle(Theme.Text.tertiary)
        .lineLimit(1)
        .frame(height: Self.headHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke) }
    }

    /// `.lgroup`: the day in SF Pro Display with its mono sums, and what it was shot on at the far end.
    private func groupHead(_ g: LedgerGroup) -> some View {
        let clips = Array(g.clips)
        let frames = clips.reduce(0) { $0 + $1.videoFrames }
        let secs = clips.reduce(0.0) { $0 + ($1.durationS ?? 0) }
        let devices = Array(Set(clips.compactMap(\.deviceModel))).sorted()
        let lenses = ShootingDays.lenses(clips)
        let kinds = ClipFormat.order.filter { f in clips.contains { $0.format == f } }.map(ClipFormat.plural)
        let right = (kinds + devices.prefix(2) + [lenses].compactMap { $0 }).joined(separator: " · ")
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let day = g.day {
                (Text(CalendarFormat.weekday.string(from: day) + " ")
                 + Text(CalendarFormat.dayMonthYear.string(from: day)).foregroundStyle(Theme.Text.tertiary).fontWeight(.medium))
                    .font(Theme.Typography.display(13))
                    .foregroundStyle(Theme.Text.primary)
            } else {
                (Text("Date ") + Text("—").foregroundStyle(Theme.Text.tertiary))
                    .font(Theme.Typography.display(13))
                    .foregroundStyle(Theme.Text.primary)
            }
            MonoLabel(text: "\(clips.count) clip\(clips.count == 1 ? "" : "s") · \(frames.formatted()) fr · "
                      + String(format: "%.1f s", secs), size: 10, tracking: 0.08)
            Spacer(minLength: 8)
            MonoLabel(text: right, size: 10, tracking: 0.08)
                .truncationMode(.tail)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.top, 16)
        .frame(height: Self.groupHeight, alignment: .top)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke) }
    }

    /// `.lfoot`
    private var footer: some View {
        HStack {
            Text("⌘A SELECTS ALL \(model.clips.count.formatted()) · ESC DESELECTS · DRAG ROWS ONTO A VOLUME OR FOLDER TO MOVE")
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: Theme.Space.m)
            Text("\(model.sortKey.label.uppercased()), \(model.sortKey.order(ascending: model.sortAscending).uppercased())")
                .lineLimit(1).fixedSize()
        }
        .font(Theme.Typography.mono(10))
        .tracking(Theme.Typography.tracking(0.06, size: 10))
        .foregroundStyle(Theme.Text.tertiary)
        .padding(.horizontal, 12)
        .frame(height: BrowserMetrics.footHeight + 14)
    }
}

/// One `.lrow`. Its own view so it can hold its hover.
private struct ClipLedgerRow: View {
    let clip: Clip
    let index: Int
    @ObservedObject var model: LibraryModel
    @ObservedObject private var aspects = PosterAspects.shared
    @State private var hover = false

    var body: some View {
        let selected = model.selectedIds.contains(clip.id)
        let offline = model.isOffline(clip)
        let cols = ClipTable.columns
        let ink = selected ? Theme.Text.primary : Theme.Text.secondary
        HStack(spacing: 0) {
            Text(String(format: "%02d", index + 1))
                .font(Theme.Typography.mono(10.5))
                .foregroundStyle(selected ? Theme.Signal.text : Theme.Text.tertiary)
                .lineLimit(1)
                .frame(width: ClipTable.indexWidth, alignment: .leading)
                .padding(.leading, 4)
            thumb(selected: selected, offline: offline)
                .frame(width: ClipTable.thumbWidth)
            fileCell(selected: selected, offline: offline)
                .padding(.horizontal, BrowserMetrics.cellPad)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(ClipFormat.short(clip))
                .font(Theme.Typography.mono(10))
                .tracking(Theme.Typography.tracking(0.08, size: 10))
                .foregroundStyle(Theme.Text.primary)
                .cell(cols[1])
            mono(model.shot(clip), cols[2], ink)
            mono(clip.durationS.map { String(format: "%.1f s", $0) } ?? "—", cols[3], ink)
            mono(clip.fps.map { String(format: "%.2f", $0) } ?? "—", cols[4], ink)
            mono(model.res(clip), cols[5], ink)
            mono(clip.iso.map(String.init) ?? "—", cols[6], ink)
            mono(shutter, cols[7], ink)
            mono(model.lens(clip), cols[8], ink)
            Text(clip.deviceModel ?? "—")
                .font(Theme.Typography.system(12))
                .foregroundStyle(clip.deviceModel == nil ? Theme.Text.tertiary : Theme.Text.tertiary)
                .lineLimit(1)
                .truncationMode(.tail)
                .cell(cols[9])
            mono(model.bytes(clip.fileSize), cols[10], ink)
            more(selected: selected)
        }
        .frame(height: ClipTable.rowHeight)
        .background(selected ? Theme.Signal.wash : (hover ? Theme.Surface.rowHover : .clear))
        .overlay(alignment: .trailing) {
            if hover { quickActions.padding(.trailing, BrowserMetrics.moreWidth + 4) }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: Theme.Layout.stroke) }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .highPriorityGesture(TapGesture(count: 2).onEnded { model.preview(clip) })
        .onTapGesture { model.click(clip,
                                    command: NSEvent.modifierFlags.contains(.command),
                                    shift: NSEvent.modifierFlags.contains(.shift)) }
        .modifier(ClipDragSource(clip: clip))
        .contextMenu { ClipContextMenu(clip: clip, model: model) }
    }

    /// `.lrow .th`: the poster at its true aspect, 30 pt tall; crop marks round it when selected.
    private func thumb(selected: Bool, offline: Bool) -> some View {
        let aspect = aspects.aspect(for: clip)
        let w = min(ClipTable.thumbWidth - 8, max(12, aspect * BrowserMetrics.posterHeight))
        return Theme.Surface.art
            .overlay { Poster(id: clip.id, version: model.posterVersion, matte: Theme.Surface.art) }
            .frame(width: w, height: BrowserMetrics.posterHeight)
            .clipShape(RoundedRectangle(cornerRadius: 1, style: .continuous))
            .overlay {
                if offline {
                    ZStack {
                        Theme.Surface.artScrim
                        Image(systemName: "externaldrive.badge.xmark")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.Status.warning)
                    }
                }
            }
            .overlay {
                if selected { CropMarks(length: 6, weight: 1.5).fill(Color.white).padding(-4) }
            }
            .help(offline ? "\(clip.volume) is not connected" : "Drag onto a volume or folder to move")
    }

    /// `.lrow .nm`: the whole name in mono with the extension quieter, the review state after it, and a
    /// second line for what the row has to say (DirectLog's colour and codec, a proxy, an unplugged disk).
    private func fileCell(selected: Bool, offline: Bool) -> some View {
        let name = (clip.path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        let state = ReviewState.text(clip)
        return VStack(alignment: .leading, spacing: 2) {
            (Text(stem).foregroundStyle(selected ? Theme.Signal.text : Theme.Text.primary)
             + Text(ext.isEmpty ? "" : "." + ext)
                .foregroundStyle(selected ? Theme.Signal.text.opacity(0.6) : Theme.Text.tertiary)
             + Text(state.isEmpty ? "" : "  · " + state)
                .foregroundStyle(selected ? Theme.Signal.text.opacity(0.6) : Theme.Text.tertiary))
                .font(Theme.Typography.mono(12))
                .lineLimit(1)
                .truncationMode(.middle)
            if let sub = subline(offline: offline) {
                sub
                    .font(Theme.Typography.mono(9.5))
                    .tracking(Theme.Typography.tracking(0.06, size: 9.5))
                    .lineLimit(1)
            }
        }
    }

    private func subline(offline: Bool) -> Text? {
        var parts: [Text] = []
        if offline {
            parts.append(Text("\(clip.volume.uppercased()) · OFFLINE · CAN’T PLAY OR MOVE").foregroundStyle(Theme.Status.warning))
        }
        // The origin first, quiet: a stock item says so and names the camera app, never a colour space.
        if clip.isStock {
            parts.append(Text("STOCK").foregroundStyle(Theme.Text.secondary)
                         + Text(clip.stockOwnerLabel.map { " · \($0.uppercased())" } ?? "").foregroundStyle(Theme.Text.tertiary))
        }
        if model.proxiedIDs.contains(clip.id) { parts.append(Text("PROXY").foregroundStyle(Theme.Text.secondary)) }
        if model.isGraded(clip) { parts.append(Text("GRADED").foregroundStyle(Theme.Text.secondary)) }
        if clip.kind == .movie, let badge = clip.colourBadge {
            parts.append(Text("\(badge.uppercased())\(clip.codec.map { " · \($0.uppercased())" } ?? "")")
                .foregroundStyle(Theme.Text.tertiary))
        }
        if model.isMounted(clip) { parts.append(Text("DNG MOUNTED").foregroundStyle(Theme.Status.ok)) }
        if model.decodeNotes[clip.id] != nil { parts.append(Text("PARTIAL DECODE").foregroundStyle(Theme.Status.warning)) }
        guard var line = parts.first else { return nil }
        for p in parts.dropFirst() { line = line + Text(" · ").foregroundStyle(Theme.Text.tertiary) + p }
        return line
    }

    private func mono(_ text: String, _ col: ClipTable.Column, _ ink: Color) -> some View {
        Text(text)
            .font(Theme.Typography.mono(11))
            .foregroundStyle(text == "—" ? Theme.Text.tertiary : ink)
            .lineLimit(1)
            .cell(col)
    }

    private var shutter: String {
        let s = model.shutter(clip)
        return s.hasPrefix("1/") ? s + " s" : s
    }

    /// `.lrow .qa`: Pick and Reject on the row, under the pointer.
    private var quickActions: some View {
        let ids = model.actionIds(for: clip)
        return HStack(spacing: 4) {
            quick("Pick", key: "P", on: clip.flag == 1) { model.setFlag(clip.flag == 1 ? 0 : 1, on: ids) }
            quick("Reject", key: "X", on: clip.flag == -1) { model.setFlag(clip.flag == -1 ? 0 : -1, on: ids) }
        }
        .padding(.leading, 28)
        .background(LinearGradient(stops: [.init(color: Theme.Surface.rowHover.opacity(0), location: 0),
                                           .init(color: Theme.Surface.rowHover, location: 0.25)],
                                   startPoint: .leading, endPoint: .trailing))
    }

    private func quick(_ title: String, key: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(Theme.Typography.system(11.5))
                Text(key).font(Theme.Typography.mono(9.5)).foregroundStyle(Theme.Text.tertiary)
            }
            .foregroundStyle(on ? Theme.Text.primary : Theme.Text.secondary)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(on ? Theme.Surface.hover : Theme.Surface.field))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "\(title)ed — click to clear" : "\(title) (\(key))")
    }

    /// The row's menu, the same one a right-click opens.
    private func more(selected: Bool) -> some View {
        Menu {
            ClipContextMenu(clip: clip, model: model)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? Theme.Text.primary : Theme.Text.tertiary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: BrowserMetrics.moreWidth)
        .help("More actions")
    }
}

private extension View {
    /// A ledger cell at its column's width and alignment.
    func cell(_ col: ClipTable.Column) -> some View {
        self
            .padding(.horizontal, BrowserMetrics.cellPad)
            .frame(width: col.width, alignment: col.trailing ? .trailing : .leading)
    }
}

/// `⚑ PICK · ✕ REJECT · ★★★`: a clip's review state as the grid's index line and the ledger write it.
enum ReviewState {
    static func text(_ clip: Clip) -> String {
        var parts: [String] = []
        if clip.flag == 1 { parts.append("⚑ PICK") } else if clip.flag == -1 { parts.append("✕ REJECT") }
        if clip.rating > 0 { parts.append(String(repeating: "★", count: clip.rating)) }
        return parts.joined(separator: " · ")
    }
}

extension SortKey {
    /// The column's name as the ledger header and the OSD's sort write it.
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

    /// The library's sortable columns, in the ledger's order.
    static let libraryColumns: [SortKey] = [.file, .shot, .duration, .fps, .resolution, .iso, .shutter,
                                            .lens, .device, .size]
}
