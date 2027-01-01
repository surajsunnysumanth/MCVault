import AppKit
import MCRAWCore
import SwiftUI

/// Offscreen rendering of the real app, so a visual change can be checked against `design/screens/`
/// without a window ever reaching the screen. The owner runs a tiling window manager; an on-screen
/// window, or an activation, derails their session.
///
///     MCVaultApp --snapshot <out.png> --view <list|grid|calendar|phone|phonegrid|sidebar> --appearance <dark|light>
///                [--tile <pt>] [--day <yyyy-MM-dd>] [--offline <volume>]
///                [--destination <folder>] [--batch <n>[:<done>]] [--jobs refresh,posters,moved,notice]
///                [--select <n>] [--hover <clip>] [--looks empty|populated|review]
///                [--batch-mode copy] [--transfer live|done] [--peek]
///
/// `--transfer live|done` stages a library Copy (synthetic names, `/Volumes/SYNTH_VAULT/Footage`) in flight or
/// finished; `--batch n:done` does the same for a phone batch (Offload, or Copy with `--batch-mode copy`).
/// `--peek` draws that transfer's peek open above its job pill, where the popover would stand.
///
/// `--view looks` draws the Look Library sheet and `--view picker` the look picker's popover content, both
/// over the synthetic library `--looks` builds.
///
/// `--view phone|phonegrid --stock on` switches the scripted phone's stock source on (drawn, never saved) and
/// reads its camera roll through the real `StockCamera.list` — over `scripts/fakeadb`, whose MediaStore rows
/// and media are synthetic. `--pick a,b` ⌘-clicks the rows whose names contain each piece; `--mode copy|offload`
/// sets the batch mode; `--batch n:done --batch-stock k` stages a batch with k stock items after n MotionCam
/// clips (a Copy whenever k > 0). `SNAPSHOT_PICK=<name> --preview 1` previews a stock still or movie as it does
/// a MotionCam clip: a real fetch over the fake adb into the preview cache.
///
/// The view is the shipping `AppRoot` (or, for `sidebar`, the shipping `Sidebar`) over a real
/// `LibraryModel` on the real catalogue, hosted in a borderless `NSWindow` that is never ordered
/// front, and the app's activation policy is `.prohibited` before anything is built. The PNG is
/// 1600×1000 pixels at 1x so it lines up with the targets pixel for pixel.
///
/// `--online "Travel SSD=1000:94"` (repeatable; GB in all, GB free) draws a made-up drive as attached.
@MainActor
enum AppSnapshot {
    enum Target: String, CaseIterable {
        case list, grid, calendar, phone, phonegrid, sidebar, proxy, settings, send, mounted, expanded, looks, picker, export, hints, menus, wireless, trim, copies, along, setup
    }

    static let size = CGSize(width: 1600, height: 1000)
    /// The sidebar's width in the design (`--sidebar-width`), which is also its ideal width in `LibraryView`.
    static let sidebarWidth: CGFloat = Theme.Layout.sidebarWidth

    /// True while a snapshot is being built; read by the model to leave background work alone.
    static var active = false
    /// `--graded-posters`: render the graded posters and wait for them before drawing. Without it a snapshot
    /// starts no decoder for them, so it can never exit with one still running.
    static var renderGradedPosters = false
    /// `SNAPSHOT_POSTERS=1`, in a scratch library: make the posters from before 0.9.0 again, and wait for them.
    static var refreshesPosters: Bool { ProcessInfo.processInfo.environment["SNAPSHOT_POSTERS"] == "1" && getenv("MCVAULT_HOME") != nil }
    /// `--zoom 1`: the expanded viewer drawn at that zoom, centred.
    static var expandedZoom: Double?
    /// `--tab review|develop`: the expanded viewer's side tab.
    static var expandedTab: String?
    static var filmShelf: FilmCatalogue.Shelf?
    private static let filmPlayer = LivePlayerController()

    /// `--film NAME`: the selected clip on that stock, `--film-effects` with all three on; `--film-status missing|stopped|old`:
    /// what the screens say then. Writes the clip's grade, so it wants a scratch `MCVAULT_HOME`.
    private static func prepareFilm(_ model: LibraryModel, _ value: (String) -> String?, _ argv: [String]) {
        filmShelf = value("--film-shelf").flatMap(FilmCatalogue.Shelf.init(rawValue:))
        if argv.contains("--no-ofx") { MotionCamMovie.pretendInstalled = false }
        guard let clip = model.selectedClip ?? model.clips.first else { return pretendFilm(value) }
        if let name = value("--film")?.replacingOccurrences(of: "_", with: " ") {
            guard getenv("MCVAULT_HOME") != nil else { fail("--film needs a scratch MCVAULT_HOME") }
            let c = FilmPlugin.load().catalogue
            guard var film = FilmCatalogue.Shelf.allCases.flatMap({ c?.films(on: $0) ?? [] }).first(where: { $0.stock == name })
            else { fail("no film \(name): \(FilmPlugin.status)") }
            if argv.contains("--film-effects") { film.halation = true; film.grain = true; film.diffusion = true }
            var g = Grade()
            g.film = film
            g.finish = .film
            _ = try? model.catalog?.setGrade(g, fingerprint: clip.gradeKey)
        }
        // `--finish standard|look|film`: that choice; with `look`, the first look in the library.
        if let finish = value("--finish").flatMap(Grade.Finish.init(rawValue:)) {
            guard getenv("MCVAULT_HOME") != nil else { fail("--finish needs a scratch MCVAULT_HOME") }
            var g = ((try? model.catalog?.grade(fingerprint: clip.gradeKey)) ?? nil) ?? Grade()
            g.finish = finish
            if finish == .look { g.lookID = argv.contains("--look-gone") ? "gone" : model.userLooks.first(where: \.isSelectable)?.id }
            if argv.contains("--clipped") { g.base = .standard }
            _ = try? model.catalog?.setGrade(g, fingerprint: clip.gradeKey)
        }
        pretendFilm(value)
        if value("--view") == "picker", argv.contains("--film-picker") {
            FilmPlugin.load()
            model.develop.attachSheet(filmPlayer, clip: clip)
            filmPlayer.play(path: clip.path, width: clip.width, height: clip.height, fps: clip.fps ?? 24, frameCount: clip.numFrames,
                            rotation: 0, look: .standard, input: clip.logProfile)
            filmPicker = true
        }
    }

    private static func pretendFilm(_ value: (String) -> String?) {
        switch value("--film-status") {
        case "missing": FilmPlugin.pretend = .missing
        case "stopped": FilmPlugin.pretend = .stopped("it closed by itself")
        case "old": FilmPlugin.pretend = .ready(FilmCatalogue(version: "0.4.0", stocks: [:], prints: [:], formats: []))
        default: break
        }
    }
    private static var filmPicker = false
    private static var pictures = 0
    /// `--hover` draws every key as if the pointer were on it.
    static let hovering = active && CommandLine.arguments.contains("--hover")
    static var armPicker = false
    /// `--library-drives-only`: leaves attached drives that hold no clips out of the picture, so a published
    /// screenshot never names a drive of the person taking it.
    static let hideOtherDrives = CommandLine.arguments.contains("--snapshot") && CommandLine.arguments.contains("--library-drives-only")

    /// `--hover <clip>` leaves one phone tile's Preview pill up, because a pointer cannot be hovered
    /// over an offscreen window: the only other way to see that state is to ask a person to look.
    static var hoveredPhoneTile: String?

    /// `--peek`: the transfer peek drawn open above its pill (a popover cannot open offscreen).
    static var peekFamily: TransferPeek.Family?

