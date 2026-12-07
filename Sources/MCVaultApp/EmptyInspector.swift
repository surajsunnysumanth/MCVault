import AppKit
import SwiftUI

// MARK: - The inspector with nothing selected
//
// Aperture's empty state (`07-empty.html`): absence drawn with the same instruments — an empty viewfinder
// slate inside its crop marks, `0 FR` / `00:00:00:00`, what a click does, Select all ⌘A and Refresh ⌘R —
// then where the clips live, one mono row per volume. Send goes graphite: no clip, no orange.

enum EmptyMetrics {
    static let padTop: CGFloat = 18
    static let padH: CGFloat = 20
    static let padBottom: CGFloat = 18
    static let mark: CGFloat = 96
    static let markBottom: CGFloat = 12
    static let titleWeight: CGFloat = 600
    static let titleLine: CGFloat = 30
    static let textTop: CGFloat = 8
    static let textWidth: CGFloat = 320
    static let buttonGap: CGFloat = 8
    static let buttonsTop: CGFloat = 14
    static let buttonPad: CGFloat = 12
    static let volGap: CGFloat = 9
    static let volHeight: CGFloat = 38
    static let barHeight: CGFloat = 2
    static let barTop: CGFloat = 5
}

struct EmptyInspector: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    slate
                    nothingSelected
                    WhereClipsLive(model: model)
                        .padding(.horizontal, EmptyMetrics.padH)
                        .padding(.top, 16)
                }
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
            // The Send that has nothing to send: graphite, never a dim orange.
            SendButton(title: "Send to Resolve…", routing: "No clip", enabled: false,
                       help: "Pick a clip to send it to Resolve") {}
                .padding(.horizontal, EmptyMetrics.padH)
                .padding(.top, 16)
                .padding(.bottom, 18)
                .overlay(alignment: .top) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
        }
    }

    /// The viewfinder with nothing in it.
    private var slate: some View {
        ZStack {
            Color.black
            CropMarks(length: 18, weight: 1.5).fill(Color.white.opacity(0.5)).padding(12)
            ZStack {
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 14, height: 1)
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1, height: 14)
            }
            corner("No clip").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 20).padding(.top, 18)
            corner("0 FR").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, 20).padding(.top, 18)
            corner("00:00:00:00").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 20).padding(.bottom, 16)
        }
        .frame(height: InspectorMetrics.playerHeight)
    }

    private func corner(_ text: String) -> some View {
        MonoLabel(text: text, size: 10, tracking: 0.08, ink: Color.white.opacity(0.6))
    }

    private var nothingSelected: some View {
        let n = model.clips.count
        let what = model.mode == .grid ? "frames" : "rows"
        return VStack(alignment: .leading, spacing: 0) {
            Text("Nothing selected")
                .font(Theme.Typography.display(24))
                .tracking(Theme.Typography.tracking(Theme.Typography.trackingDisplay, size: 24))
                .foregroundStyle(Theme.Text.tertiary)
            // ⌘A selects the whole working view, not the page, so the line counts the working view.
            Text(n == 0
                 ? "Nothing in this view. Refresh indexes new clips on every mounted volume."
                 : "Pick a clip to review, rate and flag it. ⌘A selects all \(n); drag \(what) onto a volume to move them.")
                .font(Theme.Typography.system(12.5))
                .lineSpacing(Theme.Typography.lineSpacing(Theme.Typography.lineBody, size: 12.5))
                .foregroundStyle(Theme.Text.secondary)
                .frame(maxWidth: EmptyMetrics.textWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, EmptyMetrics.textTop)
            HStack(spacing: EmptyMetrics.buttonGap) {
                if n > 0 {
                    ApertureButton(title: "Select all", keys: "⌘A", help: "Select every clip in the view") {
                        model.selectAllClips()
                    }
                }
                ApertureButton(title: "Refresh", glyph: "arrow.clockwise", keys: "⌘R",
                               help: "Index new clips and folders on every mounted volume (⌘R)") {
                    model.refreshLibrary()
                }
            }
            .padding(.top, EmptyMetrics.buttonsTop)
            if n > 0 {
                // The culling loop is keyboard-first (CullingKeys.swift); say so where a new user looks.
                MonoLabel(text: "Culling: X rejects and moves on · ⇧X picks · U clears", size: 9.5, tracking: 0.06)
                    .padding(.top, 10)
            }
        }
        .padding(.top, EmptyMetrics.padTop)
        .padding(.horizontal, EmptyMetrics.padH)
        .padding(.bottom, EmptyMetrics.padBottom)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
    }
}

/// Where the clips live: each volume's clip count as a hairline bar against the largest, amber when unplugged.
private struct WhereClipsLive: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let volumes = model.volumes.sorted { ($0.count, $1.name) > ($1.count, $0.name) }
        let most = max(1, volumes.first?.count ?? 1)
        VStack(alignment: .leading, spacing: 0) {
            BlockHead(title: "Where the clips live", note: "Clips per volume")
            if volumes.isEmpty {
                SidebarNote(text: "No indexed locations").padding(.horizontal, -10)
            }
            ForEach(volumes) { v in
                row(v, fraction: Double(v.count) / Double(most))
            }
        }
    }

    private func row(_ v: VolumeRow, fraction: Double) -> some View {
        let offline = model.isOffline(v.name)
        let internalDisk = v.name == Sidebar.bootVolume
        return HStack(spacing: EmptyMetrics.volGap) {
            LED(state: offline ? .warn : .ok)
            VStack(alignment: .leading, spacing: 0) {
                // Same name as the sidebar: an aliased location must not revert here.
                Text(model.displayVolume(v.name))
                    .font(Theme.Typography.system(12.5))
                    .foregroundStyle(Theme.Text.primary).lineLimit(1).truncationMode(.middle)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Theme.Surface.hairline)
                        Rectangle().fill(offline ? Theme.Status.warning : Theme.Text.secondary)
                            .frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: EmptyMetrics.barHeight)
                .padding(.top, EmptyMetrics.barTop)
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text(v.count == 0 ? "EMPTY" : v.count.formatted())
                    .font(Theme.Typography.mono(11.5))
                    .foregroundStyle(Theme.Text.primary)
                MonoLabel(text: offline ? "offline" : v.count == 0 ? "no MCRAW" : internalDisk ? "internal" : "external",
                          size: 9, tracking: 0.08, ink: offline ? Theme.Status.warning : Theme.Text.tertiary)
            }
            .fixedSize()
        }
        .frame(height: EmptyMetrics.volHeight)
        .help(offline ? "\(v.name) is not connected: its clips stay listed and readable" : "")
    }
}
