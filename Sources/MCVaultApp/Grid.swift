import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The grid: 3:4 tiles
//
// Drawn from `design/mockup.html` screens 2 and 3 (`.tiles`, `.tile`, `.tile .top`, `.tile .bot`,
// `.pill`, `.tn1`, `.tn2`, `.orient`, `.tile.sel`, `.ck`, `.offb`, `.tiles.small`) in `Theme` tokens.
// Every tile is the same 3:4 shape on `--art`; the poster is letterboxed inside it, never cropped. The
// captions sit on the art under `--artScrim` gradients, which a landscape poster drops because its
// letterbox bars are already dark. Selection is a 2 pt `--card` gap and a 2 pt `--brandLine` ring
// outside the tile, with a filled check. The phone's contact sheet uses the same tile.

/// The mockup's tile literals: the CSS writes these as px, not as tokens.
enum GridMetrics {
    /// Portrait, because most of a phone library is: a 4:3 sensor buffer rotated to display is 3:4.
    static let aspect: CGFloat = 3.0 / 4.0
    /// `.tiles{margin:16px 24px 0}`
    static let top: CGFloat = 16
    static let side: CGFloat = 24
    /// Screen 2's `gap:12px` at 180 pt, screen 3's `gap:10px` at 110 pt.
    static let gap: CGFloat = 12
    static let smallGap: CGFloat = 10
    /// Below this tile width the tile takes `.tiles.small`: smaller radius, padding and type, the clip's
    /// date and time for a name, and no second caption line or lens pill.
    static let smallBelow: CGFloat = 150
    /// `.tile{border-radius:12px}`, `.tiles.small .tile{8px}`
    static let radius: CGFloat = 12
    static let smallRadius: CGFloat = 8
    /// `.tile .top,.tile .bot{padding:8px;gap:6px}`, `.bot{padding-top:22px}`; small 5 and 16
    static let pad: CGFloat = 8
    static let smallPad: CGFloat = 5
    static let captionLead: CGFloat = 22
    static let smallCaptionLead: CGFloat = 16
    /// `.tile .bot{gap:1px}`, the scrim reaching full at 45% of the caption block
    static let captionGap: CGFloat = 1
    static let scrimStop: CGFloat = 0.45
    /// `.pill{line-height:16px;padding:0 6px}`, small 14 and 4
    static let pill: CGFloat = 16
    static let smallPill: CGFloat = 14
    static let pillPad: CGFloat = 6
    static let smallPillPad: CGFloat = 4
    /// `.tile .ck{20px; ring 1.5px}`, `.ck .i{12px}`
    static let check: CGFloat = 20
    static let checkGlyph: CGFloat = 12
    static let checkRing: CGFloat = 1.5
    /// `.tile.sel{box-shadow:0 0 0 2px var(--card),0 0 0 4px var(--brandLine)}`
    static let ringGap: CGFloat = 2
    static let ring: CGFloat = 2
    /// `.orient .i{13px}`, `.offb .i{10px}`, `.offb{line-height:15px;padding:0 5px;gap:3px}`
    static let orientGlyph: CGFloat = 13
    static let badgeGlyph: CGFloat = 10
    static let badgeHeight: CGFloat = 15
    static let badgePad: CGFloat = 5
    static let badgeGap: CGFloat = 3
    /// Space under the last row, so its ring is not cut by the card.
    static let bottom: CGFloat = 16

    /// Columns for a tile size: the count whose width lands nearest the slider's value, then the tiles
    /// stretch to fill the row exactly. Screen 2's 180 pt gives five across the 936 pt card, screen 3's
    /// 110 pt gives eight, as drawn.
    static func columns(width: CGFloat, target: CGFloat, gap: CGFloat) -> (count: Int, tile: CGFloat) {
        guard width > 0 else { return (1, target) }
        let n = max(1, Int(((width + gap) / (target + gap)).rounded()))
        return (n, (width - gap * CGFloat(n - 1)) / CGFloat(n))
    }
}

// MARK: - Tile chrome

/// `.tile`: the art, the top row (lead items left, trail items right, then the check when selected),
/// and the caption block. Shared by the library grid and the phone contact sheet.
struct ArtTile<Art: View, Lead: View, Trail: View>: View {
    let small: Bool
    let selected: Bool
    /// `.tile.land`: the poster is wider than tall, so the bars around it are dark already.
    let landscape: Bool
    let title: String
    var detail: String?
    var detailInk: Color = Theme.Surface.artMeta
    @ViewBuilder var art: Art
    @ViewBuilder var lead: Lead
    @ViewBuilder var trail: Trail

