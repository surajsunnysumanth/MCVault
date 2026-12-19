import AppKit
import MCRAWCore
import SwiftUI

/// Settings (⌘,): where exports land, the app and its decoder, and the cache.
///
/// Exports come first because they are what a person changes; the rest is checked now and then. The cache
/// sizes are read on demand rather than kept in the model, because a number that silently goes stale is worse
/// than a quarter-second wait, and this sheet is opened rarely.
struct SettingsSheet: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var report: CacheReport?
    @State private var busy = false
    @State private var message = ""
    @State private var dngFolder = ExportLocations.folder(for: .dng)
    @State private var movieFolder = ExportLocations.folder(for: .movie)
    @State private var proxyStorage = ProxyBuilder.storage()
    @State private var dumpFrames = UserDefaults.standard.bool(forKey: "dumpFrames")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(icon: .gear, title: "Settings", note: model.appVersion).padding(.bottom, 18)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    exports
                    appAndDecoder
                    storage
                }
            }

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
    }

    // MARK: exports

    private var exports: some View {
        Board(title: "Exports") {
            location(title: "DNG stills", kind: .dng, folder: $dngFolder, first: true,
                     besideNote: "In the clip's folder, as <clip>_<frame>.dng")
            location(title: "Graded movies", kind: .movie, folder: $movieFolder,
                     besideNote: "In the clip's folder, as <clip>_graded.mov")
            BoardRow(title: "Proxies", detail: proxyStorage == .beside ? "A Proxies folder beside each clip" : ProxyBuilder.store.path) {
                ApertureSegmented(options: [(ProxyStorage.beside, "Next to clip"), (ProxyStorage.central, "Vault folder")],
                                  selection: Binding(get: { proxyStorage },
                                                     set: { proxyStorage = $0; ProxyBuilder.setStorage($0) }),
                                  height: 28, segmentWidth: 94)
            }
        } note: {
            Text("If a chosen folder is not available, because its drive is unplugged, the file is saved next to the "
                 + "clip and the status bar says so.")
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
        panel.message = kind == .dng ? "Where DNG stills are saved" : "Where graded movies are saved"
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
                HWWordKey(title: "Check for updates", help: "Checks MCVault and the decoder", height: 26) { model.checkForUpdates() }
                    .disabled(model.appUpdateChecking || model.engineBusy)
            }
            // The decoder engine: installed into the app's own data folder, with no administrator password, and
            // updated from the engine's own releases.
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
                Text("RAW playback, exports and proxies need the free mcraw4vulkan decoder. Installing it here keeps it "
                     + "in MCVault’s own folder and needs no password.")
            }
        }
    }

    private var engineNote: String {
        guard let engine = model.engineInUse else { return "Not installed: RAW clips can be listed but not played" }
        return "mcraw4vulkan \(engine.version ?? "unknown") · "
            + (engine.source == "managed" ? "installed by MCVault" : "installed by another installer")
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
            BoardRow(title: "Frame dumps", detail: report.map { "\($0.dumpCount) files · \(model.bytes($0.dumpBytes))" } ?? "Measuring…") {
                HWWordKey(title: "Clear", height: 26) {
                    run {
                        let n = CacheStore.clearDumps()
                        return "Removed \(n) frame dump\(n == 1 ? "" : "s")."
                    }
                }
                .disabled(busy || (report?.dumpCount ?? 0) == 0)
            }
            BoardRow(title: "Write frame dumps on preview", detail: "For finding faults") {
                Toggle("", isOn: Binding(get: { dumpFrames },
                                         set: { dumpFrames = $0; UserDefaults.standard.set($0, forKey: "dumpFrames") }))
                    .toggleStyle(HWSwitchStyle())
                    .labelsHidden()
                    .accessibilityLabel("Write frame dumps on preview")
            }
        } note: {
            Text("Posters can always be made again. The catalogue, looks, move journal and offload receipts are never "
                 + "touched: they are the only copy of what you made.")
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