    static func run(to path: String, argv: [String]) -> Never {
        func value(_ flag: String) -> String? {
            guard let i = argv.firstIndex(of: flag), i + 1 < argv.count else { return nil }
            return argv[i + 1]
        }
        guard let target = Target(rawValue: value("--view") ?? "") else {
            fail("--view must be one of \(Target.allCases.map(\.rawValue).joined(separator: "|"))")
        }
        let appearanceName = value("--appearance") ?? "dark"
        guard appearanceName == "dark" || appearanceName == "light" else {
            fail("--appearance must be dark or light")
        }
        let appearance = NSAppearance(named: appearanceName == "dark" ? .darkAqua : .aqua)
        NSApp.appearance = appearance

        active = true
        let model = LibraryModel()
        prepare(model, for: target)
        // The tile size is a remembered preference; pinned here so every grid snapshot is drawn at the
        // same size (screen 2's 180 pt unless `--tile` says otherwise, e.g. 110 for screen 3).
        // `--size 1180x760`: the same views at another window size, where `PaneLayout` yields the panes
        // and the table scrolls sideways; the mockup itself is drawn only at 1600×1000.
        let size: CGSize = {
            guard let spec = value("--size") else { return Self.size }
            let parts = spec.lowercased().split(separator: "x").compactMap { Double($0) }
            guard parts.count == 2 else { fail("--size must be <width>x<height>") }
            return CGSize(width: parts[0], height: parts[1])
        }()
        if let tile = Double(value("--tile") ?? "180") { model.tileWidth = CGFloat(tile) }
        if refreshesPosters {
            model.refreshOldPosters()
            pump(until: { !model.posterRefreshRunning }, timeout: 120)
        }
        if argv.contains("--graded-posters") {
            renderGradedPosters = true
            model.refreshGradedPosters()
            let deadline = Date().addingTimeInterval(180)
            while (model.gradedPosterRunning || !model.gradedPosterQueue.isEmpty) && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            print("snapshot: graded posters \(GradedPosters.readyCount) ready")
        }
        // `--hover <name>` leaves that phone tile's Preview pill up (see `hoveredPhoneTile`).
        if let clip = value("--hover") { hoveredPhoneTile = clip }
        // `--volume Vault` and `--folder <path>` land where a person would have clicked, so the screenshots
        // show a folder selection — breadcrumb, sidebar highlight and all — instead of a search result.
        if let volume = value("--volume") { model.selectVolume(volume) }
        if let folder = value("--folder") {
            var ancestor = (folder as NSString).deletingLastPathComponent
            while ancestor.count > 1 {
                model.expandedFolders.insert(ancestor)
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            model.selectedFolder = folder
            model.rebuildFolderTree()
            model.applyFilters()
            print("snapshot: folder=\(folder) rows=\(model.clips.count)")
        }
        if target == .calendar { pickDay(model, value("--day")) }
        // Draws a mounted volume as unplugged, for the offline tile and day badge (no disk is touched).
        if let volume = value("--offline") { model.simulateOffline([volume]) }
        for (flag, spec) in zip(argv, argv.dropFirst()) where flag == "--online" {
            let parts = spec.split(separator: "="), gb = parts.last?.split(separator: ":").compactMap { Int64($0) } ?? []
            guard parts.count == 2, gb.count == 2 else { fail("--online must be <volume>=<total GB>:<free GB>") }
            model.simulateOnline(String(parts[0]), DriveSpace(total: gb[0] * 1_000_000_000, free: gb[1] * 1_000_000_000))
        }
        switch value("--copies") {
        case "only": model.filterCopies = .only; model.applyFilters()
        case "also": model.filterCopies = .also; model.applyFilters()
        default: break
        }
        // The phone's destination (a remembered preference) and an Offload batch part-way through, drawn
        // over the folder's first n clips with `done` of them landed: no adb call, nothing written.
        if let folder = value("--destination") {
            // Drawn, not remembered: the setter saves to the app's defaults (shared with the bundled app), so
            // the saved value is put back at once.
            let saved = UserDefaults.standard.object(forKey: "offloadDestination")
            model.offloadDestination = folder
            if let saved { UserDefaults.standard.set(saved, forKey: "offloadDestination") }
            else { UserDefaults.standard.removeObject(forKey: "offloadDestination") }
        }
        // The first n clips selected, as ⌘-clicks would leave them: the bulk inspector (screen 2).
        // `--select 0` is Esc: nothing selected (screen 3's empty inspector). Drawn after `--search`, so
        // "the first clip" means the first of the narrowed list rather than of the whole library.
        if let text = value("--search") {
            model.search = text
            model.applyFilters()
        }
        if target != .phone, target != .phonegrid, let n = Int(value("--select") ?? "") {
            model.clearSelection()
            for (i, clip) in model.clips.prefix(n).enumerated() { model.click(clip, command: i > 0) }
        }
        expandedZoom = value("--zoom").flatMap(Double.init)
        expandedTab = value("--tab")
        // `--picking`: the grey picker armed, as a click on its button leaves it.
        armPicker = CommandLine.arguments.contains("--picking")
        if let raw = value("--select-id"), let id = Int64(raw), let clip = model.clips.first(where: { $0.id == id }) {
            model.clearSelection()
            model.click(clip)
        }
        prepareFilm(model, value, argv)
        // `--dng-demo`: draw the post-export confirmation without running a mount or writing a file.
        if argv.contains("--dng-demo"), let clip = model.selectedClip ?? model.clips.first {
            model.dngNotice = DNGNotice(
                clipID: clip.id, message: "Still saved as JPG and DNG",
                detail: "260101_170038_HighTea_117mm_0042.jpg · the film is in the JPG only",
                url: URL(fileURLWithPath: "/Volumes/VAULT/Raw Footage/20251213"), isError: false)
        }
        // `--preview 1` presses Play on the primary selection: the hero then renders the real player, or
        // the decoder-failure card for a clip the engine refuses. The decoder does run; no window appears.
        if target != .phone, target != .phonegrid, value("--preview") != nil, let clip = model.selection.flatMap({ id in
            model.allClips.first { $0.id == id }
        }) {
            model.preview(clip)
        }
        let look = Date().addingTimeInterval(20)
        while !model.ofxMoviesRead, Date() < look { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        // `--ofx-demo n`: the first n clips have a MotionCam link or MOV, the rest none.
        if let n = Int(value("--ofx-demo") ?? "") { model.simulateOFX(Array(model.clips.prefix(n))) }
        if argv.contains("--look-picker") { model.showLookPicker = true }
        if let jobs = value("--jobs") { simulateJobs(model, Set(jobs.split(separator: ",").map(String.init))) }
        // `--phone "Samsung S25"` puts a phone in the sidebar with no cable and no adb. It is a fixture for the
        // public screenshots — the storage and the clip count are made up and the row behaves like a real one,
        // so it must never be read as a claim about a device that was actually attached.
        let phoneFixture = value("--phone")
        if let name = phoneFixture { applyPhoneFixture(model, name: name) }
        // `--mount-demo` draws the mounted-equipment sheet and the sidebar counter with two plausible
        // rows, so their layout can be reviewed without leaving a real FUSE mount behind.
        if argv.contains("--mount-demo") { applyMountDemo(model) }
        // `--sessions-demo` fills the Timelines tab with made-up sends (no record on disk is read).
        if argv.contains("--sessions-demo") { applySessionsDemo(model) }
        // `--mounted 1` leaves only clips that currently hold a DNG mount, as the Mounted filter does,
        // so the badge and the narrowed list can both be checked against the live registry.
        if value("--mounted") != nil {
            model.filterMountedOnly = true
            model.applyFilters()
        }
        // `--proxies with|without` sets the Proxies filter the chip sets, for the same reason: the
        // answer is a row count that can be read against `mcindex proxy status`.
        // `--alias VOLUME=NAME` (repeatable) changes what a location is *called* — used for the public
        // screenshots, where the real drive names are nobody's business. The stored key is untouched, so the
        // online/offline state still comes from the mount table.
        var i = 1
        while i < argv.count - 1 {
            if argv[i] == "--alias", let eq = argv[i + 1].firstIndex(of: "=") {
                let key = String(argv[i + 1][..<eq])
                let name = String(argv[i + 1][argv[i + 1].index(after: eq)...])
                if !key.isEmpty, !name.isEmpty { model.volumeAliases[key] = name }
            }
            i += 1
        }
        // `--media raw|directlog|mlv|stock|stills` sets the Media facet, so a mixed library can be counted offscreen.
        switch value("--media") {
        case "raw": model.filterFormat = .mcraw; model.applyFilters()
        case "directlog": model.filterFormat = .directLog; model.applyFilters()
        case "mlv": model.filterFormat = .mlv; model.applyFilters()
        case "stock": model.filterFormat = .stockMovie; model.applyFilters()
        case "stills": model.filterFormat = .still; model.applyFilters()
        case let other?: fail("--media must be raw, directlog, mlv, stock or stills (got \(other))")
        case nil: break
        }
        switch value("--proxies") {
        case "with": model.filterProxy = true; model.applyFilters()
        case "without": model.filterProxy = false; model.applyFilters()
        case let other?: fail("--proxies must be with or without (got \(other))")
        case nil: break
        }
        if target == .phone || target == .phonegrid, let spec = value("--batch") {
            let parts = spec.split(separator: ":").compactMap { Int($0) }
            guard let n = parts.first else { fail("--batch must be <n> or <n>:<done>") }
            // `--batch-mode copy` stages a Copy instead of the default Offload.
            let mode: AndroidOffload.Mode = value("--batch-mode") == "copy" ? .copy : .offload
            // `--batch-stock k`: k stock items after the n MotionCam clips.
            let stock = Int(value("--batch-stock") ?? "") ?? 0
            model.simulateBatch(count: n, done: parts.count > 1 ? parts[1] : (n + stock) / 2, mode: mode, stock: stock)
        }
        // `--transfer live|done`: a library Copy in flight (file 3 of 7, measured speed) or just finished,
        // over synthetic names and a synthetic destination. Nothing is read or written.
        switch value("--transfer") {
        case "live": stageLibraryTransfer(model, finished: false)
        case "done": stageLibraryTransfer(model, finished: true)
        case let other?: fail("--transfer must be live or done (got \(other))")
        case nil: break
        }
        // `--peek`: the staged transfer's peek, open above its pill — the phone's on the phone page.
        if argv.contains("--peek") {
            peekFamily = (target == .phone || target == .phonegrid) && model.transferBatch != nil ? .phone : .library
        }

        if value("--delete-confirm") != nil {
            model.requestDelete(model.clips.prefix(2).map(\.id), permanently: true)
        }
        // `--looks empty|populated|review`: a synthetic Look Library in a scratch folder (never ~/.mcvault),
        // built through the real import path. Names and cubes are generated here; no real LUT is read.
        // Without the flag every snapshot still gets the empty scratch library, so a licensed look's name in
        // the owner's own library can never end up in a screenshot.
        // `--looks own`: the library of the scratch `MCVAULT_HOME` as it is.
        func setupStep(_ done: String, _ problem: String) -> SetupSheet.Step {
            switch value("--state") { case "done": .done(done); case "problem": .problem(problem); default: .idle }
        }
        if value("--looks") != "own" { applyLooksDemo(model, mode: value("--looks") ?? "empty") }
        var root: AnyView = switch target {
        case .sidebar: AnyView(Sidebar(model: model).frame(width: sidebarWidth, height: size.height))
        case .proxy: AnyView(ProxySheet(model: model).apertureSheet())
        case .settings: AnyView(SettingsSheet(model: model, page: value("--page").flatMap(SettingsSheet.Page.init) ?? .general).apertureSheet())
        case .setup:
            // `--page 1…4`, and `--state done|problem` for the steps that have one.
            AnyView(SetupSheet(model: model, page: SetupSheet.Page(rawValue: (value("--page").flatMap(Int.init) ?? 1) - 1) ?? .footage,
                               drives: setupStep("MCVault can read your external drive", "macOS does not let MCVault read Studio. Turn on Removable Volumes for it"),
                               mount: setupStep("MCVault can read its own drive", LibraryMount.refusedMessage),
                               sending: setupStep("Resolve 21.1 answered", "Resolve did not answer. Set External scripting to Local, restart Resolve, then check again")).apertureSheet())
        case .send where value("--send-stage") != nil:
            AnyView(SendRunSheet(model: sendDemo(model, value("--send-stage")!)).apertureSheet()
                .frame(width: 648, height: 760, alignment: .top))
        case .send:
            AnyView(ResolveSendSheet(clips: model.selectedClips.isEmpty
                                        ? Array(model.clips.prefix(1)) : model.selectedClips,
                                     model: model)
                .apertureSheet()
                .frame(width: 648, height: 900, alignment: .top))
        case .mounted:
            AnyView(MountedSheet(model: model, tab: value("--mount-tab") == "timelines" ? .timelines : .clips)
                .apertureSheet())
        case .expanded:
            AnyView(ExpandedPlayerSheet(request: ExpandedPlayerRequest(
                clip: model.selectedClip ?? model.clips[0],
                rotation: (model.selectedClip ?? model.clips.first).flatMap { model.catalog?.playbackRotation(for: $0) } ?? 0),
                model: model)
                .apertureSheet())
        case .trim:
            // `--trim trash|busy|odd|done`: a stage as it looks, with nothing written. `--trim-extra 0.5`.
            AnyView(TrimSheet(run: trimDemo(model, value("--trim"), extra: value("--trim-extra").flatMap(Double.init) ?? 0), model: model)
                .apertureSheet().frame(maxHeight: .infinity, alignment: .top))
        case .copies:
            // `--copies DIR [--copies-show raw|mov|both|busy|done]`: what the window says of that folder, with nothing moved.
            AnyView(CopiesSheet(run: copiesDemo(model, value("--copies") ?? "/"), model: model)
                .apertureSheet().frame(maxHeight: .infinity, alignment: .top))
        case .along:
            // What the folder window asks about `--along DIR`, for a move and a copy.
            AnyView(VStack(alignment: .leading, spacing: 0) {
                let dir = value("--along") ?? "/"
                let found = ClipCompanions.Tally(ofRaw: ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).map { dir + "/" + $0 })
                CompanionChoice(kind: .move, found: found)
                CompanionChoice(kind: .copy, found: found)
            }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(nsColor: .windowBackgroundColor)))
        case .looks:
            AnyView(LookLibrarySheet(model: model).apertureSheet())
        case .wireless:
            // `--pair qr|code|paired`: which way the sheet opens on. The QR is a fixed, made-up pairing.
            AnyView(WirelessPairSheet(model: model, way: { switch value("--pair") {
                case "code": .code
                case "paired": .paired
                default: .qr } }())
                .frame(maxHeight: .infinity, alignment: .top)
                .apertureSheet())
        case .menus:
            // The same for menus.
            AnyView(HStack(alignment: .top, spacing: 18) {
                PopupFace(title: "Format", groups: [[PopupItem("Any format", on: false) {}],
                                                   [MediaFormat.mcraw, .mcrawMovie, .directLog, .blackmagic, .mlv, .stockMovie, .still].map { f in
                                                       PopupItem(ClipFormat.facet(f), on: f == .mcraw) {}
                                                   }], highlight: 2, pick: { print("picked row \($0)") })
                PopupFace(title: "Rating", groups: [[PopupItem("Any rating", on: true) {}],
                                                    (1 ... 5).map { n in PopupItem(n == 5 ? "only" : "or more", mark: .stars(n), on: false) {} }], highlight: 4)
                VStack(alignment: .leading, spacing: 14) {
                    PopupFace(title: "Flag", groups: [[PopupItem("Any flag", on: false) {}],
                                                      [PopupItem("Picks", count: 5, mark: .icon(.flag, HW.pick), on: true) {},
                                                       PopupItem("Rejects", count: 2, mark: .icon(.reject, HW.reject), on: false) {}]])
                    PopupFace(title: "Copies", groups: [[PopupItem("On one drive only", mark: .dots([HW.place(.blue)]), on: false) {},
                                                         PopupItem("Also on another drive", mark: .dots([HW.place(.blue), HW.place(.pink)]), on: false) {}]])
                }
                PopupFace(title: "Tag", groups: [(1 ... 14).map { PopupItem("Tag \($0)", count: 40 - $0) {} }, [PopupItem("New tag…", mark: .icon(.tag, HW.lamp)) {}]],
                          highlight: 1, maxHeight: 250)
            }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(HW.body))
        case .hints:
            // Hover labels live in a window of their own, which never opens offscreen: draw some here.
            AnyView(VStack(alignment: .leading, spacing: 14) {
                HintBubble(hint: Hint(title: "Rotate poster left", keys: "⌘["))
                HintBubble(hint: Hint(title: "Move to a folder", keys: "⇧⌘M", detail: "Move this clip to another folder or volume"))
                HintBubble(hint: Hint(title: "Make proxies", keys: "⇧⌘P", detail: "A DirectLog file is already edit-ready — there is no proxy to bake"))
                HintBubble(hint: Hint("Index new clips and folders on every mounted volume (⌘R)"))
                HintBubble(hint: Hint("Clear the search"))
            }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(HW.body))
        case .export:
            AnyView(ExportOptionsView(count: 1, marked: model.selectedClip.flatMap { model.markedSummary([$0.id]) }, onExport: { _ in }, onCancel: {}).apertureSheet())
        case .picker:
            // The popover's content on the popover's surface: a popover cannot be opened offscreen.
            // `--film-picker`: the film stocks under Develop's Stock key; `--clip-looks`: the looks under its Look key.
            AnyView(Group {
                if filmPicker, let c = FilmPlugin.status.catalogue {
                    FilmStocks(develop: model.develop, shelf: .shared, catalogue: c).padding(12).frame(width: LookPicker.width)
                } else if CommandLine.arguments.contains("--clip-looks") {
                    ClipLooks(model: model, develop: model.develop, manage: {}, onDone: {})
                } else {
                    LookPicker(model: model)
                }
            }
                .frame(maxHeight: .infinity, alignment: .top)
                .apertureSheet())
        default: AnyView(AppRoot(model: model))
        }
        var canvas: CGSize = switch target {
        case .sidebar: CGSize(width: sidebarWidth, height: size.height)
        case .proxy: CGSize(width: 520, height: 640)
        case .settings: CGSize(width: 620, height: 760)
        case .setup: CGSize(width: 640, height: 600)
        case .send: CGSize(width: 648, height: value("--send-stage") == nil ? 900 : 760)
        case .mounted: CGSize(width: 620, height: 560)
        case .expanded: CGSize(width: 1298, height: 800)
        case .looks: CGSize(width: 648, height: 600)
        case .trim: CGSize(width: 648, height: 640)
        case .copies: CGSize(width: 648, height: 600)
        case .along: CGSize(width: 480, height: 260)
        case .wireless: CGSize(width: 560, height: 500)
        case .menus: CGSize(width: 960, height: 400)
        case .hints: CGSize(width: 330, height: 330)
        case .export: CGSize(width: 380, height: 470)
        case .picker: CGSize(width: LookPicker.width, height: filmPicker ? 660 : 560)
        default: size
        }

        if CommandLine.arguments.contains("--export-running"), let clip = model.clips.first {
            model.exportRun = ExportRun(name: (clip.path as NSString).lastPathComponent, done: 52,
                                        total: clip.numFrames, queued: 2)
        }
        if value("--delete-confirm") != nil, let pending = model.pendingDelete {
            // The same surface `LibraryView` presents it on.
            root = AnyView(DeleteConfirmSheet(pending: pending, model: model).apertureSheet()
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.Surface.sheet))
            canvas = CGSize(width: 452, height: 330)
        }
        let host = NSHostingView(rootView: root.frame(width: canvas.width, height: canvas.height))
        host.frame = CGRect(origin: .zero, size: canvas)
        // Borderless and never ordered front: it has no title bar to draw and no reason to exist on a screen.
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host

