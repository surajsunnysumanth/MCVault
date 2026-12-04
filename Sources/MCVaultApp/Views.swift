import AVKit
import SwiftUI
import AppKit
import MCRAWCore

// MARK: - Palette

private let mono = Font.system(size: 11, design: .monospaced)

// MARK: - Root

/// How wide the sidebar and the inspector are drawn in a window of a given width. The one place pane
/// widths are clamped: `LibraryView` draws what `resolve` returns, and a gutter drag goes through
/// `dragRange`, so the two cannot disagree.
///
/// Each pane has a remembered width (the design's 232 and 348 until a gutter is dragged). They are
/// drawn at those widths while the browser card still gets the table's natural width; when the window
/// is narrower than that, the inspector yields first, down to 300, then the sidebar, down to 180. Below
/// that the card takes what is left and the table scrolls sideways. Nothing is forgotten: when the
/// window grows, the panes return to their remembered widths.
struct PaneLayout: Equatable {
    static let sidebarRange: ClosedRange<CGFloat> = 180 ... 380
    static let inspectorRange: ClosedRange<CGFloat> = 300 ... 620
    /// Window width that is not a pane or the card: the gutter after the sidebar, the gutter before the
    /// inspector, and the margin after it.
    static let chrome: CGFloat = 3 * Theme.Layout.pageGutter
    /// How far past its frame a pane may still paint (its cards' shadows) before it is clipped.
    static let shadowRoom: CGFloat = 4
    /// What the panes give way to: the browser card at the table's natural width.
    static var cardNatural: CGFloat { ClipTable.naturalCardWidth }

    let sidebar: CGFloat
    let inspector: CGFloat

    /// The widths drawn in a window `window` points wide, given the remembered ones.
    static func resolve(window: CGFloat, sidebar wantS: CGFloat, inspector wantI: CGFloat) -> PaneLayout {
        var s = clamp(wantS, sidebarRange), i = clamp(wantI, inspectorRange)
        var excess = s + i - room(window)
        if excess > 0 {
            let give = min(excess, i - inspectorRange.lowerBound)
            i -= give; excess -= give
        }
        if excess > 0 { s -= min(excess, s - sidebarRange.lowerBound) }
        return PaneLayout(sidebar: s, inspector: i)
    }

    /// How far a gutter may drag its pane in this window: from the pane's floor up to the widest it can
    /// be drawn, so the gutter stays under the pointer. Widening the sidebar squeezes the inspector
    /// first (it yields first); widening the inspector never squeezes the sidebar.
    static func dragRange(sidebar: Bool, window: CGFloat, otherWanted: CGFloat) -> ClosedRange<CGFloat> {
        let range = sidebar ? sidebarRange : inspectorRange
        let other = sidebar ? inspectorRange.lowerBound : clamp(otherWanted, sidebarRange)
        let top = clamp(room(window) - other, range)
        return range.lowerBound ... top
    }

    /// What the two panes may share without squeezing the card below the table's natural width.
    private static func room(_ window: CGFloat) -> CGFloat { window - chrome - cardNatural }

    private static func clamp(_ v: CGFloat, _ r: ClosedRange<CGFloat>) -> CGFloat {
        min(max(v, r.lowerBound), r.upperBound)
    }
}

extension View {
    /// Clips a pane to its frame plus `PaneLayout.shadowRoom` on every side: room for the cards' 1 pt
    /// shadows, a third of the 12 pt gutter, so nothing can reach the neighbouring pane.
    func paneClip() -> some View {
        padding(PaneLayout.shadowRoom).clipped().padding(-PaneLayout.shadowRoom)
    }
}

struct LibraryView: View {
    @ObservedObject var model: LibraryModel
    /// The remembered pane widths: the design's until a gutter is dragged. What is drawn is
    /// `PaneLayout.resolve` of these for the window's width. Not remembered between launches, as before.
    @State private var sidebarWidth = Theme.Layout.sidebarWidth
    @State private var inspectorWidth = Theme.Layout.inspectorWidth

