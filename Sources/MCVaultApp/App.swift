import AVKit
import SwiftUI
import AppKit
import MCRAWCore

// MARK: - App

/// Before anything of the app exists: launchd starts this same program, without a window, to run the DNG drive.
@main
enum Entry {
    static func main() {
        LibraryMount.serveIfAsked()
        MCVaultApp.main()
    }
}

struct MCVaultApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = LibraryModel()
    @AppStorage(HWKey.namesKey) private var keyNames = false

    /// `--snapshot <path>` writes a PNG and quits before any window reaches the screen: a change has to
    /// be *seen*, and opening a window would scramble the user's tiling layout. With `--view` it renders
    /// the real app offscreen (`AppSnapshot`).
    init() {
        let argv = CommandLine.arguments
        guard let i = argv.firstIndex(of: "--snapshot"), i + 1 < argv.count else {
            Self.refreshOnceIfAsked(argv)
            return
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        MainActor.assumeIsolated {
            if argv.contains("--view") { AppSnapshot.run(to: argv[i + 1], argv: argv) }
            FileHandle.standardError.write(Data("snapshot: --view is required\n".utf8))
            exit(2)
        }
    }

    /// `--refresh <out.txt>` indexes the mounted volumes once, writes a one-line report and quits
    /// before any window exists — the same rule as `--snapshot`: a result that has to be *seen*
    /// without taking over the screen, because the user runs a tiling window manager.
    private static func refreshOnceIfAsked(_ argv: [String]) {
        guard let i = argv.firstIndex(of: "--refresh"), i + 1 < argv.count else { return }
        NSApplication.shared.setActivationPolicy(.prohibited)
        MainActor.assumeIsolated {
            let model = LibraryModel()
            let before = model.allClips.count
            model.refreshLibrary()
            let deadline = Date().addingTimeInterval(900)
            while model.refreshing, Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            let line = [
                model.refreshing ? "refresh: TIMED OUT" : "refresh: done",
                model.notice ?? "(no notice)",
                "clips \(before) → \(model.allClips.count)",
                "folders \(model.visibleFolders.count)",
            ].joined(separator: " · ")
            try? line.write(to: URL(fileURLWithPath: argv[i + 1]), atomically: true, encoding: .utf8)
            print(line)
            exit(model.refreshing ? 1 : 0)
        }
    }

    var body: some Scene {
        WindowGroup("MCVault") {
            AppRoot(model: model)
        }
        // Wide enough that the table has its natural width with the inspector at its floor; macOS
        // shrinks it to fit a smaller screen. The floor is `AppRoot`'s minimum frame.
        .defaultSize(width: AppRoot.defaultSize.width, height: AppRoot.defaultSize.height)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Catalogue a Drive or Folder…") { model.catalogueFolder() }
                    .keyboardShortcut("o")
                    .disabled(model.refreshing)
                Button("Connect a Phone over Wi-Fi…") { model.showWirelessPair = true }
                    .disabled(model.adbMissing)
                Divider()
                Button("Refresh Library") { model.refreshLibrary() }
                    .keyboardShortcut("r")
                    .disabled(model.refreshing)
                Button("Reload From Catalogue") { model.reload() }
                    .help("Re-read the catalogue without touching the disks")
                Divider()
                Button("Rotate Poster Right") { model.rotateSelection(turns: 1) }
                    .keyboardShortcut("]", modifiers: .command)
                Button("Rotate Poster Left") { model.rotateSelection(turns: -1) }
                    .keyboardShortcut("[", modifiers: .command)
                Divider()
                Button("Preview Selected Clip") { if let c = model.selectedClip { model.preview(c) } }
                    .keyboardShortcut("y", modifiers: .command)
                Button("Open in mcraw4vulkan") { if let c = model.selectedClip { model.play(c) } }
                    .keyboardShortcut("e", modifiers: .command)
                Divider()
                Button("Select All Clips") { model.selectAllClips() }
                    .keyboardShortcut("a", modifiers: .command)
                Button("Deselect All") { model.escape() }
                    .keyboardShortcut(.escape, modifiers: [])
                Divider()
                Button("Move Selection To…") { model.chooseMoveDestination(for: model.actionIds()) }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(model.selection == nil || model.moveProgress != nil)
                Button("Copy Selection To…") { model.chooseCopyDestination(for: model.actionIds()) }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(model.selection == nil || model.moveProgress != nil)
                Button("Undo Last Move") { model.undoLastMove() }
                    .disabled(!model.canUndoMove || model.moveProgress != nil)
                Divider()
                Button(model.decodeProbeProgress == nil ? "Check Decode Fidelity" : "Checking Decode…") {
                    model.probeDecodeFidelity()
                }
                .disabled(model.decodeProbeProgress != nil)
                Divider()
                // Trash remains the default shortcut; permanent deletion has no shortcut and requires typing DELETE.
                // On the phone page the same key means the phone's selection, never a library one left behind it.
                Button(model.selectedPhone == nil ? "Move Selection to Trash" : "Delete from Phone…") {
                    if model.selectedPhone == nil { model.requestDelete(model.actionIds()) }
                    else { model.requestPhoneDelete(model.phoneSelectedEntries) }
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.selectedPhone == nil
                          ? model.selection == nil || model.moveProgress != nil || model.offloadRunning
                          : !model.canDeleteFromPhone)
                // The culling step: flag rejects, filter to them, and this is the one item that finishes the
                // job for the whole view without going through ⌘A first. It says how many in its own title.
                Button(model.rejectedInView.isEmpty
                       ? "Move Rejected Clips to Trash…"
                       : "Move \(model.rejectedInView.count) Rejected to Trash…") {
                    model.requestDeleteRejected()
                }
                .disabled(model.rejectedInView.isEmpty || model.moveProgress != nil || model.offloadRunning)
                Button("Put Back Last Deletion") { model.restoreLastDelete() }
                    .disabled(model.lastDelete.isEmpty)
                Button("Permanently Delete Last Trashed Batch…") { model.requestPurgeLastDelete() }
                    .disabled(model.lastDelete.isEmpty || model.moveProgress != nil || model.offloadRunning)
                Button("Delete Selection Permanently…") {
                    model.requestDelete(model.actionIds(), permanently: true)
                }
                .disabled(model.selectedPhone != nil || model.actionIds().isEmpty || model.moveProgress != nil || model.offloadRunning)
                Divider()
                Button("Rename Folder…") { model.requestRenameFolder() }
                    .disabled(model.selectedFolder == nil)
                Button("Undo Folder Rename") { model.undoFolderRename() }
                    .disabled(model.lastRename == nil)
                Button("Move Folder to Trash…") { model.requestDeleteFolder() }
                    .disabled(model.selectedFolder == nil || model.moveProgress != nil || model.offloadRunning)
                Button("Put Back Last Folder") { model.restoreLastFolderDelete() }
                    .disabled(model.lastFolderDelete.isEmpty)
                Button("Remove Duplicates and Links…") { if let f = model.selectedFolder { model.requestCopies(inFolder: f) } }
                    .disabled(model.selectedFolder.map(model.isOfflinePath) ?? true || model.moveProgress != nil || model.offloadRunning)
                Button("Reveal in Finder") { model.revealInFinder(model.actionIds().compactMap { id in
                    model.allClips.first { $0.id == id }?.path
                }) }
                    .disabled(model.selection == nil)
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Button("Proxy…") { model.showProxy = true }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Settings…") { model.showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
                Button("LUTs…") { model.showLookLibrary = true }
                Divider()
                Button("Copy Grade") {
                    let id = model.develop.sheetClip ?? model.selection
                    if let clip = model.allClips.first(where: { $0.id == id }) { model.copyGrade(from: clip) }
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled((model.develop.sheetClip ?? model.selection) == nil)
                Button("Paste Grade") { model.pasteGrade(to: model.gradeTargets()) }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                    .disabled(model.develop.clipboard == nil || model.gradeTargets().isEmpty)
                Button("Auto White Balance and Exposure") { model.autoGrade(model.actionIds()) }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                    .disabled(!model.canAutoGrade(model.actionIds()))
                Button("Undo Grade Change") { model.undoPasteGrade() }
                    .disabled(!model.canUndoPasteGrade)
                Toggle("Show Grades in Thumbnails", isOn: $model.gradedThumbnails)
                Toggle("Show Names Under Keys", isOn: $keyNames)
            }
        }
    }
}

/// The window's content, shared by the `WindowGroup` and `--snapshot --view` so the snapshot renders
/// exactly what ships.
struct AppRoot: View {
    @ObservedObject var model: LibraryModel

    /// The smallest window the layout is drawn for: both panes at their floors (180, 300), the card at
    /// 504 with the table scrolling sideways, every toolbar control whole. A `WindowGroup` takes its
    /// minimum size from the content's, so the window cannot be dragged below this.
    static let minimumSize = CGSize(width: 1020, height: 620)
    static let defaultSize = CGSize(width: 1440, height: 900)

    var body: some View {
        LibraryView(model: model)
            .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
            .sheet(isPresented: $model.showSettings) { SettingsSheet(model: model).apertureSheet() }
            .sheet(isPresented: $model.showProxy) { ProxySheet(model: model).apertureSheet() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A SwiftPM executable has no bundle, so it launches as an accessory by default.
        NSApp.setActivationPolicy(.regular)
        // A retired setting is deleted here, not just ignored: leaving `HighlightRecovery` in defaults is
        // what made an earlier dead transform keep applying after its control was removed.
        UserDefaults.standard.removeObject(forKey: LivePlayerController.recoveryKey)
        // The hardware look has one body, and it is dark: sheets, menus and panels follow it.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        // Inside MCVault.app this is already the bundle icon; set explicitly so a run from
        // `swift run` still shows the app's own mark in the Dock and in About.
        if let icon = AppMark.icon { NSApp.applicationIconImage = icon }
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    /// A preview that just looped leaves its decoder writing the audio sidecar for a couple of seconds.
    /// Quitting must not orphan it with its scratch directory.
    func applicationWillTerminate(_ notification: Notification) {
        LiveFrameSource.settleTails(timeout: 0)
    }
}

// MARK: - Model

enum ViewMode: String, CaseIterable { case list = "List", grid = "Grid", calendar = "Calendar" }

/// A column in the list view, which doubles as its sort key.
enum SortKey: String, CaseIterable {
    case file, shot, duration, fps, resolution, iso, shutter, lens, device
    /// Not a library column; the phone browser sorts by it.
    case size

    var title: String {
        switch self {
        case .file: "FILE"; case .shot: "SHOT"; case .duration: "DUR"; case .fps: "FPS"
        case .resolution: "RESOLUTION"; case .iso: "ISO"; case .shutter: "SHUTTER"
        case .lens: "LENS"; case .device: "DEVICE"; case .size: "SIZE"
        }
    }
}

struct VolumeRow: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let count: Int
    let bytes: Int64
}

struct FolderRow: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let count: Int
}

/// The last DNG still export, kept long enough for the inspector and expanded player to confirm where
/// the file went. `url` is nil on failure.
struct DNGNotice: Identifiable, Equatable {
    let id = UUID()
    let clipID: Int64
    let message: String
    let detail: String
    let url: URL?
    let isError: Bool
}

@MainActor
final class LibraryModel: ObservableObject {
    @Published var clips: [Clip] = []
    @Published var volumes: [VolumeRow] = []
    /// Selection lives in the core so ⌘/⇧ rules are tested rather than eyeballed.
    @Published private(set) var selectionState = SelectionState()
    @Published var selectedVolume: String?
    @Published var selectedFolder: String?
    @Published var drillDown = true
    @Published var search = ""
    // MCVAULT_VIEW=grid starts in grid view (handy for screenshots and demos).
    @Published var mode: ViewMode = ViewMode(rawValue: ProcessInfo.processInfo.environment["MCVAULT_VIEW"] ?? "") ?? .list
    @Published var problems: [String] = []

    // MARK: filters + sorting

    /// Structured filters sit alongside the free-text search. nil means "any".
    @Published var filterDevice: String?
    @Published var filterLens: Double?
    @Published var filterFPS: Double?
    @Published var filterResolution: String?
    /// Set by clicking a day in the calendar view.
    @Published var filterDay: Date?
    /// The clips every filter except Day admits. The calendar counts these, so picking a day does not
    /// empty the rest of the month.
    @Published private(set) var dayScope: [Clip] = []
    /// The month the calendar shows. Its header and the day-detail column both read it.
    @Published var calendarMonth: Date = LibraryModel.monthStart(Date())