    var body: some View {
        let radius = small ? GridMetrics.smallRadius : GridMetrics.radius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let pad = small ? GridMetrics.smallPad : GridMetrics.pad
        // The 3:4 shape comes from the base alone; the art and the captions are overlays on it, so a
        // crowded top row (duration, Offline and the check in a 108 pt tile) can never widen the tile.
        Theme.Surface.art
            .aspectRatio(GridMetrics.aspect, contentMode: .fit)
            .overlay { art }
            .overlay { chrome(pad: pad) }
            .clipShape(shape)
            // `box-shadow:0 0 0 1px --edge`, or the selection's card gap and `--brandLine` ring.
            .background {
                if selected {
                    let gap = GridMetrics.ringGap, ring = GridMetrics.ring
                    RoundedRectangle(cornerRadius: radius + gap + ring, style: .continuous)
                        .fill(Theme.Accent.brandLine)
                        .padding(-(gap + ring))
                    RoundedRectangle(cornerRadius: radius + gap, style: .continuous)
                        .fill(Theme.Surface.card)
                        .padding(-gap)
                } else {
                    RoundedRectangle(cornerRadius: radius + Theme.Layout.stroke, style: .continuous)
                        .fill(Theme.Surface.edge)
                        .padding(-Theme.Layout.stroke)
                }
            }
    }

    /// `.top` and `.bot`.
    private func chrome(pad: CGFloat) -> some View {
        VStack(spacing: 0) {
            // No spacing of its own: an empty trailing group would still cost two gaps, and in a 108 pt
            // tile "8.1 s" with "Offline" needs 94 of the 98 points inside the padding.
            HStack(alignment: .top, spacing: 0) {
                HStack(spacing: GridMetrics.smallPad) { lead }
                Spacer(minLength: 0)
                // The check and the trailing pills keep their room; the lead gives way (the Offline
                // badge drops its word in a small selected tile).
                HStack(spacing: GridMetrics.smallPad) {
                    trail
                    if selected { TileCheck() }
                }
                .fixedSize()
                .layoutPriority(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(pad)
            .background(landscape ? nil : LinearGradient(colors: [Theme.Surface.artScrim, .clear],
                                                         startPoint: .top, endPoint: .bottom))
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: GridMetrics.captionGap) {
                Text(title)
                    .font(Theme.Typography.mono(small ? Theme.Typography.micro : Theme.Typography.caption))
                    .foregroundStyle(Theme.Surface.artInk)
                if let detail {
                    Text(detail)
                        .font(Theme.Typography.system(Theme.Typography.micro))
                        .foregroundStyle(detailInk)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            // AppKit sets 10–11 pt wider than the mockup's Chrome: "24.00 fps · 4080×3060 · TC 08:55:38"
            // is 183 pt here, so a 180 pt tile cuts the time (design/PORT-NOTES.md). Tightening wins
            // back what it can; the tile's tooltip has the whole caption.
            .allowsTightening(true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, pad)
            .padding(.bottom, pad)
            .padding(.top, small ? GridMetrics.smallCaptionLead : GridMetrics.captionLead)
            .background(landscape ? nil : LinearGradient(
                stops: [.init(color: .clear, location: 0),
                        .init(color: Theme.Surface.artScrim, location: GridMetrics.scrimStop)],
                startPoint: .top, endPoint: .bottom))
        }
    }
}

/// `.pill`: on the art, `--artScrim` with an `--artLine` ring and `--artInk` text.
struct ArtPill: View {
    let text: String
    var small = false

    var body: some View {
        Text(text)
            .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(Theme.Surface.artInk)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, small ? GridMetrics.smallPillPad : GridMetrics.pillPad)
            .frame(height: small ? GridMetrics.smallPill : GridMetrics.pill)
            .background(Capsule().fill(Theme.Surface.artScrim))
            .overlay(Capsule().strokeBorder(Theme.Surface.artLine, lineWidth: Theme.Layout.stroke))
    }
}

/// `.offb`: an amber badge on the art for a clip whose disk is not connected. `--badgeInk` rather than
/// the mockup's `--warning`: this sits on the art in both appearances, and light `--warning` is a dark
/// amber meant for the card (design/PORT-NOTES.md).
struct OfflineBadge: View {
    /// nil draws the glyph alone, where the word does not fit.
    let text: String?

    var body: some View {
        HStack(spacing: GridMetrics.badgeGap) {
            Image(systemName: "externaldrive.badge.xmark")
                .font(BrowserMetrics.symbol(GridMetrics.badgeGlyph, weight: .semibold))
            if let text { Text(text) }
        }
        .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
        .foregroundStyle(Theme.Status.badgeInk)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, GridMetrics.badgePad)
        .frame(height: GridMetrics.badgeHeight)
        .background(Capsule().fill(Theme.Status.badgeWash))
        .overlay(Capsule().strokeBorder(Theme.Status.badgeEdge, lineWidth: Theme.Layout.stroke))
    }
}

/// A clip the decoder reads short: the disk is fine, the picture is not, so it gets a warning triangle rather
/// than the offline drive glyph. `nil` draws the glyph alone, where the row of pills leaves no room.
struct DecodeBadge: View {
    let text: String?

