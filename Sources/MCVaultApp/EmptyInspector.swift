import AppKit
import SwiftUI

// MARK: - The inspector with nothing selected
//
// Drawn from `design/mockup.html`'s library-grid screen (screen 3): `.empty` on a card that takes the
// column's height (the app mark, "Nothing selected", what a click does, Select all ⌘A and Refresh ⌘R),
// then "Where the clips live" as `.vol` rows, one per volume, with bars scaled to the largest.

enum EmptyMetrics {
    /// `.empty{padding:30px 24px 22px}`, `.empty img{width:96px;margin-bottom:12px}`
    static let padTop: CGFloat = 30
    static let padH: CGFloat = 24
    static let padBottom: CGFloat = 22
    static let mark: CGFloat = 96
    static let markBottom: CGFloat = 12
    /// `.empty h3{font-weight:700;line-height:30px}`
    static let titleWeight: CGFloat = 700
    static let titleLine: CGFloat = 30
    /// `.empty p{margin-top:8px;max-width:270px}`
    static let textTop: CGFloat = 8
    static let textWidth: CGFloat = 270
    /// `.row{gap:8px;margin-top:16px}`, `.btn{padding:0 12px}`
    static let buttonGap: CGFloat = 8
    static let buttonsTop: CGFloat = 16
    static let buttonPad: CGFloat = 12
    /// `.vol{grid-template-columns:22px 1fr auto;gap:9px;height:42px}`, `.vb{height:4px;margin-top:5px}`
    static let volGap: CGFloat = 9
    static let volHeight: CGFloat = 42
    static let barHeight: CGFloat = 4
    static let barTop: CGFloat = 5
}

struct EmptyInspector: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        VStack(spacing: InspectorMetrics.gap) {
            nothingSelected
            WhereClipsLive(model: model)
        }
    }

    private var nothingSelected: some View {
        let n = model.clips.count
        let what = model.mode == .grid ? "tiles" : "rows"
        return VStack(spacing: 0) {
            if let mark = AppMark.icon {
                Image(nsImage: mark)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: EmptyMetrics.mark, height: EmptyMetrics.mark)
                    .padding(.bottom, EmptyMetrics.markBottom)
            }
            Text("Nothing selected")
                .font(Theme.Typography.system(Theme.Typography.title, weight: EmptyMetrics.titleWeight))
                .tracking(Theme.Typography.tracking(Theme.Typography.trackingDisplay, size: Theme.Typography.title))
                .foregroundStyle(Theme.Text.primary)
                .frame(height: EmptyMetrics.titleLine)
            // ⌘A selects the whole working view, not the page, so the line counts the working view.
            Text(n == 0
                 ? "Nothing in this view. Refresh indexes new clips on every mounted volume."
                 : "Pick a clip to review, rate and flag it. ⌘A selects all \(n); drag \(what) onto a volume to move them.")
                .font(Theme.Typography.system(Theme.Typography.body))
                .lineSpacing(Theme.Typography.lineSpacing(Theme.Typography.lineBody, size: Theme.Typography.body))
                .foregroundStyle(Theme.Text.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: EmptyMetrics.textWidth)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, EmptyMetrics.textTop)
            HStack(spacing: EmptyMetrics.buttonGap) {
                if n > 0 {
                    button(title: "Select all", glyph: nil, keys: "⌘A", help: "Select every clip in the view") {
                        model.selectAllClips()
                    }
                }
                button(title: "Refresh", glyph: "arrow.clockwise", keys: "⌘R",
                       help: "Index new clips and folders on every mounted volume (⌘R)") {
                    model.refreshLibrary()
                }
            }
            .padding(.top, EmptyMetrics.buttonsTop)
            if n > 0 {
                // The culling loop is keyboard-first (CullingKeys.swift); say so where a new user looks.
                Text("Culling: X rejects the clip and moves on · ⇧X picks · U clears the flag")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .padding(.top, EmptyMetrics.padTop)
        .padding(.horizontal, EmptyMetrics.padH)
        .padding(.bottom, EmptyMetrics.padBottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .themeCard()
    }

    /// `.btn` at its own width.
    private func button(title: String, glyph: String?, keys: String, help: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: InspectorMetrics.buttonGap) {
                if let glyph {
                    Image(systemName: glyph)
                        .font(BrowserMetrics.symbol(InspectorMetrics.buttonGlyph))
                        .foregroundStyle(Theme.Accent.text)
                }
                Text(title).foregroundStyle(Theme.Text.primary).lineLimit(1)
                KeyHint(keys: keys)
            }
            .font(Theme.Typography.system(Theme.Typography.callout))
            .padding(.horizontal, EmptyMetrics.buttonPad)
            .frame(height: InspectorMetrics.buttonHeight)
            .fieldWell(radius: Theme.Radius.control)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// "Where the clips live": each volume's clip count as a bar against the largest, amber when unplugged.
private struct WhereClipsLive: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let volumes = model.volumes.sorted { ($0.count, $1.name) > ($1.count, $0.name) }
        let most = max(1, volumes.first?.count ?? 1)
        VStack(alignment: .leading, spacing: 0) {
            CardHead(title: "Where the clips live") { HeadNote(text: "clips per volume") }
            if volumes.isEmpty {
                HeadNote(text: "No indexed locations")
            }
            ForEach(volumes) { v in
                row(v, fraction: Double(v.count) / Double(most))
            }
        }
        .inspectorCard()
    }

    private func row(_ v: VolumeRow, fraction: Double) -> some View {
        let offline = model.isOffline(v.name)
        let internalDisk = v.name == Sidebar.bootVolume
        return HStack(spacing: EmptyMetrics.volGap) {
            SidebarPlate(symbol: offline ? "externaldrive.badge.xmark" : (internalDisk ? "internaldrive" : "externaldrive"),
                         warning: offline)
            VStack(alignment: .leading, spacing: 0) {
                // Same name as the sidebar: an aliased location must not revert here.
                Text(model.displayVolume(v.name))
                    .foregroundStyle(Theme.Text.primary).lineLimit(1).truncationMode(.middle)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.Surface.hairline)
                        Capsule().fill(offline ? Theme.Status.warning : Theme.Accent.brandLine)
                            .frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: EmptyMetrics.barHeight)
                .padding(.top, EmptyMetrics.barTop)
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text(v.count == 0 ? "empty" : "\(v.count)")
                    .foregroundStyle(Theme.Text.primary)
                    .monospacedDigit()
                Text(offline ? "not connected" : v.count == 0 ? "no MCRAW" : internalDisk ? "internal" : "external")
                    .font(Theme.Typography.system(Theme.Typography.micro))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            .fixedSize()
        }
        .font(Theme.Typography.system(Theme.Typography.callout))
        .frame(height: EmptyMetrics.volHeight)
        .help(offline ? "\(v.name) is not connected: its clips stay listed and readable" : "")
    }
}
