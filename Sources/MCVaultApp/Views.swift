import AVKit
import SwiftUI
import AppKit
import MCRAWCore

// MARK: - Root

/// How wide the sidebar and the inspector are drawn in a window of a given width. The one place pane
/// widths are clamped: `LibraryView` draws what `resolve` returns, and a hairline drag goes through
/// `dragRange`, so the two cannot disagree.
///
/// Each pane has a remembered width (`Theme.Layout` until a seam is dragged). They are drawn
/// at those widths while the browser still gets the list's natural width; when the window is narrower than
/// that, the inspector yields first, down to 300, then the sidebar, down to 208. Below that the browser
/// takes what is left and the list scrolls sideways. Nothing is forgotten: when the window grows, the
/// panes return to their remembered widths.
struct PaneLayout: Equatable {
    static let sidebarRange: ClosedRange<CGFloat> = 208 ... 380
    static let inspectorRange: ClosedRange<CGFloat> = 300 ... 620
    /// Window width that is not a pane or the browser: Aperture has no gutters, only the two hairlines
    /// that are also the resize handles.
    static let chrome: CGFloat = 2 * Theme.Layout.stroke
    /// How far past its frame a pane may still paint before it is clipped. Nothing casts a shadow now.
    static let shadowRoom: CGFloat = 0
    /// What the panes give way to: the browser at the list's natural width.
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

    /// How far a hairline may drag its pane in this window: from the pane's floor up to the widest it can
    /// be drawn, so the hairline stays under the pointer. Widening the sidebar squeezes the inspector
    /// first (it yields first); widening the inspector never squeezes the sidebar.
    static func dragRange(sidebar: Bool, window: CGFloat, otherWanted: CGFloat) -> ClosedRange<CGFloat> {
        let range = sidebar ? sidebarRange : inspectorRange
        let other = sidebar ? inspectorRange.lowerBound : clamp(otherWanted, sidebarRange)
        let top = clamp(room(window) - other, range)
        return range.lowerBound ... top
    }

    /// What the two panes may share without squeezing the browser below the list's natural width.
    private static func room(_ window: CGFloat) -> CGFloat { window - chrome - cardNatural }

    private static func clamp(_ v: CGFloat, _ r: ClosedRange<CGFloat>) -> CGFloat {
        min(max(v, r.lowerBound), r.upperBound)
    }
}

extension View {
    /// Clips a pane to its frame, so a pane narrower than its content cannot paint over the next.
    func paneClip() -> some View {
        clipped()
    }
}