    static func monthStart(_ date: Date) -> Date {
        Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: date)) ?? date
    }

    /// Picks a calendar day (nil clears it), through the same Day filter the filter bar shows.
    func pickDay(_ day: Date?) {
        filterDay = day.map { Calendar.current.startOfDay(for: $0) }
        applyFilters()
    }

    // Curation filters. These are what a saved view is mostly made of.
    @Published var filterTag: String?
    @Published var filterMinRating = 0          // 0 = any, 1...5 = at least this many stars
    @Published var filterFlag: Int?             // nil = any, 1 = picks only, -1 = rejects only
    /// Only clips currently mounted as a DNG sequence: the fast path to unmounting a few, since the
    /// browser then narrows to exactly the rows that hold a mount.
    @Published var filterMountedOnly = false
    /// nil = every clip, true = only clips with a proxy, false = only clips without one.
    @Published var filterProxy: Bool? = nil
    /// Only here, or also on another drive (Places.swift).
    @Published var filterCopies: CopyFilter? = nil
    /// Which clips MCRAW OFX can open in Resolve, by the MotionCam file they have.
    enum MotionCamFilter: String, Codable, CaseIterable {
        case link, movie, none
        var title: String { switch self { case .link: "Link"; case .movie: "MOV"; case .none: "None" } }
        var menu: String {
            switch self { case .link: "Has a link"; case .movie: "Has a MOV"; case .none: "RAW without either" }
        }
    }
    @Published var filterMotionCam: MotionCamFilter? = nil
    /// Which drives hold the same footage; rebuilt by `reload`.
    @Published private(set) var places = ClipPlaces()
    /// The drives with clips in the current view: their lines are lit.
    @Published private(set) var drivesInView: Set<String> = []
    /// How full each attached drive is, and the colour each drive was given.
    @Published var driveSpace: [String: DriveSpace] = [:]
    @Published var lineColours = LibraryModel.savedLineColours()
    /// Raw container or a DirectLog movie — the one facet that has to exist once a library holds both.
    /// The Media facet: format, which is kind and origin together, so stock video and stills are their own
    /// choices and never counted as DirectLog.
    @Published var filterFormat: MediaFormat? = nil

    /// Display names for volumes, e.g. `VAULT → SSD-1`. Only what is *shown* changes: the stored name stays
    /// the key, so "is this disk connected" keeps being answered by the kernel's mount table rather than by
    /// a label someone typed. Used for screenshots and demos, and harmless otherwise.
    @Published var volumeAliases: [String: String] = [:]

    func displayVolume(_ name: String) -> String { volumeAliases[name] ?? name }

    @Published var savedViews: [SavedView] = []
    /// Tag → clip count, for autocomplete and the sidebar.
    @Published var tagCounts: [(tag: String, count: Int)] = []

    @Published var sortKey: SortKey = .shot
    @Published var sortAscending = false

    /// Colour settings from earlier builds. Nothing reads them any more; they are cleared so a stale
    /// value (one machine had `tone3 = custom`, which played raw Apple Log with no LUT) cannot linger.
    private static let retiredColourKeys = ["tone3", "gamut2", "wb4", "previewSaturation", "wbStrength", "ootf"]

    /// Grid tile width in points, user-adjustable and remembered between launches.
    @Published var tileWidth: CGFloat = CGFloat(UserDefaults.standard.object(forKey: "tileWidth") as? Double ?? 190) {
        didSet { UserDefaults.standard.set(Double(tileWidth), forKey: "tileWidth") }
    }

    func toggleSort(_ key: SortKey) {
        if sortKey == key { sortAscending.toggle() }
        else {
            sortKey = key
            // Dates and numbers read best newest/largest first; text reads best A-Z.
            sortAscending = (key == .file || key == .device || key == .resolution)
        }
        applyFilters()
    }
    /// Expanded directories in the sidebar, by path.
    @Published var expandedFolders: Set<String> = []
    /// A delete waiting for its sheet, and the last batch that went to the Trash (so it can come back).
    @Published var pendingDelete: PendingDelete?
    @Published var lastDelete: [FileOps.Moved] = []
    /// A folder rename waiting for its sheet, and the last one done (so it can be undone).
    @Published var renameTarget: RenameTarget?
    @Published var pendingFolderDelete: PendingFolderDelete?
    /// A drive about to leave the library. Its files are not touched: only the rows go, so the disk can be
    /// scanned back in at any time.
    @Published var pendingVolumeRemoval: PendingVolumeRemoval?
    /// The last folder moved to the Trash, so it can be put back.
    @Published var lastFolderDelete: [FileOps.Moved] = []
    @Published var lastRename: RenameChange?
    /// Preorder list of the folders the sidebar should draw, collapsed subtrees omitted.
    @Published private(set) var visibleFolders: [FolderNode] = []
    private(set) var folderIndex: [String: FolderNode] = [:]
    private(set) var rootFolders: [String] = []
    /// Bumped whenever a poster file is rewritten, so views reload instead of showing a stale image.
    @Published var posterVersion = 0
    /// How many posters a bulk action still has to process, for the status line.
    @Published var rotatingCount = 0
    /// The size of the rotation batch `rotatingCount` counts down from, for the dock's "rotating 1/3".
    @Published var rotatingTotal = 0
    /// Live in-app preview: frames are rendered as they decode, nothing is written to disk.
    @Published var livePreview: LivePlayerController?
    @Published var previewClipId: Int64?
    /// The DirectLog clip in the hero. Separate from `livePreview` because the file needs no decoder from
    /// the engine: the frames come from ffmpeg, the same pipeline the phone column uses.
    @Published var movieClip: Clip?
    /// Bumped by ⌘Y when the loaded movie is asked for again; `MovieHero` watches it and toggles playback,
    /// because the transport belongs to the view, not the model.
    @Published var movieToggleToken = 0

    /// What MCRAW playback looks like: Standard (the Resolve CST, the default), Log (the LOG setting as it
    /// has always played), or one of the user's looks. App-wide and persisted; posters, DNG stills, proxies
    /// and Resolve sends never read it.
    @Published var previewLook: PreviewLook = LibraryModel.storedPreviewLook() {
        didSet {
            guard previewLook != oldValue else { return }
            UserDefaults.standard.set(previewLook.storageValue, forKey: Self.previewLookKey)
            if previewLook != .log { lastNonLogLook = previewLook }
            // Re-rendering the preview mutates @Published state; doing it inline inside the button's view
            // update can wedge the view hierarchy, so it happens on the next runloop turn.
            Task { @MainActor in self.applyPreviewLook() }
            // A movie hero reopens itself (`MovieHero` watches `showLog`): the transform is baked into frames.
        }
    }
    static let previewLookKey = "previewLook"
    /// What `previewLook` actually resolved to: the cube playing, or Standard with a reason when a user look
    /// went missing. The toolbar, inspector and expanded player describe this, not the request.
    @Published private(set) var activeLook: ResolvedLook = .standard
    /// Set while a requested user look cannot play (missing, changed, not Apple Log): shown in the inspector.
    @Published var lookNotice: String?
    /// The previous non-LOG choice, so the movie transports' LOG toggle returns to a user look, not Standard.
    private var lastNonLogLook: PreviewLook = .standard

    /// LOG on or off, for the DirectLog transports, which only know those two states. Turning it off goes back
    /// to whatever was chosen before LOG.
    var showLog: Bool {
        get { previewLook == .log }
        set { previewLook = newValue ? .log : (lastNonLogLook == .log ? .standard : lastNonLogLook) }
    }

    /// The stored choice; a library from before Looks carried a `showLog` boolean, read once as LOG.
    private static func storedPreviewLook() -> PreviewLook {
        if let raw = UserDefaults.standard.string(forKey: previewLookKey), let look = PreviewLook(storageValue: raw) {
            return look
        }
        return UserDefaults.standard.bool(forKey: "showLog") ? .log : .standard
    }

    // MARK: looks (LookLibrarySheet.swift)

    /// `~/.mcvault/looks`. Replaceable only so the snapshot can draw a synthetic library.
    private(set) var lookLibrary = LookLibrary()
    /// Develop (test build): the selected clip's grade.
    let develop = DevelopState()
    @Published private(set) var userLooks: [UserLook] = []
    @Published var showLookLibrary = false
    /// The look picker hangs from the header's look key.
    @Published var showLookPicker = false
    /// The last Add Looks…, for the sheet's import review. Cleared when the sheet closes.
    @Published var lookImport: [LookLibrary.ImportOutcome]?

    /// Resolve the selection and hand it to the players. A playing Metal preview swaps on the next frame;
    /// a paused or ffmpeg one re-renders the frame on screen.
    func applyPreviewLook() {
        let resolved = ResolvedLook.resolve(previewLook, library: lookLibrary)
        activeLook = resolved
        lookNotice = resolved.notice
        if let why = resolved.notice { Self.log("look fallback: \(why)") }
        if let id = previewClipId, let clip = allClips.first(where: { $0.id == id }) {
            livePreview?.look = develop.look(for: clip, fallback: resolved)
        } else {
            livePreview?.look = resolved
        }
    }

    /// The selected user look's entry, when one is selected.
    var selectedUserLook: UserLook? { previewLook.userID.flatMap { lookLibrary.look(id: $0) } }

    /// The playing user look's short name ("Warm Print 250"), or nil when Standard or Log is playing.
    var activeUserLookName: String? {
        guard let id = activeLook.userID else { return nil }
        return lookLibrary.look(id: id)?.shortName ?? activeLook.name
    }

    func useLookLibrary(_ library: LookLibrary) {
        lookLibrary = library
        userLooks = library.looks
        applyPreviewLook()
    }

    func importLooks(_ urls: [URL]) {
        let outcomes = lookLibrary.importFiles(urls)
        userLooks = lookLibrary.looks
        lookImport = outcomes
        let added = outcomes.filter { if case .added = $0.kind { return true } else { return false } }.count
        Self.log("looks: imported \(added) of \(outcomes.count)")
    }

    /// Removes a look's copy and derived cubes. If it was playing, the preview falls back to Standard.
    func removeLook(id: String) -> LookLibrary.Removed? {
        let wasSelected = previewLook.userID == id
        let removed: LookLibrary.Removed?
        do { removed = try lookLibrary.remove(id: id) } catch {
            notice = "Could not remove the LUT: \(error.localizedDescription)"
            noticeIsProblem = true
            return nil
        }
        userLooks = lookLibrary.looks
        if wasSelected { previewLook = .standard }
        return removed
    }

    func restoreLook(_ removed: LookLibrary.Removed, select: Bool) {
        do { try lookLibrary.restore(removed) } catch {
            notice = "Could not put the LUT back: \(error.localizedDescription)"
            noticeIsProblem = true
            return
        }
        userLooks = lookLibrary.looks
        if select { previewLook = .user(removed.look.id) }
    }

    /// Removes every look in `ids` (the import review's "remove the ones not built for Apple Log").
    func removeLooks(_ ids: [String]) {
        for id in ids { _ = removeLook(id: id) }
    }

    func setLookOutput(id: String, _ encoding: DisplayEncoding) {
        try? lookLibrary.setOutput(id: id, encoding)
        userLooks = lookLibrary.looks
        if previewLook.userID == id { applyPreviewLook() }
    }

    func setLookInput(id: String, _ space: LogSpace) {
        try? lookLibrary.setInputSpace(id: id, space)
        userLooks = lookLibrary.looks
        if previewLook.userID == id { applyPreviewLook() }
    }

    func renameLook(id: String, to name: String) {
        try? lookLibrary.rename(id: id, to: name)
        userLooks = lookLibrary.looks
        if previewLook.userID == id { applyPreviewLook() }
    }

    func revealLook(_ look: UserLook) {
        NSWorkspace.shared.activateFileViewerSelecting([lookLibrary.cubeURL(for: look)])
    }
    /// Every clip currently mounted as a DNG sequence, discovered from the filesystem + kernel table so
    /// it stays true across restarts and for mounts this app did not create.
    @Published var mounts: [MountedClip] = []
    /// How far a batch mount has got, for the activity dock. Nil while nothing is mounting.
    @Published var mountProgress: MountProgress?
    /// The Resolve sends that read mounted clips, read from their records. See `MountSessions`.
    @Published var mountSessions: [MountSessions.Session] = []
    /// MLV mount folders, from the helper's own registry. One row per source folder, because the helper
    /// serves a folder's clips together — a per-clip row would make one mount look like several.
    @Published var mlvMounts: [MLVMounts.Mount] = []
    /// The catalogue ids behind `mounts`, kept beside it so a tile or a row can ask "is this mounted?"
    /// in O(1) — the grid draws sixty of them per pass and the filter walks the whole library.
    @Published private(set) var mountedClipIDs: Set<Int64> = []
    /// True while a mount-table read is in flight, so a burst of reloads cannot queue several of them.
    private var mountsBusy = false
    @Published var mountingCount = 0
    @Published var unmountingCount = 0
    @Published var resolveSending = false
    /// Where a send to Resolve has got to — mounting clip 12 of 194, importing, building the timeline — so a
    /// long send shows it is moving. Nil when no send is running.
    @Published var resolveProgress: ResolveProgress? {
        didSet { if let p = resolveProgress { sendRun?.progress = p } }
    }
    /// The last send, running or done, for its sheet; and whether that sheet was opened from the capsule.
    @Published var sendRun: SendRun?
    @Published var showsSendRun = false
    @Published var unmountProblem: UnmountProblem?
    /// Clips per drive whose file is gone while that drive is attached. They are hidden from the browser
    /// until the person asks to see them, because a library that lists files a disk does not have is lying.
    @Published var missingByVolume: [String: Int] = [:]
    @Published var showMissing = false
    @Published var missingRemoval: MissingRemoval?
    /// Clips the engine decodes short, by id. Kept out of the clip row: it is a fact about a decoder, not
    /// about the footage, and it is re-measured rather than migrated.
    @Published var decodeNotes: [Int64: DecodeNote] = [:]
    @Published var decodeProbeProgress: (done: Int, total: Int)?
    private var decodeProbeRunning = false
    /// Whether the notice in the status strip is a problem rather than confirmation, so it is drawn as one.
    @Published var noticeIsProblem = false
    /// The graded movie being written, and the ones waiting behind it.
    @Published var exportRun: ExportRun?
    /// Auto white balance and exposure running over a selection.
    @Published var autoRun: AutoRun?
    var gradedPosterQueue: [GradedPosterJob] = []
    var gradedPosterRunning = false
    @Published var gradedThumbnails = GradedPosters.enabled {
        didSet {
            UserDefaults.standard.set(gradedThumbnails, forKey: GradedPosters.enabledKey)
            posterVersion += 1   // every Poster reloads, graded or not
        }
    }
    var exportQueue: [QueuedExport] = []
    let exportStop = ExportStop()
    /// Export options asked for from the library (a sheet); the expanded player uses a popover.
    @Published var exportRequest: ExportRequest?
    @Published var trimRequest: TrimRequest?
    @Published var copiesRequest: CopiesRequest?
    /// What the last grade paste replaced, by fingerprint, for Undo Paste Grade.
    @Published var gradeUndo: [(String, Grade?)] = []

    private(set) var catalog: Catalog?
    private(set) var allClips: [Clip] = []

    // MARK: moving clips (MoveUI.swift)

    /// The batch in flight, for the status bar; nil when idle.
    @Published var moveProgress: ClipMover.Progress?
    /// What the batch in flight is (Copy, Move, Undo, Import) and where it is going, and its speed: the
    /// transfer peek's header and footer. Set with `moveProgress`, cleared with it.
    @Published var moveJob: MoveJob?
    @Published var moveMeter: TransferMeter?
    /// The last move, undo or import, kept after its sheet closes: the dock's done pill and Move summary.
    @Published var lastMove: MoveSummary?
    /// The finished batch, shown as a summary sheet.
    @Published var moveSummary: MoveSummary?
    @Published var canUndoMove = ClipMover.canUndo()

    // MARK: refreshing the library

    /// A scan walks the disk, so it runs off the main actor and reports only progress back here.
    @Published var refreshing = false
    @Published var refreshStatus = ""
    @Published var refreshProgress: Double = 0
    /// The drive whose row in Locations should show a spinner, when a scan was started from that row. The
    /// bottom bar says what is being scanned; a person who just clicked a drive looks at the drive.
    @Published var scanningVolume: String?
    /// A drive picked in the sidebar that is not in the library yet. Selecting it shows a page, because a click
    /// should not start a multi-minute read of a card nobody asked about yet.
    @Published var pendingDrive: String?
    /// Why the last scan of a drive read nothing it could open. A disk the app is not allowed to read must not
    /// be remembered as an empty one.
    @Published var driveScanFailure: ScanFailure?

    struct ScanFailure: Equatable { let volume: String; let message: String }
    /// Drives that were scanned and held no footage. Remembered across launches: an empty card should not go
    /// back to looking like one nobody has tried yet, or the same click gets made again and again.
    @Published var scannedEmpty: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "scannedEmptyVolumes") ?? [])

    /// Re-index every mounted volume the catalogue knows, then reload.
    ///
    /// `reload()` is a database read. A folder written by an offload, a Finder copy or a card reader
    /// stays invisible until something walks the disk, and nothing in this app used to do that except
    /// the hook that runs straight after a phone offload — so footage arriving any other way needed
    /// `mcindex scan` in a terminal, and relaunching showed the same old list. This is that walk,
    /// in-process: `Scanner` is the same indexer the CLI uses, so there is no subprocess to find, no
    /// stale copy of it, and no second catalogue to keep in sync.
    func refreshLibrary() {
        guard !refreshing else { return }
        let roots = refreshRoots()
        guard !roots.isEmpty else {
            notice = "Nothing to refresh — no known volume is mounted."
            return
        }
        let url = VaultPaths.catalogue
        refreshing = true
        refreshProgress = 0
        refreshStatus = roots.count == 1
            ? "scanning \(roots[0].lastPathComponent)…"
            : "scanning \(roots.count) locations…"
        notice = nil
        Task { @MainActor in
            let outcome = await Task.detached(priority: .utility) { () -> (Int, [(String, String)]) in
                guard let catalog = try? Catalog(url: url) else {
                    return (0, [("<catalogue>", "could not be opened")])
                }
                let scan = Scanner.scan(roots: roots, catalog: catalog) { progress in
                    // Six files are indexed at a time; a repaint per file is not worth a main-actor hop.
                    guard progress.completed == progress.total || progress.completed % 8 == 0 else { return }
                    let fraction = progress.total == 0
                        ? 1 : Double(progress.completed) / Double(progress.total)
                    let done = progress.completed, total = progress.total, current = progress.current
                    Task { @MainActor in
                        self.refreshProgress = fraction
                        self.refreshStatus = "\(done)/\(total) · \(current)"
                    }
                }
                return (scan.ok, scan.failed)
            }.value

            self.refreshing = false
            self.refreshProgress = 1
            self.refreshStatus = ""
            self.reload()
            let failed = outcome.1
            if failed.isEmpty {
                self.notice = "Refresh: \(outcome.0) clip\(outcome.0 == 1 ? "" : "s") indexed."
            } else {
                self.notice = "Refresh: \(outcome.0) indexed, \(failed.count) failed."
                self.problems = failed.prefix(3).map {
                    "\(($0.0 as NSString).lastPathComponent): \($0.1)"
                }
            }
        }
    }

    /// The roots a refresh walks: every mounted volume the catalogue already knows.
    ///
    /// A volume holding clips is walked from its root. The boot volume is different — its clips live
    /// in project folders, not at `/` — so only the folders that already hold indexed clips are
    /// walked, which is both far faster and less alarming than a recursive pass over the system disk.
    private func refreshRoots() -> [URL] {
        let mounted = VolumeCatalog.mountedNames()
        let boot = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName)
            ?? "Macintosh HD"
        var roots: [URL] = []
        var seen = Set<String>()
        for row in volumes where mounted.contains(row.name) {
            if row.name == boot {
                let folders = Set(allClips.filter { $0.volume == boot }
                    .map { ($0.path as NSString).deletingLastPathComponent })
                for folder in folders.sorted() where seen.insert(folder).inserted {
                    roots.append(URL(fileURLWithPath: folder))
                }
            } else if seen.insert(VolumeCatalog.root(ofVolume: row.name).path).inserted {
                roots.append(VolumeCatalog.root(ofVolume: row.name))
            }
        }
        return roots
    }

    init() {
        for key in Self.retiredColourKeys { UserDefaults.standard.removeObject(forKey: key) }
        // The stock switch is no longer remembered (see `phoneStockEnabled`).
        if !AppSnapshot.active { UserDefaults.standard.removeObject(forKey: "phoneStockSources") }
        userLooks = lookLibrary.looks
        if previewLook != .log { lastNonLogLook = previewLook }
        activeLook = ResolvedLook.resolve(previewLook, library: lookLibrary)
        lookNotice = activeLook.notice
        develop.attach(self)
        let url = VaultPaths.catalogue
        do {
            catalog = try Catalog(url: url)
        } catch {
            problems.append("catalogue: \(error)")
        }
        reload()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Plugging a disk in is exactly the moment the app is brought forward, so this is the cheapest
            // place to notice that a volume came back.
            Task { @MainActor in self?.refreshVolumeState() }
        }
    }

    /// The focused clip — what the inspector describes.
    var selection: Int64? { selectionState.primary }
    var selectedIds: Set<Int64> { selectionState.ids }
    var selectionCount: Int { selectionState.count }
    var selectedClip: Clip? { clips.first { $0.id == selection } }
    var selectedClips: [Clip] { clips.filter { selectedIds.contains($0.id) } }

    func click(_ clip: Clip, command: Bool = false, shift: Bool = false) {
        selectionState.click(clip.id, order: clips.map(\.id), command: command, shift: shift)
        if let playing = previewClipId, playing != clip.id { stopPreview() }
    }

    /// Select one clip without stopping a preview that is playing it. `click` deliberately stops any other
    /// preview; a culling pass moves the cursor constantly and must not tear the player down on every keystroke.
    func selectOnly(_ id: Int64) {
        guard clips.contains(where: { $0.id == id }) else { return }
        selectionState.click(id, order: clips.map(\.id))
    }

    /// One keystroke of a culling pass: flag what the cursor is on, then stand on the next clip.
    ///
    /// The view may be filtered on the flag itself (`Picks`, `Rejects`), in which case flagging changes what is
    /// on screen underneath the cursor — so the filter is re-applied *first*, and the cursor lands on whatever
    /// now occupies that row rather than skipping a clip or jumping to the top.
    func flagAndAdvance(_ action: Culling.Action) {
        guard moveProgress == nil, !offloadRunning else { return }
        let ids = selectedIds.isEmpty ? (selection.map { [$0] } ?? []) : Array(selectedIds)
        guard !ids.isEmpty, let anchor = selection ?? ids.first,
              let index = clips.firstIndex(where: { $0.id == anchor }) else { return }
        setFlag(action.flag, on: ids)
        if filterFlag != nil { applyFilters() }
        guard action.advances else { return }
        guard let next = Culling.nextIndex(after: index, count: clips.count, stayed: clips.contains { $0.id == anchor }) else {
            clearSelection()
            return
        }
        let clip = clips[next]
        selectOnly(clip.id)
        scrollRequest = clip.id
    }

    /// Play the clip in the window. The first frame arrives as soon as the decoder starts: no
    /// transcode, no cache, no intermediate file.
    func preview(_ clip: Clip) {
        Self.log("preview(\(clip.id)) enter, currently \(previewClipId.map(String.init) ?? "none")")
        // A still is already on screen in the inspector: there is nothing to play.
        if clip.kind == .still { return }
        // A DirectLog movie needs no engine: the file already is a movie. It plays through the frame pipeline
        // (ffmpeg + the CST), the same one the phone column uses, so CineForm and APV show a picture here too.
        // With a grade it plays like a raw clip instead, through the grade, so the two match.
        if clip.kind == .movie, !(isGraded(clip) && clip.logProfile != nil) {
            if movieClip?.id == clip.id {
                // Already loaded: the hero owns the player, so ⌘Y asks it to toggle rather than doing nothing.
                movieToggleToken += 1
                return
            }
            stopPreview()
            movieClip = clip
            return
        }
        // MLV has no decoder in this app: the helper serves DNG frames to Resolve, and the correct place to
        // look at them is the mount. Saying so is better than running the MCRAW decoder into a failure card.
        if clip.kind == .mlv {
            notice = "MLV plays in Resolve — mount it as a DNG sequence first."
            return
        }
        // Same clip already loaded: this is a pause/resume, not a reload. Reloading would drop the very
        // frame the timeline is sitting on.
        if previewClipId == clip.id {
            livePreview?.togglePlayback()
            return
        }
        stopPreview()
        let rotation = catalog?.playbackRotation(for: clip)
        let live = LivePlayerController()
        live.range = part(of: clip)
        live.play(path: clip.path, width: clip.width, height: clip.height,
                  fps: clip.fps ?? 24, frameCount: clip.numFrames, rotation: rotation ?? 0,
                  look: develop.look(for: clip, fallback: activeLook), input: clip.logProfile)
        livePreview = live
        previewClipId = clip.id
        Self.log("preview(\(clip.id)) started, rotation \(rotation ?? 0), look=\(activeLook.userID ?? previewLook.storageValue)")
    }

    /// A clip the browser should scroll into view (a culling keystroke moved the cursor). Cleared by the view
    /// that honours it, so it cannot re-scroll on an unrelated redraw.
    @Published var scrollRequest: Int64?
    @Published var showSettings = false
    @Published var showProxy = false
    @Published var expandedPlayer: ExpandedPlayerRequest?
    @Published var dngNotice: DNGNotice?

    // MARK: - the app itself

    /// The newest MCVault release GitHub has told us about. Kept when a later check fails.
    @Published private(set) var appUpdate: AppUpdate.Release?
    @Published private(set) var appUpdateChecking = false
    /// Whether the last check got an answer; nil until one has finished.
    @Published private(set) var appUpdateSucceeded: Bool?
    private var appUpdateLastAttempt: Date?
    private var appUpdateTimer: Timer?
    private var appUpdateActivation: NSObjectProtocol?
    /// What Settings says beside the version. Only a check that got an answer may say "up to date".
    var appUpdateStatus: String {
        if appUpdateAvailable, let update = appUpdate { return "\(update.version) available" }
        if appUpdateChecking || appUpdateSucceeded == nil { return "checking…" }
        return appUpdateSucceeded == true ? "up to date" : "couldn’t check for updates"
    }
    var appVersion: String { AppUpdate.currentVersion() ?? "—" }
    var appUpdateAvailable: Bool {
        guard let update = appUpdate else { return false }
        return AppUpdate.isNewerAvailable(update, than: AppUpdate.currentVersion())
    }

    /// First run, or a new drive: ask for a folder and catalogue it. This is the whole onboarding — the app
    /// has nothing to show without a library, and telling someone to find a menu bar item is not an answer.
    func catalogueFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Catalogue"
        panel.message = "Choose a folder of MotionCam or Blackmagic Camera clips, or a drive that holds them."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        indexInBackground(roots: [url], label: url.lastPathComponent)
    }

    /// Scan a folder and reload, with the same progress the Refresh button uses.
    func indexInBackground(roots: [URL], label: String) {
        guard !refreshing, !roots.isEmpty else { return }
        refreshing = true
        refreshProgress = 0
        refreshStatus = "scanning \(label)…"
        notice = nil
        // Only a whole drive gets a spinner on its own row; a folder picked by hand has no row to spin.
        let drive = roots.count == 1 ? Self.volumeName(of: roots[0]) : nil
        scanningVolume = drive
        let url = VaultPaths.catalogue
        Task { @MainActor in
            let outcome = await Task.detached(priority: .utility) { () -> (Int, [(String, String)]) in
                guard let catalog = try? Catalog(url: url) else { return (0, [("<catalogue>", "could not be opened")]) }
                let scan = Scanner.scan(roots: roots, catalog: catalog) { progress in
                    let fraction = progress.total == 0 ? 1 : Double(progress.completed) / Double(progress.total)
                    let done = progress.completed, total = progress.total, current = progress.current
                    Task { @MainActor in
                        self.refreshProgress = fraction
                        self.refreshStatus = "\(done)/\(total) · \(current)"
                    }
                }
                return (scan.ok, scan.failed)
            }.value
            self.refreshing = false
            // The scan is the moment the disk and the catalogue get compared: whatever it could not find is
            // either still there or gone, and this says which.
            self.reconcilePresence(force: true)
            self.refreshProgress = 1
            self.refreshStatus = ""
            self.scanningVolume = nil
            if let drive {
                // "Found nothing" and "could not read it" are different answers, and only the first is worth
                // remembering: a permission error would otherwise turn a full card into an empty one for good.
                if outcome.0 == 0, outcome.1.isEmpty {
                    self.scannedEmpty.insert(drive)
                } else {
                    self.scannedEmpty.remove(drive)
                }
                UserDefaults.standard.set(Array(self.scannedEmpty), forKey: "scannedEmptyVolumes")
                if outcome.0 == 0, let first = outcome.1.first {
                    self.driveScanFailure = ScanFailure(volume: drive, message: first.1)
                } else {
                    self.driveScanFailure = nil
                }
                // Landing in the drive when it has footage is the whole point of pressing Refresh; an empty
                // result leaves the page up, saying so.
                if outcome.0 > 0, self.pendingDrive == drive {
                    self.pendingDrive = nil
                    self.selectedVolume = drive
                }
            }
            self.reload()
            self.notice = outcome.1.isEmpty
                ? "Catalogued \(outcome.0) clip\(outcome.0 == 1 ? "" : "s") from \(label)."
                : "Catalogued \(outcome.0); \(outcome.1.count) failed."
        }
    }

    /// Ask at launch, then keep asking while the app stays open: on a timer, and when the person comes back to
    /// the app, since a timer does not run while the Mac sleeps.
    func startAppUpdateChecks() {
        guard appUpdateTimer == nil else { return }
        appUpdateTimer = Timer.scheduledTimer(withTimeInterval: AppUpdate.retryInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkAppUpdateIfDue() }
        }
        appUpdateTimer?.tolerance = 60
        appUpdateActivation = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkAppUpdateIfDue() }
        }
        checkAppUpdateIfDue()
    }

    private func checkAppUpdateIfDue() {
        guard AppUpdate.isCheckDue(lastAttempt: appUpdateLastAttempt, succeeded: appUpdateSucceeded ?? false)
        else { return }
        checkAppUpdate()
    }

    /// Being offline is not a problem with the app, so a failure raises no alert; Settings says it.
    func checkAppUpdate() {
        guard !appUpdateChecking else { return }
        appUpdateChecking = true
        appUpdateLastAttempt = Date()
        Task { @MainActor in
            let release = await Task.detached(priority: .utility) { try? AppUpdate.latest() }.value
            if let release { appUpdate = release }
            appUpdateSucceeded = release != nil
            appUpdateChecking = false
        }
    }

    /// MCVault and its decoder together: what "Check for updates" means to the person pressing it. A decoder
    /// that came inside the app is updated with it, so there is nothing separate to ask about.
    func checkForUpdates() {
        checkAppUpdate()
        if !engineIsBuiltIn { checkEngine() }
    }

    var engineIsBuiltIn: Bool { engineInUse?.source == Engine.Source.bundled.rawValue }

    // MARK: - the decoder engine

    /// Which engine the app will run, straight from the resolver, so the sheet cannot disagree with the
    /// player about what is installed.
    var engineInUse: (executable: String, version: String?, source: String)? {
        Engine.resolve().map { ($0.executable.path, $0.version, $0.source.rawValue) }
    }

    @Published private(set) var engineBusy = false
    @Published private(set) var engineProgress: Double = 0
    @Published private(set) var engineStatus = ""
    /// Latest published release, nil until checked or when GitHub cannot be reached.
    @Published private(set) var engineLatest: Engine.Release?
    @Published private(set) var engineChecked = false

    var engineUpdateAvailable: Bool {
        Engine.offersUpdate(to: engineLatest?.version, over: engineInUse?.version,
                            from: engineInUse.flatMap { Engine.Source(rawValue: $0.source) })
    }

    /// Ask GitHub what the newest release is. Off the main thread: it is a network call, and the sheet must
    /// open instantly whether or not there is a connection.
    func checkEngine() {
        guard !engineBusy else { return }
        engineStatus = "Checking for updates…"
        Task { @MainActor in
            let release = await Task.detached(priority: .utility) { try? Engine.latestRelease() }.value
            engineLatest = release
            engineChecked = true
            engineStatus = release == nil ? "Could not reach GitHub." : ""
        }
    }

    /// Install the newest release into MCVault's own folder. No administrator password: the package is
    /// expanded, not run through `installer`.
    func installEngine() {
        guard !engineBusy else { return }
        guard let release = engineLatest else { checkEngine(); return }
        engineBusy = true
        engineProgress = 0
        engineStatus = "Preparing…"
        Task { @MainActor in
            do {
                let exe = try await Task.detached(priority: .userInitiated) {
                    try Engine.install(release) { fraction, status in
                        Task { @MainActor in
                            self.engineProgress = fraction
                            self.engineStatus = status
                        }
                    }
                }.value
                Engine.prune(keeping: release.version)
                engineBusy = false
                engineProgress = 1
                engineStatus = "Installed \(release.version) — \(exe.deletingLastPathComponent().path)"
                objectWillChange.send()
            } catch {
                engineBusy = false
                engineStatus = "\(error)"
            }
        }
    }


    // MARK: - proxies

    /// Clips whose proxy file exists right now, so a view can say Proxied / No Proxy without a stat each.
    @Published private(set) var proxiedIDs: Set<Int64> = []
    /// Recordings with a Develop grade: the Library marks their clips GRADED.
    @Published var gradedFingerprints: Set<String> = []

    /// In and out points, by recording (`Clip.marksKey`).
    @Published private(set) var marks: [String: ClipMarks] = [:]
    /// The movie playing in the side panel, which keeps its own player: the frame on show, and a way to go to one.
    var movieFrame: (() -> Int)?
    var movieSeek: ((Int) -> Void)?

    func refreshMarks() { marks = ((try? catalog?.clipMarks()) ?? nil) ?? [:] }

    /// Frames a clip has to mark: a stock movie's may only be known from its length.
    static func markable(_ clip: Clip) -> Int {
        if clip.kind == .still { return 0 }
        if clip.numFrames > 0 { return clip.numFrames }
        return Int((clip.durationS ?? 0) * (clip.fps ?? 24))
    }

    /// The marked part of `clip`; nil when it is used whole.
    func part(of clip: Clip) -> ClosedRange<Int>? {
        marks.isEmpty ? nil : marks[clip.marksKey]?.range(of: Self.markable(clip))
    }

    /// How long the used part of `clip` is, in seconds.
    func usedSeconds(_ clip: Clip) -> Double? {
        guard let part = part(of: clip) else { return clip.durationS }
        return Double(part.count) / max(1, clip.fps ?? 24)
    }

    enum MarkEdit { case start(Int), end(Int), clear }

    func mark(_ clip: Clip, _ edit: MarkEdit) {
        let key = clip.marksKey, n = Self.markable(clip), old = marks[key] ?? ClipMarks()
        guard !key.isEmpty, n > 1, let catalog else { return }
        let new: ClipMarks = switch edit {
        case .start(let f): old.markingIn(f, of: n)
        case .end(let f): old.markingOut(f, of: n)
        case .clear: ClipMarks()
        }
        guard new != old else { return }
        do { try catalog.setClipMarks(new, fingerprint: key) } catch {
            notice = "The in and out points could not be saved: \(error.localizedDescription)"
            noticeIsProblem = true
            return
        }
        marks[key] = new.isEmpty ? nil : new
        if previewClipId == clip.id { livePreview?.range = part(of: clip) }
    }

    /// `I`, `O`, `⇧I`, `⇧O` and `⌥X` on the clip loaded in the side panel. False when none is.
    func markKey(_ key: MarkKey) -> Bool {
        guard let clip = selectedClip, !clip.marksKey.isEmpty else { return false }
        if key == .clear { mark(clip, .clear); return true }
        let live = previewClipId == clip.id ? livePreview : nil, movie = movieClip?.id == clip.id
        guard let frame = live?.currentFrame ?? (movie ? movieFrame?() : nil) else { return false }
        func go(_ f: Int) { if let live { live.seek(to: f) } else { movieSeek?(f) } }
        switch key {
        case .markIn: mark(clip, .start(frame))
        case .markOut: mark(clip, .end(frame))
        case .goIn: go(part(of: clip)?.lowerBound ?? 0)
        case .goOut: go(part(of: clip)?.upperBound ?? max(0, Self.markable(clip) - 1))
        case .clear: break
        }
        return true
    }

    /// A press as the keyboard monitors pass it on: to the viewer when it is open. The snapshot has no key window.
    var viewerMark: ((MarkKey) -> Void)?
    func markForSnapshot(_ key: MarkKey) { if let viewerMark { viewerMark(key) } else { _ = markKey(key) } }

    func refreshGraded() { gradedFingerprints = ((try? catalog?.gradedFingerprints()) ?? nil) ?? [] }

    func isGraded(_ clip: Clip) -> Bool {
        !gradedFingerprints.isEmpty && gradedFingerprints.contains(clip.gradeKey) && clip.canDevelop
    }
    @Published private(set) var proxyBusy = false
    @Published private(set) var proxyProgress: Double = 0
    @Published private(set) var proxyStatus = ""

    /// Bake a proxy for every selected clip (or the focused one), one at a time.
    ///
    /// Sequential on purpose: two bakes at once fight for the same encoder and the same FUSE mounts, and
    /// one progress line is easier to read than four. Each clip gets its own catalogue handle inside the
    /// detached task — the model's handle is not sent across threads.
    func refreshProxies() { proxiedIDs = ProxyBuilder.proxiedClipIDs() }

    /// Delete the proxies for the selection (or the focused clip). Footage is untouched.
    func deleteProxies() {
        let targets = (selectedClips.isEmpty ? [selectedClip].compactMap { $0 } : selectedClips)
        guard !targets.isEmpty, !proxyBusy else { return }
        for clip in targets { ProxyBuilder.remove(for: clip) }
        refreshProxies()
        proxyStatus = "Deleted \(targets.count) prox\(targets.count == 1 ? "y" : "ies")"
        Self.log("deleteProxies: \(targets.count)")
    }

    func bakeProxies(mode: ProxyMode) {
        // A proxy develops raw frames; stills and stock movies have none and are left out, said so below.
        let chosen = selectedClips.isEmpty ? [selectedClip].compactMap { $0 } : selectedClips
        let targets = chosen.filter { $0.kind != .still && !$0.isStock }.map(\.id)
        let skippedStock = chosen.count - targets.count
        if targets.isEmpty, skippedStock > 0 {
            proxyStatus = "Stock camera media has no raw frames — no proxy to bake"
            return
        }
        guard !targets.isEmpty, !proxyBusy else { return }
        proxyBusy = true
        proxyProgress = 0
        proxyStatus = "Preparing \(targets.count) clip(s)"
        let catalogURL = VaultPaths.catalogue

        Task { @MainActor in
            var problems: [String] = []
            var baked = 0
            for (index, id) in targets.enumerated() {
                let span = 1.0 / Double(targets.count)
                let base = Double(index) * span
                let outcome = await Task.detached(priority: .userInitiated) { () -> Result<ProxyArtifact, Error> in
                    do {
                        let catalog = try Catalog(url: catalogURL)
                        guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
                            return .failure(ProxyBuilderError.bakeFailed("clip \(id) is not in the catalogue"))
                        }
                        let artifact = try ProxyBuilder.build(clip: clip, catalog: catalog, mode: mode,
                                                              codec: ProxyBuilder.codec()) { fraction, status in
                            Task { @MainActor [weak self] in
                                self?.proxyProgress = base + span * fraction
                                self?.proxyStatus = "\(ProxyBuilder.stem(of: clip)): \(status)"
                            }
                        }
                        return .success(artifact)
                    } catch {
                        return .failure(error)
                    }
                }.value
                switch outcome {
                case .success: baked += 1
                case let .failure(error): problems.append("\(id): \(error.localizedDescription)")
                }
            }
            proxyBusy = false
            proxyProgress = 1
            if problems.isEmpty {
                proxyStatus = "Baked \(baked) proxy \(baked == 1 ? "file" : "files") · \(mode.title.lowercased())"
                    + (skippedStock > 0 ? " · \(skippedStock) stock left out" : "")
            } else {
                proxyStatus = "Baked \(baked), \(problems.count) failed — " + problems.joined(separator: "; ")
            }
            refreshProxies()
            Self.log("bakeProxies \(mode.rawValue): \(proxyStatus)")
        }
    }

    // MARK: - offline volumes

    /// Volumes the catalogue knows about that are not attached right now. An index row survives a drive
    /// being unplugged, so without this the app offers to play files that are not on the machine.
    @Published private(set) var offlineVolumes: Set<String> = []
    /// Drives attached right now that hold nothing in the catalogue. Refresh only re-walks volumes the
    /// catalogue already knows, so without this a disk plugged in after the first run stayed invisible.
    @Published private(set) var uncataloguedVolumes: [String] = []

    func isOffline(_ volume: String) -> Bool { offlineVolumes.contains(volume) }

    /// Snapshot only (`--offline <volume>`): draws a mounted volume as if it were unplugged, so the
    /// offline tile and the calendar's offline badge can be checked without pulling a disk. Nothing in
    /// the app calls it, and the next volume refresh undoes it.
    func simulateOffline(_ names: Set<String>) { offlineVolumes.formUnion(names) }
    /// Snapshot only (`--online <volume>=<total GB>:<free GB>`): draws a made-up drive as attached.
    func simulateOnline(_ name: String, _ space: DriveSpace) { offlineVolumes.remove(name); driveSpace[name] = space }

    func isOffline(_ clip: Clip) -> Bool { offlineVolumes.contains(clip.volume) }

    /// Offline is a property of the volume, so every folder beneath a missing disk is offline too. Without
    /// this the root dimmed and its children stayed bright, which reads as "the children are fine".
    func isOfflinePath(_ path: String) -> Bool {
        guard let v = volumeName(forFolder: path) else { return false }
        return offlineVolumes.contains(v)
    }

    /// The volume a folder path lives on, or nil when it is not under /Volumes.
    func volumeName(forFolder path: String) -> String? {
        let parts = (path as NSString).pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return nil }
        return parts[2]
    }

    var selectedVolumeIsOffline: Bool {
        if let v = selectedVolume { return offlineVolumes.contains(v) }
        if let f = selectedFolder, let v = volumeName(forFolder: f) { return offlineVolumes.contains(v) }
        return false
    }

    /// Re-reads which volumes are attached. Called on reload and when the app comes forward, which is when a
    /// disk is usually plugged back in.
    func refreshVolumeState() {
        let known = Set(allClips.map(\.volume))
        offlineVolumes = VolumeCatalog.offline(in: known, mounted: VolumeCatalog.mountedNames())
        refreshDriveSpace()
    }

    // MARK: - posters

    @Published private(set) var posterBackfillRunning = false

    /// Renders posters for clips that have none — the offloaded, imported and moved-in ones. Posters used to
    /// come from a decoder that only existed in the research tree, so anything indexed after that had a row
    /// and no picture. Batched and sequential: each poster is a decode, and thirty at once would stall the
    /// machine the user is trying to work on.
    func generateMissingPosters(limit: Int = 40) {
        // A snapshot only looks: it must not race a running copy of the app writing the same posters.
        guard let catalog, !posterBackfillRunning, !AppSnapshot.active else { return }
        // Both checks matter: a row can claim present while its disk is unplugged, and a poster cannot be
        // rendered from a file that is not there.
        // Posters made before MLV desqueezing are narrow anamorphic frames. They are not "missing", so the
        // backfill would never replace them; drop them once and let the normal path rebuild at the right
        // aspect. The marker lives with the cache, so clearing posters also re-runs this.
        let marker = VaultPaths.posters.appendingPathComponent(".mlv-desqueezed")
        if !FileManager.default.fileExists(atPath: marker.path) {
            for clip in allClips where clip.kind == .mlv {
                try? FileManager.default.removeItem(at: VaultPaths.posterURL(clip.id))
            }
            try? FileManager.default.createDirectory(at: VaultPaths.posters, withIntermediateDirectories: true)
            try? Data().write(to: marker)
        }
        let missing = allClips.filter {
            $0.present
                && !FileManager.default.fileExists(atPath: VaultPaths.posterURL($0.id).path)
                && FileManager.default.fileExists(atPath: $0.path)
        }
        guard !missing.isEmpty else { return }
        posterBackfillRunning = true
        let batch = Array(missing.prefix(limit))
        Task { @MainActor in
            for clip in batch {
                let rotation = (try? catalog.appliedRotation(for: clip.id)) ?? 0
                let request = PosterGenerator.Request(clipId: clip.id, path: clip.path,
                                                      width: clip.width, height: clip.height,
                                                      fps: clip.fps ?? 24, rotation: rotation,
                                                      frameCount: clip.numFrames, kind: clip.kind)
                let outcome = await Task.detached(priority: .utility) {
                    PosterGenerator.render(request, to: VaultPaths.posterURL(clip.id))
                }.value
                if case .written = outcome {
                    NotificationCenter.default.post(name: .mcvaultPosterReady, object: clip.id)
                }
            }
            posterBackfillRunning = false
            if missing.count > batch.count { generateMissingPosters(limit: limit) }
        }
    }

    // MARK: - phone offload

    @Published var offloadDevices: [AndroidOffload.Device] = []
    @Published var offloadSource: String =
        UserDefaults.standard.string(forKey: "offloadSource") ?? AndroidOffload.defaultSource {
        didSet { UserDefaults.standard.set(offloadSource, forKey: "offloadSource") }
    }
    @Published var offloadDestination: String =
        UserDefaults.standard.string(forKey: "offloadDestination")
        ?? NSString(string: "~/Movies/MotionCam Offload").expandingTildeInPath {
        didSet { UserDefaults.standard.set(offloadDestination, forKey: "offloadDestination") }
    }
    @Published var offloadSerial: String?
    @Published var offloadFiles: [AndroidOffload.RemoteFile] = []
    @Published var offloadStatus = ""
    @Published var offloadProgress = 0.0
    @Published var offloadRunning = false
    @Published var offloadIndexAfter = true

    // MARK: phones as volumes (PhoneBrowser.swift)

    /// The phone being browsed; when set it replaces the clip views.
    @Published var selectedPhone: String?
    @Published var phoneStorage: [String: AndroidOffload.Storage] = [:]
    @Published var phoneNew: [String: AndroidOffload.NewSince] = [:]
    @Published var phoneDiscovering = false
    @Published var phoneDiscoveryError: String?
    /// No adb on this Mac: the PHONES section is hidden rather than nagging.
    @Published var adbMissing = false
    @Published var phoneFolder = ""
    @Published var phoneEntries: [AndroidOffload.RemoteEntry] = []
    /// The phone clip being pulled into the preview cache, so the browser can say why nothing plays yet.
    @Published var phonePreviewFetching: String?
    /// The phone clip on show, and how far to turn it. Played as frames, not through AVPlayer: two of the
    /// four DirectLog codecs AVFoundation cannot decode at all, and a video surface cannot be screenshot.
    @Published var phonePreviewClip: Clip?
    /// The remote path of the clip on show: a click on another tile can switch to it, and a fetch that
    /// lands after the person has moved on can be thrown away instead of opening the wrong clip.
    @Published var phonePreviewRemote: String?
    /// The clip a preview has been asked for that is still being pulled. The strip shows this name with a
    /// spinner instead of the previous clip, so a click on another file takes over at once rather than
    /// after a 400 MB pull — and the old decoder is stopped as soon as the request changes.
    @Published var phonePreviewPending: AndroidOffload.RemoteEntry?
    /// The clip the right column describes — the last one clicked, playing or not.
    @Published var phoneFocus: String?
    @Published var phonePreviewRotation = 0
    /// Bumped whenever a thumbnail is written, so the tiles reload from the new file.
    @Published var phoneThumbVersion = 0
    /// A confirmed batch of phone thumbnails to fetch, and the one running.
    @Published var phoneThumbRequest: PhoneThumbRequest?
    @Published var phoneThumbJob: PhoneThumbJob?
    var phoneThumbStop: StopFlag?
    /// The preview that has been asked for most recently, and the copy on its way. Not published: the UI
    /// reads `phonePreviewFetching`.
    var previewTicket = 0
    var pendingPreview: AndroidOffload.RemoteEntry?
    var phoneThumbsRunning = false
    @Published var phoneLoading = false
    @Published var phoneError: String?
    @Published var phoneSelection = SelectionState()
    @Published var transferMode: AndroidOffload.Mode = .copy
    /// Copy mode only. Offload always verifies md5 and offers no switch.
    @Published var copyVerifyHash = false
    @Published var pendingTransfer: PendingTransfer?
    @Published var pendingPhoneDelete: PendingPhoneDelete?
    @Published var phoneDeleting = false
    @Published var transferSummary: TransferSummary?
    @Published var receipts: [(url: URL, receipt: OffloadReceipt)] = ReceiptStore.load()
    var phoneIds: [String: Int64] = [:]
    var phoneListingToken = 0
    var lastPhoneDiscovery: Date?
    var transferStop = StopFlag()
    /// The batch the phone screen draws: running, or the last one until the next starts.
    @Published var transferBatch: TransferBatch?
    /// Each phone's clips under its source folders, from discovery's listing: the sidebar's counts and tree.
    @Published var phoneClipFiles: [String: [AndroidOffload.RemoteFile]] = [:]
    /// Each phone's MotionCam folders, in priority order: the one the person chose, or every candidate
    /// discovery found holding something. Two at once is ordinary (`DCIM/MotionCam` for DirectLog,
    /// `Documents/MotionCam` for MCRAW), and the phone page lists them together.
    @Published var phoneRoots: [String: [String]] = [:]
    /// A folder of the current view the phone could not read, while the others could (combined view only).
    @Published var phoneListingWarning: String?
    var destinationPlanCache: (key: String, plan: DestinationPlan)?

    // MARK: stock camera (PhoneStock.swift)

    /// The Phone over Wi-Fi sheet (wireless debugging pairing).
    @Published var showWirelessPair = false
    /// Per phone (by `phoneKey`), whether its stock-camera roll may be listed at all. Off whenever a phone
    /// connects: switched on, it stays on only until that phone goes. Never saved. A camera roll is personal,
    /// and having it come back on its own was a nuisance.
    @Published var phoneStockEnabled: [String: Bool] = [:]
    /// What MediaStore listed per phone. Shown in the phone gallery beside MotionCam's recordings, never
    /// counted with them, never in a MotionCam transfer.
    @Published var phoneStockItems: [String: [StockCamera.StockItem]] = [:]
    @Published var phoneStockListing: [String: StockCamera.Listing] = [:]
    @Published var phoneStockLoading = false
    @Published var phoneStockError: String?
    /// The STOCK source chip: stock items are rows of the gallery's MotionCam home views while it is lit.
    @Published var phoneStockShown = true
    /// The phone folders the source bar has switched off. Starts empty on every visit, so footage is never
    /// missing because of something unticked days ago.
    @Published var phoneHiddenRoots: Set<String> = []
    /// The phone page's Type filter: everything, videos or photos. Back to everything on every visit, like the
    /// sources above.
    @Published var phoneMedia: PhoneGallery.Media = .all
    /// The phone page's Flag filter: nil for any, 1 picks, -1 rejects. Off again on every visit.
    @Published var phoneFlagFilter: Int?
    @Published var phoneMarks = PhoneMarks.load()
    /// Bumped by every refresh and by leaving the phone: an answer for an older ticket is dropped.
    var phoneStockToken = 0

    /// "name|size" → local clip id, for showing a phone clip with the poster of its local twin.
    var localByNameSize: [String: Int64] = [:]

    var offloadBytes: Int64 { offloadFiles.reduce(0) { $0 + $1.size } }

    func scanOffloadSource() {
        guard let serial = offloadSerial else {
            offloadStatus = "Choose a phone first."
            return
        }
        offloadStatus = "Scanning \(offloadSource)…"
        offloadFiles = []
        let source = offloadSource
        Task { @MainActor in
            do {
                let files = try await Task.detached {
                    try AndroidOffload.list(source: source, serial: serial)
                }.value
                self.offloadFiles = files
                self.offloadStatus = "\(files.count) file(s), \(self.bytes(self.offloadBytes))"
            } catch {
                self.offloadStatus = "\(error)"
            }
        }
    }

    // MARK: - mounts

    func selectClip(id: Int64) {
        if let clip = clips.first(where: { $0.id == id }) { click(clip) }
    }

    /// Reads the kernel mount table, which is an external call that can wedge: a dead FUSE mount makes
    /// `/sbin/mount` unkillable, and this used to run on the main thread during launch — the app sat in
    /// `applicationWillFinishLaunching` and never drew a window. It now runs off the main thread, keeps the
    /// previous list until the fresh one lands, and cannot overlap itself.
    /// Recompute the drives that are attached but absent from the library.
    ///
    /// A folder merely *named* in `/Volumes` is not a drive: a stale mount point left behind by an ejected
    /// disk is a plain directory, and offering to scan it would fail. `isVolume` is the honest test.
    func scanForNewDrives() {
        let boot = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName)
            ?? "Macintosh HD"
        let known = Set(volumes.map(\.name))
        guard !AppSnapshot.hideOtherDrives else { uncataloguedVolumes = []; return }
        uncataloguedVolumes = VolumeCatalog.mountedNames()
            .subtracting(known)
            .subtracting([boot])
            .filter { name in
                let values = try? VolumeCatalog.root(ofVolume: name)
                    .resourceValues(forKeys: [.isVolumeKey, .isDirectoryKey])
                return values?.isVolume == true && values?.isDirectory == true
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// `/Volumes/Name` → `Name`; anything else (a folder picked by hand) is not a drive.
    static func volumeName(of root: URL) -> String? {
        let components = root.standardizedFileURL.pathComponents
        guard components.count == 3, components[1] == "Volumes" else { return nil }
        return components[2]
    }

    /// Pick an attached drive that is not in the library: it becomes the selection and the browser shows what
    /// is known about it — nothing yet, or nothing found — with a Refresh button.
    func selectDrive(_ name: String) {
        selectedPhone = nil
        selectedVolume = nil
        selectedFolder = nil
        expandedFolders = []
        pendingDrive = name
        clearSelection()
    }

    /// Catalogue one attached drive by name, from the page about it or the sidebar's context menu.
    func catalogueDrive(_ name: String) {
        indexInBackground(roots: [VolumeCatalog.root(ofVolume: name)], label: name)
    }

    /// The MotionCam movie beside each RAW clip that has one, by clip. A clip inside a MOV has that MOV.
    @Published private(set) var ofxMovies: [Int64: MotionCamMovie] = [:]
    /// Send those clips with MCRAW OFX rather than as DNG sequences. Offered in the Send sheet.
    @Published var sendsWithOFX = UserDefaults.standard.object(forKey: "sendsWithOFX") == nil
        ? MotionCamMovie.pluginInstalled : UserDefaults.standard.bool(forKey: "sendsWithOFX") {
        didSet { UserDefaults.standard.set(sendsWithOFX, forKey: "sendsWithOFX") }
    }
    /// Where the plug-in goes on those clips.
    @Published var ofxPage = ResolveSend.OFXPage(rawValue: UserDefaults.standard.string(forKey: "ofxPage") ?? "") ?? .color {
        didSet { UserDefaults.standard.set(ofxPage.rawValue, forKey: "ofxPage") }
    }
    /// The Send window that is open.
    @Published var sendRequest: ResolveSendRequest?
    /// The RAW clips a send would take with MCRAW OFX.
    var ofxSends: Set<Int64> { usualOpenAs == .dng ? [] : Set(ofxMovies.keys) }

    /// Whether the first look for MotionCam movies has finished, so a snapshot does not draw before it.
    private(set) var ofxMoviesRead = false

    /// For snapshots: these clips have a link, and every third a MOV. No file is made or read.
    func simulateOFX(_ clips: [Clip]) {
        ofxMovies = Dictionary(uniqueKeysWithValues: clips.enumerated().map { i, clip in
            (clip.id, MotionCamMovie(path: clip.path + ".mov", kind: i % 3 == 1 ? .container : .link,
                                     frameCount: clip.numFrames, payload: nil))
        })
    }

    private func refreshOFXMovies() {
        let raw = allClips.filter { $0.kind == .mcraw && !isOffline($0) }.map { (id: $0.id, path: $0.path) }
        Task { @MainActor in
            let found = await Task.detached(priority: .utility) { () -> [Int64: MotionCamMovie] in
                let byPath = MotionCamMovie.companions(ofRaw: raw.map(\.path))
                return Dictionary(uniqueKeysWithValues: raw.compactMap { clip in byPath[clip.path].map { (clip.id, $0) } })
            }.value
            self.ofxMoviesRead = true
            guard found != self.ofxMovies else { return }
            self.ofxMovies = found
            if self.filterMotionCam != nil { self.applyFilters() }
        }
    }

    private var driveWatch: Task<Void, Never>?

    /// A DNG drive whose server is gone freezes every program that reads it. Look for that while one is up.
    private func watchDrive() {
        guard driveWatch == nil, !AppSnapshot.active else { return }
        driveWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self else { return }
                if !self.mounts.isEmpty { self.refreshMounts() }
            }
        }
    }

    func refreshMounts() {
        guard !mountsBusy else { return }
        watchDrive()
        mountsBusy = true
        let refs = allClips.compactMap {
            MountRegistry.ClipRef(clipPath: $0.path, id: $0.id, frames: $0.numFrames)
        }
        Task { @MainActor in
            let (died, points) = await Task.detached(priority: .userInitiated) {
                (LibraryMount.clearIfDead(), MountRegistry.points())
            }.value
            if died {
                self.notice = LibraryMount.diedMessage
                self.noticeIsProblem = true
            }
            let mlv = await Task.detached(priority: .userInitiated) { MLVMounts.list() }.value
            self.mounts = MountRegistry.rows(points: points, clips: refs)
            self.mountedClipIDs = Set(self.mounts.compactMap(\.clipID))
            self.mlvMounts = mlv
            self.mountsBusy = false
        }
    }

    /// True when this clip is mounted as a DNG sequence right now — what the tile badge and the
    /// Mounted filter both read. RAW mounts and MLV folder mounts answer the same question.
    func isMounted(_ clip: Clip) -> Bool {
        mountedClipIDs.contains(clip.id) || mlvMount(for: clip) != nil
    }

    /// The mount serving this clip, whichever format it came from.
    func mount(for clip: Clip) -> ClipMount? {
        if let m = mounts.first(where: { $0.clipPath == clip.path }) { return .dng(m) }
        if let m = mlvMount(for: clip) { return .mlv(m) }
        return nil
    }

    /// The MLV folder mount whose stem list contains this clip, if any. Stems are compared on the file
    /// name without its extension, so a `.MLV` on a case-insensitive card still matches.
    func mlvMount(for clip: Clip) -> MLVMounts.Mount? {
        Self.mlvMount(clip, in: mlvMounts)
    }

    nonisolated private static func mlvMount(_ clip: Clip, in mounts: [MLVMounts.Mount]) -> MLVMounts.Mount? {
        guard clip.kind == .mlv else { return nil }
        let folder = (clip.path as NSString).deletingLastPathComponent
        let stem = ((clip.path as NSString).lastPathComponent as NSString).deletingPathExtension
        return mounts.first {
            $0.folder == folder && $0.stems.contains { $0.caseInsensitiveCompare(stem) == .orderedSame }
        }
    }

    var mountCount: Int { mounts.count + mlvMounts.count }

    /// Mount everything selected. Sequential by design: FUSE mounts that race each other time out and
    /// look like failures. MLV goes through its helper (which mounts a folder and filters it to the chosen
    /// stems); RAW goes through the engine. The two never run at the same time.
    func mountSelection() {
        Self.log("\(#function) enter, selection=\(selectedIds.count)")
        mountClips(selectedClips.isEmpty ? [selectedClip].compactMap { $0 } : selectedClips)
    }

    func mountClips(_ chosen: [Clip]) {
        guard mountingCount == 0 else { return }
        let rawTargets = chosen.filter { $0.kind == .mcraw }.map { (id: $0.id, path: $0.path) }
        // A clip already served by a live folder mount is not asked for again: the helper would otherwise
        // create a second mount point for the same folder.
        let mlvTargets = chosen.filter { $0.kind == .mlv && mlvMount(for: $0) == nil }
            .map { (path: $0.path, volume: $0.volume) }
        guard !rawTargets.isEmpty || !mlvTargets.isEmpty else { return }
        mountingCount = rawTargets.count + mlvTargets.count
        mountProgress = nil
        Task { @MainActor in
            let failed = await Task.detached(priority: .userInitiated) { () -> [String] in
                var failed: [String] = []
                if !rawTargets.isEmpty {
                    let progress: (Int, Int, String) -> Void = { done, total, file in
                        Task { @MainActor in self.mountProgress = MountProgress(done: done, total: total, file: file) }
                    }
                    for r in MountRegistry.mountAll(clipIDs: rawTargets, progress: progress) where !r.ok {
                        failed.append("mount \(r.id): \(r.note)")
                    }
                }
                if !mlvTargets.isEmpty {
                    do { _ = try MLVMounts.mount(clips: mlvTargets) }
                    catch { failed.append("MLV mount: \(error.localizedDescription)") }
                }
                return failed
            }.value
            self.problems.append(contentsOf: failed)
            self.mountingCount = 0
            self.mountProgress = nil
            self.refreshMounts()
        }
    }

    /// Unmount off the main thread and report what actually happened.
    ///
    /// Two failures used to be invisible: the engine refusing because something still holds the frames open
    /// (DaVinci Resolve keeps a clip's audio and frames open while it is in a media pool), and the wait that
    /// followed busy-looping the main thread for up to eight seconds. Now the reason reaches the status line.
    // MARK: - mount sessions (a Resolve timeline's or project's clips, mounted or put away together)

    func refreshSessions() {
        Task { @MainActor in
            self.mountSessions = await Task.detached(priority: .userInitiated) { MountSessions.load() }.value
        }
    }

    /// Mount folders being served now, by folder name: what tells a session's clips apart from other copies.
    var liveMountFolders: Set<String> { Set(mounts.filter(\.live).map(\.mountPoint.lastPathComponent)) }

    var liveMLVStems: Set<String> { Set(mlvMounts.flatMap(\.stems).map { $0.lowercased() }) }

    func liveCount(_ members: [MountSessions.Member]) -> Int {
        MountSessions.liveCount(members, liveFolders: liveMountFolders, liveMLVStems: liveMLVStems)
    }

    /// The catalogue clips that serve these members, and the names nothing in the catalogue can serve.
    func clips(for members: [MountSessions.Member]) -> (clips: [Clip], missing: [String]) {
        let candidates = allClips.compactMap { clip -> MountSessions.Candidate? in
            switch clip.kind {
            case .mcraw: return .init(id: clip.id, path: clip.path, kind: .mcraw)
            case .mlv: return .init(id: clip.id, path: clip.path, kind: .mlv)
            default: return nil
            }
        }
        var mountedPaths: [String: String] = [:]
        for m in mounts { if let p = m.clipPath { mountedPaths[m.mountPoint.lastPathComponent] = p } }
        let match = MountSessions.match(members, candidates: candidates, mountedPaths: mountedPaths)
        let byID = Dictionary(allClips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return (match.ids.compactMap { byID[$0] }, match.missing)
    }

    /// Mount whatever of these members is not mounted yet.
    func mountMembers(_ members: [MountSessions.Member], label: String) {
        guard mountingCount == 0, unmountingCount == 0 else { return }
        let found = clips(for: members)
        let todo = found.clips.filter { !isMounted($0) }
        if !found.missing.isEmpty {
            problems.append("\(label): \(found.missing.count) clip\(found.missing.count == 1 ? " is" : "s are") "
                            + "not in the catalogue or not on an attached drive — "
                            + found.missing.prefix(5).joined(separator: ", ")
                            + (found.missing.count > 5 ? "…" : ""))
        }
        guard !todo.isEmpty else {
            notice = found.clips.isEmpty ? "None of \(label)'s clips can be found."
                : "Everything \(label) needs is already mounted."
            noticeIsProblem = found.clips.isEmpty
            return
        }
        mountClips(todo)
    }

    /// Unmount whatever of these members is mounted now.
    func unmountMembers(_ members: [MountSessions.Member], label: String) {
        guard mountingCount == 0, unmountingCount == 0 else { return }
        let live = clips(for: members).clips.filter { isMounted($0) }
        guard !live.isEmpty else {
            notice = "Nothing \(label) needs is mounted."
            return
        }
        unmountClips(live)
    }

    func unmountSelection() {
        Self.log("\(#function) enter, selection=\(selectedIds.count)")
        unmountClips(selectedClips.isEmpty ? [selectedClip].compactMap { $0 } : selectedClips)
    }

    func unmountClips(_ chosen: [Clip]) {
        guard !chosen.isEmpty, unmountingCount == 0 else { return }
        let rawPaths = chosen.filter { $0.kind == .mcraw }.map(\.path)
        // One folder mount can serve several selected clips; unmount it once.
        var mlv: [MLVMounts.Mount] = []
        for clip in chosen where clip.kind == .mlv {
            if let m = mlvMount(for: clip), !m.external,
               !mlv.contains(where: { $0.root == m.root }) { mlv.append(m) }
        }
        guard !rawPaths.isEmpty || !mlv.isEmpty else {
            if let external = chosen.compactMap({ mlvMount(for: $0) }).first(where: \.external) {
                notice = "\(external.displayName) is mounted by another app. Unmount it there."
                noticeIsProblem = true
            }
            return
        }
        unmountingCount = rawPaths.count + mlv.count
        Task { @MainActor in
            let reports = await Task.detached(priority: .userInitiated) { () -> ([MountRegistry.UnmountReport],
                                                                               [MLVMounts.Report]) in
                (MountRegistry.unmountReports(clipPaths: rawPaths),
                 mlv.map { MLVMounts.unmount($0) })
            }.value
            self.unmountingCount = 0
            self.refreshMounts()
            self.reportUnmounts(reports.0, reports.1)
        }
    }

    /// Unmount one MLV folder from the sidebar row, where there is no clip selection to act on.
    func unmountMLV(_ mount: MLVMounts.Mount) {
        guard unmountingCount == 0 else { return }
        unmountingCount = 1
        Task { @MainActor in
            let report = await Task.detached(priority: .userInitiated) { MLVMounts.unmount(mount) }.value
            self.unmountingCount = 0
            self.refreshMounts()
            self.reportUnmounts([], [report])
        }
    }

    func unmountEverything() {
        guard unmountingCount == 0 else { return }
        let liveRAW = mounts.filter(\.live).map(\.mountPoint)
        let liveMLV = mlvMounts.filter { !$0.external }
        guard !liveRAW.isEmpty || !liveMLV.isEmpty else {
            // Nothing is served, but folders left by servers that died (a crash, a restart) still show
            // as stale rows. Clearing those is what the button is for here.
            let stale = mounts.filter { !$0.live }.map(\.mountPoint)
            let cleared = MountRegistry.removeEmpty(stale).count
            refreshMounts()
            notice = cleared == 0 ? "No DNG sequences are mounted."
                : "Cleared \(cleared) leftover mount folder\(cleared == 1 ? "" : "s")."
            return
        }
        unmountingCount = liveRAW.count + liveMLV.count
        Task { @MainActor in
            // Re-read the kernel after both paths instead of trusting the pre-unmount list: the published
            // list is refreshed asynchronously and would still describe the mounts being removed.
            let outcome = await Task.detached(priority: .userInitiated) { () -> ([MountedClip],
                                                                              [MLVMounts.Report]) in
                if !liveRAW.isEmpty { _ = MountRegistry.unmountAll() }
                let mlv = liveMLV.map { MLVMounts.unmount($0) }
                return ((try? MountRegistry.list(catalog: nil))?.filter(\.live) ?? [], mlv)
            }.value
            self.unmountingCount = 0
            self.refreshMounts()
            let failedMLV = outcome.1.filter { !$0.unmounted }
            let count = outcome.0.count + failedMLV.count
            if count == 0 {
                let n = liveRAW.count + liveMLV.count
                self.notice = "Unmounted \(n) DNG sequence\(n == 1 ? "" : "s")."
                return
            }
            let who = Set(MountRegistry.holders(ofAny: outcome.0.map(\.mountPoint))
                          + failedMLV.flatMap(\.holders)).sorted()
            let subject = count == 1 ? "The sequence" : "\(count) sequences"
            if who.isEmpty {
                self.notice = "\(subject) stayed mounted: "
                    + (failedMLV.first?.message ?? "the engine gave no reason.")
            } else {
                self.notice = "\(subject) stayed mounted — \(who.joined(separator: ", ")) has the frames "
                    + "open. Quit it and try again."
            }
            self.noticeIsProblem = true
            self.unmountProblem = UnmountProblem(count: count, holders: who)
        }
    }

    /// One sentence a person can act on, plus the tool's own words when there is nothing better to say.
    private func reportUnmounts(_ reports: [MountRegistry.UnmountReport],
                                _ mlvReports: [MLVMounts.Report]) {
        let failed = reports.filter { !$0.unmounted }
        let failedMLV = mlvReports.filter { !$0.unmounted }
        let total = reports.count + mlvReports.count
        guard !failed.isEmpty || !failedMLV.isEmpty else {
            notice = "Unmounted \(total) DNG sequence\(total == 1 ? "" : "s")."
            return
        }
        let count = failed.count + failedMLV.count
        let who = Set(failed.flatMap(\.holders) + failedMLV.flatMap(\.holders)).sorted()
        let subject = count == 1 ? "The sequence" : "\(count) sequences"
        if who.isEmpty {
            notice = "\(subject) stayed mounted: "
                + (failed.first?.message ?? failedMLV.first?.message ?? "the tool gave no reason.")
        } else {
            notice = "\(subject) stayed mounted — "
                + "\(who.joined(separator: ", ")) has the frames open. Quit it and try again."
        }
        noticeIsProblem = true
        unmountProblem = UnmountProblem(count: count, holders: who)
    }

    func revealMount(_ mount: MountedClip) {
        NSWorkspace.shared.activateFileViewerSelecting([mount.mountPoint])
    }

    func revealMount(_ mount: MLVMounts.Mount) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: mount.root)])
    }

    func revealMount(_ mount: ClipMount) {
        NSWorkspace.shared.activateFileViewerSelecting([mount.point])
    }

    /// Send clips to the running Resolve: mount DNG sequences where needed, import each clip in the form
    /// Resolve understands (DNG sequence, movie, or still), and set rotation / desqueeze per clip. Resolve is
    /// never launched; an existing project is only added to, never renamed or switched. Stills and movies
    /// need no mount: only the raw clips in a mixed send are mounted.
    /// False when it did not start.
    @discardableResult
    func sendToResolve(_ requested: [Clip], newProject: Bool, openAs: OpenAs? = nil, start: SendStart? = nil,
                       output: ResolveSend.Output? = nil) -> Bool {
        // Without an answer of its own, a send goes the usual way (Settings).
        let way = openAs ?? usualOpenAs
        return startSend(requested, newProject: newProject, ofx: way == .dng ? [:] : ofxMovies,
                         page: way == .dng ? ofxPage : way == .stabilize ? .fusion : .color, start: start ?? sendStart(for: requested), output: output, replacing: nil)
    }

    /// Put DNG frames where a send's clips are on its timeline, for those MCRAW OFX did not open.
    func replaceInResolve(_ run: SendRun) {
        guard let timeline = run.outcome?.timeline else { return }
        startSend(run.replaceable, newProject: false, ofx: [:], page: ofxPage, start: run.start, output: run.output, replacing: timeline)
    }

    private func startSend(_ requested: [Clip], newProject: Bool, ofx: [Int64: MotionCamMovie], page ofxPage: ResolveSend.OFXPage,
                           start: SendStart, output: ResolveSend.Output?, replacing: String?) -> Bool {
        let clips = requested.filter(ClipFormat.sendable)
        guard !clips.isEmpty else { return false }
        guard !resolveSending, mountingCount == 0, unmountingCount == 0 else { return false }
        guard ResolveSend.isRunning() else {
            notice = ResolveSend.Err.notRunning.localizedDescription
            noticeIsProblem = true
            return false
        }
        var rotations: [Int64: Int] = [:]
        for clip in clips { rotations[clip.id] = catalog?.playbackRotation(for: clip) ?? 0 }
        let plugin = Set(clips.filter { ClipFormat.sendRoute($0, ofx: Set(ofx.keys)) == .ofx }.map(\.id))
        sendRun = SendRun(clips: clips, openAs: replacing != nil || plugin.isEmpty ? .dng : ofxPage == .fusion ? .stabilize : .grade,
                          plugin: plugin, replacing: replacing, start: start, output: output)
        resolveSending = true
        resolveProgress = ResolveProgress(stage: "checking mounts")
        let names = Self.resolveNames(newProject: newProject, at: Date())
        // In and out points go along whatever the way: Resolve gets all of the clip, the timeline the part.
        let parts = Dictionary(uniqueKeysWithValues: clips.compactMap { c in part(of: c).map { (c.id, $0) } })
        Task { @MainActor in
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<ResolveSend.Outcome, Error> in
                @Sendable func report(_ p: ResolveProgress) { Task { @MainActor in self.resolveProgress = p } }
                do {
                    let mlv = clips.filter { $0.kind == .mlv }
                    let live = MLVMounts.list()
                    let unmounted = mlv.filter { Self.mlvMount($0, in: live) == nil }
                    if !unmounted.isEmpty {
                        report(ResolveProgress(stage: "mounting MLV", total: unmounted.count))
                        _ = try MLVMounts.mount(clips: unmounted.map { (path: $0.path, volume: $0.volume) })
                    }
                    // RAW clips are mounted by the engine one at a time, exactly as the Mount button does.
                    let raw = clips.filter { $0.kind == .mcraw && ofx[$0.id] == nil }
                    let points = MountRegistry.liveMountPoints().map(\.lastPathComponent)
                    let rawMissing = raw.filter { clip in
                        let stem = ((clip.path as NSString).lastPathComponent as NSString).deletingPathExtension
                        return !points.contains { $0.hasPrefix(stem + "__") }
                    }
                    if !rawMissing.isEmpty {
                        let mounted = MountRegistry.mountAll(clipIDs: rawMissing.map { (id: $0.id, path: $0.path) }) { at, of, name in
                            report(name == LibraryMount.waitingNote ? ResolveProgress(stage: "waiting for macOS", item: name)
                                   : ResolveProgress(stage: "mounting", done: at, total: of, item: name))
                        }
                        // No drive at all: say why here, before Resolve is asked for anything.
                        if !mounted.contains(where: \.ok), let first = mounted.first { throw MountRegistry.Err.failed(first.note) }
                    }
                    report(ResolveProgress(stage: "starting Resolve scripting"))
                    var develop: [Int64: ResolveSend.Develop] = [:], nodes: [Int64: ResolveSend.Node] = [:]
                    for clip in clips {
                        if plugin.contains(clip.id) { develop[clip.id] = start.settings(for: clip) }
                        else { nodes[clip.id] = start.node(for: clip, output: output) }
                    }
                    var manifest = try ResolveSend.manifest(
                        for: clips,
                        project: names.project,
                        timeline: names.timeline,
                        bin: names.bin,
                        useCurrentProject: !newProject,
                        rotations: rotations,
                        ofx: ofx,
                        ofxPage: ofxPage,
                        parts: parts,
                        develop: develop,
                        nodes: nodes,
                        output: output)
                    if let replacing {
                        manifest.timeline = replacing
                        manifest.replaceTimeline = replacing
                    }
                    return .success(try ResolveSend.send(manifest) { step in
                        report(ResolveProgress(stage: step.stage, done: step.done, total: step.total, item: step.item))
                    })
                } catch {
                    return .failure(error)
                }
            }.value
            self.resolveSending = false
            self.resolveProgress = nil
            self.refreshMounts()
            switch outcome {
            case .success(let result):
                self.sendRun?.outcome = result
                let sent = result.items?.count ?? clips.count
                let blind = result.failures?.filter { $0.plugin == true }.count ?? 0
                let unset = result.failures?.filter { $0.arrived == true } ?? []
                let failed = (result.failures?.count ?? 0) - unset.count
                let project = result.project ?? "Resolve"
                let noun = ClipFormat.sendNoun(clips, count: sent)
                if replacing != nil, failed == 0 {
                    self.notice = "\(sent) \(noun) now \(sent == 1 ? "opens" : "open") as DNG frames in Resolve."
                    self.noticeIsProblem = false
                } else if blind > 0, blind == failed {
                    self.notice = "Sent \(sent) \(noun) to \(project). \(blind) \(blind == 1 ? "does" : "do") not show the RAW."
                    self.noticeIsProblem = true
                } else if failed > 0 {
                    // A still Resolve would not place stays in the bin; the failure line says which.
                    let first = result.failures?.first { $0.arrived != true }.flatMap { f in f.name.map { "\($0): \(f.error ?? "failed")" } }
                    self.notice = "Sent \(sent) \(noun) to \(project) — "
                        + "\(failed) could not be imported or placed" + (first.map { " (\($0))" } ?? "") + "."
                    self.noticeIsProblem = true
                } else if newProject {
                    self.notice = "Sent \(sent) \(noun) to \(project)."
                } else {
                    self.notice = "Sent \(sent) \(noun) to the open Resolve project."
                }
                if let first = unset.first {
                    self.notice = (self.notice ?? "") + " \(unset.count) arrived without all settings (\(first.error ?? "?"))."
                    self.noticeIsProblem = true
                }
                if let lost = result.reviewFailures, let first = lost.first {
                    self.notice = (self.notice ?? "") + " Resolve did not take some review details for "
                        + "\(lost.count) clip\(lost.count == 1 ? "" : "s") (\(first.name ?? "?"): \(first.error ?? "?"))."
                    self.noticeIsProblem = true
                }
            case .failure(let error):
                self.sendRun?.error = error.localizedDescription
                self.notice = "Send to Resolve failed: \(error.localizedDescription)"
                self.noticeIsProblem = true
            }
        }
        return true
    }

    private static let sendStamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH-mm"
        return f
    }()

    /// The names a send gives the project, timeline and bin, stamped with the minute of sending. One
    /// source, so the Send sheet shows exactly what `sendToResolve` will create.
    static func resolveNames(newProject: Bool, at date: Date) -> (project: String, timeline: String, bin: String) {
        let stamp = sendStamp.string(from: date)
        return ("MCVault \(stamp)", newProject ? "MCVault Selects" : "MCVault Selects \(stamp)", "MCVault Send \(stamp)")
    }

    func stopPreview() {
        Self.log("stopPreview(\(previewClipId.map(String.init) ?? "none"))")
        livePreview?.stop()
        livePreview = nil
        previewClipId = nil
        movieClip = nil
    }

    func selectAllClips() {
        if selectedPhone != nil { phoneSelection.selectAll(phoneVisibleClips.map { phoneId($0.path) }) }
        else { selectionState.selectAll(clips.map(\.id)) }
    }
    func clearSelection() {
        if selectedPhone != nil { phoneSelection.clear(); phoneFocus = nil } else { selectionState.clear() }
    }

    /// Folders that directly contain clips under the current volume.
    var folders: [FolderRow] {
        var counts: [String: Int] = [:]
        for c in allClips where selectedVolume == nil || c.volume == selectedVolume {
            let dir = (c.path as NSString).deletingLastPathComponent
            counts[dir, default: 0] += 1
        }
        return counts
            .map { FolderRow(name: ($0.key as NSString).lastPathComponent, path: $0.key, count: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Nudge every selected poster a quarter turn. Yields between clips so a bulk action over a
    /// hundred assets does not freeze the window, and so each tile updates as it lands.
    func rotateSelection(turns: Int = 1) {
        guard let catalog else { return }
        let ids = selectedIds.isEmpty ? (selection.map { [$0] } ?? []) : Array(selectedIds)
        guard !ids.isEmpty else { return }
        let thumbs = VaultPaths.posters
        rotatingCount = ids.count
        rotatingTotal = ids.count
        Task { @MainActor in
            for id in ids {
                do { _ = try PosterStore.rotate(catalog: catalog, clipId: id, thumbsDir: thumbs, turns: turns) }
                catch { problems.append("rotate \(id): \(error)") }
                posterVersion += 1
                rotatingCount -= 1
                await Task.yield()
            }
            problems.removeAll { $0.hasPrefix("rotate") }
        }
    }

    /// Clips the browser will list: everything that still exists on an attached disk.
    var presentClipCount: Int { allClips.reduce(0) { $0 + ($1.present ? 1 : 0) } }

    /// Clips marked missing in the scope on screen, for the browser's banner.
    var missingHere: Int {
        if let v = selectedVolume { return missingByVolume[v] ?? 0 }
        return missingByVolume.values.reduce(0, +)
    }

    /// Ask the engine, once per clip, whether its decode of the raw payload is faithful. Clips whose recorded
    /// height leaves a partial final block are the ones worth asking about; each answer costs one engine run
    /// (a few seconds), so this is a deliberate action with a visible count, not a startup cost.
    func probeDecodeFidelity() {
        guard let catalog, !AppSnapshot.active, !decodeProbeRunning else { return }
        let todo: [Clip]
        do { todo = try catalog.clipsToProbe(checked: Set(decodeNotes.keys)) }
        catch { notice = "Could not read the catalogue: \(error)"; return }
        guard !todo.isEmpty else {
            notice = "Every clip that needs a decode check has one."
            return
        }
        let engine = Engine.resolve()?.executable.path ?? MountRegistry.engine
        let url = VaultPaths.catalogue
        decodeProbeRunning = true
        decodeProbeProgress = (0, todo.count)
        notice = nil
        Task { @MainActor in
            let outcome = await Task.detached(priority: .utility) { () -> (flagged: Int, failed: Int) in
                guard let cat = try? Catalog(url: url) else { return (0, todo.count) }
                var flagged = 0, failed = 0
                for (i, clip) in todo.enumerated() {
                    guard FileManager.default.fileExists(atPath: clip.path) else { failed += 1; continue }
                    let note = DecodeProbe.note(for: clip.path, engine: engine)
                    if note != nil { flagged += 1 }
                    try? cat.setDecodeNote(note, clipId: clip.id)
                    let done = i + 1
                    Task { @MainActor in self.decodeProbeProgress = (done, todo.count) }
                }
                return (flagged, failed)
            }.value
            self.decodeProbeRunning = false
            self.decodeProbeProgress = nil
            self.decodeNotes = (try? catalog.decodeNotes()) ?? self.decodeNotes
            let summary = outcome.flagged == 0
                ? "Checked \(todo.count) clips: the decoder reads all of them in full."
                : "Checked \(todo.count) clips: \(outcome.flagged) decode short."
            self.notice = outcome.failed == 0 ? summary : summary + " \(outcome.failed) could not be read."
            self.noticeIsProblem = outcome.failed > 0
        }
    }

    /// Ask the disk what it still has. One stat per known file: cheap on an attached drive, and it is what
    /// stops the library listing footage that was deleted in Finder. Runs once per launch, and again after
    /// every scan.
    private var presenceChecked = false

    private func reconcilePresence(force: Bool = false) {
        guard let catalog, !AppSnapshot.active, force || !presenceChecked else { return }
        presenceChecked = true
        let url = VaultPaths.catalogue
        Task { @MainActor in
            let outcome = await Task.detached(priority: .utility) { () -> (marked: Int, restored: Int, counts: [String: Int]) in
                guard let c = try? Catalog(url: url) else { return (0, 0, [:]) }
                let r: (marked: Int, restored: Int) = (try? c.markMissing()) ?? (marked: 0, restored: 0)
                return (r.marked, r.restored, (try? c.missingCounts()) ?? [:])
            }.value
            self.missingByVolume = outcome.counts
            guard outcome.marked > 0 || outcome.restored > 0 else { return }
            self.allClips = (try? catalog.find(order: "shot_at DESC", limit: 20_000)) ?? self.allClips
            self.rebuildFolderTree()
            self.applyFilters()
        }
    }

    /// Remove the rows a drive no longer has files for. The files are already gone; only the catalogue
    /// entries, their ratings and notes leave.
    func removeMissing(volume name: String?) {
        guard let catalog else { return }
        let names = name.map { [$0] } ?? Array(missingByVolume.keys)
        let gone = names.reduce(0) { $0 + (missingByVolume[$1] ?? 0) }
        guard gone > 0 else { return }
        do {
            for n in names { _ = try catalog.removeMissing(volume: n) }
            refreshMounts()  // a mount cannot outlive its file, but the sidebar should agree with the table
            reload()
            notice = removedMessage(gone)
            noticeIsProblem = false
            showMissing = false
        } catch {
            notice = "Could not remove those rows: \(error)"
            noticeIsProblem = true
        }
    }

    private func removedMessage(_ n: Int) -> String {
        n == 1 ? "Removed 1 clip that is no longer on the disk."
               : "Removed \(n) clips that are no longer on the disk."
    }

    func reload() {
        refreshProxies()
        refreshGraded()
        refreshMarks()
        defer { refreshGradedPosters() }
        startAppUpdateChecks()
        guard let catalog else { return }
        problems = []
        do {
            allClips = try catalog.find(order: "shot_at DESC", limit: 20_000)
            missingByVolume = (try? catalog.missingCounts()) ?? [:]
            decodeNotes = (try? catalog.decodeNotes()) ?? [:]

            var byVolume: [String: (Int, Int64)] = [:]
            for c in allClips where c.present {
                var e = byVolume[c.volume] ?? (0, 0)
                e.0 += 1; e.1 += c.fileSize
                byVolume[c.volume] = e
            }
            refreshTags()
            refreshSavedViews()
            localByNameSize = Dictionary(allClips.map { ("\(($0.path as NSString).lastPathComponent)|\($0.fileSize)", $0.id) },
                                         uniquingKeysWith: { a, _ in a })
            places = ClipPlaces(clips: allClips)
            handOverPhoneMarks()
            volumes = byVolume
                .map { VolumeRow(name: $0.key, count: $0.value.0, bytes: $0.value.1) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            reconcilePresence()
            offlineVolumes = VolumeCatalog.offline(in: Set(byVolume.keys),
                                                   mounted: VolumeCatalog.mountedNames())
        } catch {
            problems.append("read: \(error)")
        }
        rebuildFolderTree()
        refreshMounts()
        refreshOFXMovies()
        scanForNewDrives()
        assignLineColours()
        refreshDriveSpace()
        applyFilters()
        generateMissingPosters()
    }

    /// Rebuilds the location hierarchy from the clips currently in scope. The tree itself lives in
    /// MCRAWCore so it can be tested without a window.
    func rebuildFolderTree() {
        // The tree is built from what the browser lists, so a folder that only ever held deleted files
        // cannot linger in the sidebar with a count nothing on disk can produce.
        let scoped = allClips.filter {
            ($0.present || showMissing) && (selectedVolume == nil || $0.volume == selectedVolume)
        }
        let built = LocationTree.build(paths: scoped.map(\.path), volumes: scoped.map(\.volume))
        folderIndex = built.index
        rootFolders = built.roots

        // Open the roots and their immediate children on first build, so the shape is visible.
        if expandedFolders.isEmpty {
            var seed = Set(rootFolders)
            for root in rootFolders { seed.formUnion(built.index[root]?.children ?? []) }
            expandedFolders = seed
        }
        flattenFolders()
    }

    private func flattenFolders() {
        visibleFolders = LocationTree.visible(roots: rootFolders, index: folderIndex, expanded: expandedFolders)
    }

    func toggleFolder(_ path: String) {
        if expandedFolders.contains(path) { expandedFolders.remove(path) }
        else { expandedFolders.insert(path) }
        flattenFolders()
    }

    func selectVolume(_ name: String?) {
        pendingDrive = nil
        selectedPhone = nil
        selectedVolume = name
        selectedFolder = nil
        expandedFolders = []
        folderIndex = [:]
        rebuildFolderTree()
        refreshMounts()
        applyFilters()
    }

    /// The whole library: no volume, folder or phone picked. The sidebar's LIBRARY rows are selected
    /// only in this state.
    var showingLibrary: Bool { selectedPhone == nil && selectedVolume == nil && selectedFolder == nil }

    var picksCount: Int { allClips.reduce(0) { $0 + ($1.flag == 1 ? 1 : 0) } }

    /// The sidebar's All clips and Picks. Picks is the Flag filter set to picks over the whole library,
    /// so the sidebar and the filter bar cannot disagree about what is showing; All clips clears that
    /// one filter (and only that one) so the two rows toggle.
    func showLibrary(picksOnly: Bool) {
        if picksOnly { filterFlag = 1 } else if filterFlag == 1 { filterFlag = nil }
        selectVolume(nil)
    }

    func applyFilters() {
        // A row whose file is gone is not part of the library any more; `showMissing` is the way back to
        // seeing them, and the count of what was hidden is what the browser reports.
        var rows = showMissing ? allClips : allClips.filter(\.present)

        if let v = selectedVolume {
            rows = rows.filter { $0.volume == v }
        }

        if let folder = selectedFolder {
            if drillDown {
                // Recursive: everything beneath the folder, at any depth.
                rows = rows.filter { $0.path.hasPrefix(folder + "/") && $0.path != folder }
            } else {
                // Direct children only.
                rows = rows.filter { ($0.path as NSString).deletingLastPathComponent == folder }
            }
        }

        if let d = filterDevice { rows = rows.filter { ($0.deviceModel ?? "") == d } }
        if let l = filterLens { rows = rows.filter { abs(($0.lensMM ?? -1) - l) < 0.51 } }
        if let f = filterFPS { rows = rows.filter { abs(($0.fps ?? -1) - f) < 0.05 } }
        if let r = filterResolution { rows = rows.filter { "\($0.width)×\($0.height)" == r } }

        if let tag = filterTag {
            rows = rows.filter { TagList.contains($0.tags, tag: tag) }
        }
        if filterMinRating > 0 {
            rows = rows.filter { $0.rating >= filterMinRating }
        }
        if let flag = filterFlag {
            rows = rows.filter { $0.flag == flag }
        }
        // Mounted is a property of the file on disk, not of the row, so it reads the registry rather
        // than a column: a mount can appear or vanish without the catalogue changing.
        if let wantProxy = filterProxy {
            // `rows`, not `clips`: the rows being narrowed are the local array, and assigning to
            // `clips` here wrote to the previous result — which the sort below then discarded — so the
            // chip lit up and the list did not move.
            rows = rows.filter { proxiedIDs.contains($0.id) == wantProxy }
        }
        if let format = filterFormat {
            rows = rows.filter { $0.format == format }
        }
        if let wanted = filterMotionCam {
            rows = rows.filter { clip in
                switch wanted {
                case .link: ofxMovies[clip.id]?.kind == .link
                case .movie: ofxMovies[clip.id]?.kind == .container
                case .none: clip.format == .mcraw && ofxMovies[clip.id] == nil
                }
            }
        }
        if filterMountedOnly {
            rows = rows.filter { isMounted($0) }
        }
        if let copies = filterCopies {
            rows = rows.filter { places.others($0.id).isEmpty == (copies == .only) }
        }

        if !search.isEmpty {
            let q = search.lowercased()
            rows = rows.filter {
                $0.path.lowercased().contains(q)
                    || ($0.deviceModel ?? "").lowercased().contains(q)
                    || $0.volume.lowercased().contains(q)
            }
        }

        // Day last: the filters are an intersection, so the order does not change the result, and the
        // rows before it are what the calendar draws.
        dayScope = rows
        if let day = filterDay {
            let cal = Calendar.current
            rows = rows.filter {
                guard let t = $0.shotAt else { return false }
                return cal.isDate(Date(timeIntervalSince1970: t), inSameDayAs: day)
            }
        }

        clips = sorted(rows)
        drivesInView = Set(clips.lazy.map(\.volume))
        selectionState.reconcile(with: clips.map(\.id))
        if selectedPhone != nil {
            phoneSelection.reconcile(with: phoneVisibleClips.map { phoneId($0.path) }, autoSelectFirst: false)
        }
    }

    private func sorted(_ rows: [Clip]) -> [Clip] {
        let ordered: [Clip]
        switch sortKey {
        case .file:      ordered = rows.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        case .shot:      ordered = rows.sorted { ($0.shotAt ?? 0) < ($1.shotAt ?? 0) }
        case .duration:  ordered = rows.sorted { ($0.durationS ?? 0) < ($1.durationS ?? 0) }
        case .fps:       ordered = rows.sorted { ($0.fps ?? 0) < ($1.fps ?? 0) }
        case .resolution: ordered = rows.sorted { ($0.width * $0.height) < ($1.width * $1.height) }
        case .iso:       ordered = rows.sorted { ($0.iso ?? 0) < ($1.iso ?? 0) }
        case .shutter:   ordered = rows.sorted { ($0.exposureNs ?? 0) < ($1.exposureNs ?? 0) }
        case .lens:      ordered = rows.sorted { ($0.lensMM ?? 0) < ($1.lensMM ?? 0) }
        case .device:    ordered = rows.sorted { ($0.deviceModel ?? "").localizedStandardCompare($1.deviceModel ?? "") == .orderedAscending }
        case .size:      ordered = rows.sorted { $0.fileSize < $1.fileSize }
        }
        return sortAscending ? ordered : ordered.reversed()
    }

    /// Distinct values for the filter menus, from the clips in the current volume/folder scope.
    var deviceOptions: [String] {
        Array(Set(allClips.compactMap(\.deviceModel))).sorted()
    }
    var lensOptions: [Double] {
        Array(Set(allClips.compactMap(\.lensMM).map { ($0 * 10).rounded() / 10 })).sorted()
    }
    var fpsOptions: [Double] {
        Array(Set(allClips.compactMap(\.fps).map { ($0 * 100).rounded() / 100 })).sorted()
    }
    var resolutionOptions: [String] {
        Array(Set(allClips.map { "\($0.width)×\($0.height)" })).sorted()
    }

    // MARK: annotations

    /// The .mcraw is never rewritten; ratings, labels, tags and notes live in the catalogue.
    func setRating(_ rating: Int) {
        let ids = selectedIds.isEmpty ? (selection.map { [$0] } ?? []) : Array(selectedIds)
        guard let catalog, !ids.isEmpty else { return }
        for id in ids {
            try? catalog.updateMeta(clipId: id, rating: rating)
            patchClip(id) { $0.rating = rating }
        }
        objectWillChange.send()
    }

    func setLabel(_ label: String?) {
        let ids = selectedIds.isEmpty ? (selection.map { [$0] } ?? []) : Array(selectedIds)
        guard let catalog, !ids.isEmpty else { return }
        for id in ids {
            try? catalog.updateMeta(clipId: id, label: .some(label))
            patchClip(id) { $0.label = label }
        }
        objectWillChange.send()
    }

    func setFlag(_ flag: Int) {
        let ids = selectedIds.isEmpty ? (selection.map { [$0] } ?? []) : Array(selectedIds)
        setFlag(flag, on: ids)
    }

    /// The same flag, aimed at explicit ids — what a context menu needs, where the clip right-clicked may not
    /// be in the selection at all.
    func setFlag(_ flag: Int, on ids: [Int64]) {
        guard let catalog, !ids.isEmpty else { return }
        for id in ids {
            try? catalog.updateMeta(clipId: id, flag: flag)
            patchClip(id) { $0.flag = flag }
        }
        objectWillChange.send()
    }

    /// Tags are stored comma-separated on the clip and toggled from the inspector, so the vocabulary
    /// stays consistent instead of drifting into "interview", "Interview", "int".
    func toggleTag(_ tag: String) {
        let ids = selectedIds.isEmpty ? (selection.map { [$0] } ?? []) : Array(selectedIds)
        guard let catalog, !ids.isEmpty else { return }
        let wanted = tag.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return }
        for id in ids {
            guard let clip = allClips.first(where: { $0.id == id }) else { continue }
            let value = TagList.contains(clip.tags, tag: wanted)
                ? TagList.removing(wanted, from: clip.tags)
                : TagList.adding(wanted, to: clip.tags)
            try? catalog.updateMeta(clipId: id, tags: .some(value))
            patchClip(id) { $0.tags = value }
        }
        refreshTags()
        objectWillChange.send()
    }

    func addTag(_ tag: String) {
        let ids = selectedIds.isEmpty ? (selection.map { [$0] } ?? []) : Array(selectedIds)
        guard let catalog, !ids.isEmpty else { return }
        for id in ids {
            guard let clip = allClips.first(where: { $0.id == id }) else { continue }
            let value = TagList.adding(tag, to: clip.tags)
            guard value != clip.tags else { continue }
            try? catalog.updateMeta(clipId: id, tags: .some(value))
            patchClip(id) { $0.tags = value }
        }
        refreshTags()
        objectWillChange.send()
    }

    func removeTag(_ tag: String) {
        let ids = selectedIds.isEmpty ? (selection.map { [$0] } ?? []) : Array(selectedIds)
        guard let catalog, !ids.isEmpty else { return }
        for id in ids {
            guard let clip = allClips.first(where: { $0.id == id }) else { continue }
            let value = TagList.removing(tag, from: clip.tags)
            try? catalog.updateMeta(clipId: id, tags: .some(value))
            patchClip(id) { $0.tags = value }
        }
        refreshTags()
        objectWillChange.send()
    }

    func refreshTags() {
        tagCounts = (try? catalog?.tagCounts()) ?? []
    }

    // MARK: saved views

    /// Everything that decides which clips are on screen, and in what order.
    struct ViewState: Codable, Equatable {
        var volume: String?
        var folder: String?
        var drillDown = false
        var search = ""
        var device: String?
        var lens: Double?
        var fps: Double?
        var resolution: String?
        var day: Date?
        var tag: String?
        var minRating = 0
        var flag: Int?
        var copies: CopyFilter?
        var motionCam: MotionCamFilter?
        var sortKey = SortKey.shot.rawValue
        var ascending = false
        var mode = ViewMode.list.rawValue
    }

    func snapshotView() -> ViewState {
        ViewState(volume: selectedVolume, folder: selectedFolder, drillDown: drillDown,
                  search: search, device: filterDevice, lens: filterLens, fps: filterFPS,
                  resolution: filterResolution, day: filterDay, tag: filterTag,
                  minRating: filterMinRating, flag: filterFlag, copies: filterCopies, motionCam: filterMotionCam,
                  sortKey: sortKey.rawValue, ascending: sortAscending, mode: mode.rawValue)
    }

    func apply(_ view: ViewState) {
        selectedVolume = view.volume
        selectedFolder = view.folder
        drillDown = view.drillDown
        search = view.search
        filterDevice = view.device
        filterLens = view.lens
        filterFPS = view.fps
        filterResolution = view.resolution
        filterDay = view.day
        filterTag = view.tag
        filterMinRating = view.minRating
        filterFlag = view.flag
        filterCopies = view.copies
        filterMotionCam = view.motionCam
        sortKey = SortKey(rawValue: view.sortKey) ?? .shot
        sortAscending = view.ascending
        mode = ViewMode(rawValue: view.mode) ?? .list
        applyFilters()
    }

    func saveCurrentView(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let catalog else { return }
        guard let data = try? JSONEncoder().encode(snapshotView()),
              let json = String(data: data, encoding: .utf8) else { return }
        _ = try? catalog.saveView(name: trimmed, payload: json)
        refreshSavedViews()
        notice = "Saved view \"\(trimmed)\""
    }

    func applySavedView(_ view: SavedView) {
        guard let data = view.payload.data(using: .utf8),
              let state = try? JSONDecoder().decode(ViewState.self, from: data) else { return }
        apply(state)
    }

    func deleteSavedView(_ view: SavedView) {
        try? catalog?.deleteView(id: view.id)
        refreshSavedViews()
    }

    func refreshSavedViews() {
        savedViews = (try? catalog?.savedViews()) ?? []
    }

    func setNotes(_ notes: String) {
        guard let id = selection, let catalog else { return }
        try? catalog.updateMeta(clipId: id, notes: .some(notes.isEmpty ? nil : notes))
        patchClip(id) { $0.notes = notes.isEmpty ? nil : notes }
        objectWillChange.send()
    }

    private func patchClip(_ id: Int64, _ mutate: (inout Clip) -> Void) {
        if let i = allClips.firstIndex(where: { $0.id == id }) { mutate(&allClips[i]) }
        if let i = clips.firstIndex(where: { $0.id == id }) { mutate(&clips[i]) }
    }

    // MARK: actions

    /// Append-only trace of what the pane is asked to do. When a control appears dead, this answers the
    /// only question that matters: did the click arrive, or is something sitting on top of the button.
    static func log(_ message: String) {
        let path = VaultPaths.cacheRoot.appendingPathComponent("ui-log.txt").path
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
        let line = "\(f.string(from: Date()))  \(message)\n"
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    func play(_ clip: Clip) {
        guard playable(clip) else { return }
        let providers = Providers.ordered(for: .interactiveDisplay)
        guard let p = providers.first else { problems = ["no engine available"]; return }
        do { try p.openInteractive(clip: URL(fileURLWithPath: clip.path)) }
        catch { problems = ["play: \(error)"] }
    }

    /// Reports the real reason a clip will not play: an unplugged disk looks identical to a decode failure
    /// otherwise, and the user has no way to tell which one they are looking at.
    func playable(_ clip: Clip) -> Bool {
        if FileManager.default.fileExists(atPath: clip.path) { return true }
        if isOffline(clip) {
            notice = "\(clip.volume) is not connected — plug the disk back in to play this clip."
        } else {
            notice = "File missing: \(clip.path)"
        }
        return false
    }

    /// Guard for the actions that only exist for a container of raw frames. Says why rather than doing
    /// nothing: a DirectLog file has no sensor data left in it, so mount, DNG export and a raw proxy bake
    /// are not "not yet" — they are impossible.
    func needsRawFrames(_ clip: Clip, for action: String) -> Bool {
        switch clip.format {
        case .mcraw, .mcrawMovie, .mlv: return true
        case .directLog: notice = "DirectLog bakes the development in at capture, so there are no raw frames to \(action)."
        case .blackmagic: notice = "The Blackmagic Camera app records an ordinary movie, so there are no raw frames to \(action)."
        case .stockMovie: notice = "A stock camera movie is an ordinary movie, so there are no raw frames to \(action)."
        case .still: notice = "A stock camera still is one photograph, so there are no raw frames to \(action)."
        }
        return false
    }

    /// Full-resolution preview, presented as an Aperture sheet rather than a separate window.
    func openPlayerWindow(_ clip: Clip) {
        // Every kind opens: a raw clip plays through the engine, a movie through the frame strip, a still
        // as the photograph. A raw clip whose file is gone shows its poster and says why.
        guard playable(clip) else { return }
        if movieClip?.id == clip.id { stopPreview() }   // the expanded viewer plays its own copy of a movie
        let rotation = catalog?.playbackRotation(for: clip)
        expandedPlayer = ExpandedPlayerRequest(clip: clip, rotation: rotation ?? 0)
    }

    /// Last transient message, shown in the status bar. Separate from `problems`, which reads as errors.
    @Published var notice: String? {
        didSet { if notice != oldValue { noticeIsProblem = false } }
    }

    /// Export a still as a full-frame DNG. The frame is 1-based on the mount; pass the player's 0-based
    /// current frame when exporting from the expanded viewer, otherwise the inspector preview supplies it.
    func exportDNG(_ clip: Clip, frame: Int? = nil) {
        if clip.kind == .mlv {
            let message = "MLV stills come from Resolve once the clip is mounted as a DNG sequence."
            notice = message
            noticeIsProblem = true
            dngNotice = DNGNotice(clipID: clip.id, message: "DNG still not created",
                                  detail: message, url: nil, isError: true)
            return
        }
        guard playable(clip), needsRawFrames(clip, for: "export a DNG from") else { return }
        let shown = frame ?? (previewClipId == clip.id ? (livePreview?.currentFrame ?? 0) : 0)
        let frameNumber = max(1, shown + 1)
        let catalog = self.catalog
        // The clip's grade travels with the still (white balance and exposure as raw tags, the rest as
        // Lightroom settings). Develop's pending edit is saved first so the file matches the screen.
        if develop.clipId == clip.id { develop.flushSave() }
        let grade = ((try? catalog?.grade(fingerprint: clip.fingerprint)) ?? nil) ?? Grade()
        Task { @MainActor in
            do {
                let (url, baked) = try await Task.detached(priority: .userInitiated) {
                    let url = try DNGExport.export(clipID: clip.id, path: clip.path, frame: frameNumber, catalog: catalog)
                    let baked = grade.isDefault ? nil : try DNGGrade.apply(grade, to: url)
                    return (url, baked)
                }.value
                let graded = baked.map { " · graded: \($0.line)" } ?? ""
                    + (ExportLocations.directory(for: .dng, clipPath: clip.path).fellBack
                       ? " · export folder not available, saved next to the clip" : "")
                notice = "DNG saved → \(url.lastPathComponent)\(graded)"
                noticeIsProblem = false
                dngNotice = DNGNotice(clipID: clip.id, message: baked == nil ? "DNG still saved" : "Graded DNG still saved",
                                      detail: url.path + graded, url: url, isError: false)
            } catch {
                let message = "DNG export failed: \(error)"
                notice = message
                noticeIsProblem = true
                dngNotice = DNGNotice(clipID: clip.id, message: "DNG export failed",
                                      detail: "\(error)", url: nil, isError: true)
            }
        }
    }

    func reveal(_ clip: Clip) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: clip.path)])
    }

    /// Single-clip mount from a context menu. Goes through the registry so the sidebar list and the
    /// duplicate check behave the same as the inspector button.
    func mount(_ clip: Clip) {
        guard playable(clip) else { return }
        if clip.kind == .mlv {
            mountMLV([clip])
            return
        }
        guard needsRawFrames(clip, for: "mount") else { return }
        mountClips([clip])
    }

    /// Mount MLV clips through the helper, which serves their source folder and filters it to these stems.
    /// Clips already served by a live folder mount are skipped rather than mounted twice.
    func mountMLV(_ clips: [Clip]) {
        let targets = clips.filter { mlvMount(for: $0) == nil }
            .map { (path: $0.path, volume: $0.volume) }
        guard !targets.isEmpty else { return }
        mountingCount = targets.count
        Task { @MainActor in
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do { _ = try MLVMounts.mount(clips: targets); return nil }
                catch { return error.localizedDescription }
            }.value
            if let failure { self.problems.append("MLV mount: \(failure)") }
            self.mountingCount = 0
            self.refreshMounts()
        }
    }

    // MARK: formatting helpers

    static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM HH:mm"
        return f
    }()

    func shot(_ c: Clip) -> String {
        guard let t = c.shotAt else { return "—" }
        return Self.dateFmt.string(from: Date(timeIntervalSince1970: t))
    }

    func duration(_ c: Clip) -> String {
        guard let d = c.durationS else { return "—" }
        return String(format: "%.1fs", d)
    }

    func lens(_ c: Clip) -> String {
        guard let l = c.lensMM else { return "—" }
        return String(format: "%.0f mm", l)
    }

    func shutter(_ c: Clip) -> String {
        guard let ns = c.exposureNs, ns > 0 else { return "—" }
        let s = ns / 1_000_000_000
        if s >= 1 { return String(format: "%.1f s", s) }
        return "1/\(Int((1 / s).rounded()))"
    }

    func res(_ c: Clip) -> String { "\(c.width)×\(c.height)" }

    func bytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }
}