    var body: some View {
        HStack(spacing: GridMetrics.badgeGap) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(BrowserMetrics.symbol(GridMetrics.badgeGlyph, weight: .semibold))
            if let text { Text(text) }
        }
        .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
        .foregroundStyle(Theme.Status.badgeInk)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, GridMetrics.badgePad)
        .frame(height: GridMetrics.badgeHeight)
        .background(Capsule().fill(Theme.Status.badgeWash))
        .overlay(Capsule().strokeBorder(Theme.Status.badgeEdge, lineWidth: Theme.Layout.stroke))
    }
}

/// The mount badge on a tile: a clip whose file is currently served as a DNG sequence. Brand ink
/// rather than amber — a mount is a state you asked for, not a fault.
struct MountBadge: View {
    /// nil draws the glyph alone, where the word does not fit.
    let text: String?

    var body: some View {
        HStack(spacing: GridMetrics.badgeGap) {
            Image(systemName: "externaldrive.fill")
                .font(BrowserMetrics.symbol(GridMetrics.badgeGlyph, weight: .semibold))
            if let text { Text(text) }
        }
        .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
        .foregroundStyle(Theme.Accent.text)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, GridMetrics.badgePad)
        .frame(height: GridMetrics.badgeHeight)
        .background(Capsule().fill(Theme.Surface.artScrim))
        .overlay(Capsule().strokeBorder(Theme.Accent.brandLine, lineWidth: Theme.Layout.stroke))
    }
}

/// `.tile .ck`: `--fill` disc, `--onFill` check, an `--artInk` ring.
private struct TileCheck: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(BrowserMetrics.symbol(GridMetrics.checkGlyph, weight: .bold))
            .foregroundStyle(Theme.Accent.onFill)
            .frame(width: GridMetrics.check, height: GridMetrics.check)
            .background(Circle().fill(Theme.Accent.fill))
            .overlay(Circle().strokeBorder(Theme.Surface.artInk, lineWidth: GridMetrics.checkRing))
    }
}

/// `.tile .orient`: a landscape clip, letterboxed.
struct OrientationGlyph: View {
    var body: some View {
        Image(systemName: "rectangle")
            .font(BrowserMetrics.symbol(GridMetrics.orientGlyph))
            .foregroundStyle(Theme.Surface.artMeta)
            .frame(height: GridMetrics.pill)
            .help("Landscape, letterboxed")
    }
}

// MARK: - Library grid

/// `.tiles`: the clips as 3:4 tiles at the toolbar's tile size, the poster letterboxed in each.
struct ClipGrid: View {
    @ObservedObject var model: LibraryModel
    let pager: TablePager

    private struct OffsetKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }

    var body: some View {
        let small = model.tileWidth < GridMetrics.smallBelow
        let gap = small ? GridMetrics.smallGap : GridMetrics.gap
        GeometryReader { outer in
            let fit = GridMetrics.columns(width: outer.size.width - 2 * GridMetrics.side,
                                          target: model.tileWidth, gap: gap)
            let pitch = fit.tile / GridMetrics.aspect + gap
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: fit.count),
                              spacing: gap) {
                        ForEach(model.clips, id: \.id) { clip in
                            ClipTile(clip: clip, model: model, small: small)
                        }
                    }
                    .modifier(ClipDragContainer(model: model))
                    .padding(.horizontal, GridMetrics.side)
                    .padding(.top, GridMetrics.top)
                    .padding(.bottom, GridMetrics.bottom)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: OffsetKey.self, value: -g.frame(in: .named("clipGrid")).minY)
                    })
                }
                .coordinateSpace(name: "clipGrid")
                // As the table: no scroller inside the card's edge; the pager says where you are.
                .scrollIndicators(.never)
                .onPreferenceChange(OffsetKey.self) { offset in
                    pager.update(offset: offset, viewport: outer.size.height, count: model.clips.count)
                }
                .onAppear {
                    pager.layout(pitch: pitch, perRow: fit.count, lead: GridMetrics.top, slack: gap)
                    pager.update(viewport: outer.size.height, count: model.clips.count)
                }
                .onChange(of: pitch) { pager.layout(pitch: pitch, perRow: fit.count, lead: GridMetrics.top, slack: gap) }
                .onChange(of: fit.count) { pager.layout(pitch: pitch, perRow: fit.count, lead: GridMetrics.top, slack: gap) }
                .onChange(of: outer.size.height) { pager.update(viewport: outer.size.height) }
                .onChange(of: model.clips.count) { pager.update(count: model.clips.count) }
                .onReceive(pager.$target) { target in
                    guard let target, model.clips.indices.contains(target) else { return }
                    proxy.scrollTo(model.clips[target].id, anchor: .top)
                    pager.target = nil
                }
                // As in the table: a culling keystroke should not walk the cursor off the bottom of the grid.
                .onChange(of: model.scrollRequest) { _, id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
                    model.scrollRequest = nil
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in model.dropImport(urls) }
    }
}

