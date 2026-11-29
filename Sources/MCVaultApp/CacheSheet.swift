import AppKit
import MCRAWCore
import SwiftUI

/// Cache panel: what can be thrown away, what never can, and where it lives.
///
/// The sizes are read on demand rather than kept in the model, because a number that silently goes stale is
/// worse than a quarter-second wait, and this panel is opened rarely.
struct CacheSheet: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var report: CacheReport?
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Cache").font(.system(size: 13, weight: .medium))

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Location").font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                        .frame(width: 70, alignment: .leading)
                    Text(VaultPaths.cacheRoot.path)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                }
                GridRow {
                    Text("").frame(width: 70)
                    HStack(spacing: 8) {
                        Button("Change…") { chooseLocation() }
                            .disabled(busy)
                        Button("Reset to default") {
                            run { try CacheStore.relocateToDefault(); return "Cache moved back beside the catalogue." }
                        }
                        .disabled(busy || !VaultPaths.isCacheRelocated)
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([VaultPaths.cacheRoot])
                        }
                        Spacer()
                    }
                    .font(.system(size: 10))
                }
            }

            Divider()

            if let report {
                VStack(alignment: .leading, spacing: 6) {
                    row("Posters", "\(report.posterCount) file(s)", report.posterBytes)
                    row("Frame dumps", "\(report.dumpCount) file(s)", report.dumpBytes)
                    Divider().padding(.vertical, 2)
                    row("Total", "", report.totalBytes, strong: true)
                }
            } else {
                Text("Measuring…").font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
            }

            HStack(spacing: 8) {
                Button("Clear posters") {
                    run {
                        let n = CacheStore.clearPosters()
                        return "Removed \(n) poster(s). They are rebuilt as clips are browsed."
                    }
                }
                .disabled(busy || (report?.posterCount ?? 0) == 0)
                Button("Clear frame dumps") {
                    run {
                        let n = CacheStore.clearDumps()
                        return "Removed \(n) dump(s). New dumps are only written when debug dumps are on."
                    }
                }
                .disabled(busy || (report?.dumpCount ?? 0) == 0)
                Spacer()
            }
            .font(.system(size: 10))

            Text("Posters are renderings and can be rebuilt. The catalogue, LUTs, move journal and offload receipts are never touched — they are the only copy of what you made.")
                .font(.system(size: 9))
                .foregroundStyle(Theme.Text.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            if !message.isEmpty {
                Text(message)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.Text.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Toggle("Write frame dumps on preview (debug)", isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: "dumpFrames") },
                    set: { UserDefaults.standard.set($0, forKey: "dumpFrames") }
                ))
                .toggleStyle(.checkbox).font(.system(size: 10))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 520)
        .onAppear { measure() }
    }

    private func row(_ title: String, _ detail: String, _ bytes: Int64, strong: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: strong ? .medium : .regular))
                .foregroundStyle(strong ? Theme.Text.primary : Theme.Text.secondary)
                .frame(width: 110, alignment: .leading)
            Text(detail).font(.system(size: 10)).foregroundStyle(Theme.Text.tertiary)
            Spacer()
            Text(model.bytes(bytes))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(strong ? Theme.Text.primary : Theme.Text.secondary)
        }
    }

    private func measure() {
        busy = true
        Task { @MainActor in
            let r = await Task.detached { CacheStore.report() }.value
            report = r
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
            let r = await Task.detached { CacheStore.report() }.value
            report = r
            busy = false
            model.reload()
        }
    }

    private func chooseLocation() {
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