    var body: some View {
        GeometryReader { geo in
            panes(window: geo.size.width)
        }
        .background(Theme.Field.Backdrop())
        .foregroundStyle(Theme.Text.primary)
        .sheet(item: $model.moveSummary) { MoveSummarySheet(summary: $0, model: model) }
        .sheet(item: $model.pendingDelete) { DeleteConfirmSheet(pending: $0, model: model) }
        .sheet(item: $model.renameTarget) { RenameSheet(target: $0, model: model) }
        .sheet(item: $model.pendingFolderDelete) { DeleteFolderSheet(pending: $0, model: model) }
        .sheet(item: $model.pendingVolumeRemoval) { RemoveVolumeSheet(pending: $0, model: model) }
        .sheet(item: $model.unmountProblem) { UnmountBlockedSheet(problem: $0, model: model) }
        .sheet(item: $model.missingRemoval) { MissingRemovalSheet(pending: $0, model: model) }
        .cullingKeys(for: model)
        // Phones are discovered on launch and whenever the app comes forward; there is no polling.
        .onAppear { model.discoverPhones(force: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.discoverPhones()
        }
    }

    /// The panes float on the field (design/NOTES.md): the sidebar at the window's edge, the toolbar in
    /// the title row with no strip, then the browser card and the inspector, `--pageGutter` apart. Each
    /// side pane clips (`paneClip`), so a pane narrower than its content cannot paint over the next; the
    /// browser card clips to its own rounded shape (`ThemeCard`).
    private func panes(window: CGFloat) -> some View {
        let layout = PaneLayout.resolve(window: window, sidebar: sidebarWidth, inspector: inspectorWidth)
        return HStack(spacing: 0) {
            Sidebar(model: model)
                .frame(width: layout.sidebar)
                .paneClip()

            PaneResizer(width: layout.sidebar,
                        range: PaneLayout.dragRange(sidebar: true, window: window, otherWanted: inspectorWidth),
                        direction: 1) { sidebarWidth = $0 }

            VStack(spacing: 0) {
                Toolbar(model: model)

                HStack(spacing: 0) {
                    BrowserCard(model: model)
                        .layoutPriority(1)

                    PaneResizer(width: layout.inspector,
                                range: PaneLayout.dragRange(sidebar: false, window: window, otherWanted: sidebarWidth),
                                direction: -1) { inspectorWidth = $0 }

                    inspector
                        .frame(width: layout.inspector)
                        .paneClip()
                }

                // The activity dock (ActivityDock.swift): totals, selection, one pill per job, the notice.
                ActivityDock(model: model)
                    .frame(height: Theme.Layout.dockHeight)
                    .padding(.top, Theme.Layout.pageGutter)
                    .padding(.bottom, BrowserMetrics.dockBottom)
            }
            .padding(.trailing, Theme.Layout.pageGutter)
        }
        .frame(width: window)
    }

    @ViewBuilder private var inspector: some View {
        if model.selectedPhone != nil {
            // On the phone the column is the batch: Mode, Destination, the switches, In flight.
            PhoneOffloadColumn(model: model)
        } else if model.mode == .calendar {
            // In Calendar the column is the day detail (design/NOTES.md), not a clip's.
            DayDetailColumn(model: model)
        } else if let clip = model.selectedClip {
            // The inspector's cards, in the design's column (Inspector.swift).
            Inspector(clip: clip, model: model)
        } else {
            // Nothing focused (screen 3): what a click does, and where the clips live.
            EmptyInspector(model: model)
        }
    }
}

// MARK: - Sidebar
//
// Drawn from `design/mockup.html` (`.sidebar`, `.ident`, `.srule`, `.sec`, `.nav`, `.plate`, `.tn`,
// `.sfoot`) in `Theme` tokens; where the mockup's CSS writes a literal rather than a token, the literal
// is in `SidebarMetrics`. Selection is the filled `--selection` pill with the label in `--text`, set
// semibold. There is no left rail: the owner read it as a bracket (design/NOTES.md, amendment).

/// The mockup's sidebar literals: the CSS writes these as px, not as tokens.
enum SidebarMetrics {
    /// `.ident{height:52px}`
    static let identHeight: CGFloat = 52
    /// `.ident b{font-size:17px;font-weight:700;letter-spacing:-.01em}`
    static let nameSize: CGFloat = 17
    /// `.sec{margin-top:10px}`
    static let sectionGap: CGFloat = 10
    /// `.sech{height:22px}`
    static let sectionHeader: CGFloat = 22
    /// `.nav{height:28px}`, `.nav.two{height:40px}`
    static let navHeight: CGFloat = 28
    static let navTwoHeight: CGFloat = 40
    /// `.i{width:16px}`, `.plate .i{width:14px}`, `.tn .i{width:13px}`
    static let glyph: CGFloat = 16
    static let plateGlyph: CGFloat = 14
    static let treeGlyph: CGFloat = 13
    /// `.plate{width:22px;border-radius:7px}`
    static let plate: CGFloat = 22
    static let plateRadius: CGFloat = 7
    /// `.tn{border-radius:6px;gap:6px}`, root at `padding-left:6px`
    static let treeRadius: CGFloat = 6
    static let treeGap: CGFloat = 6
    static let treeLead: CGFloat = 6
    /// `.tn .sum{line-height:16px;padding:0 6px}`
    static let sumHeight: CGFloat = 16
    /// `.mini{height:24px;gap:5px}`, `.kbd{border-radius:5px;line-height:15px}`
    static let miniHeight: CGFloat = 24
    static let kbdRadius: CGFloat = 5
    static let kbdHeight: CGFloat = 15
    /// `.sfoot{bottom:12px;padding-top:10px}`
    static let footerTop: CGFloat = 10
    /// The least the footer's caption needs beside the Cache button: "Local catalogue" on one line.
    static let footerCaption: CGFloat = 84
    /// The MOUNTED disclosure chevron: the glyph box and the square it is centred in.
    static let disclosure: CGFloat = 10
    static let disclosureBox: CGFloat = 14
    /// How tall the open MOUNTED list may grow before it scrolls inside itself (~7 rows), so sixteen
    /// mounts can never lengthen the sidebar.
    static let mountedMaxHeight: CGFloat = 210

    /// An SF Symbol drawn to fill a CSS icon box of `box` points.
    static func symbolFont(_ box: CGFloat) -> Font { .system(size: (box * 0.8).rounded()) }
}

/// The app's identity, at the top of the sidebar: the mark, the name, and what the catalogue holds.
/// Shared with `SidebarSnapshot` so the gallery renders the component that ships.
struct AppHeaderRow: View {
    var clipCount: Int? = nil

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            // The mark without the icon grid's transparent margin, so 40 pt reads as the artwork.
            if let mark = AppMark.mark {
                Image(nsImage: mark)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: Theme.Layout.largeMark, height: Theme.Layout.largeMark)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("MCVault")
                    .font(Theme.Typography.system(SidebarMetrics.nameSize, weight: 700))
                    .tracking(Theme.Typography.tracking(-0.01, size: SidebarMetrics.nameSize))
                    .foregroundStyle(Theme.Text.primary)
                Text(clipCount.map { "MCRAW catalogue · \($0.formatted()) clips" } ?? "MCRAW catalogue")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
                    .lineLimit(1)
                    // AppKit tracks 11 pt SF about 5% wider than the browser the mockup was drawn in, which
                    // is just more than this line has; it gives way by a hair rather than lose the count.
                    .allowsTightening(true)
                    .minimumScaleFactor(0.9)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, Theme.Space.hair)
        .frame(height: SidebarMetrics.identHeight)
    }
}

