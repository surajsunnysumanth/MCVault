import AppKit
import MCRAWCore
import SwiftUI

/// Proxy panel: the two bakes, what they are for, and one button to make one.
///
/// The distinction is the point of the panel, so it is stated in the panel rather than in a tooltip: the
/// same footage can be baked into something deliverable *or* into something that will not jump when you
/// toggle to the original, and those are different products.
struct ProxySheet: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var mode: ProxyMode = .matchRaw
    @State private var storage: ProxyStorage = ProxyBuilder.storage()
    @State private var codec: RawProxyBaker.Codec = ProxyBuilder.codec()

    private var targets: [Clip] {
        model.selectedClips.isEmpty ? [model.selectedClip].compactMap { $0 } : model.selectedClips
    }

    /// Matching the raw decodes the DNG frames, so an unmounted clip cannot be baked that way.
    private var unmountedCount: Int {
        targets.filter { !model.mountedClipIDs.contains($0.id) }.count
    }

    private var proxiedCount: Int { targets.filter { model.proxiedIDs.contains($0.id) }.count }

    private var existing: ProxyArtifact? {
        targets.count == 1 ? targets.first.flatMap { ProxyBuilder.artifact(for: $0) } : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTitle(icon: .proxy, title: "Proxy", note: "\(targets.count) clip\(targets.count == 1 ? "" : "s")")

            DotReadouts(items: [
                .init(value: "\(targets.count)", label: "Clips"),
                .init(value: "\(targets.count - unmountedCount)", label: "Mounted", tone: unmountedCount > 0 ? .warn : .normal),
                .init(value: "\(proxiedCount)", label: "With a proxy"),
            ])
            if let existing {
                Text("This clip has one: \(existing.mode.title), \(model.bytes(existing.bytes)).")
                    .font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                    .padding(.top, -10).padding(.leading, 4)
            }

            Board(title: "What it is for") {
                ForEach(ProxyMode.allCases) { candidate in
                    BoardChoice(title: candidate.title, detail: candidate.blurb, on: mode == candidate,
                                first: candidate == ProxyMode.allCases.first) { mode = candidate }
                }
            }

            Board(title: "How it is saved") {
                BoardRow(title: "Save to", detail: destination, first: true) {
                    ApertureSegmented(options: ProxyStorage.allCases.map { ($0, $0.title) },
                                      selection: Binding(get: { storage }, set: { storage = $0; ProxyBuilder.setStorage($0) }),
                                      height: 28, segmentWidth: 128)
                }
                // The raw bake's codec, beside the placement because it is the other half of "what lands on
                // disk": measured on one 195-frame 4K portrait clip, 422 wrote 675 MB, LT 483 MB and Proxy
                // 205 MB, with frame means and percentiles identical to 0.03 luma. The setting is shared with
                // `mcindex proxy codec`, so the CLI and this panel cannot disagree.
                if mode == .matchRaw {
                    BoardRow(title: "ProRes", detail: "675, 483 or 205 MB for 8 s of 4K") {
                        ApertureSegmented(options: RawProxyBaker.Codec.allCases.map { ($0, $0.title.replacingOccurrences(of: "ProRes ", with: "")) },
                                          selection: Binding(get: { codec }, set: { codec = $0; ProxyBuilder.setCodec($0) }),
                                          height: 28, segmentWidth: 74)
                    }
                }
            } note: {
                if mode == .matchRaw, unmountedCount > 0 {
                    Text(unmountedCount == targets.count
                         ? "Matching the raw reads the DNG frames. Mount the clips first."
                         : "\(unmountedCount) of these are not mounted and will be skipped.")
                        .foregroundStyle(HW.amber)
                }
            }

            if model.proxyBusy || !model.proxyStatus.isEmpty {
                HStack(spacing: 10) {
                    if model.proxyBusy { DotMeter(value: model.proxyProgress, colour: HW.main) }
                    Text(model.proxyStatus).font(Theme.Typography.system(12)).foregroundStyle(HW.ink)
                        .lineLimit(2).truncationMode(.middle)
                }
                .padding(.leading, 4)
            }

            HStack(spacing: 8) {
                HWKey(icon: .folder, name: "Show the proxies in Finder",
                      help: "The folder Resolve is pointed at", width: 40, height: 30) {
                    NSWorkspace.shared.activateFileViewerSelecting([ProxyBuilder.published])
                }
                HWWordKey(title: "Delete proxies", tone: .reject) { model.deleteProxies() }
                    .disabled(model.proxyBusy || proxiedCount == 0)
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                    .keyboardShortcut(.cancelAction)
                Button(model.proxyBusy ? "Making…" : "Make") {
                    model.bakeProxies(mode: mode)
                }
                .buttonStyle(SheetButtonStyle(kind: .send))
                .keyboardShortcut(.defaultAction)
                .disabled(model.proxyBusy || targets.isEmpty
                          || (mode == .matchRaw && unmountedCount == targets.count))
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            // A mount can be made outside this window (the CLI, another session, a re-plugged disk), and
            // the cached id set is only refreshed on activation — which opening a sheet does not do.
            model.refreshMounts()
            if let existing { mode = existing.mode }
            // The CLI can change the codec between openings; this panel must not show a stale one.
            codec = ProxyBuilder.codec()
        }
    }

    /// Where the next bake will land, spelled out: the whole point of the setting is that a proxy is a
    /// property of the shot, so the folder that will receive it should be visible before pressing Bake.
    private var destination: String {
        switch storage {
        case .beside:
            guard let clip = targets.first else { return "a Proxies folder beside each .mcraw" }
            let folder = URL(fileURLWithPath: clip.path).deletingLastPathComponent()
                .appendingPathComponent("Proxies", isDirectory: true)
            return targets.count == 1 ? folder.path : "\(folder.path) … (one per clip's folder)"
        case .central:
            return ProxyBuilder.store.path
        }
    }
}
