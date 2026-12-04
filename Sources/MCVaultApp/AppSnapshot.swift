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
///                [--select <n>] [--hover <clip>]
///
/// The view is the shipping `AppRoot` (or, for `sidebar`, the shipping `Sidebar`) over a real
/// `LibraryModel` on the real catalogue, hosted in a borderless `NSWindow` that is never ordered
/// front, and the app's activation policy is `.prohibited` before anything is built. The PNG is
/// 1600×1000 pixels at 1x so it lines up with the targets pixel for pixel.
///
/// Without `--view`, `--snapshot` keeps its old meaning: `SidebarSnapshot`'s hand-built sidebar states.
@MainActor
enum AppSnapshot {
    enum Target: String, CaseIterable { case list, grid, calendar, phone, phonegrid, sidebar, proxy, cache }

    static let size = CGSize(width: 1600, height: 1000)
    /// The sidebar's width in the design (`--sidebar-width`), which is also its ideal width in `LibraryView`.
    static let sidebarWidth: CGFloat = Theme.Layout.sidebarWidth

    /// True while a snapshot is being built; read by the model to leave background work alone.
    static var active = false

    /// `--hover <clip>` leaves one phone tile's Preview pill up, because a pointer cannot be hovered
    /// over an offscreen window: the only other way to see that state is to ask a person to look.
    static var hoveredPhoneTile: String?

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
        // The phone's destination (a remembered preference) and an Offload batch part-way through, drawn
        // over the folder's first n clips with `done` of them landed: no adb call, nothing written.
        if let folder = value("--destination") { model.offloadDestination = folder }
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
        // `--preview 1` presses Play on the primary selection: the hero then renders the real player, or
        // the decoder-failure card for a clip the engine refuses. The decoder does run; no window appears.
        if target != .phone, target != .phonegrid, value("--preview") != nil, let clip = model.selection.flatMap({ id in
            model.allClips.first { $0.id == id }
        }) {
            model.preview(clip)
        }
        if let jobs = value("--jobs") { simulateJobs(model, Set(jobs.split(separator: ",").map(String.init))) }
        // `--phone "Samsung S25"` puts a phone in the sidebar with no cable and no adb. It is a fixture for the
        // public screenshots — the storage and the clip count are made up and the row behaves like a real one,
        // so it must never be read as a claim about a device that was actually attached.
        let phoneFixture = value("--phone")
        if let name = phoneFixture { applyPhoneFixture(model, name: name) }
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
        // `--media raw|directlog` sets the Media facet, so a mixed library can be counted offscreen.
        switch value("--media") {
        case "raw": model.filterKind = .mcraw; model.applyFilters()
        case "directlog": model.filterKind = .movie; model.applyFilters()
        case "mlv": model.filterKind = .mlv; model.applyFilters()
        case let other?: fail("--media must be raw, directlog or mlv (got \(other))")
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
            model.simulateBatch(count: n, done: parts.count > 1 ? parts[1] : n / 2)
        }

        if value("--delete-confirm") != nil {
            model.requestDelete(model.clips.prefix(2).map(\.id), permanently: true)
        }
        var root: AnyView = switch target {
        case .sidebar: AnyView(Sidebar(model: model).frame(width: sidebarWidth, height: size.height))
        case .proxy: AnyView(ProxySheet(model: model)
            .frame(width: 430)
            .background(Theme.Surface.card))
        case .cache: AnyView(CacheSheet(model: model)
            .background(Theme.Surface.card))
        default: AnyView(AppRoot(model: model))
        }
        var canvas: CGSize = switch target {
        case .sidebar: CGSize(width: sidebarWidth, height: size.height)
        case .proxy: CGSize(width: 430, height: 470)
        case .cache: CGSize(width: 520, height: 560)
        default: size
        }

        if value("--delete-confirm") != nil, let pending = model.pendingDelete {
            root = AnyView(DeleteConfirmSheet(pending: pending, model: model).background(Theme.Surface.card))
            canvas = CGSize(width: 430, height: 380)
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
        settle(model, seconds: value("--preview") != nil ? 4 : 2)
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
        // `SNAPSHOT_CULLKEYS=1`: run the culling pass the letters drive, and print where the cursor lands.
        if ProcessInfo.processInfo.environment["SNAPSHOT_CULLKEYS"] == "1" {
            selfCheckCullingKeys(model)
        }
        switch target {
        case .list, .sidebar, .proxy, .cache: model.mode = .list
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