/// `.srule`: a 1 px `--brandLine` rule that fades out at both ends.
struct SidebarRule: View {
    var body: some View {
        LinearGradient(colors: [Theme.Accent.brandLine.opacity(0), Theme.Accent.brandLine,
                                Theme.Accent.brandLine.opacity(0)],
                       startPoint: .leading, endPoint: .trailing)
            .frame(height: Theme.Layout.stroke)
            .padding(.top, Theme.Space.xs).padding(.bottom, Theme.Space.xxs)
    }
}

/// `.sech`: a section's eyebrow, with an optional control at the trailing edge.
struct SidebarSectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Text(title.uppercased())
                .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
                .tracking(Theme.Typography.tracking(Theme.Typography.trackingEyebrow, size: Theme.Typography.micro))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            trailing
        }
        .foregroundStyle(Theme.Text.tertiary)
        .padding(.horizontal, Theme.Space.s)
        .frame(height: SidebarMetrics.sectionHeader)
    }
}

extension SidebarSectionHeader where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// `.nav .i`: a 16 pt glyph in `--text`.
struct SidebarGlyph: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(SidebarMetrics.symbolFont(SidebarMetrics.glyph))
            .foregroundStyle(Theme.Accent.text)
            .frame(width: SidebarMetrics.glyph, height: SidebarMetrics.glyph)
    }
}

/// `.plate`: a device glyph on a `--wash` tile; amber (`.plate.amber`) when the device is not connected.
struct SidebarPlate: View {
    let symbol: String
    var warning = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SidebarMetrics.plateRadius, style: .continuous)
        Image(systemName: symbol)
            .font(SidebarMetrics.symbolFont(SidebarMetrics.plateGlyph))
            .foregroundStyle(warning ? Theme.Status.warning : Theme.Accent.text)
            .frame(width: SidebarMetrics.plate, height: SidebarMetrics.plate)
            .background(shape.fill(warning ? Theme.Status.warningWash : Theme.Accent.wash))
            .overlay(shape.strokeBorder(warning ? Theme.Status.warningEdge : .clear, lineWidth: Theme.Layout.stroke))
    }
}

/// The selection pill every sidebar row shares: `--selection`, no rail.
private struct SidebarSelection: ViewModifier {
    let selected: Bool
    var radius: CGFloat = Theme.Radius.control

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(selected ? Theme.Accent.selection : .clear)
        )
    }
}

extension View {
    func sidebarSelection(_ selected: Bool, radius: CGFloat = Theme.Radius.control) -> some View {
        modifier(SidebarSelection(selected: selected, radius: radius))
    }
}

/// `.nav` and `.nav.two`: leading glyph or plate, the label (and an optional second line), and a
/// trailing count or summary.
struct SidebarNavRow<Leading: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleTone: Color = Theme.Text.tertiary
    /// The trailing count or summary; nil draws nothing.
    var detail: String? = nil
    let selected: Bool
    @ViewBuilder var leading: Leading
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                leading
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(Theme.Typography.system(Theme.Typography.body,
                                                      weight: selected ? Theme.Typography.weightSemibold
                                                                       : Theme.Typography.weightRegular))
                        .foregroundStyle(selected ? Theme.Accent.text : Theme.Text.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsTightening(true)
                    if let subtitle {
                        Text(subtitle)
                            .font(Theme.Typography.system(Theme.Typography.caption))
                            .foregroundStyle(subtitleTone)
                            .lineLimit(1)
                            .allowsTightening(true)
                    }
                }
                // `.grow{flex:1}` then `.n{margin-left:auto}`: one gap before the count, not a spacer's two.
                .frame(maxWidth: .infinity, alignment: .leading)
                if let detail {
                    // A count is never cut; the label gives way instead.
                    Text(detail)
                        .font(Theme.Typography.system(Theme.Typography.caption).monospacedDigit())
                        .foregroundStyle(selected ? Theme.Text.secondary : Theme.Text.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, Theme.Space.s)
            .frame(height: subtitle == nil ? SidebarMetrics.navHeight : SidebarMetrics.navTwoHeight)
            .sidebarSelection(selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A quiet one-line note where a section has nothing to list.
struct SidebarNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Typography.system(Theme.Typography.caption))
            .foregroundStyle(Theme.Text.tertiary)
            .lineLimit(2)
            .padding(.horizontal, Theme.Space.s)
            .padding(.vertical, Theme.Space.xxs)
    }
}

/// `.kbd`: a shortcut hint. On a filled button it takes `--onFill` on a `--fillHighlight` edge
/// (`.fillbtn .kbd`).
struct KeyHint: View {
    let keys: String
    var ink: Color = Theme.Text.tertiary
    var edge: Color = Theme.Surface.hairline

    var body: some View {
        Text(keys)
            .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Theme.Space.xxs)
            .frame(height: SidebarMetrics.kbdHeight)
            .overlay(RoundedRectangle(cornerRadius: SidebarMetrics.kbdRadius, style: .continuous)
                .strokeBorder(edge, lineWidth: Theme.Layout.stroke))
    }
}

