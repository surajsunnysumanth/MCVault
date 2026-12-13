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

    private static let labelWidth: CGFloat = 120

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                SheetGlyph(symbol: "gearshape")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Settings")
                        .font(Theme.Typography.display(15))
                        .foregroundStyle(Theme.Text.primary)
                    MonoLabel(text: "Exports · decoder · cache", size: 10.5, tracking: 0.06)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 18)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    exports
                    rule
                    appAndDecoder
                    rule
                    storage
                }
            }

            HStack {
                if !message.isEmpty {
                    Text(message)
                        .font(Theme.Typography.mono(10))
                        .foregroundStyle(Theme.Text.secondary)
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
        .frame(width: 600, height: 740)
        .onAppear {
            measure()
            model.checkEngine()
        }
    }

    // MARK: exports

    private var exports: some View {
        VStack(alignment: .leading, spacing: 14) {
            BlockHead(title: "Exports")
            location(title: "DNG stills", kind: .dng, folder: $dngFolder,
                     besideNote: "In the clip's folder, as <clip>_<frame>.dng")
            location(title: "Graded movies", kind: .movie, folder: $movieFolder,
                     besideNote: "In the clip's folder, as <clip>_graded.mov")
            setting("Proxies") {
                ApertureSegmented(options: [(ProxyStorage.beside, "Next to clip"), (ProxyStorage.central, "Vault folder")],
                                  selection: Binding(get: { proxyStorage },
                                                     set: { proxyStorage = $0; ProxyBuilder.setStorage($0) }),
                                  height: 26, segmentWidth: 104)
            } note: {
                proxyStorage == .beside ? "A Proxies folder beside each clip"
                    : ProxyBuilder.store.path
            }
            explain("When a chosen folder is not available (its drive is unplugged), the file is saved next to the "
                    + "clip and the status bar says so.")
        }
        .padding(.bottom, 18)
    }

    private func location(title: String, kind: ExportLocations.Kind, folder: Binding<URL?>,
                          besideNote: String) -> some View {
        let custom = folder.wrappedValue != nil
        return setting(title) {
            HStack(spacing: 8) {
                ApertureSegmented(options: [(false, "Next to clip"), (true, "Folder")],
                                  selection: Binding(get: { custom }, set: { wantsFolder in
                                      if wantsFolder {
                                          choose(kind: kind, folder: folder)
                                      } else {
                                          folder.wrappedValue = nil
                                          ExportLocations.setFolder(nil, for: kind)
                                      }
                                  }),
                                  height: 26, segmentWidth: 104)
                if custom {
                    Button("Change…") { choose(kind: kind, folder: folder) }
                        .buttonStyle(.plain)
                        .font(Theme.Typography.system(11.5))
                        .foregroundStyle(Theme.Text.secondary)
                }
            }
        } note: {
            guard let url = folder.wrappedValue else { return besideNote }
            return ExportLocations.isUsable(url) ? url.path : "\(url.path) · not available now"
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
        VStack(alignment: .leading, spacing: 14) {
            BlockHead(title: "App and decoder")
            // MCVault updates by downloading a disk image, so this checks and points, and never installs behind
            // the person's back.
            setting("MCVault") {
                HStack(spacing: 10) {
                    if model.appUpdateAvailable, let update = model.appUpdate {
                        Button("Download \(update.version)") { NSWorkspace.shared.open(update.download ?? update.page) }
                            .buttonStyle(SheetButtonStyle(kind: .plain))
                        Button("What's new") { NSWorkspace.shared.open(update.page) }
                            .buttonStyle(SheetButtonStyle(kind: .plain))
                    }
                }
            } note: {
                model.appUpdateAvailable ? "\(model.appVersion) · \(model.appUpdate?.version ?? "") available"
                    : "\(model.appVersion) · \(model.appUpdateChecked ? "up to date" : "checking…")"
            }

            // The decoder engine: installed into the app's own data folder, with no administrator password, and
            // updated from the engine's own releases.
            setting("Decoder engine") {
                HStack(spacing: 8) {
                    if let latest = model.engineLatest, model.engineUpdateAvailable || model.engineInUse == nil {
                        Button(model.engineInUse == nil ? "Install \(latest.version)" : "Update to \(latest.version)") {
                            model.installEngine()
                        }
                        .buttonStyle(SheetButtonStyle(kind: .plain))
                        .disabled(model.engineBusy)
                    }
                    Button("Check for updates") { model.checkEngine() }
                        .buttonStyle(SheetButtonStyle(kind: .plain))
                        .disabled(model.engineBusy)
                    if model.engineInUse?.source == "managed" {
                        Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([Engine.installRoot()]) }
                            .buttonStyle(SheetButtonStyle(kind: .plain))
                    }
                }
            } note: {
                if let engine = model.engineInUse {
                    return "mcraw4vulkan \(engine.version ?? "unknown") · "
                        + (engine.source == "managed" ? "installed by MCVault" : "installed by another installer")
                }
                return "Not installed: raw clips can be catalogued but not played"
            }
            if model.engineBusy {
                ProgressView(value: model.engineProgress).progressViewStyle(.linear)
                    .padding(.leading, Self.labelWidth + 12)
            }
            if !model.engineStatus.isEmpty {
                Text(model.engineStatus)
                    .font(Theme.Typography.mono(9.5))
                    .foregroundStyle(Theme.Text.tertiary)
                    .lineLimit(2)
                    .padding(.leading, Self.labelWidth + 12)
            }
            explain("Raw playback, exports and proxies need the free mcraw4vulkan decoder. Installing it here keeps "
                    + "it inside MCVault's own folder and needs no password.")
        }
        .padding(.vertical, 18)
    }

    // MARK: storage

    private var storage: some View {
        VStack(alignment: .leading, spacing: 14) {
            BlockHead(title: "Cache", note: report.map { model.bytes($0.totalBytes) } ?? "Measuring…")
            setting("Location") {
                HStack(spacing: 8) {
                    Button("Change…") { chooseCacheLocation() }
                        .buttonStyle(SheetButtonStyle(kind: .plain))
                        .disabled(busy)
                    if VaultPaths.isCacheRelocated {
                        Button("Reset") {
                            run { try CacheStore.relocateToDefault(); return "Cache moved back beside the catalogue." }
                        }
                        .buttonStyle(SheetButtonStyle(kind: .plain))
                        .disabled(busy)
                    }
                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([VaultPaths.cacheRoot]) }
                        .buttonStyle(SheetButtonStyle(kind: .plain))
                }
            } note: { VaultPaths.cacheRoot.path }

            setting("Posters") {
                Button("Clear") {
                    run {
                        let n = CacheStore.clearPosters()
                        return "Removed \(n) poster(s). They are rebuilt as clips are browsed."
                    }
                }
                .buttonStyle(SheetButtonStyle(kind: .plain))
                .disabled(busy || (report?.posterCount ?? 0) == 0)
            } note: {
                report.map { "\($0.posterCount) files · \(model.bytes($0.posterBytes))" } ?? "Measuring…"
            }

            setting("Frame dumps") {
                HStack(spacing: 12) {
                    Button("Clear") {
                        run {
                            let n = CacheStore.clearDumps()
                            return "Removed \(n) dump(s)."
                        }
                    }
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                    .disabled(busy || (report?.dumpCount ?? 0) == 0)
                    Toggle(isOn: Binding(get: { dumpFrames },
                                         set: { dumpFrames = $0; UserDefaults.standard.set($0, forKey: "dumpFrames") })) {
                        Text("Write on preview (debug)")
                            .font(Theme.Typography.system(Theme.Typography.caption))
                            .foregroundStyle(Theme.Text.secondary)
                    }
                    .toggleStyle(.checkbox)
                }
            } note: {
                report.map { "\($0.dumpCount) files · \(model.bytes($0.dumpBytes))" } ?? "Measuring…"
            }

            explain("Posters are renderings and can be rebuilt. The catalogue, looks, move journal and offload receipts "
                    + "are never touched: they are the only copy of what you made.")
        }
        .padding(.top, 18)
    }

    // MARK: pieces

    private var rule: some View { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }

    /// A labelled setting: the name on the left; the control, and under it what the setting means now.
    private func setting<Control: View>(_ title: String, @ViewBuilder control: () -> Control,
                                        note: () -> String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(Theme.Typography.system(12.5))
                .foregroundStyle(Theme.Text.secondary)
                .frame(width: Self.labelWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                control()
                Text(note())
                    .font(Theme.Typography.mono(10))
                    .foregroundStyle(Theme.Text.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
    }

    private func explain(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.system(Theme.Typography.caption))
            .foregroundStyle(Theme.Text.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, Self.labelWidth + 12)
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
