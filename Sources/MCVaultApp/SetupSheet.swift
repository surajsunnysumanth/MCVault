import AppKit
import MCRAWCore
import SwiftUI

/// Setting up on a new Mac, in four pages: footage, the two permissions macOS asks for, phones, and Resolve. Opens by itself
/// once, and from the Help menu. Nothing in it is required.
struct SetupSheet: View {
    enum Page: Int, CaseIterable {
        case footage, permissions, phone, resolve
        var title: String { switch self { case .footage: "Footage"; case .permissions: "Permissions"; case .phone: "Phone"; case .resolve: "Resolve" } }
    }

    /// Where a step stands. `.asking` waits for the person or for Resolve.
    enum Step: Equatable { case idle, asking, done(String), problem(String) }

    @ObservedObject var model: LibraryModel
    @ObservedObject private var tools = ToolShelf.shared
    @ObservedObject private var film = FilmShelf.shared
    @State var page = Page.footage
    @State var drives = Step.idle
    @State var mount = Step.idle
    @State var sending = Step.idle
    @State private var copied = false
    @State private var chose = false
    @State private var adb = Toolkit.adb.isInstalled
    @State private var iPhone = IPhone.isAvailable
    @State private var ofx = MotionCamMovie.pluginInstalled
    @State private var resolve = ResolveSend.appURL()
    @Environment(\.dismiss) private var dismiss

