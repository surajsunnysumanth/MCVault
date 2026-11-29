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
        VStack(alignment: .leading, spacing: 14) {
            Text("Proxy").font(.system(size: 13, weight: .medium))

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("Clips").font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                        .frame(width: 74, alignment: .leading)
                    Text("\(targets.count)")
                        .font(.system(size: 11, design: .monospaced))
                }
                GridRow {
                    Text("Mounted").font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                        .frame(width: 74, alignment: .leading)
                    Text("\(targets.count - unmountedCount) of \(targets.count)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(unmountedCount > 0 ? Theme.Status.warning : Theme.Text.primary)
                }
                GridRow {
                    Text("Proxies").font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                        .frame(width: 74, alignment: .leading)
                    Text("\(proxiedCount) of \(targets.count)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(proxiedCount == targets.count ? Theme.Status.ok : Theme.Text.primary)
                }
                if let existing {
                    GridRow {
                        Text("On disk").font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                            .frame(width: 74, alignment: .leading)
                        Text("\(existing.mode.title) · \(ByteCountFormatter.string(fromByteCount: existing.bytes, countStyle: .file))")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.Text.secondary)
                    }
                }
            }

            Divider()

            VStack(spacing: 8) {
                ForEach(ProxyMode.allCases) { candidate in
                    modeCard(candidate)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Text("Save to").font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                        .frame(width: 74, alignment: .leading)
                    Picker("", selection: $storage) {
                        ForEach(ProxyStorage.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: storage) { _, chosen in ProxyBuilder.setStorage(chosen) }
                }
                Text(destination)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Theme.Text.tertiary)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(.leading, 84)
            }

            // The raw bake's codec, beside the placement because it is the other half of "what lands on
            // disk": measured on one 195-frame 4K portrait clip, 422 wrote 675 MB, LT 483 MB and Proxy
            // 205 MB, with frame means and percentiles identical to 0.03 luma. The setting is shared with
            // `mcindex proxy codec`, so the CLI and this panel cannot disagree.
            if mode == .matchRaw {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 10) {
                        Text("Codec").font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                            .frame(width: 74, alignment: .leading)
                        Picker("", selection: $codec) {
                            ForEach(RawProxyBaker.Codec.allCases, id: \.self) { option in
                                Text(option.title.replacingOccurrences(of: "ProRes ", with: "")).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: codec) { _, chosen in ProxyBuilder.setCodec(chosen) }
                    }
                    Text("675 MB · LT 483 MB · Proxy 205 MB, same 195-frame 4K clip")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Theme.Text.tertiary)
                        .padding(.leading, 84)
                }
            }

            if mode == .matchRaw, unmountedCount > 0 {
                Text(unmountedCount == targets.count
                     ? "Matching the raw reads the DNG frames — mount the clips first."
                     : "\(unmountedCount) of these are not mounted and will be skipped.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.Status.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.proxyBusy {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: model.proxyProgress).progressViewStyle(.linear)
                    Text(model.proxyStatus)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
            } else if !model.proxyStatus.isEmpty {
                Text(model.proxyStatus)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.Text.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button("Reveal in Resolve folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([ProxyBuilder.published])
                }
                .font(.system(size: 10))
                Spacer()
                Button("Delete proxies") { model.deleteProxies() }
                    .font(.system(size: 10))
                    .disabled(model.proxyBusy || proxiedCount == 0)
                Button("Close") { dismiss() }.font(.system(size: 10))
                Button(model.proxyBusy ? "Baking…" : "Bake") {
                    model.bakeProxies(mode: mode)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.proxyBusy || targets.isEmpty
                          || (mode == .matchRaw && unmountedCount == targets.count))
            }
        }
        .padding(18)
        .frame(width: 430)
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

    private func modeCard(_ candidate: ProxyMode) -> some View {
        let selected = mode == candidate
        return Button {
            mode = candidate
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 11))
                        .foregroundStyle(selected ? Theme.Accent.brand : Theme.Text.tertiary)
                    Text(candidate.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.Text.primary)
                }
                Text(candidate.blurb)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.Text.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 17)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(selected ? Theme.Accent.selection : Theme.Surface.field)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Theme.Accent.brand.opacity(0.55) : Theme.Surface.hairline,
                                  lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