/// `.sfoot`: what the catalogue is, and the Cache sheet (also ⌘, in the menu).
struct SidebarFooter: View {
    let onCache: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
            // Beside the Cache button while the caption gets the room it has at the design's 232 (two
            // lines); a narrower sidebar stacks them, rather than breaking "catalogue" mid-word.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.s) {
                    caption
                        .frame(idealWidth: SidebarMetrics.footerCaption, alignment: .leading)
                    Spacer(minLength: 0)
                    cacheButton
                }
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    caption
                    cacheButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, SidebarMetrics.footerTop)
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.bottom, Theme.Space.m)
    }

    private var caption: some View {
        Text("Local catalogue · MCRAW")
            .font(Theme.Typography.system(Theme.Typography.caption))
            .foregroundStyle(Theme.Text.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var cacheButton: some View {
        Button(action: onCache) {
            HStack(spacing: 5) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .font(SidebarMetrics.symbolFont(SidebarMetrics.treeGlyph))
                    .foregroundStyle(Theme.Accent.text)
                Text("Cache…")
                KeyHint(keys: "⌘,")
            }
            .font(Theme.Typography.system(Theme.Typography.caption))
            .foregroundStyle(Theme.Text.secondary)
            .padding(.horizontal, Theme.Space.s)
            .frame(height: SidebarMetrics.miniHeight)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(Theme.Surface.field))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Measure, purge or move the poster and preview cache")
    }
}

/// The sidebar's ground: `--sidebar` over the window's field, with its `--hairline` right edge.
///
/// The field belongs behind the whole window; until the slices that own the other panes put it there,
/// the sidebar paints its own copy so its translucent fill has something to sit on. The sidebar is at
/// the window's origin, so drawn in its own coordinates the field lines up with the window's.
struct SidebarBackground: View {
    var body: some View {
        ZStack {
            Theme.Field.Backdrop()
            Theme.Surface.sidebar
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.Surface.hairline).frame(width: Theme.Layout.stroke)
        }
    }
}

struct Sidebar: View {
    @ObservedObject var model: LibraryModel
    @State private var savingView = false
    @State private var newViewName = ""
    /// The MOUNTED list is the one section whose length the library decides, not the design: sixteen
    /// DNGs used to be sixteen rows. Remembered so a user who works with mounts keeps it open.
    @AppStorage("sidebarMountedExpanded") private var mountedExpanded = false