    /// Written the first time it opens, so that it opens by itself only once.
    static var seenFile: URL { VaultPaths.dataRoot.appendingPathComponent("setup-seen") }
    /// On a Mac that has never run MCVault: nothing in the library, and not seen before.
    static func isDue(library: Int) -> Bool { library == 0 && !FileManager.default.fileExists(atPath: seenFile.path) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(icon: .library, title: "Set up", note: "\(page.rawValue + 1) of \(Page.allCases.count)").padding(.bottom, 12)
            HStack(spacing: 3) { ForEach(Page.allCases, id: \.self, content: tab) }.padding(.bottom, 20)

            VStack(alignment: .leading, spacing: 0) {
                switch page {
                case .footage: footage
                case .permissions: permissions
                case .phone: phone
                case .resolve: davinci
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                Button(page == .footage ? "Skip setup" : "Back") { page == .footage ? dismiss() : turn(-1) }
                    .buttonStyle(SheetButtonStyle())
                Spacer()
                Button(page == .resolve ? "Open MCVault" : "Continue") { page == .resolve ? dismiss() : turn(1) }
                    .buttonStyle(SheetButtonStyle(kind: .defaultWhite))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 14)
        }
        .padding(22)
        .frame(width: 640, height: 600)
        .onExitCommand { dismiss() }
        .onAppear {
            guard !AppSnapshot.active else { return }
            try? FileManager.default.createDirectory(at: VaultPaths.dataRoot, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: Self.seenFile.path, contents: nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func turn(_ by: Int) { page = Page(rawValue: page.rawValue + by) ?? page }

    /// Back from a download page or an installer: what is here now?
    private func look() {
        adb = Toolkit.adb.isInstalled
        iPhone = IPhone.isAvailable
        ofx = MotionCamMovie.pluginInstalled
        resolve = ResolveSend.appURL()
        if film.status == .missing { film.check() }
    }

    private func tab(_ p: Page) -> some View {
        let on = p == page, was = p.rawValue < page.rawValue
        return Button { page = p } label: {
            VStack(alignment: .leading, spacing: 7) {
                Rectangle().fill(on ? HW.main : was ? HW.lamp : HW.lampTrack).frame(height: 3)
                Text(p.title).font(Theme.Typography.system(12)).foregroundStyle(on ? HW.ink : was ? HW.ink2 : HW.lampDim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func heading(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(Theme.Typography.system(17, weight: Theme.Typography.weightSemibold)).foregroundStyle(HW.ink)
                .accessibilityAddTraits(.isHeader)
            Text(text).font(Theme.Typography.system(13)).foregroundStyle(HW.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 16)
    }

    private func fine(_ text: LocalizedStringKey) -> some View {
        Text(text).font(Theme.Typography.system(12)).foregroundStyle(HW.ink2).tint(HW.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4).padding(.top, 10)
    }

    // MARK: footage

    private var footage: some View {
        Group {
            heading("Everything to start is already here", "Choose where your footage is. MCVault reads it there, and moves nothing unless you ask.")
            VStack(spacing: 0) {
                let n = model.allClips.count
                SetupRow(title: "Footage", detail: model.refreshing ? model.refreshStatus
                         : n > 0 ? "\(n) clip\(n == 1 ? "" : "s") in your library"
                         : (chose ? model.notice : nil) ?? "A folder or a whole drive. You can add more later",
                         lamp: n > 0 ? HW.pick : nil, first: true) {
                    if model.refreshing { DotMeter(value: model.refreshProgress, colour: HW.main) }
                    else { HWWordKey(title: n > 0 ? "Add another…" : "Choose…", height: 26) { model.notice = nil; chose = true; model.catalogueFolder() } }
                }
            }
            .screen()
            fine("Included, with nothing to install:").padding(.top, 10).padding(.bottom, 8)
            VStack(spacing: 0) {
                // Only a copy built from source can lack them.
                let complete = model.engineInUse != nil && Toolkit.ffmpeg.isInstalled
                SetupRow(title: "RAW, log and ordinary movies", detail: complete ? "Play, develop, export and make proxies"
                         : "This copy was built without some parts. Settings can install them",
                         lamp: complete ? HW.pick : HW.amber, first: true) {}
                if LibraryMount.needsNothingInstalled {
                    SetupRow(title: "DNG frames for Resolve", detail: "Uses file sharing built into macOS. No macFUSE and no restart", lamp: HW.pick) {}
                }
            }
            .screen()
            if !Toolkit.fuseT.isInstalled {
                fine("Magic Lantern clips are the exception. They need [FUSE-T](\(ToolsBoard.fuseTPage.absoluteString)), which is free. Settings installs it.")
            }
        }
    }

    // MARK: permissions

    private var permissions: some View {
        Group {
            heading("macOS asks before an app reads other drives", "Answer now, so that it does not interrupt your first send.")
            VStack(spacing: 0) {
                permission("External drives", noDrive ? "None is connected. Connect one, or skip this" : "Where footage usually is", drives, first: true) { askForDrives() }
                if LibraryMount.needsNothingInstalled {
                    permission("MCVault’s DNG drive", "macOS calls it a network volume. It never leaves this Mac", mount) { askForMount() }
                }
            }
            .screen()
            fine("Choose Allow if macOS asks. It asks once for each, so you may see no question if you answered before.")
        }
    }

    private func permission(_ title: String, _ detail: String, _ step: Step, first: Bool = false, ask: @escaping () -> Void) -> some View {
        row(title, detail, step, waiting: "Waiting for your answer", first: first) {
            if case .problem = step {
                HWWordKey(title: "Open System Settings", height: 26) { NSWorkspace.shared.open(Self.filesAndFolders) }
            }
            HWWordKey(title: step == .idle ? "Ask now" : "Try again", height: 26, action: ask)
        }
    }

    private static let filesAndFolders = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!

    private func askForDrives() {
        drives = .asking
        Task { @MainActor in
            drives = switch await Task.detached(priority: .userInitiated, operation: DrivePermission.ask).value {
            case .none: .idle
            case .allowed(let n): .done(n == 1 ? "MCVault can read your external drive" : "MCVault can read your external drives")
            case .refused(let name): .problem("macOS does not let MCVault read \(name). Turn on Removable Volumes for it")
            }
            noDrive = drives == .idle
        }
    }
    @State private var noDrive = false

    private func askForMount() {
        mount = .asking
        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) { try LibraryMount.askPermission() }.value
                mount = .done("MCVault can read its own drive")
            } catch { mount = .problem("\(error)") }
        }
    }

    // MARK: phone

    private var phone: some View {
        Group {
            heading("Do you copy from a phone?", "Skip this if you use a card reader or a drive.")
            VStack(spacing: 0) {
                let size = ByteCountFormatter.string(fromByteCount: Toolkit.adb.size, countStyle: .file)
                SetupRow(title: "Android", detail: adb ? "Ready. Turn on USB debugging on the phone, then plug it in"
                         : tools.failures[.adb] ?? "Adds Google’s adb, \(size)",
                         lamp: adb ? HW.pick : tools.failures[.adb] == nil ? nil : HW.amber, first: true) {
                    if tools.installing == .adb { DotMeter(value: tools.progress, colour: HW.main) }
                    else if !adb {
                        HWWordKey(title: "Install", tone: .tile, height: 26) {
                            tools.install(.adb) { adb = Toolkit.adb.isInstalled; model.discoverPhones(force: true) }
                        }
                        .disabled(tools.installing != nil)
                    }
                }
                SetupRow(title: "iPhone", detail: iPhone ? "Ready. Plug it in, unlock it and tap Trust" : "This copy was built without it. Added with a Terminal command",
                         lamp: iPhone ? HW.pick : nil) {
                    if !iPhone {
                        HWWordKey(title: copied ? "Copied" : "Copy command", help: "Copies “\(ToolsBoard.brew)”, to paste in Terminal", height: 26) {
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(ToolsBoard.brew, forType: .string)
                        }
                    }
                }
            }
            .screen()
            if !adb { fine("Installing adb accepts [Google’s terms](\(ToolsBoard.adbTerms.absoluteString)). It goes in MCVault’s own folder and needs no password.") }
            if !iPhone { fine("The iPhone command needs [Homebrew](https://brew.sh). Install that first if you do not have it.") }
        }
    }

    // MARK: Resolve

    private var davinci: some View {
        Group {
            heading("DaVinci Resolve", resolve == nil
                    ? "Resolve is not on this Mac. Everything except sending to it works without it."
                    : "MCVault can build timelines in DaVinci Resolve Studio. The plug-ins are optional, and come from the people who make them.")
            VStack(spacing: 0) {
                if resolve != nil {
                    row("Let MCVault send timelines", "In Resolve: Preferences, System, General, External scripting using: Local", sending,
                        waiting: "Asking Resolve", first: true) {
                        HWWordKey(title: sending == .idle ? "Check" : "Check again", height: 26) { askResolve() }
                    }
                }
                SetupRow(title: "MCRAW OFX", detail: ofx ? "Installed" : "Opens RAW clips in Resolve without DNG frames", lamp: ofx ? HW.pick : nil, first: resolve == nil) {
                    if !ofx { HWWordKey(title: "Get", help: "Get MCRAW OFX", height: 26) { NSWorkspace.shared.open(PlugInPages.mcrawOFX) } }
                }
                let hasFilm = film.status != .missing
                SetupRow(title: "Spektrafilm", detail: hasFilm ? "Installed" : FilmPlugin.outdated.map { "\($0) is too old. Needs \(FilmPlugin.minimumVersion) or later" }
                         ?? "Film stocks in Develop and in Resolve. Needs \(FilmPlugin.minimumVersion) or later", lamp: hasFilm ? HW.pick : nil) {
                    if !hasFilm { HWWordKey(title: "Get", help: "Get Spektrafilm", height: 26) { NSWorkspace.shared.open(PlugInPages.spektrafilm) } }
                }
            }
            .screen()
            if resolve != nil { fine("With the free edition, sending stays off. You can still mount clips as DNG frames and import them yourself.") }
        }
    }

    private func askResolve() {
        guard ResolveSend.isRunning() else { sending = .problem("Open Resolve first, then check"); return }
        sending = .asking
        Task { @MainActor in
            do {
                let version = try await Task.detached(priority: .userInitiated) { try ResolveSend.check() }.value
                sending = .done("Resolve \(version) answered")
            } catch {
                sending = .problem("\(error.localizedDescription)".contains("Studio") ? "This is the free edition. Sending needs DaVinci Resolve Studio"
                                   : "Resolve did not answer. Set External scripting to Local, restart Resolve, then check again")
            }
        }
    }

    // MARK: -

    @ViewBuilder
    private func row<K: View>(_ title: String, _ detail: String, _ step: Step, waiting: String, first: Bool = false,
                              @ViewBuilder keys: () -> K) -> some View {
        switch step {
        case .idle:
            SetupRow(title: title, detail: detail, lamp: nil, first: first, control: keys)
        case .asking: SetupRow(title: title, detail: waiting, lamp: HW.amber, first: first) {}
        case .done(let said): SetupRow(title: title, detail: said, lamp: HW.pick, first: first) {}
        case .problem(let said): SetupRow(title: title, detail: said, lamp: HW.amber, first: first, control: keys)
        }
    }
}

/// A step with a lamp: unlit when it is not done, green when it is, amber when something is in the way.
private struct SetupRow<Control: View>: View {
    let title: String
    let detail: String
    let lamp: Color?
    var first = false
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 13) {
            Circle().fill(lamp ?? HW.lampTrack).frame(width: 8, height: 8).shadow(color: (lamp ?? .clear).opacity(0.6), radius: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.Typography.system(13)).foregroundStyle(HW.ink)
                Text(detail).font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) { control }.fixedSize()
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .frame(minHeight: 54)
        .overlay(alignment: .top) { if !first { ScreenRule() } }
        .accessibilityElement(children: .contain)
    }
}