/// Runs the body's colour up behind the title bar, so the window is one piece.
private struct WindowBody: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            window?.titlebarAppearsTransparent = true
            window?.titleVisibility = .hidden
            window?.backgroundColor = Theme.color("#222224")
        }
    }
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct LibraryView: View {
    @ObservedObject var model: LibraryModel
    /// The remembered pane widths: Aperture's until a hairline is dragged. What is drawn is
    /// `PaneLayout.resolve` of these for the window's width. Not remembered between launches, as before.
    @State private var sidebarWidth = Theme.Layout.sidebarWidth
    @State private var inspectorWidth = Theme.Layout.inspectorWidth

    var body: some View {
        GeometryReader { geo in
            panes(window: geo.size.width)
        }
        .background(HW.body)
        .background(WindowBody())
        .foregroundStyle(Theme.Text.primary)
        .sheet(item: $model.sendRequest) { ResolveSendSheet(clips: $0.clips, model: model).apertureSheet() }
        .sheet(isPresented: $model.showsSendRun) { SendRunSheet(model: model).apertureSheet() }
        .sheet(item: $model.moveSummary) { MoveSummarySheet(summary: $0, model: model).apertureSheet() }
        .sheet(item: $model.pendingDelete) { DeleteConfirmSheet(pending: $0, model: model).apertureSheet() }
        .sheet(item: $model.pendingPhoneDelete) { PhoneDeleteSheet(pending: $0, model: model).apertureSheet() }
        .sheet(item: $model.renameTarget) { RenameSheet(target: $0, model: model).apertureSheet() }
        .sheet(isPresented: $model.showWirelessPair) { WirelessPairSheet(model: model).apertureSheet() }
        .sheet(item: $model.pendingFolderDelete) { DeleteFolderSheet(pending: $0, model: model).apertureSheet() }
        .sheet(item: $model.pendingVolumeRemoval) { RemoveVolumeSheet(pending: $0, model: model).apertureSheet() }
        .sheet(item: $model.unmountProblem) { UnmountBlockedSheet(problem: $0, model: model).apertureSheet() }
        .sheet(item: $model.missingRemoval) { MissingRemovalSheet(pending: $0, model: model).apertureSheet() }
        .sheet(item: $model.expandedPlayer) { ExpandedPlayerSheet(request: $0, model: model).apertureSheet() }
        .sheet(isPresented: $model.showLookLibrary) { LookLibrarySheet(model: model).apertureSheet() }
        .sheet(item: $model.trimRequest) { TrimSheet(ids: $0.ids, model: model).apertureSheet() }
        .sheet(item: $model.copiesRequest) { CopiesSheet(run: CopiesRun($0, model: model), model: model).apertureSheet() }
        .sheet(item: $model.exportRequest) { req in
            ExportOptionsView(count: req.ids.count, marked: model.markedSummary(req.ids), onExport: { markedOnly in
                model.exportRequest = nil
                model.exportGraded(req.ids, markedOnly: markedOnly)
            }, onCancel: { model.exportRequest = nil })
            .apertureSheet()
        }
        .cullingKeys(for: model)
        // Phones are discovered on launch and whenever the app comes forward; there is no polling.
        .onAppear { model.discoverPhones(force: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.discoverPhones()
        }
    }

    /// One body: the header across the top, then the left column, the clips and the panel. The columns meet at
    /// seams, and each seam is also its resize handle. The coloured lines are drawn over all of it.
    private func panes(window: CGFloat) -> some View {
        let layout = PaneLayout.resolve(window: window, sidebar: sidebarWidth, inspector: inspectorWidth)
        return VStack(spacing: 0) {
            HeaderBar(model: model)
            HStack(spacing: 0) {
                Sidebar(model: model)
                    .frame(width: layout.sidebar)
                    .paneClip()

                PaneResizer(width: layout.sidebar,
                            range: PaneLayout.dragRange(sidebar: true, window: window, otherWanted: inspectorWidth),
                            direction: 1) { sidebarWidth = $0 }
                    .zIndex(2)

                BrowserCard(model: model)
                    .layoutPriority(1)

                PaneResizer(width: layout.inspector,
                            range: PaneLayout.dragRange(sidebar: false, window: window, otherWanted: sidebarWidth),
                            direction: -1) { inspectorWidth = $0 }
                    .zIndex(2)

                inspector
                    .frame(width: layout.inspector)
                    .frame(maxHeight: .infinity)
                    .paneClip()
                    .linePin(LinePins.inspector)
            }
        }
        .frame(width: window)
        .overlayPreferenceValue(LinePins.self) { pins in
            GeometryReader { geo in
                LineMap(model: model, pins: pins.mapValues { geo[$0] })
                if model.showLookPicker, let key = pins[LinePins.look].map({ geo[$0] }) {
                    LookDropdown(model: model, key: key, room: geo.size)
                }
            }
        }
    }

    @ViewBuilder private var inspector: some View {
        if model.selectedPhone != nil {
            // On the phone the column is the batch: Mode, Destination, the switches, In flight.
            PhoneOffloadColumn(model: model)
        } else if model.mode == .calendar {
            // In Calendar the column is the day's instrument panel, not a clip's.
            DayDetailColumn(model: model)
        } else if let clip = model.selectedClip {
            // The instrument panel (Inspector.swift): one clip, or the bulk panel for a selection.
            Inspector(clip: clip, model: model)
        } else {
            // Nothing focused: what a click does, and where the clips live.
            EmptyInspector(model: model)
        }
    }
}

// Sidebar: Sidebar.swift. Toolbar, browser, OSD strip and list: Browser.swift.
// Calendar and day detail: CalendarView.swift. The contact sheet: Grid.swift.

/// Shared by list rows and grid tiles. Move acts on the whole selection when the clicked clip is in it.
struct ClipContextMenu: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel

    var body: some View {
        Button("Open Large") { model.openPlayerWindow(clip) }
        Divider()
        if clip.kind == .mlv {
            if let m = model.mlvMount(for: clip) {
                Button("Unmount DNG sequence") { model.unmountMLV(m) }
            } else {
                Button("Mount as DNG sequence") { model.mount(clip) }
            }
        } else if clip.kind == .mcraw {
            Button("Play in mcraw4vulkan") { model.play(clip) }
            if model.selectionCount > 1, model.selectedIds.contains(clip.id) {
                Button("Mount \(model.selectionCount) Clips as DNG Sequences") { model.mountSelection() }
                Button("Unmount \(model.selectionCount) Clips") { model.unmountSelection() }
            } else if model.mount(for: clip) != nil {
                Button("Unmount DNG sequence") { model.selectOnly(clip.id); model.unmountSelection() }
            } else {
                Button("Mount as DNG sequence") { model.mount(clip) }
            }
        } else if !clip.isStock {
            Button("Play in mcraw4vulkan") { model.play(clip) }
        }
        // Stock-camera media is never offered to the raw player, but it is sent: video as a movie, a photo as
        // a still.
        if ClipFormat.sendable(clip) {
            let n = model.selectionCount > 1 && model.selectedIds.contains(clip.id) ? model.selectionCount : 1
            Button(n > 1 ? "Send \(n) Clips to Resolve…" : "Send to Resolve…") { model.askToSend(clip) }
                .disabled(model.resolveSending || model.mountingCount > 0 || model.unmountingCount > 0)
        }
        Button("Reveal in Finder") {
            let chosen = model.selectedIds.contains(clip.id) ? model.selectedClips : [clip]
            model.revealInFinder(chosen.map(\.path))
        }
        Divider()
        let ids = model.actionIds(for: clip)
        if clip.canDevelop {
            Button("Copy Grade") { model.copyGrade(from: clip) }
                .disabled(!model.hasGrade(clip))
        }
        if model.develop.clipboard != nil {
            Button(ids.count > 1 ? "Paste Grade to \(ids.count) Clips" : "Paste Grade") { model.pasteGrade(to: ids) }
        }
        if clip.canDevelop {
            Button(ids.count > 1 ? "Auto White Balance and Exposure on \(ids.count) Clips" : "Auto White Balance and Exposure") {
                model.autoGrade(ids)
            }
            .disabled(!model.canAutoGrade(ids))
        }
        if clip.canDevelop {
            Button(ids.count > 1 ? "Reset Grade on \(ids.count) Clips" : "Reset Grade") { model.resetGrades(ids) }
                .disabled(!model.canResetGrades(ids))
        }
        if model.canUndoPasteGrade {
            Button("Undo Grade Change") { model.undoPasteGrade() }
        }
        if clip.canDevelop {
            Button(ids.count > 1 ? "Export \(ids.count) Graded Movies…" : "Export Graded Movie…") {
                model.exportRequest = ExportRequest(ids: ids)
            }
        }
        let cut = model.trimmable(ids)
        if !cut.isEmpty {
            Button(ids.count > 1 ? "Trim \(cut.count) to In and Out…" : "Trim to In and Out…") {
                model.trimRequest = TrimRequest(ids: cut.map(\.id))
            }
            .disabled(model.moveProgress != nil || model.offloadRunning)
        }
        if model.clips.contains(where: { $0.format == .mcraw && model.ofxMovies[$0.id] != nil && ids.contains($0.id) }) {
            Button("Remove Duplicates and Links…") { model.requestCopies(ids) }
                .disabled(model.moveProgress != nil || model.offloadRunning)
        }
        Divider()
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
    /// Called with the image's size once it is loaded; the grid uses it to learn a poster's true aspect.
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
                    .font(Theme.Typography.mono(8, weight: Theme.Typography.weightMedium))
                    .tracking(0.6)
                    .foregroundStyle(Theme.Surface.artInk)
                    .padding(.horizontal, 4)
                    .frame(height: 14)
                    .background(RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Theme.Status.badgeWash))
                    .padding(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .allowsHitTesting(false)
            }
        }
        // Keyed on the version too, so rotating a poster reloads it from disk instead of showing
        // the decoded image the view already holds.
        .task(id: "\(id)-\(version)") {
            let url = GradedPosters.url(for: id)
            image = NSImage(contentsOf: url)
            if let image { onLoad?(image.size) }
        }
        // A poster backfilled in the background lands here, so the tile fills in without touching the grid.
        .onReceive(NotificationCenter.default.publisher(for: .mcvaultPosterReady)) { note in
            guard let ready = note.object as? Int64, ready == id else { return }
            image = NSImage(contentsOf: GradedPosters.url(for: id))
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
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: Theme.Typography.caption))
                    .foregroundStyle(Theme.Status.warning)
                Text("This clip can't play")
                    .font(Theme.Typography.system(12.5, weight: Theme.Typography.weightSemibold))
                    .foregroundStyle(Theme.Text.primary)
            }
            Text(message)
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: 360, alignment: .leading)
        .background(shape.fill(Theme.Glass.solidFill))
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
        if failure != nil { return "MCVault could not read this disk" }
        return scanned ? "No footage was found on this disk" : "This disk hasn't been scanned yet"
    }

    private var detail: String {
        if failure != nil {
            return "It was read and the disk answered with something MCVault could not open. Refresh will try "
                 + "again; if it keeps failing, the card may need ejecting and reconnecting."
        }
        return scanned
            ? "MCVault read every folder on the disk and found no camera clips. If footage has been copied "
              + "onto it since, Refresh will read it again."
            : "MCVault has not looked at this disk. Refresh reads it for camera clips and adds what it "
              + "finds to the library."
    }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                CropMarks(length: 14, weight: 1.5).fill(Theme.Text.tertiary)
                Image(systemName: failure != nil ? "exclamationmark.triangle"
                                 : (scanned ? "externaldrive.badge.xmark" : "externaldrive.badge.questionmark"))
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            .frame(width: 96, height: 72)
            .padding(.bottom, 2)

            MonoLabel(text: name, size: 10, tracking: 0.12)

            Text(title)
                .font(Theme.Typography.display(15))
                .foregroundStyle(Theme.Text.primary)

            Text(detail)
                .font(Theme.Typography.system(12.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.Text.secondary)
                .frame(maxWidth: 380, alignment: .center)

            if let failure, !scanning {
                Text("What came back: \(failure)")
                    .font(Theme.Typography.mono(11))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.Status.warning)
                    .frame(maxWidth: 380)
            }

            if scanning {
                VStack(spacing: 8) {
                    ProgressView(value: progress).frame(width: 220).tint(Theme.Accent.brandLine)
                    MonoLabel(text: "Scanning · \(Int(progress * 100))%", size: 10, tracking: 0.08)
                }
                .padding(.top, 4)
            } else {
                Button("Refresh") { onRefresh() }
                    .buttonStyle(SheetButtonStyle(kind: .defaultWhite))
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

/// `07-empty`: absence drawn with the same instruments — an empty crop-mark slate, a sentence that says
/// what is missing, and the one thing to do about it.
struct EmptyState: View {
    /// What to do when there is nothing to show. Nil in the sidebar preview, where there is no model.
    var onChooseFolder: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                CropMarks(length: 18, weight: 1.5).fill(Theme.Text.tertiary.opacity(0.8))
                VStack(spacing: 4) {
                    Text("0 FR")
                    Text("00:00:00:00")
                }
                .font(Theme.Typography.mono(11))
                .foregroundStyle(Theme.Text.tertiary)
            }
            .frame(width: 180, height: 110)
            .padding(.bottom, 6)
            Text("No clips in this view")
                .font(Theme.Typography.display(15))
                .foregroundStyle(Theme.Text.primary)
            Text("Point MCVault at a folder of clips and it will catalogue what it finds — nothing is moved or changed.")
                .font(Theme.Typography.system(12.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.Text.secondary)
                .frame(maxWidth: 340)
            if let onChooseFolder {
                Button("Choose a Folder…") { onChooseFolder() }
                    .buttonStyle(SheetButtonStyle(kind: .defaultWhite))
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 2)
            }
            MonoLabel(text: "Or press ⌘R to index every mounted volume", size: 10, tracking: 0.06)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