/// One clip as a tile: duration (and the landscape glyph, or Offline) at top left; lens and the check
/// at top right; the file name and "fps · resolution · TC" under it. Small tiles name the clip by its
/// date and time alone (`261121_152221`) and drop the lens and the second line.
struct ClipTile: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let small: Bool
    @State private var landscape = false

    var body: some View {
        let selected = model.selectedIds.contains(clip.id)
        let offline = model.isOffline(clip)
        let name = (clip.path as NSString).lastPathComponent
        ArtTile(small: small, selected: selected, landscape: landscape,
                title: small ? Self.shortName(name) : name,
                detail: offline ? (small ? clip.volume : "\(clip.volume) · not connected")
                                : (small ? nil : detail),
                detailInk: offline ? Theme.Status.badgeInk : Theme.Surface.artMeta) {
            Poster(id: clip.id, version: model.posterVersion, fit: true, matte: .clear,
                   onLoad: { size in
                       landscape = size.width > size.height
                   })
        } lead: {
            if let d = clip.durationS { ArtPill(text: String(format: "%.1f s", d), small: small) }
            if model.proxiedIDs.contains(clip.id) { MountBadge(text: "PROXY") }
            if let badge = clip.colourBadge {
                MountBadge(text: badge)
                    .help("DirectLog, recorded as \(clip.colorSpace ?? "?") / \(clip.transfer ?? "?")")
            }
            if clip.kind == .mlv {
                MountBadge(text: "MLV")
                    .help("Magic Lantern MLV — mount it as a DNG sequence to grade in Resolve")
            }
            if model.isMounted(clip) {
                ViewThatFits(in: .horizontal) {
                    MountBadge(text: "DNG")
                    MountBadge(text: nil)
                }
                .help("Mounted as a DNG sequence — unmount it from the Mounted list in the sidebar")
            }
            if let note = model.decodeNotes[clip.id] {
                ViewThatFits(in: .horizontal) {
                    DecodeBadge(text: "Partial")
                    DecodeBadge(text: nil)
                }
                .help(note.summary + " — " + note.detail)
            }
            if offline {
                ViewThatFits(in: .horizontal) {
                    OfflineBadge(text: "Offline")
                    OfflineBadge(text: nil)
                }
                .help("\(clip.volume) is not connected: can’t play or move")
            } else if landscape {
                OrientationGlyph()
            }
        } trail: {
            if !small, clip.lensMM != nil { ArtPill(text: model.lens(clip)) }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(TapGesture(count: 2).onEnded { model.preview(clip) })
        .onTapGesture { model.click(clip,
                                    command: NSEvent.modifierFlags.contains(.command),
                                    shift: NSEvent.modifierFlags.contains(.shift)) }
        .modifier(ClipDragSource(clip: clip))
        .contextMenu { ClipContextMenu(clip: clip, model: model) }
        .help("\(name)\n\(detail)")
    }

    /// `.tn2`: "30.00 fps · 3264×2448 · TC 18:51:35", the TC being the shooting time of day.
    private var detail: String {
        var parts: [String] = []
        if let fps = clip.fps { parts.append(String(format: "%.2f fps", fps)) }
        parts.append(model.res(clip))
        if let tc = InspectorFormat.timeOfDay(clip) { parts.append("TC \(tc)") }
        return parts.joined(separator: " · ")
    }

    /// `261121_152221_VIDEO_117mm.mcraw` → `261121_152221`; any other name loses only its extension.
    static func shortName(_ name: String) -> String {
        let stem = (name as NSString).deletingPathExtension
        let parts = stem.split(separator: "_", omittingEmptySubsequences: false)
        if parts.count >= 2, parts[0].count == 6, parts[1].count == 6,
           parts[0].allSatisfy(\.isNumber), parts[1].allSatisfy(\.isNumber) {
            return "\(parts[0])_\(parts[1])"
        }
        return stem
    }
}