    /// The boot volume, drawn with the internal-drive glyph rather than an external one.
    static let bootVolume: String? =
        (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]))?.volumeName

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    AppHeaderRow(clipCount: model.allClips.count)
                    SidebarRule()
                    library.padding(.top, SidebarMetrics.sectionGap)
                    savedViews.padding(.top, SidebarMetrics.sectionGap)
                    locations.padding(.top, SidebarMetrics.sectionGap)
                    PhonesSection(model: model).padding(.top, SidebarMetrics.sectionGap)
                    if model.selectedPhone != nil {
                        phoneFolders.padding(.top, SidebarMetrics.sectionGap)
                    } else if !model.visibleFolders.isEmpty {
                        folders.padding(.top, SidebarMetrics.sectionGap)
                    }
                    if model.mountCount > 0 {
                        mounted.padding(.top, SidebarMetrics.sectionGap)
                    }
                }
                .padding(.horizontal, Theme.Space.m)
                .padding(.bottom, Theme.Space.m)
            }
            // A legacy (always-visible) scroller would take 15 pt of a 232 pt column; the mockup draws
            // none, and the wheel and trackpad still scroll.
            .scrollIndicators(.never)
            SidebarFooter { model.showCache = true }
        }
        .background(SidebarBackground())
        .alert("Save view", isPresented: $savingView) {
            TextField("Collection name", text: $newViewName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.saveCurrentView(named: newViewName) }
        } message: {
            Text("Stores the current filters, sort order and view mode.")
        }
    }

    // MARK: sections

    private var library: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Library")
            SidebarNavRow(title: "All clips", detail: "\(model.presentClipCount)",
                          selected: model.showingLibrary && model.filterFlag != 1) {
                SidebarGlyph(symbol: "square.stack")
            } action: {
                model.showLibrary(picksOnly: false)
            }
            SidebarNavRow(title: "Picks", detail: "\(model.picksCount)",
                          selected: model.showingLibrary && model.filterFlag == 1) {
                SidebarGlyph(symbol: "flag")
            } action: {
                model.showLibrary(picksOnly: true)
            }
        }
    }

    private var savedViews: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Saved views") {
                Button {
                    newViewName = ""
                    savingView = true
                } label: {
                    Image(systemName: "plus")
                        .font(SidebarMetrics.symbolFont(Theme.Typography.caption).weight(.semibold))
                        .frame(width: SidebarMetrics.glyph, height: SidebarMetrics.glyph)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Save the current filters, sort and view as a named collection")
            }
            ForEach(model.savedViews) { view in
                SidebarNavRow(title: view.name, detail: Self.facets(of: view), selected: false) {
                    SidebarGlyph(symbol: "bookmark")
                } action: {
                    model.applySavedView(view)
                }
                .contextMenu {
                    Button("Apply") { model.applySavedView(view) }
                    Button("Delete view", role: .destructive) { model.deleteSavedView(view) }
                }
            }
            if model.savedViews.isEmpty {
                SidebarNote(text: "none yet")
            }
        }
    }

    private var locations: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Locations") {
                Button {
                    model.catalogueFolder()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.Text.tertiary)
                .disabled(model.refreshing)
                .help("Catalogue a drive or folder (⌘O)")
                .padding(.trailing, Theme.Space.xs)
            }
            ForEach(model.volumes) { v in
                let offline = model.isOffline(v.name)
                SidebarNavRow(title: model.displayVolume(v.name),
                              subtitle: offline ? "Not connected · readable" : nil,
                              subtitleTone: Theme.Status.warning,
                              detail: v.count == 0 ? "empty" : "\(v.count)",
                              selected: model.selectedPhone == nil && model.selectedVolume == v.name) {
                    SidebarPlate(symbol: offline ? "externaldrive.badge.xmark"
                                 : (v.name == Self.bootVolume ? "internaldrive" : "externaldrive"),
                                 warning: offline)
                } action: {
                    model.selectVolume(v.name)
                }
                .help(offline ? "\(model.displayVolume(v.name)) is not connected: its clips stay listed and readable, but cannot be played or moved" : "")
                .clipDropTarget { model.drop($0, ontoVolume: v.name) }
                .contextMenu {
                    Button("Remove from Library…") { model.requestRemoveVolume(v.name) }
                        .disabled(v.name == Self.bootVolume)
                }
            }
            ForEach(model.uncataloguedVolumes, id: \.self) { name in
                let scanning = model.scanningVolume == name
                let empty = model.scannedEmpty.contains(name)
                SidebarNavRow(title: name,
                              subtitle: scanning
                                  ? "Scanning · \(Int(model.refreshProgress * 100))%"
                                  : (empty ? "No footage found" : "Not scanned yet"),
                              subtitleTone: scanning ? Theme.Text.secondary : Theme.Text.tertiary,
                              selected: model.pendingDrive == name) {
                    if scanning {
                        // The same spinner the bottom bar shows, where the click was made.
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: empty ? "externaldrive.badge.questionmark" : "externaldrive.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                } action: {
                    // A click says what is known; it does not start reading a card. The page it opens has a
                    // Refresh button, so nothing long-running happens until someone asks for it.
                    guard !scanning else { return }
                    model.selectDrive(name)
                }
                .help(empty
                      ? "\(name) was scanned and holds no MotionCam clips. Open it to read it again."
                      : "Open \(name): see whether it has been read, and read it if you want")
                .contextMenu {
                    Button(empty ? "Scan Again" : "Catalogue…") { model.catalogueDrive(name) }
                        .disabled(scanning)
                }
            }
            if model.volumes.isEmpty {
                SidebarNote(text: "no indexed locations")
            }
        }
    }

    private var folders: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: model.selectedVolume.map { "Folders · \(model.displayVolume($0))" } ?? "Folders")
            // Preorder list flattened by the model, so only what is expanded gets built.
            ForEach(model.visibleFolders) { node in
                if node.depth == 0, node.id != model.visibleFolders.first?.id {
                    Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
                        .padding(.horizontal, Theme.Space.s)
                        .padding(.vertical, Theme.Space.xxs)
                }
                FolderTreeRow(node: node,
                              selected: model.selectedPhone == nil && model.selectedFolder == node.path,
                              offline: model.isOfflinePath(node.path),
                              expanded: model.expandedFolders.contains(node.path),
                              title: node.depth == 0 ? model.displayVolume(node.name) : nil) {
                    model.selectedPhone = nil
                    model.selectedFolder = node.path
                    model.applyFilters()
                } onToggle: {
                    model.toggleFolder(node.path)
                }
                .clipDropTarget { model.drop($0, ontoFolder: node.path) }
                // A folder can be renamed where it is named. The volume root (depth 0) is not a folder the app
                // owns, so the menu is offered for the ones under it only.
                .contextMenu {
                    if node.depth > 0 {
                        Button("Rename Folder…") { model.requestRenameFolder(node.path) }
                        Button("Move Folder to Trash…") { model.requestDeleteFolder(node.path) }
                            .disabled(model.moveProgress != nil || model.offloadRunning)
                    }
                    Button("Reveal in Finder") { model.revealInFinder([node.path]) }
                }
            }
        }
    }

    /// Folders · Phone: the phone's source folder from its storage root down, and the folders beneath it
    /// that hold clips. Everything at or under the source folder opens in the browser.
    private var phoneFolders: some View {
        let tree = model.phoneTree
        return VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Folders · Phone")
            ForEach(tree) { node in
                let reachable = model.phoneReachable(node.path)
                FolderTreeRow(node: node, selected: model.phoneFolder == node.path, offline: false,
                              expanded: node.hasChildren, rootSymbol: "smartphone") {
                    if reachable { model.openPhoneFolder(node.path) }
                } onToggle: {}
                .help(reachable ? "Open \(node.name)" : "Above the phone's source folder")
            }
            if tree.isEmpty { SidebarNote(text: "listing the phone…") }
        }
    }

    private var mounted: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Mounted · \(model.mountCount)") {
                HStack(spacing: Theme.Space.s) {
                    Button("Unmount all") { model.unmountEverything() }
                        .buttonStyle(.plain)
                        .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightMedium))
                        .textCase(nil)
                        .foregroundStyle(Theme.Accent.text)
                    Button {
                        withAnimation(.easeOut(duration: 0.12)) { mountedExpanded.toggle() }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(SidebarMetrics.symbolFont(SidebarMetrics.disclosure))
                            .rotationEffect(.degrees(mountedExpanded ? 90 : 0))
                            .frame(width: SidebarMetrics.disclosureBox, height: SidebarMetrics.disclosureBox)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.Text.tertiary)
                    .help(mountedExpanded ? "Hide the mounted clips" : "Show the mounted clips")
                }
            }
            // Sixteen mounts were drawn as sixteen rows at the bottom of a 232 pt column, so the section
            // grew until it ran off the side of the window and pushed everything above it up. Closed by
            // default; open, the list is capped and scrolls inside itself, so it can never lengthen the
            // sidebar again.
            if mountedExpanded {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.mounts) { mount in
                            MountedRow(mount: mount,
                                       selected: mount.clipID != nil && model.selection == mount.clipID) {
                                if let id = mount.clipID { model.selectClip(id: id) }
                            } onReveal: {
                                model.revealMount(mount)
                            }
                        }
                        ForEach(model.mlvMounts) { mount in
                            MLVMountedRow(mount: mount,
                                          selected: false,
                                          onSelect: {
                                              // A folder mount has no single clip; land on the first one
                                              // in the folder so the inspector can show and unmount it.
                                              let folder = mount.folder
                                              let stem = mount.stems.first
                                              if let stem,
                                                 let clip = model.clips.first(where: {
                                                     $0.kind == .mlv
                                                     && ($0.path as NSString).deletingLastPathComponent == folder
                                                     && (($0.path as NSString).lastPathComponent as NSString)
                                                         .deletingPathExtension.caseInsensitiveCompare(stem) == .orderedSame
                                                 }) {
                                                  model.selectClip(id: clip.id)
                                              }
                                          },
                                          onReveal: { model.revealMount(mount) },
                                          onUnmount: { model.unmountMLV(mount) })
                        }
                    }
                }
                .frame(maxHeight: SidebarMetrics.mountedMaxHeight)
                .transition(.opacity)
            }
        }
    }

    /// What a saved view constrains, in the order the filter bar reads ("Lens · Device").
    static func facets(of view: SavedView) -> String? {
        guard let data = view.payload.data(using: .utf8),
              let s = try? JSONDecoder().decode(LibraryModel.ViewState.self, from: data) else { return nil }
        let parts: [(Bool, String)] = [
            (s.volume != nil, "Volume"), (s.folder != nil, "Folder"), (s.lens != nil, "Lens"),
            (s.device != nil, "Device"), (s.fps != nil, "Frame rate"), (s.resolution != nil, "Resolution"),
            (s.day != nil, "Day"), (s.tag != nil, "Tag"), (s.minRating > 0, "Rating"), (s.flag != nil, "Flag"),
            (!s.search.isEmpty, "Search"),
        ]
        let set = parts.filter(\.0).map(\.1)
        guard !set.isEmpty else { return nil }
        // Two names and a remainder: the summary is fixed-width, so it must stay short.
        return set.prefix(2).joined(separator: " · ") + (set.count > 2 ? " +\(set.count - 2)" : "")
    }
}

