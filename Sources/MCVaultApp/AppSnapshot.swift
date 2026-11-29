import AppKit
import MCRAWCore
import SwiftUI

/// Offscreen rendering of the real app, so a visual change can be checked against `design/screens/`
/// without a window ever reaching the screen. The owner runs a tiling window manager; an on-screen
/// window, or an activation, derails their session.
///
///     MCVaultApp --snapshot <out.png> --view <list|grid|calendar|phone|sidebar> --appearance <dark|light>
///                [--tile <pt>] [--day <yyyy-MM-dd>] [--offline <volume>]
///                [--destination <folder>] [--batch <n>[:<done>]] [--jobs refresh,posters,moved,notice]
///                [--select <n>]
///
/// The view is the shipping `AppRoot` (or, for `sidebar`, the shipping `Sidebar`) over a real
/// `LibraryModel` on the real catalogue, hosted in a borderless `NSWindow` that is never ordered
/// front, and the app's activation policy is `.prohibited` before anything is built. The PNG is
/// 1600×1000 pixels at 1x so it lines up with the targets pixel for pixel.
///
/// Without `--view`, `--snapshot` keeps its old meaning: `SidebarSnapshot`'s hand-built sidebar states.
@MainActor
enum AppSnapshot {
    enum Target: String, CaseIterable { case list, grid, calendar, phone, sidebar, proxy, cache }

    static let size = CGSize(width: 1600, height: 1000)
    /// The sidebar's width in the design (`--sidebar-width`), which is also its ideal width in `LibraryView`.
    static let sidebarWidth: CGFloat = Theme.Layout.sidebarWidth

    /// True while a snapshot is being built; read by the model to leave background work alone.
    static var active = false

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
        if target != .phone, let n = Int(value("--select") ?? "") {
            model.clearSelection()
            for (i, clip) in model.clips.prefix(n).enumerated() { model.click(clip, command: i > 0) }
        }
        // `--preview 1` presses Play on the primary selection: the hero then renders the real player, or
        // the decoder-failure card for a clip the engine refuses. The decoder does run; no window appears.
        if target != .phone, value("--preview") != nil, let clip = model.selection.flatMap({ id in
            model.allClips.first { $0.id == id }
        }) {
            model.preview(clip)
        }
        if let jobs = value("--jobs") { simulateJobs(model, Set(jobs.split(separator: ",").map(String.init))) }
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
        case let other?: fail("--media must be raw or directlog (got \(other))")
        case nil: break
        }
        switch value("--proxies") {
        case "with": model.filterProxy = true; model.applyFilters()
        case "without": model.filterProxy = false; model.applyFilters()
        case let other?: fail("--proxies must be with or without (got \(other))")
        case nil: break
        }
        if target == .phone, let spec = value("--batch") {
            let parts = spec.split(separator: ":").compactMap { Int($0) }
            guard let n = parts.first else { fail("--batch must be <n> or <n>:<done>") }
            model.simulateBatch(count: n, done: parts.count > 1 ? parts[1] : n / 2)
        }

        let root: AnyView = switch target {
        case .sidebar: AnyView(Sidebar(model: model).frame(width: sidebarWidth, height: size.height))
        case .proxy: AnyView(ProxySheet(model: model)
            .frame(width: 430)
            .background(Theme.Surface.card))
        case .cache: AnyView(CacheSheet(model: model)
            .background(Theme.Surface.card))
        default: AnyView(AppRoot(model: model))
        }
        let canvas: CGSize = switch target {
        case .sidebar: CGSize(width: sidebarWidth, height: size.height)
        case .proxy: CGSize(width: 430, height: 470)
        case .cache: CGSize(width: 520, height: 560)
        default: size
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
        host.layoutSubtreeIfNeeded()

        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height),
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
        switch target {
        case .list, .sidebar, .proxy, .cache: model.mode = .list
        case .grid: model.mode = .grid
        case .calendar: model.mode = .calendar
        case .phone:
            model.discoverPhones(force: true)
            pump(until: { !model.phoneDiscovering }, timeout: 90)
            guard let phone = model.usablePhones.first else {
                fail("--view phone needs a phone: attach one, or point MCVAULT_ADB at scripts/fakeadb/adb "
                     + "with FAKE_ADB_ROOT set")
            }
            model.selectPhone(phone.serial)
            pump(until: { !model.phoneLoading }, timeout: 60)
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
