import AppKit
import MCRAWCore
import SwiftUI

/// Settings (⌘,), in three pages: what a person changes, what MCVault runs and found on this Mac, and the cache.
///
/// The cache sizes are read on demand rather than kept in the model, because a number that silently goes stale is worse
/// than a quarter-second wait, and this sheet is opened rarely.
struct SettingsSheet: View {
    enum Page: String, CaseIterable {
        case general, plugins, storage
        var title: String { switch self { case .general: "General"; case .plugins: "App and plug-ins"; case .storage: "Storage" } }
    }

    @ObservedObject var model: LibraryModel
    @ObservedObject private var shelf = FilmShelf.shared
    @State var page = Page.general
    @State private var filmVersion = FilmPlugin.installedVersion
    @State private var ofxVersion = MotionCamMovie.pluginVersion
    @Environment(\.dismiss) private var dismiss
    @State private var report: CacheReport?
    @State private var busy = false
    @State private var message = ""
    @State private var stillFolder = ExportLocations.folder(for: .still)
    @State private var still = StillExport.Choice.stored()
    @State private var movieFolder = ExportLocations.folder(for: .movie)
    @State private var proxyStorage = ProxyBuilder.storage()
    @State private var dumpFrames = UserDefaults.standard.bool(forKey: "dumpFrames")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(icon: .gear, title: "Settings", note: model.appVersion).padding(.bottom, 14)
            ApertureSegmented(options: Page.allCases.map { ($0, $0.title) }, selection: $page, height: 32,
                              segmentWidth: (620 - 44 - 8) / 3)
                .padding(.bottom, 18)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    switch page {
                    case .general: exports; opening
                    case .plugins: ToolsBoard(model: model); appAndDecoder; plugins
                    case .storage: storage; troubleshooting
                    }
                }
            }
            .id(page)
            .frame(maxHeight: .infinity, alignment: .top)

            HStack {
                if !message.isEmpty {
                    Text(message)
                        .font(Theme.Typography.system(12))
                        .foregroundStyle(HW.ink)
                        .lineLimit(2)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(SheetButtonStyle(kind: .defaultWhite))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 16)
        }
        .padding(22)
        .frame(width: 620, height: 760)
        .onAppear {
            measure()
            model.checkForUpdates()
        }
        .onChange(of: page) { _, _ in message = "" }
    }

    // MARK: exports

    private var exports: some View {
        Board(title: "Exports") {
            location(title: "Stills", kind: .still, folder: $stillFolder, first: true,
                     besideNote: "A Stills folder beside each clip")
            BoardRow(title: "Picture", detail: "What you see, with its grade and film") {
                ApertureSegmented(options: [(StillExport.Picture.jpg, "JPG"), (.png, "PNG"), (nil, "None")] as [(StillExport.Picture?, String)],
                                  selection: $still.picture, height: 28, segmentWidth: 62)
            }
            BoardRow(title: "DNG", detail: "The raw frame. Cannot hold a film or a LUT") {
                ApertureSegmented(options: [(true, "Save"), (false, "None")], selection: $still.dng, height: 28, segmentWidth: 94)
            }
            location(title: "Graded movies", kind: .movie, folder: $movieFolder,
                     besideNote: "In the clip's folder, as <clip>_graded.mov")
            BoardRow(title: "Proxies", detail: proxyStorage == .beside ? "A Proxies folder beside each clip" : ProxyBuilder.store.path) {
                ApertureSegmented(options: [(ProxyStorage.beside, "Next to clip"), (ProxyStorage.central, "Vault folder")],
                                  selection: Binding(get: { proxyStorage },
                                                     set: { proxyStorage = $0; ProxyBuilder.setStorage($0) }),
                                  height: 28, segmentWidth: 94)
            }
            .onChange(of: still) { old, new in
                // A still is always something: switching the last one off switches the other on.
                if new.picture == nil, !new.dng { still = old.dng ? .init(picture: .jpg, dng: false) : .init(picture: nil, dng: true) }
                else { new.store() }
            }
        } note: {
            Text("If a chosen folder’s drive is unplugged, the file is saved beside the clip and the status bar says so.")
        }
    }

    // MARK: opening raw clips

    private var opening: some View {
        let there = ofxVersion != nil || MotionCamMovie.pluginInstalled, now = there ? model.openAs : .dng
        return Board(title: "Opening raw clips in Resolve") {
            VStack(spacing: 0) {
                BoardChoice(title: "Automatic", detail: "MCRAW OFX on the Color page, or Fusion for clips with a film", on: now == .grade, first: true) { model.openAs = .grade }
                    .disabled(!there)
                BoardChoice(title: "Stabilize first", detail: "MCRAW OFX on the Fusion page. Renders at half the speed", on: now == .stabilize) { model.openAs = .stabilize }
                    .disabled(!there)
                // Without the plug-in this is the only one, and choosing it would lose the earlier choice.
                BoardChoice(title: "DNG frames", detail: "Mounts the clips. Works without the plug-in", on: now == .dng) { if there { model.openAs = .dng } }
            }
        } note: {
            Text(there ? "For clips with a MotionCam link or MOV. Others go as DNG frames. You can change it for one send."
                 : "The first two need MCRAW OFX, which is not installed. Your earlier choice comes back with it.")
        }
    }

    private func location(title: String, kind: ExportLocations.Kind, folder: Binding<URL?>, first: Bool = false,
                          besideNote: String) -> some View {
        let url = folder.wrappedValue, usable = url.map(ExportLocations.isUsable) ?? true
        return BoardRow(title: title, detail: url.map { usable ? $0.path : "\($0.path) · not available now" } ?? besideNote,
                        tone: usable ? HW.lampDim : HW.amber, first: first) {
            if url != nil {
                HWKey(icon: .folder, name: "Choose another folder", iconSize: 16, width: 34, height: 26) { choose(kind: kind, folder: folder) }
            }
            ApertureSegmented(options: [(false, "Next to clip"), (true, "Folder")],
                              selection: Binding(get: { url != nil }, set: { wantsFolder in
                                  if wantsFolder {
                                      choose(kind: kind, folder: folder)
                                  } else {
                                      folder.wrappedValue = nil
                                      ExportLocations.setFolder(nil, for: kind)
                                  }
                              }),
                              height: 28, segmentWidth: 94)
        }
    }

    private func choose(kind: ExportLocations.Kind, folder: Binding<URL?>) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use this folder"
        panel.message = kind == .still ? "Where stills are saved" : "Where graded movies are saved"
        panel.directoryURL = folder.wrappedValue ?? URL(fileURLWithPath: NSHomeDirectory())
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder.wrappedValue = url
        ExportLocations.setFolder(url, for: kind)
    }

    // MARK: app and decoder

    private var appAndDecoder: some View {
        Board(title: "App and decoder") {
            // MCVault updates by downloading a disk image, so this checks and points, and never installs behind
            // the person's back.
            BoardRow(title: "MCVault", detail: "\(model.appVersion) · \(model.appUpdateStatus)", first: true) {
                if model.appUpdateAvailable, let update = model.appUpdate {
                    HWWordKey(title: "What’s new", height: 26) { NSWorkspace.shared.open(update.page) }
                    HWWordKey(title: "Download \(update.version)", tone: .tile, height: 26) {
                        NSWorkspace.shared.open(update.download ?? update.page)
                    }
                }
                HWWordKey(title: "Check for updates", help: model.engineIsBuiltIn ? "Checks for a newer MCVault" : "Checks MCVault and the decoder", height: 26) { model.checkForUpdates() }
                    .disabled(model.appUpdateChecking || model.engineBusy)
            }
            // The decoder engine comes inside the app. A copy built without it installs the official one into the
            // app's own data folder, with no administrator password.
            BoardRow(title: "Decoder", detail: engineNote) {
                if model.engineBusy { DotMeter(value: model.engineProgress, colour: HW.main) }
                if model.engineInUse?.source == "managed" {
                    HWKey(icon: .folder, name: "Show in Finder", iconSize: 16, width: 34, height: 26) {
                        NSWorkspace.shared.activateFileViewerSelecting([Engine.installRoot()])
                    }
                }
                if let latest = model.engineLatest, model.engineUpdateAvailable || model.engineInUse == nil {
                    HWWordKey(title: model.engineInUse == nil ? "Install \(latest.version)" : "Update to \(latest.version)",
                              tone: .tile, height: 26) { model.installEngine() }
                        .disabled(model.engineBusy)
                }
            }
        } note: {
            VStack(alignment: .leading, spacing: 5) {
                if !model.engineStatus.isEmpty { Text(model.engineStatus).foregroundStyle(HW.ink) }
                Text(model.engineInUse == nil
                     ? "The decoder plays raw clips and makes exports, proxies and mounts. It is free, goes in MCVault’s own folder and needs no password."
                     : "The decoder plays raw clips and makes exports, proxies and mounts."
                        + (model.engineIsBuiltIn ? " It comes with MCVault and is updated with it." : ""))
            }
        }
    }

    // MARK: plug-ins

    private var plugins: some View {
        let film: (text: String, amber: Bool) = switch shelf.status {
        case .missing: (FilmPlugin.outdated.map { "\($0) is too old. Needs \(FilmPlugin.minimumVersion) or later" } ?? "Not installed", true)
        case .stopped: ("\(filmVersion.map { $0 + " · " } ?? "")turned off after it stopped working", true)
        case .installed, .ready: ("\(filmVersion.map { $0 + " · " } ?? "")film stocks in Develop and exports", false)
        }
        return Board(title: "Plug-ins") {
            BoardRow(title: "Spektrafilm", detail: film.text, tone: film.amber ? HW.amber : HW.lampDim, first: true) {
                if shelf.status == .missing {
                    HWWordKey(title: "Get Spektrafilm", height: 26) { NSWorkspace.shared.open(PlugInPages.spektrafilm) }
                } else if shelf.trouble == .stopped {
                    HWWordKey(title: "Try again", height: 26) { shelf.check() }.disabled(shelf.checking)
                }
            }
            BoardRow(title: "MCRAW OFX", detail: MotionCamMovie.pluginInstalled ? "\(ofxVersion.map { $0 + " · " } ?? "")opens raw clips in Resolve" : "Not installed",
                     tone: MotionCamMovie.pluginInstalled ? HW.lampDim : HW.amber) {
                if !MotionCamMovie.pluginInstalled {
                    HWWordKey(title: "Get MCRAW OFX", height: 26) { NSWorkspace.shared.open(PlugInPages.mcrawOFX) }
                }
            }
            BoardRow(title: "Folder", detail: "/Library/OFX/Plugins") {
                HWWordKey(title: "Check again", help: "Look for the plug-ins again", height: 26) {
                    shelf.check()
                    filmVersion = FilmPlugin.installedVersion
                    ofxVersion = MotionCamMovie.pluginVersion
                }
                .disabled(shelf.checking)
            }
        } note: {
            Text("Both are optional. MCVault uses the plug-ins installed for Resolve, so there is only one copy to keep up to date.")
        }
    }

    private var engineNote: String {
        guard let engine = model.engineInUse else { return "Not installed: RAW clips can be listed but not played" }
        let from: String = switch engine.source {
        case "managed": "installed by MCVault"
        case "bundled": "built into \(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "MCVault")"
        default: "installed by another installer"
        }
        return "mcraw4vulkan \(engine.version ?? "unknown") · " + from
    }

    // MARK: storage

    private var storage: some View {
        Board(title: "Cache") {
            HStack(spacing: 14) {
                if let report {
                    let total = max(1, Double(report.totalBytes))
                    DotText(text: model.bytes(report.totalBytes).uppercased(), pitch: 2.4)
                    UsageDots(own: Double(report.posterBytes) / total, shared: 0, other: Double(report.dumpBytes) / total, colour: HW.main)
                } else {
                    Text("Measuring…").font(Theme.Typography.mono(11)).foregroundStyle(HW.lampDim)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 13)
            .frame(height: 48)

            BoardRow(title: "Location", detail: VaultPaths.cacheRoot.path) {
                HWKey(icon: .folder, name: "Show in Finder", iconSize: 16, width: 34, height: 26) {
                    NSWorkspace.shared.activateFileViewerSelecting([VaultPaths.cacheRoot])
                }
                if VaultPaths.isCacheRelocated {
                    HWWordKey(title: "Reset", help: "Move the cache back beside the catalogue", height: 26) {
                        run { try CacheStore.relocateToDefault(); return "Cache moved back beside the catalogue." }
                    }
                    .disabled(busy)
                }
                HWWordKey(title: "Change…", height: 26) { chooseCacheLocation() }.disabled(busy)
            }
            BoardRow(title: "Posters", detail: report.map { "\($0.posterCount) files · \(model.bytes($0.posterBytes))" } ?? "Measuring…") {
                HWWordKey(title: "Clear", help: "Posters are made again as you browse", height: 26) {
                    run {
                        let n = CacheStore.clearPosters()
                        return "Removed \(n) poster\(n == 1 ? "" : "s"). They are made again as you browse."
                    }
                }
                .disabled(busy || (report?.posterCount ?? 0) == 0)
            }
        } note: {
            Text("Posters can always be made again. The catalogue, LUTs, move journal and offload receipts are never "
                 + "touched: they are the only copy of what you made.")
        }
    }

    private var troubleshooting: some View {
        Board(title: "Troubleshooting") {
            BoardRow(title: "Write frame dumps on preview", detail: "Only when someone asks you for one", first: true) {
                Toggle("", isOn: Binding(get: { dumpFrames },
                                         set: { dumpFrames = $0; UserDefaults.standard.set($0, forKey: "dumpFrames") }))
                    .toggleStyle(HWSwitchStyle())
                    .labelsHidden()
                    .accessibilityLabel("Write frame dumps on preview")
            }
            BoardRow(title: "Frame dumps", detail: report.map { "\($0.dumpCount) files · \(model.bytes($0.dumpBytes))" } ?? "Measuring…") {
                HWWordKey(title: "Clear", height: 26) {
                    run {
                        let n = CacheStore.clearDumps()
                        return "Removed \(n) frame dump\(n == 1 ? "" : "s")."
                    }
                }
                .disabled(busy || (report?.dumpCount ?? 0) == 0)
            }
        }
    }

    private func measure() {
        busy = true
        Task { @MainActor in
            report = await Task.detached { CacheStore.report() }.value
            busy = false
        }
    }

    private func run(_ work: @escaping () throws -> String) {
        busy = true
        Task { @MainActor in
            do {
                message = try await Task.detached { try work() }.value
            } catch {
                message = "\(error)"
            }
            report = await Task.detached { CacheStore.report() }.value
            busy = false
            model.reload()
        }
    }

    private func chooseCacheLocation() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use for cache"
        panel.message = "Choose a folder outside ~/.mcvault. Existing posters are carried over."
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run {
            let moved = try CacheStore.relocate(to: url)
            return "Cache moved to \(url.path) — \(moved) poster(s) carried over."
        }
    }
}