struct MountedRow: View {
    let mount: MountedClip
    let selected: Bool
    let onSelect: () -> Void
    let onReveal: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Button(action: onSelect) {
                HStack(spacing: Theme.Space.s) {
                    Circle()
                        .fill(mount.live ? Theme.Status.ok : Theme.Status.warning)
                        .frame(width: Theme.Space.xs, height: Theme.Space.xs)
                        .frame(width: SidebarMetrics.glyph)
                        .help(mount.live ? "mounted" : "stale: the serving process is gone")
                    VStack(alignment: .leading, spacing: 0) {
                        Text(mount.displayName)
                            .font(Theme.Typography.system(Theme.Typography.callout,
                                                          weight: selected ? Theme.Typography.weightSemibold
                                                                           : Theme.Typography.weightRegular))
                            .foregroundStyle(selected ? Theme.Accent.text : Theme.Text.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(mount.live ? "\(mount.frameCount) frames · DNG" : "stale mount")
                            .font(Theme.Typography.system(Theme.Typography.caption))
                            .foregroundStyle(mount.live ? Theme.Text.tertiary : Theme.Status.warning)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onReveal) {
                Image(systemName: "folder")
                    .font(SidebarMetrics.symbolFont(SidebarMetrics.treeGlyph))
                    .foregroundStyle(Theme.Accent.text)
            }
            .buttonStyle(.plain)
            .help("Reveal the mounted DNG folder")
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(height: SidebarMetrics.navTwoHeight)
        .sidebarSelection(selected)
    }
}

/// One MLV folder mount in the sidebar. The helper serves a folder, so the row is the folder, not a clip:
/// it shows how many clips it is serving and unmounts the whole folder.
struct MLVMountedRow: View {
    let mount: MLVMounts.Mount
    let selected: Bool
    let onSelect: () -> Void
    let onReveal: () -> Void
    let onUnmount: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Button(action: onSelect) {
                HStack(spacing: Theme.Space.s) {
                    Circle()
                        .fill(Theme.Status.ok)
                        .frame(width: Theme.Space.xs, height: Theme.Space.xs)
                        .frame(width: SidebarMetrics.glyph)
                        .help(mount.external ? "mounted by another app" : "mounted")
                    VStack(alignment: .leading, spacing: 0) {
                        Text(mount.displayName)
                            .font(Theme.Typography.system(Theme.Typography.callout,
                                                          weight: selected ? Theme.Typography.weightSemibold
                                                                           : Theme.Typography.weightRegular))
                            .foregroundStyle(selected ? Theme.Accent.text : Theme.Text.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(mount.stems.count) clip\(mount.stems.count == 1 ? "" : "s") · MLV")
                            .font(Theme.Typography.system(Theme.Typography.caption))
                            .foregroundStyle(Theme.Text.tertiary)
                            .lineLimit(1)
                    }
                    // The name and its count are the row; the two icon buttons must not squeeze them.
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onReveal) {
                Image(systemName: "folder")
                    .font(SidebarMetrics.symbolFont(SidebarMetrics.treeGlyph))
                    .foregroundStyle(Theme.Accent.text)
                    .frame(width: SidebarMetrics.glyph, height: SidebarMetrics.glyph)
            }
            .buttonStyle(.plain)
            .help("Reveal the mounted DNG folder")

            Button(action: onUnmount) {
                Image(systemName: "eject")
                    .font(SidebarMetrics.symbolFont(SidebarMetrics.treeGlyph))
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(width: SidebarMetrics.glyph, height: SidebarMetrics.glyph)
            }
            .buttonStyle(.plain)
            .disabled(mount.external)
            .help(mount.external ? "Mounted by another app — unmount it there"
                                 : "Unmount this MLV folder")
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(height: SidebarMetrics.navTwoHeight)
        .sidebarSelection(selected)
    }
}

/// `.tn`: one folder in the tree. The volume root carries the drive glyph and its subtotal as a
/// `Σ` pill; folders beneath it carry their subtotal as a plain count.
struct FolderTreeRow: View {
    let node: FolderNode
    let selected: Bool
    let offline: Bool
    let expanded: Bool
    /// The root's glyph when it is not a volume (a phone's storage).
    var rootSymbol: String? = nil
    /// What to print instead of `node.name` — used to show a volume under its display alias while the path
    /// underneath stays the real one.
    var title: String? = nil
    let onSelect: () -> Void
    let onToggle: () -> Void

    private var indent: CGFloat { SidebarMetrics.treeLead + CGFloat(node.depth) * Theme.Layout.treeInset }
    private var isRoot: Bool { node.depth == 0 }

    private var icon: String {
        // Only the volume root carries the drive glyph; a folder inside an unplugged disk stays a folder and
        // is quietened by opacity alone. Two different signals for "the disk is gone" read as clutter.
        if offline && isRoot { return "externaldrive.badge.xmark" }
        guard isRoot else { return expanded && node.hasChildren ? "folder.fill" : "folder" }
        // A volume is a device, not a folder: it stays a drive glyph whether expanded or not, so the
        // hierarchy reads "storage → folders" rather than a flat list of equally-weighted folders.
        return rootSymbol ?? "externaldrive"
    }

    var body: some View {
        HStack(spacing: SidebarMetrics.treeGap) {
            Button(action: onToggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: SidebarMetrics.treeGlyph, height: Theme.Layout.folderRow)
                    .foregroundStyle(node.hasChildren ? Theme.Text.tertiary : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!node.hasChildren)

            Button(action: onSelect) {
                HStack(spacing: SidebarMetrics.treeGap) {
                    Image(systemName: icon)
                        .font(SidebarMetrics.symbolFont(SidebarMetrics.treeGlyph))
                        .foregroundStyle(offline && isRoot ? Theme.Status.warning : Theme.Accent.text)
                        .frame(width: SidebarMetrics.treeGlyph)
                    Text(title ?? node.name)
                        .font(Theme.Typography.system(Theme.Typography.callout,
                                                      weight: selected ? Theme.Typography.weightSemibold
                                                                       : Theme.Typography.weightRegular))
                        .foregroundStyle(selected ? Theme.Accent.text : Theme.Text.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsTightening(true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if isRoot {
                        Text("Σ \(node.subtotal)")
                            .font(Theme.Typography.system(Theme.Typography.micro,
                                                          weight: Theme.Typography.weightSemibold).monospacedDigit())
                            .foregroundStyle(Theme.Accent.text)
                            .padding(.horizontal, Theme.Space.xs)
                            .frame(height: SidebarMetrics.sumHeight)
                            .background(Capsule().fill(Theme.Accent.wash))
                            .fixedSize()
                    } else {
                        Text("\(node.subtotal)")
                            .font(Theme.Typography.system(Theme.Typography.caption).monospacedDigit())
                            .foregroundStyle(selected ? Theme.Text.secondary : Theme.Text.tertiary)
                            .fixedSize()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .opacity(offline && !selected ? 0.45 : 1)
        .padding(.leading, indent)
        .padding(.trailing, Theme.Space.s)
        .frame(height: Theme.Layout.folderRow)
        .sidebarSelection(selected, radius: SidebarMetrics.treeRadius)
    }
}

// Toolbar, browser card, filter bar and table: Browser.swift.

// Calendar and day detail: CalendarView.swift. Grid tiles: Grid.swift.

/// Shared by list rows and grid tiles. Move acts on the whole selection when the clicked clip is in it.
struct ClipContextMenu: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel

    var body: some View {
        if clip.kind == .mlv {
            if let m = model.mlvMount(for: clip) {
                Button("Unmount DNG sequence") { model.unmountMLV(m) }
            } else {
                Button("Mount as DNG sequence") { model.mount(clip) }
            }
        } else if clip.kind == .mcraw {
            Button("Play in mcraw4vulkan") { model.play(clip) }
            Button("Mount as DNG sequence") { model.mount(clip) }
        } else {
            Button("Play in mcraw4vulkan") { model.play(clip) }
        }
        Button("Send to Open Project") { model.sendToResolve([clip], newProject: false) }
        Button("Send to New Project…") { model.sendToResolve([clip], newProject: true) }
        Button("Reveal in Finder") { model.reveal(clip) }
        Divider()
        let ids = model.actionIds(for: clip)
        // Culling from the thumbnail: mark it here, and the delete follows without a trip to the inspector.
        Button("Pick · keep") { model.setFlag(1, on: ids) }
        Button("Reject · drop") { model.setFlag(-1, on: ids) }
        Button("Clear flag") { model.setFlag(0, on: ids) }
        Divider()
        Button(ids.count > 1 ? "Move \(ids.count) Clips To…" : "Move To…") {
            model.chooseMoveDestination(for: ids)
        }
        .disabled(model.moveProgress != nil)
        Button(ids.count > 1 ? "Copy \(ids.count) Clips To…" : "Copy To…") {
            model.chooseCopyDestination(for: ids)
        }
        .disabled(model.moveProgress != nil)
        Button(ids.count > 1 ? "Move \(ids.count) to Trash…" : "Move to Trash…") {
            model.requestDelete(ids)
        }
        .disabled(model.moveProgress != nil || model.offloadRunning)
        Button(ids.count > 1 ? "Delete \(ids.count) Permanently…" : "Delete Permanently…") {
            model.requestDelete(ids, permanently: true)
        }
        .disabled(model.moveProgress != nil || model.offloadRunning)
        if !model.lastDelete.isEmpty {
            Button("Put Back Last Deletion") { model.restoreLastDelete() }
        }
        if model.canUndoMove {
            Button("Undo Last Move") { model.undoLastMove() }.disabled(model.moveProgress != nil)
        }
    }
}

// MARK: - Poster

struct Poster: View {
    let id: Int64
    var version: Int = 0
    /// Fit inside the frame (letterbox) instead of filling and cropping it.
    var fit: Bool = false
    var matte: Color = Theme.Surface.field
    /// Called with the image's size once it is loaded; the grid uses it to tell a landscape poster.
    var onLoad: ((CGSize) -> Void)? = nil
    /// A short state chip drawn over the top-right of the image: "PROXY" in the library views, so a
    /// proxied clip is recognisable without opening anything.
    var badge: String? = nil
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Rectangle().fill(matte)
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
            } else {
                Image(systemName: "film")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            if let badge {
                Text(badge)
                    .font(.system(size: 8, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(Theme.Status.badgeInk)
                    .padding(.horizontal, 4)
                    .frame(height: 14)
                    .background(RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Theme.Status.badgeWash))
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(Theme.Status.badgeEdge, lineWidth: 0.5))
                    .padding(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .allowsHitTesting(false)
            }
        }
        // Keyed on the version too, so rotating a poster reloads it from disk instead of showing
        // the decoded image the view already holds.
        .task(id: "\(id)-\(version)") {
            let url = VaultPaths.posterURL(id)
            image = NSImage(contentsOf: url)
            if let image { onLoad?(image.size) }
        }
        // A poster backfilled in the background lands here, so the tile fills in without touching the grid.
        .onReceive(NotificationCenter.default.publisher(for: .mcvaultPosterReady)) { note in
            guard let ready = note.object as? Int64, ready == id else { return }
            image = NSImage(contentsOf: VaultPaths.posterURL(id))
            if let image { onLoad?(image.size) }
        }
    }
}

/// Drawn over the viewport when a decoder run delivered no frames at all.
///
/// Without it the pane sat on an empty rectangle: pressing Play on a container the engine refuses
/// looked like a dead button, which is how the RawCam folder was reported. The message comes from
/// `DecoderFailure` in the core, so the window and `mcindex preview` say the same words.
struct DecoderFailureCard: View {
    let message: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: Theme.Typography.caption))
                    .foregroundStyle(Theme.Status.warning)
                Text("This clip can't play")
                    .font(Theme.Typography.system(Theme.Typography.callout,
                                                  weight: Theme.Typography.weightSemibold))
                    .foregroundStyle(Theme.Text.primary)
            }
            Text(message)
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: 360, alignment: .leading)
        .background(shape.fill(Theme.Surface.card))
        .overlay(shape.strokeBorder(Theme.Status.warningEdge, lineWidth: Theme.Layout.stroke))
    }
}

// MARK: - Chrome

/// The page for a drive that is attached but not in the library. It answers the two questions a row in the
/// sidebar cannot: has this drive been looked at, and what did that find? The Refresh button is the only thing
/// worth doing here, so nothing starts without it.
struct DriveIntro: View {
    let name: String
    /// True once a scan has run and found nothing. False means it has never been read.
    let scanned: Bool
    let scanning: Bool
    let progress: Double
    /// Why the last attempt failed, when it did. A card the app may not read must not be called empty.
    var failure: String? = nil
    var onRefresh: () -> Void

    private var title: String {
        if let failure { return "MCVault could not read this disk" }
        return scanned ? "No footage was found on this disk" : "This disk hasn't been scanned yet"
    }

    private var detail: String {
        if failure != nil {
            return "It was read and the disk answered with something MCVault could not open. Refresh will try "
                 + "again; if it keeps failing, the card may need ejecting and reconnecting."
        }
        return scanned
            ? "MCVault read every folder on the disk and found no MotionCam clips. If footage has been copied "
              + "onto it since, Refresh will read it again."
            : "MCVault has not looked at this disk. Refresh reads it for MotionCam clips and adds what it "
              + "finds to the library."
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: failure != nil ? "exclamationmark.triangle"
                             : (scanned ? "externaldrive.badge.xmark" : "externaldrive.badge.questionmark"))
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Theme.Text.tertiary)
                .padding(.bottom, 2)

            Text(name)
                .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
                .tracking(Theme.Typography.tracking(Theme.Typography.trackingEyebrow, size: Theme.Typography.micro))
                .textCase(.uppercase)
                .foregroundStyle(Theme.Text.tertiary)

            Text(title)
                .font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightSemibold))
                .foregroundStyle(Theme.Text.primary)

            Text(detail)
                .font(Theme.Typography.system(Theme.Typography.caption))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.Text.secondary)
                .frame(maxWidth: 380, alignment: .center)

            if let failure, !scanning {
                Text("What came back: \(failure)")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.Status.warning)
                    .frame(maxWidth: 380)
            }

            if scanning {
                VStack(spacing: 8) {
                    ProgressView(value: progress).frame(width: 220)
                    Text("Scanning · \(Int(progress * 100))%")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                }
                .padding(.top, 4)
            } else {
                Button("Refresh") { onRefresh() }
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 2)
                Text("Reading the disk moves nothing and changes no file. If nothing is found, nothing is added.")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(maxWidth: 340)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptyState: View {
    /// What to do when there is nothing to show. Nil in the sidebar preview, where there is no model.
    var onChooseFolder: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            if let mark = AppMark.mark {
                Image(nsImage: mark)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .opacity(0.85)
            } else {
                Image(systemName: "square.stack.3d.down.right")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            Text("No clips in this view")
                .font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightSemibold))
                .foregroundStyle(Theme.Text.primary)
            Text("Point MCVault at a folder of clips and it will catalogue what it finds — nothing is moved or changed.")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.Text.secondary)
                .frame(maxWidth: 340)
            if let onChooseFolder {
                Button("Choose a Folder…") { onChooseFolder() }
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 2)
            }
            Text("Or press ⌘R to index every mounted volume.")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.tertiary)
                .font(Theme.Typography.system(Theme.Typography.caption))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.Text.secondary)
                .frame(maxWidth: 320)
        }
        // Sits on the browser card, which paints the background.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