extension Notification.Name {
    static let mcvaultOffloadProgress = Notification.Name("mcvaultOffloadProgress")
}

extension Notification.Name {
    /// Posted with the clip id as the object once a poster has been written, so the grid can swap in the
    /// image without a full reload.
    static let mcvaultPosterReady = Notification.Name("mcvaultPosterReady")
}

/// A send to Resolve in flight: the stage, and how far through it when the stage counts clips.
struct ResolveProgress: Equatable, Sendable {
    var stage: String
    var done: Int? = nil
    var total: Int? = nil
    var item: String? = nil

    /// "mounting 12/194", "building the timeline · 194 clips", "opening the project".
    var detail: String {
        if isWaitingForMacOS { return "choose Allow if macOS asks" }
        if let done, let total { return "\(stage) \(done)/\(total)" }
        if let total { return "\(stage) · \(total) clip\(total == 1 ? "" : "s")" }
        return stage
    }
    var isWaitingForMacOS: Bool { item == LibraryMount.waitingNote }
    var fraction: Double? {
        guard let done, let total, total > 0 else { return nil }
        return Double(done) / Double(total)
    }
}

/// A batch mount's place, for the activity dock.
struct MountProgress: Equatable {
    let done: Int
    let total: Int
    let file: String

    var fraction: Double { total > 0 ? Double(max(0, done - 1)) / Double(total) : 0 }
    var isWaitingForMacOS: Bool { file == LibraryMount.waitingNote }
}