        // Let onAppear, the poster loads and any adb round-trip land before the picture is taken.
        // A playing hero needs a little longer: the decoder has to fail (or deliver a frame) first.
        settle(model, seconds: value("--film") != nil ? 6 : value("--preview") != nil ? 4 : 2)
        // `SNAPSHOT_PHONEKEYS=1`: after the sheet is laid out, because the arrows walk the rows it drew.
        if ProcessInfo.processInfo.environment["SNAPSHOT_PHONEKEYS"] == "1" { selfCheckPhoneBrowse(model) }
        // `SNAPSHOT_PHONECULL=1` marks, filters and selects on a stand-in phone, and leaves a pick and a reject behind.
        if ProcessInfo.processInfo.environment["SNAPSHOT_PHONECULL"] == "1" { selfCheckPhoneCull(model) }
        // `SNAPSHOT_PHONEDELETE=1` deletes the second item of a stand-in phone, for real; `=ask` stops at the question.
        if let how = ProcessInfo.processInfo.environment["SNAPSHOT_PHONEDELETE"] {
            selfCheckPhoneDelete(model, ask: how == "ask")
            if how == "ask", let pending = model.pendingPhoneDelete {
                canvas = CGSize(width: 452, height: 250)
                host.rootView = AnyView(PhoneDeleteSheet(pending: pending, model: model).apertureSheet()
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.Surface.sheet))
                    .frame(width: canvas.width, height: canvas.height)
                host.frame = CGRect(origin: .zero, size: canvas)
                settle(model, seconds: 0.5)
            }
        }
        // The real mount table has landed by now; put the documented demo rows back for the picture.
        if argv.contains("--mount-demo") {
            applyMountDemo(model)
            settle(model, seconds: 0.4)
        }
        if argv.contains("--sessions-demo") {
            applySessionsDemo(model)
            settle(model, seconds: 0.4)
        }
        // The mount list is read off the main thread during `reload`, so a filter applied before the first
        // settle saw no mounts. Re-apply it now that the kernel table has landed — the same narrowing the
        // toolbar would do on a click.
        if value("--mounted") != nil { model.applyFilters() }
        // The window's own `onAppear` runs a real adb discovery inside the settle above and would replace the
        // fixture with "no phone attached". Put it back, then let the sidebar redraw before the picture.
        if let name = phoneFixture {
            applyPhoneFixture(model, name: name)
            settle(model, seconds: 0.6)
        }
        if let run = copiesRun {
            pump(until: { if case .looking = run.stage { false } else { true } }, timeout: 20)
            if value("--copies-links") == "all" { run.links = .all }
            switch value("--copies-show") {
            case "mov": run.keep = .movie
            case "both": run.keep = .both; run.links = .all
            case "busy": run.pretend(.working, index: 0, fraction: 0.37, left: 840)
            case "done": run.pretend(.done(CopiesRun.Outcome(bytes: 324_500_000_000, compared: 162, problems: ["VIDEO_69mm.mcraw and its MOV were both kept. The MOV holds different data."])))
            default: break
            }
            // `--copies-do raw|mov|links|back|stop`: for real. Wants a scratch `MCVAULT_HOME` and copies of clips.
            if let how = value("--copies-do") {
                guard getenv("MCVAULT_HOME") != nil else { fail("--copies-do needs a scratch MCVAULT_HOME") }
                run.keep = how == "raw" || how == "stop" ? .raw : how == "links" ? .both : .movie
                if how == "links" { run.links = .all }
                Task { await run.start() }
                pump(until: { run.working }, timeout: 5)
                if how == "stop" { pump(until: { run.index > 0 }, timeout: 30); run.cancel() }
                pump(until: { !run.working }, timeout: 60)
                func say() {
                    if case .done(let o) = run.stage {
                        print("copies: trash \(o.trashed.map { "\($0.source.lastPathComponent) -> \($0.destination!.path)" }), \(o.bytes) bytes, compared \(o.compared), problems \(o.problems), stopped \(o.stopped)")
                    }
                    for c in (try? model.catalog?.find()) ?? [] {
                        let a = (try? model.catalog?.annotations(clipId: c.id)) ?? nil
                        print("  \((c.path as NSString).lastPathComponent) \(c.format) \(c.numFrames) fr, rating \(a?.rating ?? -1), tags \(a?.tags ?? "-"), graded \(model.isGraded(c)), part \(model.part(of: c).map { "\($0)" } ?? "whole")")
                    }
                }
                say()
                if how == "back" { run.putBack(); say() }
            }
            settle(model, seconds: 0.5)
        }
        // `--trim-do keep|trash|back|stop`: the selected clips through a real trim. Wants a scratch `MCVAULT_HOME` and copies of clips.
        if let how = value("--trim-do"), let run = trimRun {
            guard getenv("MCVAULT_HOME") != nil else { fail("--trim-do needs a scratch MCVAULT_HOME") }
            pump(until: { run.ready }, timeout: 20)
            if !run.ready { print("trim: not ready, \(run.blocked ?? "nothing to trim")") }
            run.trash = how == "trash" || how == "back"
            Task { await run.start() }
            pump(until: { run.working }, timeout: 5)
            if how == "stop" { pump(until: { run.index > 0 }, timeout: 30); run.cancel() }
            pump(until: { !run.working }, timeout: 60)
            if how == "back" { run.putBack() }
            if case .done(let o) = run.stage {
                print("trim: made \(o.made.map(\.copy.lastPathComponent)), \(o.was) -> \(o.now), trash \(o.trashed.compactMap(\.file.destination?.path)), problems \(o.problems), stopped \(o.stopped), back \(o.putBack)")
            }
            for c in model.allClips {
                let a = (try? model.catalog?.annotations(clipId: c.id)) ?? nil
                print("  \((c.path as NSString).lastPathComponent) \(c.numFrames) fr, rating \(a?.rating ?? -1), flag \(a?.flag ?? -9), tags \(a?.tags ?? "-"), notes \(a?.notes ?? "-"), graded \(model.isGraded(c)), part \(model.part(of: c).map { "\($0)" } ?? "whole")")
            }
            settle(model, seconds: 0.5)
        }
        // `--export-to DIR`: the selected clip through the real export queue. Wants a scratch `MCVAULT_HOME`, which holds the folder.
        if let dir = value("--export-to"), let c = model.selectedClip {
            guard getenv("MCVAULT_HOME") != nil else { fail("--export-to needs a scratch MCVAULT_HOME") }
            ExportLocations.setFolder(URL(fileURLWithPath: dir), for: .movie)
            model.livePreview?.pause()
            model.exportGraded([c.id])
            pump(until: { model.exportRun == nil }, timeout: 50)
            print("export: \(model.notice ?? "no notice"), problem \(model.noticeIsProblem)")
        }
        // `--click "x,y x,y"`: real presses on the offscreen window, in points from its top left, then what they did to
        // the grade. Proves a click reaches its control, which calling the model cannot.
        for spot in (value("--click") ?? "").split(separator: " ") {
            let at = spot.split(separator: ",").compactMap { Double($0) }
            guard at.count >= 2 else { fail("--click takes x,y or, for a double click, x,y,2") }
            let presses = at.count > 2 ? Int(at[2]) : 1
            for n in 0 ..< presses * 2 {
                let type: NSEvent.EventType = n % 2 == 0 ? .leftMouseDown : .leftMouseUp
                guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: at[0], y: canvas.height - at[1]), modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: n / 2 + 1, pressure: 1) else { continue }
                let hit = host.hitTest(event.locationInWindow) ?? host
                if n == 0 { print("click lands on \(Swift.type(of: hit)), window \(window.windowNumber)") }
                if type == .leftMouseDown { hit.mouseDown(with: event) } else { hit.mouseUp(with: event) }
                if presses == 1 { settle(model, seconds: 0.1) }
            }
            settle(model, seconds: 2)
            let d = model.develop, g = d.grade
            print("click \(spot): temperature \(g.temperature.map { "\(Int($0))" } ?? "as shot"), tint \(g.tint.map { String(format: "%.1f", $0) } ?? "as shot"), "
                  + String(format: "exposure %+.2f, ", g.exposure) + "picking \(d.picking), problem \(d.problem?.text ?? "none")"
                  + ((model.develop.playerForSnapshot ?? model.livePreview).map { ", \($0.isPlaying ? "playing" : "paused") at \($0.currentFrame), \($0.geometry?.width ?? 0) wide" } ?? ""))
            if let player = d.playerForSnapshot {
                print("  colour \(g.finish?.rawValue ?? "library"), look \(g.lookID?.prefix(6) ?? "none") at \(Int(g.lookStrength * 100)), film \(g.film?.stock ?? "none"), "
                      + "log \(d.showLog), before \(d.showBefore), as shot \(g.isDefault); plays \(player.look.name)\(player.look.film == nil ? "" : " on film")")
                // `--pictures DIR`: a small still through the look the player has, after each press.
                if let dir = value("--pictures"), let c = model.selectedClip {
                    pictures += 1
                    let request = PosterGenerator.Request(clipId: c.id, path: c.path, width: c.width, height: c.height, fps: c.fps ?? 24,
                                                          rotation: model.catalog?.playbackRotation(for: c) ?? 0, frameCount: c.numFrames,
                                                          kind: c.kind, input: c.logProfile)
                    print("  picture \(pictures): \(PosterGenerator.render(request, to: URL(fileURLWithPath: dir).appendingPathComponent("p\(pictures).jpg"), look: player.look))")
                }
            }
        }
        // `--keys "i o shift-i opt-x wait"`: real key presses on the offscreen window, a second apart, then the marks.
        for word in (value("--keys") ?? "").split(separator: " ") {
            let parts = word.split(separator: "-"), letter = String(parts.last ?? "")
            var flags: NSEvent.ModifierFlags = []
            if parts.contains("shift") { flags.insert(.shift) }
            if parts.contains("opt") { flags.insert(.option) }
            if letter != "wait", let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                              context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false,
                                                              keyCode: ["i": 34, "o": 31, "x": 7][letter] ?? 0) {
                if let key = MarkKey(event) { model.markForSnapshot(key) }
            }
            var lowest = Int.max, highest = 0
            let player = model.develop.playerForSnapshot ?? model.livePreview, end = Date().addingTimeInterval(letter == "wait" ? 4 : 1)
            while Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                if let f = player?.currentFrame ?? model.movieFrame?() { lowest = min(lowest, f); highest = max(highest, f) }
            }
            print("key \(word): marks \(model.selectedClip.flatMap { model.part(of: $0) }.map { "\($0)" } ?? "none"), frames \(lowest)-\(highest), \(player?.isPlaying == true ? "playing" : "paused")")
        }
        // `--drag "x0,x1,y"`: a slow real drag along the timeline, printing each new frame that arrives and when.
        if let spec = value("--drag") {
            let at = spec.split(separator: ",").compactMap { Double($0) }
            guard at.count == 3, let player = model.develop.playerForSnapshot ?? model.livePreview else { fail("--drag takes x0,x1,y and a clip being played") }
            func send(_ type: NSEvent.EventType, _ x: Double, to view: NSView?) -> NSView? {
                guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: canvas.height - at[2]), modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return view }
                let hit = view ?? host.hitTest(event.locationInWindow) ?? host
                switch type {
                case .leftMouseDown: hit.mouseDown(with: event)
                case .leftMouseUp: hit.mouseUp(with: event)
                default: hit.mouseDragged(with: event)
                }
                return hit
            }
            let began = Date()
            var shown: [String] = [], waiting = false, asked = player.currentFrame
            func watch(_ seconds: Double) {
                let end = Date().addingTimeInterval(seconds)
                while Date() < end {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                    // The next frame is asked for as one arrives, so a new number also means the last one was shown.
                    if waiting, !player.isSeeking || player.currentFrame != asked {
                        shown.append(String(format: "%d at %.2f", asked, Date().timeIntervalSince(began)))
                    }
                    (waiting, asked) = (player.isSeeking, player.currentFrame)
                }
            }
            print("before the drag: \(player.isPlaying ? "playing" : "paused") at \(player.currentFrame)")
            let hit = send(.leftMouseDown, at[0], to: nil)
            for i in 0 ... 60 { _ = send(.leftMouseDragged, at[0] + (at[1] - at[0]) * Double(i) / 60, to: hit); watch(0.05) }
            print("drag \(spec): \(shown.count) frames: \(shown.joined(separator: ", "))")
            let up = Date(); shown = []
            _ = send(.leftMouseUp, at[1], to: hit)
            while player.isSeeking, Date().timeIntervalSince(up) < 8 { watch(0.01) }
            print(String(format: "released: exact frame after %.2f s", Date().timeIntervalSince(up)))
            watch(1)
            print("a second later: \(player.isPlaying ? "playing" : "paused") at \(player.currentFrame), \(player.geometry?.width ?? 0) wide")
        }
        host.layoutSubtreeIfNeeded()

        // `--scale N` renders the same layout at N× pixel density, so a screenshot of a 1600 pt window is a
        // 3200 px file with 2× the type, not a 3200 pt layout with 1× type (which is what `--size 3200x2000`
        // does, and why the app's 11 pt labels came out legible only when zoomed).
        let scale = max(1, min(3, Double(value("--scale") ?? "1") ?? 1))
        host.wantsLayer = true
        host.layer?.contentsScale = scale
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(canvas.width * scale),
                                         pixelsHigh: Int(canvas.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            fail("could not allocate the bitmap")
        }
        rep.size = canvas
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { fail("PNG encode failed") }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { fail("write \(path): \(error)") }
        print("wrote \(path) \(rep.pixelsWide)x\(rep.pixelsHigh) view=\(target.rawValue) appearance=\(appearanceName)")
        print("theme under \(window.effectiveAppearance.name.rawValue): " + themeReadout(in: window.effectiveAppearance))
        exit(0)
    }

    /// A few tokens resolved the way a view in this window resolves them, so a snapshot proves the
    /// appearance reaches `Theme` even where no view reads it yet.
    private static func themeReadout(in appearance: NSAppearance) -> String {
        let probes: [(String, Color)] = [
            ("page", Theme.Surface.page), ("card", Theme.Surface.card), ("primary", Theme.Text.primary),
            ("text", Theme.Accent.text), ("brandLine", Theme.Accent.brandLine),
        ]
        var parts: [String] = []
        appearance.performAsCurrentDrawingAppearance {
            for (name, colour) in probes {
                guard let c = NSColor(colour).usingColorSpace(.sRGB) else { continue }
                let hex = [c.redComponent, c.greenComponent, c.blueComponent]
                    .map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
                parts.append("\(name)=#\(hex)")
            }
        }
        return parts.joined(separator: " ")
    }

    /// Puts the model in the state each view is drawn in. Only public model calls: nothing here may
    /// change what the app does, only which screen it is showing.
    private static func prepare(_ model: LibraryModel, for target: Target) {
        // `SNAPSHOT_DELETE=<clip>`: the whole file-level path, offscreen — ask for a delete, confirm it, read
        // the catalogue, put it back, read it again. The only thing it cannot prove is that a click reaches
        // the menu item.
        if let want = ProcessInfo.processInfo.environment["SNAPSHOT_DELETE"] {
            selfCheckDelete(model, matching: want)
        }
        // `SNAPSHOT_RENAME=<clip>`: rename the folder that holds it, check the rows followed, rename it back.
        if let want = ProcessInfo.processInfo.environment["SNAPSHOT_RENAME"] {
            selfCheckRename(model, matching: want)
        }
        // `SNAPSHOT_CULL=<clip>`: flag two clips reject, filter to rejects, delete the rejects through the same
        // path the menu item takes, and put them back.
        if let want = ProcessInfo.processInfo.environment["SNAPSHOT_CULL"] {
            selfCheckCull(model, matching: want)
        }
        if ProcessInfo.processInfo.environment["SNAPSHOT_PERMANENT"] == "1" {
            selfCheckPermanent(model)
        }
        // `SNAPSHOT_DELFOLDER=1`: move the clips' folder to the Trash, check the rows and the disk, put it back.
        if ProcessInfo.processInfo.environment["SNAPSHOT_DELFOLDER"] == "1" {
            selfCheckFolderDelete(model)
        }
        // `SNAPSHOT_SCANNING=<volume>`: draw that drive's row mid-scan. A real scan finishes in seconds and the
        // picture would have to be taken at exactly the right moment; this is the honest way to see the state.
        if let scanning = ProcessInfo.processInfo.environment["SNAPSHOT_SCANNING"], !scanning.isEmpty {
            model.scanningVolume = scanning
            model.refreshProgress = 0.42
            model.refreshing = true
        }
        // `SNAPSHOT_RESOLVE=1`: prove the bundled app can reach Resolve without creating a project.
        if ProcessInfo.processInfo.environment["SNAPSHOT_RESOLVE"] == "1" {
            do { print("resolve check: \(try ResolveSend.check())") }
            catch { print("resolve check failed: \(error.localizedDescription)") }
        }
        // `SNAPSHOT_UNMOUNT=<clipId>`: press Unmount through the model and print what the user would be told.
        if let raw = ProcessInfo.processInfo.environment["SNAPSHOT_UNMOUNT"], let id = Int64(raw) {
            model.selectOnly(id)
            // The mount lists are read off the main thread during reload; wait for them so this exercises
            // the same state the inspector's Unmount button sees, not the empty list at launch.
            pump(until: { !model.mounts.isEmpty || !model.mlvMounts.isEmpty }, timeout: 15)
            settle(model, seconds: 0.5)
            model.unmountSelection()
            pump(until: { model.unmountingCount == 0 }, timeout: 120)
            settle(model, seconds: 1)
            let still = model.mounts.contains { $0.clipID == id && $0.live }
            let blocked = model.unmountProblem.map { "yes (\($0.count), \($0.holders.joined(separator: "/")))" } ?? "no"
            print("unmount \(id): notice=\(model.notice ?? "-") stillMounted=\(still) sheet=\(blocked)")
        }
        // `SNAPSHOT_DRIVE=<volume>`: open that drive's page the way a click does.
        if let drive = ProcessInfo.processInfo.environment["SNAPSHOT_DRIVE"], !drive.isEmpty {
            model.selectDrive(drive)
        }
        // `SNAPSHOT_SCAN=<volume>`: catalogue that drive through the real path and print what the library and
        // the remembered-empty state made of it.
        if let scan = ProcessInfo.processInfo.environment["SNAPSHOT_SCAN"], !scan.isEmpty {
            let before = model.allClips.count
            model.catalogueDrive(scan)
            pump(until: { !model.refreshing }, timeout: 180)
            settle(model, seconds: 1)
            print("scan \(scan): rows \(before) -> \(model.allClips.count), "
                  + "empty=\(model.scannedEmpty.contains(scan)), "
                  + "volumes=\(model.volumes.map(\.name)), notice=\(model.notice ?? "-")")
        }
        // `SNAPSHOT_EMPTY=<volume>[,<volume>]`: draw those drives as already scanned and found empty.
        if let empty = ProcessInfo.processInfo.environment["SNAPSHOT_EMPTY"], !empty.isEmpty {
            for name in empty.split(separator: ",") { model.scannedEmpty.insert(String(name)) }
        }
        // `SNAPSHOT_FORGET=<volume>`: remove a drive from the library, printing what the sheet counted and what
        // the catalogue and the disk look like afterwards.
        if let forget = ProcessInfo.processInfo.environment["SNAPSHOT_FORGET"], !forget.isEmpty {
            selfCheckForgetVolume(model, volume: forget)
        }
        // `SNAPSHOT_AUTO=all|stop`: Auto on every clip in view, the grades it stored, then Undo. `stop` stops it in the first.
        if let how = ProcessInfo.processInfo.environment["SNAPSHOT_AUTO"] {
            func show(_ when: String) {
                for c in model.allClips where c.canDevelop {
                    let g = model.storedGrade(c)
                    print("auto \(when) \(c.id): \(g.temperature.map { "\(Int($0)) K" } ?? "as shot") "
                          + String(format: "exposure %+.2f contrast %+.0f", g.exposure, g.contrast))
                }
            }
            show("before")
            model.autoGrade(model.allClips.map(\.id))
            if how == "stop" { settle(model, seconds: 0.2); model.stopAutoGrade() }
            pump(until: { model.autoRun == nil }, timeout: 45)
            show("after")
            print("auto notice: \(model.notice ?? "none")")
            if how != "keep" { model.undoPasteGrade(); show("undone") }
        }
        // `SNAPSHOT_RESET=1`: Reset Grade on every clip in view, what is stored then, and after Undo.
        if ProcessInfo.processInfo.environment["SNAPSHOT_RESET"] == "1" {
            guard getenv("MCVAULT_HOME") != nil else { fail("SNAPSHOT_RESET needs a scratch MCVAULT_HOME") }
            let ids = model.allClips.map(\.id)
            func show(_ when: String) {
                for c in model.allClips { print("reset \(when) \(c.id): \((try? model.storedGrade(c).payload()) ?? "?")") }
                print("reset \(when): can reset \(model.canResetGrades(ids)), can undo \(model.canUndoPasteGrade), notice \(model.notice ?? "none")")
            }
            show("before"); model.resetGrades(ids); show("after"); model.undoPasteGrade(); show("undone")
        }
        // `SNAPSHOT_CULLKEYS=1`: run the culling pass the letters drive, and print where the cursor lands.
        if ProcessInfo.processInfo.environment["SNAPSHOT_CULLKEYS"] == "1" {
            selfCheckCullingKeys(model)
        }
        switch target {
        case .list, .sidebar, .proxy, .settings, .send, .mounted, .expanded, .looks, .picker, .export, .hints, .menus, .wireless, .trim, .copies, .along, .setup: model.mode = .list
        case .grid: model.mode = .grid
        case .calendar: model.mode = .calendar
        case .phone, .phonegrid:
            model.mode = target == .phonegrid ? .grid : .list
            model.discoverPhones(force: true)
            pump(until: { !model.phoneDiscovering }, timeout: 90)
            guard let phone = model.usablePhones.first else {
                fail("--view phone needs a phone: attach one, or point MCVAULT_ADB at scripts/fakeadb/adb "
                     + "with FAKE_ADB_ROOT set")
            }
            model.selectPhone(phone.serial)
            pump(until: { !model.phoneLoading }, timeout: 60)
            let argv = CommandLine.arguments
            func flag(_ name: String) -> String? {
                argv.firstIndex(of: name).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
            }
            if flag("--stock") == "on" { applyStockGallery(model, serial: phone.serial) }
            // `--hide Stock,MotionCam`: sources unticked in the bar, by the names it shows.
            for name in (flag("--hide") ?? "").split(separator: ",").map(String.init) {
                let roots = model.phoneCurrentRoots
                model.togglePhoneSource(roots.first { AndroidOffload.sourceName($0, among: roots) == name } ?? PhoneGallery.stockSource)
            }
            // `--into Trip`: open that folder of the phone.
            if let name = flag("--into"), let folder = model.phoneVisible.first(where: { $0.isDirectory && $0.name.contains(name) }) {
                model.openPhoneFolder(folder.path)
                pump(until: { !model.phoneLoading }, timeout: 60)
            }
            // `--type videos|photos`: the Type filter.
            if let type = flag("--type").flatMap(PhoneGallery.Media.init) { model.setPhoneMedia(type) }
            switch flag("--mode") {
            case "copy": model.transferMode = .copy
            case "offload": model.transferMode = .offload
            case let other?: fail("--mode must be copy or offload (got \(other))")
            case nil: break
            }
            // `--pick a,b`: the rows whose names contain each piece, ⌘-clicked in turn as a person would.
            if let pick = flag("--pick") {
                for piece in pick.split(separator: ",").map(String.init) {
                    guard let entry = model.phoneVisibleClips.first(where: { $0.name.contains(piece) }) else {
                        fail("--pick: no row matching \(piece)")
                    }
                    model.phoneClick(entry, command: true)
                }
            }
            // `--preview 1` also works on the phone page: fetch a temporary copy of a clip and play it.
            if CommandLine.arguments.contains("--preview"), let clip = model.phoneVisibleClips.first {
                let match = ProcessInfo.processInfo.environment["SNAPSHOT_PICK"] ?? "172313"
                let pick = model.phoneVisibleClips.first { $0.name.contains(match) } ?? clip
                // `SNAPSHOT_WAIT=<clip>` draws the strip while its copy is still being pulled, which no
                // other flag can reach: every other path waits for the pull to finish.
                let waiting = ProcessInfo.processInfo.environment["SNAPSHOT_WAIT"]
                    .flatMap { want in model.phoneVisibleClips.first { $0.name.contains(want) } }
                model.previewPhone(waiting ?? pick)
                if waiting == nil {
                    pump(until: { model.phonePreviewFetching == nil }, timeout: 180)
                    pump(until: { model.phonePreviewClip != nil }, timeout: 60)
                    settle(model, seconds: 3)   // the frame reader needs a moment to deliver its first frame
                } else {
                    settle(model, seconds: 1)
                }
                // `SNAPSHOT_SWITCH=<clip>`: the click on another thumbnail, sent exactly as `PhoneTile`
                // and the list rows send it — the model path is the half that can be checked offscreen.
                if let pick = ProcessInfo.processInfo.environment["SNAPSHOT_SWITCH"],
                   let other = model.phoneVisibleClips.first(where: { $0.name.contains(pick) }) {
                    model.phoneClick(other)
                    pump(until: { model.phonePreviewFetching == nil && model.phonePreviewPending == nil },
                         timeout: 240)
                    pump(until: { model.phonePreviewClip != nil }, timeout: 60)
                    settle(model, seconds: 3)
                }
                // `SNAPSHOT_FOCUS=<clip>`: the column with a clip picked but nothing playing (no `--preview`).
                if let want = ProcessInfo.processInfo.environment["SNAPSHOT_FOCUS"],
                   let entry = model.phoneVisibleClips.first(where: { $0.name.contains(want) }) {
                    model.phoneClick(entry)
                    settle(model, seconds: 1)
                }
            }
            // `SNAPSHOT_FOCUS=<clip>` also works without `--preview`: a clip picked, nothing playing.
            if let want = ProcessInfo.processInfo.environment["SNAPSHOT_FOCUS"],
               let entry = model.phoneVisibleClips.first(where: { $0.name.contains(want) }) {
                model.phoneClick(entry)
                settle(model, seconds: 1)
            }
        }
    }

    /// The phone page's filter and arrows: what a filter hides leaves the selection, so it cannot be copied or
    /// offloaded, and the cursor walks the rows as they are drawn.
    private static func selfCheckPhoneBrowse(_ model: LibraryModel) {
        func check(_ what: String, _ ok: Bool) { print("phone-browse \(ok ? "ok  " : "FAIL") \(what)") }
        settle(model, seconds: 1)
        let all = model.phoneVisibleClips
        model.selectAllClips()
        check("⌘A selects all \(all.count)", model.phoneSelectedEntries.count == all.count)
        model.setPhoneMedia(.photos)
        check("photos only (\(model.phoneVisible.count))", model.phoneVisible.allSatisfy(\.isStill))
        check("hidden videos left the selection", model.phoneSelection.count == all.filter(\.isStill).count)
        model.setPhoneMedia(.videos)
        check("switching type leaves no photo selected", model.phoneSelection.isEmpty && !model.phoneVisible.contains(where: \.isStill))
        model.clearPhoneFilters()
        check("Clear lists everything again", model.phoneVisibleClips.count == all.count && !model.phoneFiltered)
        settle(model, seconds: 1)
        let forward: JustifiedRows.Direction = model.mode == .grid ? .right : .down
        _ = model.movePhoneCursor(forward, extend: false)
        check("first arrow lands on the first item", model.phoneFocus == model.phoneVisibleClips.first?.path)
        _ = model.movePhoneCursor(forward, extend: false)
        check("next arrow moves one on", model.phoneFocus == model.phoneVisibleClips.dropFirst().first?.path && model.phoneSelection.count == 1)
        _ = model.movePhoneCursor(forward, extend: true)
        check("⇧ extends", model.phoneSelection.count == 2)
        if model.mode == .grid {
            let before = model.phoneFocus
            _ = model.movePhoneCursor(.down, extend: false)
            check("↓ changes row in the sheet", model.phoneFocus != before)
        }
        model.clearSelection()
        check("Esc clears selection and focus", model.phoneSelection.isEmpty && model.phoneFocus == nil)
    }

    private static func selfCheckPhoneCull(_ model: LibraryModel) {
        func check(_ what: String, _ ok: Bool) { print("phone-cull \(ok ? "ok  " : "FAIL") \(what)") }
        settle(model, seconds: 1)
        let all = model.phoneVisibleClips
        guard all.count > 3 else { fail("phone-cull: needs four files") }
        func flag(_ i: Int) -> Int { model.phoneFlags(all)[all[i].path] ?? 0 }
        model.flagPhoneAndAdvance(.pick)
        check("nothing selected, nothing marked", model.phoneFlags(all).isEmpty)
        model.phoneClick(all[0])
        model.flagPhoneAndAdvance(.pick); model.flagPhoneAndAdvance(.reject); model.flagPhoneAndAdvance(.reject)
        check("P X X mark three and stand on the fourth", [flag(0), flag(1), flag(2)] == [1, -1, -1] && model.phoneFocus == all[3].path)
        check("counted", model.phoneFlagTally == (1, 2))
        check("kept for the next visit", PhoneMarks.load() == model.phoneMarks)
        model.setPhoneFlagFilter(-1)
        check("Rejects lists the two", model.phoneVisible.map(\.path) == [all[1].path, all[2].path] && model.phoneFiltered)
        model.phoneClick(all[1])
        model.flagPhoneAndAdvance(.pick)
        check("picking inside Rejects lands on the one that moved up", model.phoneVisible.map(\.path) == [all[2].path] && model.phoneFocus == all[2].path)
        model.flagPhoneAndAdvance(.clear)
        check("an emptied filter selects nothing", model.phoneVisible.isEmpty && model.phoneSelectedEntries.isEmpty)
        model.setPhoneFlag(-1, on: [all[3]])
        model.selectPhoneFlagged(1)
        check("Select picks shows and selects the picks", model.phoneFlagFilter == nil && model.phoneSelectedEntries.map(\.path) == [all[0].path, all[1].path])
        model.selectPhoneFlagged(-1)
        check("Select rejects", model.phoneSelectedEntries.map(\.path) == [all[3].path])
        // As after a copy: the library re-reads its catalogue. Anything it holds has its flag there, not here.
        let held = all.filter { model.localClipId(for: $0) != nil }
        model.reload()
        check("marks are unchanged by a re-read (\(held.count) in the library)", [flag(0), flag(1), flag(2), flag(3)] == [1, 1, 0, -1])
    }

    private static func selfCheckPhoneDelete(_ model: LibraryModel, ask: Bool) {
        func check(_ what: String, _ ok: Bool) { print("phone-delete \(ok ? "ok  " : "FAIL") \(what)") }
        // Only ever a stand-in: this deletes without anyone there to ask.
        guard ["FAKESERIAL", "iphone-00000000-FAKEIPHONE"].contains(model.selectedPhone) else { fail("phone-delete: not a stand-in phone") }
        settle(model, seconds: 1)
        let all = model.phoneVisibleClips
        guard all.count > 2 else { fail("phone-delete: needs three files") }
        check("nothing selected, nothing to delete", !model.canDeleteFromPhone)
        model.phoneClick(all[1])
        if ask { model.phoneClick(all[2], command: true) }
        model.requestPhoneDelete(model.phoneSelectedEntries)
        check("asks first, about the selection", model.pendingPhoneDelete?.entries.count == (ask ? 2 : 1) && model.phoneVisibleClips.count == all.count)
        guard !ask, let pending = model.pendingPhoneDelete else { return }
        model.confirmPhoneDelete(pending)
        pump(until: { !model.phoneDeleting }, timeout: 20)
        check("only that file left the page", model.phoneVisibleClips.map(\.path) == all.filter { $0.path != all[1].path }.map(\.path))
        check("the next clip is in front", model.phoneFocus == all[2].path && model.phoneSelectedEntries.map(\.path) == [all[2].path])
        model.reloadPhoneFolder()
        settle(model, seconds: 1)
        check("the phone agrees when read again", !model.phoneVisibleClips.contains { $0.path == all[1].path } && model.phoneVisibleClips.count == all.count - 1)
        print("phone-delete notice: \(model.notice ?? "-")")
    }

    /// Delete → check → restore → check, printing what the catalogue and the disk say at each step.
    private static func selfCheckDelete(_ model: LibraryModel, matching name: String) {
        guard let clip = model.allClips.first(where: { $0.path.contains(name) }) else {
            fail("SNAPSHOT_DELETE: no clip matching \(name)")
        }
        let path = clip.path
        print("delete-check before: rows=\(model.allClips.count) file=\(FileManager.default.fileExists(atPath: path))")
        model.requestDelete([clip.id])
        model.confirmDelete()
        settle(model, seconds: 1)
        print("delete-check after delete: rows=\(model.allClips.count) "
              + "file=\(FileManager.default.fileExists(atPath: path)) trashed=\(model.lastDelete.count)")
        model.restoreLastDelete()
        pump(until: { model.lastDelete.isEmpty }, timeout: 30)
        settle(model, seconds: 1)
        print("delete-check after restore: rows=\(model.allClips.count) "
              + "file=\(FileManager.default.fileExists(atPath: path))")
    }

    /// Rename the folder holding a clip → check every row moved → rename it back.
    private static func selfCheckRename(_ model: LibraryModel, matching name: String) {
        guard let clip = model.allClips.first(where: { $0.path.contains(name) }) else {
            fail("SNAPSHOT_RENAME: no clip matching \(name)")
        }
        let folder = (clip.path as NSString).deletingLastPathComponent
        let before = model.allClips.filter { $0.path.hasPrefix(folder + "/") }.count
        print("rename-check before: rows under \(folder) = \(before)")
        let newName = (folder as NSString).lastPathComponent + " — rename check"
        model.renameFolder(folder, to: newName)
        settle(model, seconds: 1)
        let movedFolder = (folder as NSString).deletingLastPathComponent + "/" + newName
        let stale = model.allClips.filter { $0.path.hasPrefix(folder + "/") }.count
        let moved = model.allClips.filter { $0.path.hasPrefix(movedFolder + "/") }.count
        print("rename-check after: stale=\(stale) moved=\(moved) onDisk="
              + "\(FileManager.default.fileExists(atPath: movedFolder))")
        guard let change = model.lastRename else { return }
        model.renameFolder(change.to, to: (change.from as NSString).lastPathComponent)
        settle(model, seconds: 1)
        print("rename-check back: rows under \(folder) = "
              + "\(model.allClips.filter { $0.path.hasPrefix(folder + "/") }.count)")
    }

    /// The culling loop, offscreen: flag two rejects, filter to them, delete the rejects, put them back.
    private static func selfCheckCull(_ model: LibraryModel, matching name: String) {
        guard let clip = model.allClips.first(where: { $0.path.contains(name) }),
              let other = model.allClips.first(where: { $0.id != clip.id }) else {
            fail("SNAPSHOT_CULL: need at least two clips")
        }
        model.setFlag(-1, on: [clip.id, other.id])
        model.filterFlag = -1
        model.applyFilters()
        print("cull-check: view=\(model.viewName) filters=\(model.filterSummary ?? "none") "
              + "showing=\(model.clips.count) rejected=\(model.rejectedInView.count)")
        model.requestDeleteRejected()
        guard let pending = model.pendingDelete else { fail("cull-check: no pending delete") }
        print("cull-check sheet: \(pending.ids.count) clips, from \(pending.view ?? "?") · "
              + "\(pending.filters ?? "no filters")")
        model.confirmDelete()
        settle(model, seconds: 1)
        print("cull-check after: rows=\(model.allClips.count) showing=\(model.clips.count) "
              + "trashed=\(model.lastDelete.count)")
        model.restoreLastDelete()
        settle(model, seconds: 1)
        model.filterFlag = nil
        model.applyFilters()
        print("cull-check restored: rows=\(model.allClips.count) showing=\(model.clips.count)")
    }

    /// Destructive integration test: only a marked, self-contained scratch fixture is accepted.
    private static func selfCheckPermanent(_ model: LibraryModel) {
        let home = VaultPaths.catalogue.deletingLastPathComponent()
        let fm = FileManager.default
        guard home.path.contains("/.hermes/cache/scratch/"),
              fm.fileExists(atPath: home.appendingPathComponent(".permanent-delete-fixture").path),
              model.allClips.count >= 4,
              model.allClips.allSatisfy({ $0.path.hasPrefix(home.path + "/media/") }) else {
            fail("Permanent test requires a marked, self-contained scratch fixture")
        }
        let initial = model.allClips
        let a = initial[0], b = initial[1], c = initial[2]
        let hiddenPaths = initial.dropFirst().map(\.path)
        model.search = (a.path as NSString).lastPathComponent
        model.applyFilters()
        model.requestDelete(initial.map(\.id), permanently: true)
        guard model.pendingDelete?.ids == [a.id] else { fail("hidden rows entered permanent batch") }
        model.confirmDelete()
        model.confirmDelete(confirmation: "delete")
        guard fm.fileExists(atPath: a.path), model.pendingDelete != nil else {
            fail("permanent confirmation gate failed")
        }
        model.confirmDelete(confirmation: "DELETE")
        guard !fm.fileExists(atPath: a.path), !model.allClips.contains(where: { $0.id == a.id }),
              hiddenPaths.allSatisfy({ fm.fileExists(atPath: $0) }) else {
            fail("permanent delete changed wrong disk/catalogue scope")
        }
        print("permanent-check: filtered 4 → 1; blank/lowercase blocked; 1 removed, hidden files intact")
        model.search = ""; model.applyFilters()
        let trash = home.appendingPathComponent("TestTrash")
        try! fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let unrelated = trash.appendingPathComponent("unrelated.bin")
        try! Data([7]).write(to: unrelated)
        model.lastDelete = FileOps.trash([URL(fileURLWithPath: b.path), URL(fileURLWithPath: c.path)]) { url in
            let to = trash.appendingPathComponent(url.lastPathComponent)
            try fm.moveItem(at: url, to: to)
            return to
        }
        guard model.lastDelete.allSatisfy(\.ok) else { fail("fixture trash failed") }
        try! model.catalog?.forget(clipId: b.id)
        try! model.catalog?.forget(clipId: c.id)
        model.reload()
        // An unavailable destination fails without preventing the remaining file's deletion.
        let missing = model.lastDelete[1].destination!
        try! fm.removeItem(at: missing)
        try! Data([9]).write(to: URL(fileURLWithPath: b.path))
        model.requestPurgeLastDelete()
        guard model.pendingDelete?.urls.count == 2 else { fail("purge batch wrong") }
        model.confirmDelete()
        guard fm.fileExists(atPath: model.lastDelete[0].destination!.path) else { fail("purge gate failed") }
        model.confirmDelete(confirmation: "DELETE")
        guard model.lastDelete.count == 1, model.lastDelete[0].destination == missing,
              fm.fileExists(atPath: unrelated.path), fm.fileExists(atPath: b.path),
              !fm.fileExists(atPath: trash.appendingPathComponent((b.path as NSString).lastPathComponent).path),
              model.allClips.count == initial.count - 3 else { fail("purge/failure isolation failed") }
        print("permanent-check: purge removed 1; 1 failure retained; unrelated Trash and replacement original intact")
    }

    /// Folder → Trash → back, against the scratch catalogue. Refuses anything that is not a disposable home.
    private static func selfCheckFolderDelete(_ model: LibraryModel) {
        guard VaultPaths.catalogue.path.contains("/.hermes/cache/scratch/") else {
            fail("SNAPSHOT_DELFOLDER only runs on a scratch MCVAULT_HOME")
        }
        guard let clip = model.allClips.first else { fail("SNAPSHOT_DELFOLDER: no clips") }
        let folder = (clip.path as NSString).deletingLastPathComponent
        let files = model.allClips.filter { $0.path.hasPrefix(folder + "/") }.count
        print("delfolder before: rows=\(model.allClips.count) inFolder=\(files) "
              + "dir=\(FileManager.default.fileExists(atPath: folder))")
        model.requestDeleteFolder(folder)
        guard let pending = model.pendingFolderDelete, pending.clips == files else {
            fail("SNAPSHOT_DELFOLDER: sheet did not count the folder")
        }
        print("delfolder sheet: “\(pending.name)” \(pending.clips) clips, \(model.bytes(pending.bytes))")
        model.confirmDeleteFolder()
        settle(model, seconds: 1)
        print("delfolder after: rows=\(model.allClips.count) "
              + "dir=\(FileManager.default.fileExists(atPath: folder)) "
              + "putBack=\(model.lastFolderDelete.count)")
        model.restoreLastFolderDelete()
        pump(until: { model.allClips.count == files }, timeout: 60)
        settle(model, seconds: 1)
        print("delfolder restored: rows=\(model.allClips.count) "
              + "dir=\(FileManager.default.fileExists(atPath: folder))")
    }

    /// Remove a drive from the library and prove the two things that matter: its rows go, everything else
    /// stays, and no file on disk is touched.
    private static func selfCheckForgetVolume(_ model: LibraryModel, volume: String) {
        guard VaultPaths.catalogue.path.contains("/.hermes/cache/scratch/") else {
            fail("SNAPSHOT_FORGET only runs on a scratch MCVAULT_HOME")
        }
        let mine = model.allClips.filter { $0.volume == volume }
        guard !mine.isEmpty else { fail("SNAPSHOT_FORGET: no clips on \(volume)") }
        let others = model.allClips.count - mine.count
        let file = URL(fileURLWithPath: mine[0].path)
        // A demo library's files often are not on this machine: what must hold is that the disk is untouched,
        // so compare presence before and after rather than demanding the clip exists.
        let existedBefore = FileManager.default.fileExists(atPath: file.path)
        print("forget before: rows=\(model.allClips.count) on\(volume)=\(mine.count) others=\(others) "
              + "fileOnDisk=\(existedBefore)")

        model.requestRemoveVolume(volume)
        guard let pending = model.pendingVolumeRemoval, pending.clips == mine.count else {
            fail("SNAPSHOT_FORGET: the sheet did not count the drive")
        }
        print("forget sheet: “\(pending.display)” \(pending.clips) clips, \(model.bytes(pending.bytes)), "
              + "mounted=\(pending.mounted)")
        model.confirmRemoveVolume()
        settle(model, seconds: 1)
        let stillThere = model.allClips.contains { $0.volume == volume }
        print("forget after: rows=\(model.allClips.count) on\(volume)=\(model.allClips.filter { $0.volume == volume }.count) "
              + "volumes=\(model.volumes.map(\.name)) fileOnDisk=\(FileManager.default.fileExists(atPath: file.path))")
        guard !stillThere, model.allClips.count == others,
              FileManager.default.fileExists(atPath: file.path) == existedBefore else {
            fail("SNAPSHOT_FORGET: rows or files disagree with the sheet")
        }
    }

    /// The culling pass, keystroke by keystroke, against the scratch catalogue.
    private static func selfCheckCullingKeys(_ model: LibraryModel) {
        func state(_ label: String) {
            let index = model.selection.flatMap { id in model.clips.firstIndex { $0.id == id } }
            let flag = model.selection.flatMap { id in model.clips.first { $0.id == id }?.flag }
            print("cullkeys \(label): cursor=\(index.map(String.init) ?? "none")/\(model.clips.count) "
                  + "flag=\(flag.map(String.init) ?? "-") scroll=\(model.scrollRequest.map(String.init) ?? "-")")
        }
        guard let first = model.clips.first else { fail("SNAPSHOT_CULLKEYS: no clips") }
        model.selectOnly(first.id)
        state("start")
        model.flagAndAdvance(.reject)
        state("after X")
        model.flagAndAdvance(.pick)
        state("after ⇧X")
        model.flagAndAdvance(.clear)
        state("after U")
        // Walk to the end: the cursor must stop on the last row, not wrap.
        for _ in 0..<(model.clips.count + 1) { model.flagAndAdvance(.reject) }
        state("after walking past the end")
        // Filtered to rejects, picking the clip under the cursor removes the row it was standing on.
        model.filterFlag = -1
        model.applyFilters()
        if let reject = model.clips.first {
            model.selectOnly(reject.id)
            print("cullkeys filtered-to-rejects: \(model.clips.count) rows, flags \(model.clips.map(\.flag))")
            model.flagAndAdvance(.pick)
            print("cullkeys after picking inside the reject filter: \(model.clips.count) rows, "
                  + "cursor=\(model.selection.map(String.init) ?? "none")")
        }
        model.filterFlag = nil
        model.applyFilters()
    }

    /// A phone row for the screenshots: no cable, no adb, and the numbers chosen rather than measured. The
    /// sidebar row is the only thing it feeds, so it must never be read as a device that was attached.
    private static func applyPhoneFixture(_ model: LibraryModel, name: String) {
        let serial = "SNAPSHOTPHONE"
        model.offloadDevices = [AndroidOffload.Device(serial: serial, model: name, state: "device")]
        model.phoneStorage = [serial: AndroidOffload.Storage(total: 512_000_000_000,
                                                            free: 87_400_000_000)]
        // The count only: the "N new since …" pill is wider than the sidebar and clips, which reads as a
        // layout bug in a still. A real receipt still draws it.
        simulatePhoneClips(model, serial: serial, count: 148, markNew: false)
    }

    /// A phone row for the screenshots: no cable, no adb, and the numbers are chosen rather than measured. The
    /// sidebar row is the only thing it feeds, so it must never be read as a device that was attached.
    private static func simulatePhoneClips(_ model: LibraryModel, serial: String, count: Int,
                                           markNew: Bool = true) {
        let folder = "/storage/emulated/0/DCIM/MotionCamPro"
        let files = (0..<count).map { i in
            AndroidOffload.RemoteFile(path: String(format: "%@/2601%02d_%02d%02d%02d_VIDEO_117mm.mcraw",
                                                   folder, 1 + i % 28, 9 + i % 12, i % 60, i % 60),
                                      size: 1_310_000_000 + Int64(i) * 7_000_000,
                                      mtime: 1_767_000_000 + Int64(i) * 600)
        }
        model.phoneClipFiles[serial] = files
        if markNew {
            model.phoneNew[serial] = AndroidOffload.NewSince(count: count,
                                                             since: Date(timeIntervalSince1970: 1_767_000_000),
                                                             paths: Set(files.map(\.path)))
        }
    }

    /// The dock's job pills, drawn without running the jobs (screen 1's Refresh 18/27 and Posters 1/1, and
    /// a finished three-clip move onto VAULT). Only the published state the dock reads is set.
    /// Two plausible mounts for `--mount-demo`; snapshot-only, never used by the running app.
    private static func applyMountDemo(_ model: LibraryModel) {
        let rawPoint = URL(fileURLWithPath: "/Users/me/MCVault/M04-0029")
        model.mounts = [
            MountedClip(mountPoint: rawPoint, clipID: 1,
                        clipPath: "/Volumes/VAULT/Raw Footage/20261204/M04-0029.MLV",
                        displayName: "M04-0029", frameCount: 1315, live: true),
        ]
        model.mlvMounts = [
            MLVMounts.Mount(root: "/Users/me/MLV Mounts/MCVault/100CANON",
                            folder: "/Volumes/ML_CARD/DCIM/100CANON",
                            stems: ["M04-0029", "M04-0030"], volume: "ML_CARD",
                            startedAt: 1_796_000_000, external: false),
        ]
    }

    /// Three made-up sends in two projects for the Timelines tab, half of one timeline mounted. Snapshot-only.
    private static func applySessionsDemo(_ model: LibraryModel) {
        let root = MountRegistry.root().path
        func members(_ prefix: String, _ n: Int) -> [MountSessions.Member] {
            (1...n).map { i in
                let name = "\(prefix)_\(String(format: "%03d", i))"
                return .init(name: name, kind: .mcraw, source: nil, mountFolder: "\(name)__\(String(format: "%010d", i))")
            }
        }
        let a = members("261227_A", 24), b = members("261228_B", 40), c = members("261229_C", 12)
        model.mountSessions = [
            .init(id: "2026-12-29T16-16-13Z", date: Date(timeIntervalSince1970: 1_798_560_973), project: nil,
                  timeline: "Selects 29 Dec", finished: false, members: c),
            .init(id: "2026-12-29T08-01-01Z", date: Date(timeIntervalSince1970: 1_798_531_261), project: "Studio Grade",
                  timeline: "Selects 28 Dec", finished: true, members: b),
            .init(id: "2026-12-27T10-00-00Z", date: Date(timeIntervalSince1970: 1_798_365_600), project: "Studio Grade",
                  timeline: "Selects 27 Dec", finished: true, members: a),
        ]
        model.mounts = b.prefix(18).map { m in
            MountedClip(mountPoint: URL(fileURLWithPath: root).appendingPathComponent(m.mountFolder!), clipID: nil,
                        clipPath: nil, displayName: m.name, frameCount: 240, live: true)
        }
    }

    /// A Look Library for the screenshots, in a scratch folder under the temporary directory. Every cube is
    /// synthetic (the standard look with a tint, a lift and a contrast, written as a 2.4 monitoring LUT) and
    /// every name is made up; nothing is read from Resolve's LUT folder or `~/.mcvault/looks`.
    ///
    /// `empty`: no looks. `populated`: five Apple Log looks in two families and one built for LogC3 (dimmed),
    /// the first selected. `review`: the same library just after a second Add — one added, one duplicate,
    /// one 1D shaper rejected and one not built for Apple Log — so the import review is drawn.
    private static func applyLooksDemo(_ model: LibraryModel, mode: String) {
        guard ["empty", "populated", "review"].contains(mode) else { fail("--looks must be empty, populated or review") }
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("mcvault-snapshot-looks")
        try? fm.removeItem(at: base)
        let root = base.appendingPathComponent("looks")
        let sources = base.appendingPathComponent("sources")
        let library = LookLibrary(root: root)

        func synthetic(_ name: String, folder: String, size: Int = 33, tint: [Double], lift: Double,
                       contrast: Double) -> URL {
            let dir = sources.appendingPathComponent(folder)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let cube = CubeFile.make(size: size, title: "Synthetic snapshot look") { r, g, b in
                StandardLook.apply([r, g, b]).enumerated().map { i, v in
                    let x = min(1, max(0, lift + (1 - lift) * pow(v, contrast) * tint[i]))
                    return pow(x, 1.961 / 2.4)   // written as a 2.4 monitoring LUT, as real ones are
                }
            }
            let url = dir.appendingPathComponent("\(name).cube")
            try? cube.text().write(to: url, atomically: true, encoding: .utf8)
            return url
        }

        if mode != "empty" {
            var first: [URL] = [
                synthetic("APPLE LOG Warm Print 250", folder: "Synthetic Prints", tint: [1.04, 0.98, 0.86], lift: 0.05, contrast: 1.1),
                synthetic("APPLE LOG Cool Print 500", folder: "Synthetic Prints", tint: [0.9, 0.98, 1.06], lift: 0.04, contrast: 1.15),
                synthetic("APPLE LOG Bleach Test", folder: "Synthetic Prints", tint: [0.96, 0.96, 0.96], lift: 0.02, contrast: 1.35),
                synthetic("Apple Log Night Sodium", folder: "Test Looks", size: 17, tint: [1.08, 0.92, 0.7], lift: 0.03, contrast: 1.2),
                synthetic("Apple Log Soft Matte", folder: "Test Looks", tint: [1, 1, 1], lift: 0.09, contrast: 0.9),
            ]
            let foreign = synthetic("ALEXA Warm Test", folder: "Test Looks - LogC3", tint: [1.05, 0.97, 0.88], lift: 0.05, contrast: 1.1)
            if mode == "populated" { first.append(foreign) }
            library.importFiles(first)
            model.useLookLibrary(library)
            if mode == "review" {
                let fresh = synthetic("APPLE LOG Fresh Print 200", folder: "Synthetic Prints", tint: [1.02, 1, 0.92], lift: 0.06, contrast: 1.05)
                let duplicate = sources.appendingPathComponent("Downloads/Warm Print copy.cube")
                try? fm.createDirectory(at: duplicate.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: first[0], to: duplicate)
                let shaper = sources.appendingPathComponent("Downloads/Shaper Test.cube")
                try? "LUT_1D_SIZE 1024\nLUT_3D_SIZE 2\n".write(to: shaper, atomically: true, encoding: .utf8)
                model.importLooks([fresh, duplicate, shaper, foreign])
            }
            if let pick = model.userLooks.first(where: \.isSelectable) { model.previewLook = .user(pick.id) }
        } else {
            model.useLookLibrary(library)
            if model.previewLook.userID != nil { model.previewLook = .standard }
        }
        // Drawn, not remembered: the snapshot's own defaults must not point later runs at a scratch look.
        UserDefaults.standard.removeObject(forKey: LibraryModel.previewLookKey)
        model.applyPreviewLook()
        print("snapshot: looks=\(mode) count=\(model.userLooks.count) active=\(model.activeLook.name)")
    }

    /// `--stock on`: the phone page with its stock source switched on, read through the real MediaStore path —
    /// `StockCamera.list` over whatever adb the snapshot runs against (`scripts/fakeadb`, whose rows and files
    /// are synthetic). The switch is drawn, as it would be after a click; it is never saved.
    private static func applyStockGallery(_ model: LibraryModel, serial: String) {
        model.phoneStockEnabled[serial] = true
        model.phoneStockShown = true
        do {
            let listing = try StockCamera.list(serial: serial)
            if IPhone.isIPhone(serial) { for item in listing.items { _ = try? IPhoneRoll.fetchThumb(item, serial: serial) } }
            model.applyPhoneStock(listing, error: nil, for: serial)
            print("snapshot: stock items=\(listing.items.count) videos=\(listing.videos) stills=\(listing.stills) "
                  + "excluded=\(listing.excluded.values.reduce(0, +)) rows=\(model.phoneVisibleClips.count)")
        } catch {
            model.applyPhoneStock(nil, error: "\(error)", for: serial)
            print("snapshot: stock error \(error)")
        }
    }

    /// A library Copy for the transfer peek: seven synthetic MotionCam names into `/Volumes/SYNTH_VAULT/Footage`.
    /// Live: two files landed, the third 41% through, twelve seconds of meter samples around 112 MB/s with a
    /// real copy's jitter, so the speed and time left are `TransferMeter`'s own arithmetic. Finished: six
    /// copied and one skipped, with the time a 112 MB/s copy of those bytes takes.
    private static func stageLibraryTransfer(_ model: LibraryModel, finished: Bool) {
        let now = Date()
        let dest = "/Volumes/SYNTH_VAULT/Footage"
        let names = (0 ..< 7).map { String(format: "261205_10%02d%02d_VIDEO_%@.mcraw", 12 + $0 * 4, ($0 * 17) % 60,
                                           $0 % 2 == 0 ? "23mm" : "70mm") }
        let sizes: [Int64] = [612_400_000, 1_184_900_000, 1_271_300_000, 842_000_000, 455_600_000, 990_100_000, 734_200_000]
        let rate = 112_000_000.0
        if finished {
            let outcomes = names.enumerated().map { i, n in
                ClipMover.Outcome(clipId: Int64(i + 1), name: n,
                                  kind: i == 4 ? .skipped("\(n) already exists in Footage")
                                               : .moved(to: dest + "/20261205/" + n))
            }
            var report = ClipMover.Report(title: "Copy to Footage", outcomes: outcomes)
            report.verb = "copied"
            let written = sizes.enumerated().filter { $0.offset != 4 }.reduce(Int64(0)) { $0 + $1.element }
            report.totalBytes = written; report.doneBytes = written; report.copiedBytes = written
            let elapsed = Double(written) / rate
            let job = MoveJob(kind: .copy, destination: dest, startedAt: now.addingTimeInterval(-elapsed))
            model.lastMove = MoveSummary(report: report, job: job, elapsed: elapsed)
            return
        }
        let doneBytes = sizes[0] + sizes[1]
        let fileBytes = sizes[2] * 41 / 100
        let copied = doneBytes + fileBytes
        let job = MoveJob(kind: .copy, destination: dest, startedAt: now.addingTimeInterval(-Double(copied) / rate))
        model.moveJob = job
        model.moveProgress = ClipMover.Progress(index: 3, total: 7, name: names[2], fileFraction: 0.41,
                                                fileBytes: fileBytes, fileTotal: sizes[2], doneBytes: doneBytes,
                                                totalBytes: sizes.reduce(0, +), copiedBytes: copied)
        var meter = TransferMeter(startedAt: job.startedAt)
        let jitter: [Double] = [1.04, 0.93, 1.08, 0.97, 1.02, 0.95, 1.06, 0.99, 1.01, 0.94, 1.05, 1.0,
                                0.98, 1.03, 0.96, 1.07, 0.99, 1.02, 0.97, 1.0, 1.04, 0.98, 1.01, 0.99]
        var bytes = copied - Int64(rate * 12)
        for (k, j) in jitter.enumerated() {
            bytes += Int64(rate * 0.5 * j)
            meter.record(bytes: min(bytes, copied), at: now.addingTimeInterval(-12 + Double(k + 1) * 0.5))
        }
        model.moveMeter = meter
    }

    private static func simulateJobs(_ model: LibraryModel, _ jobs: Set<String>) {
        if jobs.contains("refresh") {
            model.refreshing = true
            model.refreshProgress = 18.0 / 27.0
            model.refreshStatus = "18/27 · 261121_134019_VIDEO_117mm.mcraw"
        }
        if jobs.contains("posters") { model.rotatingCount = 1; model.rotatingTotal = 1 }
        if jobs.contains("moved") {
            let outcomes = model.clips.prefix(3).map {
                ClipMover.Outcome(clipId: $0.id, name: ($0.path as NSString).lastPathComponent,
                                  kind: .moved(to: "/Volumes/VAULT/20261121/" + ($0.path as NSString).lastPathComponent))
            }
            model.lastMove = MoveSummary(report: ClipMover.Report(title: "Move", outcomes: Array(outcomes)))
            // Undo move shows when the mover's undo log says it can; drawn here without writing that log.
            model.canUndoMove = true
        }
        // A finished refresh's notice (screens 2 and 3), as `refreshAll` leaves it.
        if jobs.contains("notice") { model.notice = "Refresh: 27 clips indexed." }
        if jobs.contains("resolve") {
            model.resolveProgress = ResolveProgress(stage: "mounting", done: 117, total: 194,
                                                    item: "260101_142703_HighTea_69mm.mcraw")
        }
        if jobs.contains("mount-waiting") {
            model.mountingCount = 3
            model.mountProgress = MountProgress(done: 0, total: 3, file: LibraryMount.waitingNote)
        }
        if jobs.contains("resolve-import") {
            model.resolveProgress = ResolveProgress(stage: "importing", done: 42, total: 194,
                                                    item: "260101_151659_HighTea_117mm")
        }
        if jobs.contains("resolve-timeline") {
            model.resolveProgress = ResolveProgress(stage: "building the timeline", total: 194)
        }
    }

    /// `--send-stage running|done|trouble`: the send sheet after Send is pressed, over the selected clips. Drawn only:
    /// Resolve is not asked for anything.
    private static func sendDemo(_ model: LibraryModel, _ stage: String) -> LibraryModel {
        let clips = model.selectedClips
        var run = stage == "waiting" ? SendRun(clips: clips, openAs: .dng, plugin: [])
            : SendRun(clips: clips, openAs: .stabilize, plugin: Set(clips.map(\.id)))
        run.progress = ResolveProgress(stage: "checking RAW", done: max(1, clips.count / 2), total: clips.count)
        if stage == "waiting" { run.progress = ResolveProgress(stage: "waiting for macOS", item: LibraryMount.waitingNote) }
        if stage != "running", stage != "waiting" {
            let failures: [[String: Any]] = stage != "trouble" ? [] : clips.dropFirst().prefix(1).map {
                ["name": SendRun.name($0), "error": "MCRAW OFX did not find the RAW", "plugin": true]
            }
            let json: [String: Any] = ["ok": true, "project": "Demo", "timeline": "MCVault Selects 2026-01-01 21-29", "failures": failures]
            run.outcome = (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? JSONDecoder().decode(ResolveSend.Outcome.self, from: $0) }
        }
        model.sendRun = run
        return model
    }

    /// The calendar is drawn with a day picked, as screen 4 is: `--day yyyy-MM-dd`, or else the most
    /// recent shooting day. Its month is the one shown.
    private static func pickDay(_ model: LibraryModel, _ text: String?) {
        let parse = DateFormatter()
        parse.dateFormat = "yyyy-MM-dd"
        let day: Date?
        if let text {
            guard let d = parse.date(from: text) else { fail("--day must be yyyy-MM-dd") }
            day = d
        } else {
            day = model.dayScope.compactMap(\.shotAt).max().map { Date(timeIntervalSince1970: $0) }
        }
        guard let day else { return }
        model.calendarMonth = LibraryModel.monthStart(day)
        model.pickDay(day)
    }

    private static func settle(_ model: LibraryModel, seconds: TimeInterval) {
        pump(until: { false }, timeout: seconds)
        // LibraryView's onAppear starts a phone discovery; wait it out so the sidebar is not caught mid-way.
        pump(until: { !model.phoneDiscovering && !model.phoneLoading }, timeout: 90)
        pump(until: { false }, timeout: 0.3)
    }

    private static var copiesRun: CopiesRun?
    private static func copiesDemo(_ model: LibraryModel, _ folder: String) -> CopiesRun {
        let run = CopiesRun(CopiesRequest(scope: .folder(folder), place: (folder as NSString).lastPathComponent), model: model)
        copiesRun = run
        return run
    }

    private static var trimRun: TrimRun?
    private static func trimDemo(_ model: LibraryModel, _ stage: String?, extra: Double) -> TrimRun {
        let run = TrimRun(ids: model.selectedClips.map(\.id), model: model)
        trimRun = run
        run.extra = extra
        run.trash = stage == "trash"
        if stage == "odd", run.items.count > 1 { run.items[1].problem = "Laid out in a way MCVault can’t trim. Left as it is." }
        if stage == "busy" { run.pretend(.working, index: 1, fraction: 0.58) }
        if stage == "done" {
            var out = TrimRun.Outcome(problems: ["VIDEO_26mm.mcraw was left as it is. The disk is full."])
            for i in run.items { out.made.append((i.clip, URL(fileURLWithPath: i.clip.path))); out.was += i.clip.fileSize; out.now += run.size(i) }
            run.pretend(.done(out))
        }
        return run
    }

    private static func pump(until done: () -> Bool, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("snapshot: \(message)\n".utf8))
        exit(1)
    }
}
