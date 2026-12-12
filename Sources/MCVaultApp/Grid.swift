import AppKit
import ImageIO
import MCRAWCore
import SwiftUI

// MARK: - The contact sheet
//
// Aperture's hero (`design/overhaul/aperture/01-grid.html`, `04-bulk.html`): justified rows at each clip's
// true display aspect, 3 pt gutters, no letterboxing — a desqueezed MLV is a wide frame, a DirectLog
// portrait a tall one, a MotionCam clip 4:3, so the format reads from the shape before any label. Each frame
// carries only a mono index and format top-left ("03 MLV") and its duration top-right; the full caption
// slides up on hover and stays up on the anchor.
//
// Selection splits into *in the selection* and *the anchor*: every selected frame gets the 2 pt inset
// orange frame, only the anchor (the clip the inspector describes and the arrow keys move from) gets the
// white crop marks and the caption. With one clip framed the rest dim to 80%; with several, to 42%.
//
// The size slider in the status capsule sets the target row height. The layout maths live in
// `MCRAWCore.JustifiedRows`, so the arrow keys (`CullingKeys.swift`) and the pager read the rows the grid
// draws.

/// The contact sheet's literals, and the 3:4 tile the phone's sheet still uses.
enum GridMetrics {
    /// `.row{gap:3px;margin-bottom:3px}`
    static let gutter: CGFloat = 3
    /// `.sheet{padding:… 8px …}`
    static let sheetSide: CGFloat = 8
    /// The size slider's range, as a target row height. 270 is the design's culling view.
    static let rowHeightRange: ClosedRange<CGFloat> = 110 ... 420
    /// `.frame .idx{left:10px;top:9px}`. The marks sit at 5 rather than the design's 10, so their arms
    /// frame the index numeral instead of striking through it.
    static let labelInset: CGFloat = 10
    static let marksInset: CGFloat = 5
    /// Below this width a frame keeps only its index numeral; the caption still slides up on hover.
    static let narrow: CGFloat = 120

    // The phone's contact sheet: uniform 3:4 tiles (PhoneBrowser.swift).
    static let aspect: CGFloat = 3.0 / 4.0
    static let top: CGFloat = 16
    static let side: CGFloat = 24
    static let gap: CGFloat = 12
    static let smallGap: CGFloat = 10
    static let smallBelow: CGFloat = 150
    static let radius: CGFloat = 2
    static let smallRadius: CGFloat = 2
    static let pad: CGFloat = 8
    static let smallPad: CGFloat = 5
    static let captionLead: CGFloat = 22
    static let smallCaptionLead: CGFloat = 16
    static let captionGap: CGFloat = 1
    static let scrimStop: CGFloat = 0.45
    static let pill: CGFloat = 16
    static let smallPill: CGFloat = 14
    static let pillPad: CGFloat = 6
    static let smallPillPad: CGFloat = 4
    static let check: CGFloat = 18
    static let checkGlyph: CGFloat = 11
    static let checkRing: CGFloat = 1.5
    static let ringGap: CGFloat = 0
    static let ring: CGFloat = 2
    static let orientGlyph: CGFloat = 13
    static let badgeGlyph: CGFloat = 10
    static let badgeHeight: CGFloat = 18
    static let badgePad: CGFloat = 6
    static let badgeGap: CGFloat = 5
    static let bottom: CGFloat = 16

    /// Columns for the phone sheet's tile size: the count whose width lands nearest the slider's value,
    /// then the tiles stretch to fill the row exactly.
    static func columns(width: CGFloat, target: CGFloat, gap: CGFloat) -> (count: Int, tile: CGFloat) {
        guard width > 0 else { return (1, target) }
        let n = max(1, Int(((width + gap) / (target + gap)).rounded()))
        return (n, (width - gap * CGFloat(n - 1)) / CGFloat(n))
    }
}

// MARK: - True aspect

/// Each clip's display aspect, read from its poster's pixel size. Posters are already desqueezed and
/// rotated, so the poster *is* the true display aspect. Only the image header is read (no decode), off the
/// main thread, once per poster version; until a poster is known the catalogue's dimensions stand in
/// (unsqueezed by the MLV sampling when the header reported it).
@MainActor
final class PosterAspects: ObservableObject {
    static let shared = PosterAspects()

    /// Bumped whenever new aspects land, so the sheet re-lays its rows.
    @Published private(set) var revision = 0
    private var cache: [Int64: CGFloat] = [:]
    private var requested = Set<Int64>()
    private var version = Int.min

    private init() {
        NotificationCenter.default.addObserver(forName: .mcvaultPosterReady, object: nil, queue: .main) { note in
            guard let id = note.object as? Int64 else { return }
            Task { @MainActor in PosterAspects.shared.reload([id]) }
        }
    }

    func aspect(for clip: Clip) -> CGFloat {
        cache[clip.id] ?? Self.fallback(clip)
    }

    /// What the catalogue says before the poster is read.
    nonisolated static func fallback(_ clip: Clip) -> CGFloat {
        CGFloat(JustifiedRows.displayAspect(width: clip.width, height: clip.height, orientation: nil,
                                            sampleX: clip.sampleX, sampleY: clip.sampleY) ?? 0.75)
    }

    /// Read the posters of `clips` that are not known yet. A new poster version (a rotation) reads them all
    /// again; the old aspects stand until the new ones land, so the sheet does not jump twice.
    func prime(_ clips: [Clip], version: Int) {
        if version != self.version {
            self.version = version
            requested.removeAll()
        }
        let missing = clips.lazy.map(\.id).filter { !self.requested.contains($0) }
        guard !missing.isEmpty else { return }
        reload(Array(missing))
    }

    private func reload(_ ids: [Int64]) {
        requested.formUnion(ids)
        Task.detached(priority: .userInitiated) {
            var read: [Int64: CGFloat] = [:]
            for id in ids {
                if let a = Self.readAspect(VaultPaths.posterURL(id)) { read[id] = a }
            }
            let found = read
            await MainActor.run {
                var changed = false
                for (id, a) in found where abs((PosterAspects.shared.cache[id] ?? 0) - a) > 0.001 {
                    PosterAspects.shared.cache[id] = a
                    changed = true
                }
                if changed { PosterAspects.shared.revision += 1 }
            }
        }
    }

    /// Width ÷ height from the image header alone, honouring an EXIF quarter-turn.
    nonisolated static func readAspect(_ url: URL) -> CGFloat? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGFloat(h) / CGFloat(w) : CGFloat(w) / CGFloat(h)
    }
}

/// The rows the sheet last drew, for the arrow keys. A plain holder rather than published state: it is
/// read on a keystroke, never drawn from.
@MainActor
final class GridGeometry {
    static let shared = GridGeometry()
    var ids: [Int64] = []
    var rows: [JustifiedRows.Row] = []
    var aspects: [Double] = []
    var gap: Double = Double(GridMetrics.gutter)
}

// MARK: - Library grid

/// `.sheet` of `.row`s: the clips in justified rows at true aspect, at the slider's target row height.
struct ClipGrid: View {
    @ObservedObject var model: LibraryModel
    let pager: TablePager
    @ObservedObject private var aspects = PosterAspects.shared
    @Environment(\.chromeInsets) private var insets

    private struct OffsetKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }

    /// A row, identified by its first clip so a scroll can find it in the lazy stack.
    private struct SheetRow: Identifiable {
        let id: Int64
        let row: JustifiedRows.Row
    }

    var body: some View {
        GeometryReader { outer in
            let clips = model.clips
            let width = max(1, outer.size.width - 2 * GridMetrics.sheetSide)
            let ratios = clips.map { Double(aspects.aspect(for: $0)) }
            let laid = JustifiedRows.layout(aspects: ratios, width: Double(width),
                                            target: Double(model.tileWidth), gap: Double(GridMetrics.gutter))
            let rows = laid.map { SheetRow(id: clips[$0.items.lowerBound].id, row: $0) }
            let band = outer.size.height - insets.top - insets.bottom
            let selection = model.selectedIds
            let dim: FrameDim = selection.isEmpty ? .none : (selection.count > 1 ? .multi : .single)
            let _ = record(clips: clips, rows: laid, ratios: ratios)
            ZStack {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: GridMetrics.gutter) {
                            ForEach(rows) { sheetRow in
                                HStack(spacing: GridMetrics.gutter) {
                                    ForEach(sheetRow.row.items, id: \.self) { i in
                                        let clip = clips[i]
                                        ClipFrame(clip: clip, index: i, model: model,
                                                  size: CGSize(width: CGFloat(ratios[i] * sheetRow.row.height),
                                                               height: CGFloat(sheetRow.row.height)),
                                                  selected: selection.contains(clip.id),
                                                  anchor: model.selection == clip.id,
                                                  dim: dim)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: CGFloat(sheetRow.row.height))
                            }
                        }
                        .modifier(ClipDragContainer(model: model))
                        .padding(.horizontal, GridMetrics.sheetSide)
                        .background(GeometryReader { g in
                            Color.clear.preference(key: OffsetKey.self, value: g.frame(in: .named("clipGrid")).minY)
                        })
                    }
                    // The OSD and status capsule float over the sheet: the rows start below one and stop
                    // above the other at rest, and scroll beneath both.
                    .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: insets.top) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: insets.bottom) }
                    .scrollIndicators(.never)
                    .onPreferenceChange(OffsetKey.self) { minY in
                        pager.update(offset: insets.top - minY, viewport: band, count: clips.count)
                    }
                    .onAppear {
                        aspects.prime(clips, version: model.posterVersion)
                        pager.layout(rows: pagerRows(laid))
                        pager.update(viewport: band, count: clips.count)
                    }
                    .onChange(of: model.posterVersion) { aspects.prime(model.clips, version: model.posterVersion) }
                    .onChange(of: clips.map(\.id)) {
                        aspects.prime(model.clips, version: model.posterVersion)
                        pager.update(count: model.clips.count)
                    }
                    .onChange(of: pagerRows(laid)) { _, new in pager.layout(rows: new) }
                    .onChange(of: band) { pager.update(viewport: band) }
                    .onReceive(pager.$target) { target in
                        guard let target, clips.indices.contains(target),
                              let r = JustifiedRows.row(of: target, in: laid) else { return }
                        proxy.scrollTo(clips[laid[r].items.lowerBound].id, anchor: .top)
                        pager.target = nil
                    }
                    // A culling keystroke or an arrow moves the cursor; keep the row it lands on in view.
                    .onChange(of: model.scrollRequest) { _, id in
                        guard let id, let i = model.clips.firstIndex(where: { $0.id == id }),
                              let r = JustifiedRows.row(of: i, in: laid) else { return }
                        withAnimation(.easeInOut(duration: 0.15)) {
                            proxy.scrollTo(model.clips[laid[r].items.lowerBound].id, anchor: .center)
                        }
                        model.scrollRequest = nil
                    }
                }
            }
            .coordinateSpace(name: "clipGrid")
        }
        .background(Theme.Surface.matte)
        .dropDestination(for: URL.self) { urls, _ in model.dropImport(urls) }
    }

    private func pagerRows(_ rows: [JustifiedRows.Row]) -> [TablePager.Row] {
        rows.map { .init(start: $0.items.lowerBound, top: CGFloat($0.y), height: CGFloat($0.height)) }
    }

    /// Leaves the rows where the arrow keys can find them.
    private func record(clips: [Clip], rows: [JustifiedRows.Row], ratios: [Double]) {
        let g = GridGeometry.shared
        g.ids = clips.map(\.id)
        g.rows = rows
        g.aspects = ratios
    }
}

/// How hard the frames outside the selection drop back.
enum FrameDim { case none, single, multi }

/// `.frame`: one clip at its true aspect. The index and format top-left, the duration and any state tags
/// top-right, the caption under the pointer or on the anchor; the orange inset frame when selected and the
/// crop marks on the anchor.
struct ClipFrame: View {
    let clip: Clip
    let index: Int
    @ObservedObject var model: LibraryModel
    let size: CGSize
    let selected: Bool
    let anchor: Bool
    let dim: FrameDim
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let offline = model.isOffline(clip)
        let narrow = size.width < GridMetrics.narrow
        let showCaption = hover || anchor
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        ZStack {
            // The poster sits in an overlay on a base of the frame's own size, so a poster whose aspect is
            // not yet known (it fills, and so overflows) can never resize the frame or push its labels out.
            Theme.Surface.art
                .overlay {
                    Poster(id: clip.id, version: model.posterVersion, matte: Theme.Surface.art)
                        .scaleEffect(hover && !reduceMotion ? 1.015 : 1)
                        .animation(.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.5), value: hover)
                }
                .clipped()
            // Outside the selection the frame drops back: 80% with one framed, 42% and desaturated with many.
            if !selected && !hover && dim != .none {
                Color.black.opacity(dim == .single ? 0.2 : 0.58)
            }
            if offline { Color.black.opacity(0.35) }
            // `.cap`: a dark gradient from the foot with the name and the readout.
            caption(offline: offline)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .opacity(showCaption ? 1 : 0)
                .offset(y: showCaption ? 0 : 24)
            topRow(narrow: narrow, offline: offline)
                .frame(maxHeight: .infinity, alignment: .top)
            if anchor {
                CropMarks(length: 16, weight: 1.5)
                    .fill(Color.white)
                    .padding(GridMetrics.marksInset)
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .allowsHitTesting(false)
            }
        }
        .saturation(!selected && !hover && dim == .multi ? 0.6 : 1)
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay {
            if selected { shape.strokeBorder(Theme.Signal.fill, lineWidth: 2) }
        }
        .animation(.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.16), value: showCaption)
        .animation(.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.16), value: anchor)
        .contentShape(shape)
        .onHover { hover = $0 }
        .highPriorityGesture(TapGesture(count: 2).onEnded { model.preview(clip) })
        .onTapGesture { model.click(clip,
                                    command: NSEvent.modifierFlags.contains(.command),
                                    shift: NSEvent.modifierFlags.contains(.shift)) }
        .modifier(ClipDragSource(clip: clip))
        .contextMenu { ClipContextMenu(clip: clip, model: model) }
        .help("\((clip.path as NSString).lastPathComponent)\n\(readout)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((clip.path as NSString).lastPathComponent)
        .accessibilityValue(readout)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// `.idx` and `.dur`, then the state tags under the duration.
    private func topRow(narrow: Bool, offline: Bool) -> some View {
        let state = ReviewState.text(clip)
        let orangeNumeral = selected && dim == .single
        return HStack(alignment: .top, spacing: 0) {
            HStack(spacing: 8) {
                Text(String(format: "%02d", index + 1))
                    .fontWeight(.medium)
                    .foregroundStyle(orangeNumeral ? Theme.Signal.text : Color.white)
                if !narrow {
                    Text(ClipFormat.tile(clip))
                        .foregroundStyle(Color.white.opacity(0.78))
                    if !state.isEmpty {
                        Text(state).foregroundStyle(Color.white)
                    }
                }
            }
            .font(Theme.Typography.mono(10))
            .tracking(Theme.Typography.tracking(Theme.Typography.indexTracking, size: 10))
            .lineLimit(1)
            .shadow(color: .black.opacity(0.7), radius: 1, y: 1)
            .layoutPriority(1)
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 4) {
                if !narrow, let d = clip.durationS {
                    Text(String(format: "%.1f s", d))
                        .font(Theme.Typography.mono(10.5))
                        .foregroundStyle(Color.white)
                        .shadow(color: .black.opacity(0.7), radius: 1, y: 1)
                }
                tags(offline: offline, narrow: narrow)
            }
            .fixedSize()
        }
        .padding(.top, 9)
        .padding(.horizontal, GridMetrics.labelInset)
    }

    /// `.frame .tag`: what state the clip is in, on black. Green LED for a mount, amber for trouble.
    @ViewBuilder private func tags(offline: Bool, narrow: Bool) -> some View {
        // The origin, quiet and first: what made the file comes before what state it is in.
        if clip.isStock, !narrow { FrameTag(text: "STOCK", led: nil).help("Stock camera · not a MotionCam recording") }
        if offline { FrameTag(text: narrow ? nil : "OFFLINE", led: .warn) }
        if model.isMounted(clip) { FrameTag(text: narrow ? nil : "DNG MOUNTED", led: .ok) }
        if let note = model.decodeNotes[clip.id] {
            FrameTag(text: narrow ? nil : "PARTIAL", led: .warn).help(note.summary + " — " + note.detail)
        }
        if model.proxiedIDs.contains(clip.id), !narrow { FrameTag(text: "PROXY", led: nil) }
        if model.isGraded(clip), !narrow { FrameTag(text: "GRADED", led: nil).help("Has a Develop grade") }
    }

    /// `.cap`: the full name and `24.02 FPS · 3648×2736 · 147 FR · 69 MM`.
    private func caption(offline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text((clip.path as NSString).lastPathComponent)
                .font(Theme.Typography.mono(12))
                .foregroundStyle(Color.white)
            Text(offline ? "\(clip.volume.uppercased()) · NOT CONNECTED" : readout.uppercased())
                .font(Theme.Typography.mono(10.5))
                .tracking(Theme.Typography.tracking(0.02, size: 10.5))
                .foregroundStyle(offline ? Theme.Status.badgeInk : Color.white.opacity(0.7))
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.top, 28)
        .padding(.bottom, 10)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
    }

    /// fps · resolution · frames · what makes this format this format (the lens, the colour, the squeeze, or
    /// the camera app). A still is one picture: its size and type, never a frame count or a rate.
    private var readout: String {
        var parts: [String] = []
        if clip.kind == .still {
            parts.append(model.res(clip))
            if let type = clip.codec { parts.append(type) }
        } else {
            if let fps = clip.fps { parts.append(String(format: "%.2f fps", fps)) }
            parts.append(model.res(clip))
            if clip.numFrames > 0 { parts.append("\(clip.numFrames) fr") }
        }
        if clip.kind == .mlv, let s = InspectorFormat.sampling(clip) {
            parts.append(s.replacingOccurrences(of: " sampling", with: ""))
        } else if let badge = clip.colourBadge {
            parts.append(badge)
        } else if let owner = clip.stockOwnerLabel {
            parts.append(owner)
        } else if clip.lensMM != nil {
            parts.append(model.lens(clip))
        }
        return parts.joined(separator: " · ")
    }
}

/// `.tag`: a state on the picture.
struct FrameTag: View {
    let text: String?
    let led: LED.State?

    var body: some View {
        HStack(spacing: 5) {
            if let led { LED(state: led, size: 5) }
            if let text { Text(text) }
        }
        .font(Theme.Typography.mono(9.5))
        .tracking(Theme.Typography.tracking(0.08, size: 9.5))
        .foregroundStyle(Color.white)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.black.opacity(0.55)))
    }
}

/// The name shortening the phone's small tiles use.
enum ClipTile {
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

// MARK: - Tile chrome (the phone's contact sheet)

/// The phone sheet's tile: uniform 3:4 on black, the poster letterboxed, the top row and the caption on
/// the art. Aperture's frame vocabulary: a 2 pt radius, and the orange inset frame when selected.
struct ArtTile<Art: View, Lead: View, Trail: View>: View {
    let small: Bool
    let selected: Bool
    /// The poster is wider than tall, so the bars around it are dark already.
    let landscape: Bool
    let title: String
    var detail: String?
    var detailInk: Color = Theme.Surface.artMeta
    @ViewBuilder var art: Art
    @ViewBuilder var lead: Lead
    @ViewBuilder var trail: Trail

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GridMetrics.radius, style: .continuous)
        let pad = small ? GridMetrics.smallPad : GridMetrics.pad
        Theme.Surface.art
            .aspectRatio(GridMetrics.aspect, contentMode: .fit)
            .overlay { art }
            .overlay { chrome(pad: pad) }
            .clipShape(shape)
            .overlay {
                if selected { shape.strokeBorder(Theme.Signal.fill, lineWidth: GridMetrics.ring) }
            }
    }

    private func chrome(pad: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                HStack(spacing: GridMetrics.smallPad) { lead }
                Spacer(minLength: 0)
                HStack(spacing: GridMetrics.smallPad) {
                    trail
                    if selected { TileCheck() }
                }
                .fixedSize()
                .layoutPriority(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(pad)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: GridMetrics.captionGap) {
                Text(title)
                    .font(Theme.Typography.mono(small ? Theme.Typography.micro : 12))
                    .foregroundStyle(Theme.Surface.artInk)
                if let detail {
                    Text(detail.uppercased())
                        .font(Theme.Typography.mono(small ? 9 : 10))
                        .foregroundStyle(detailInk)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .allowsTightening(true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, pad)
            .padding(.bottom, pad)
            .padding(.top, small ? GridMetrics.smallCaptionLead : GridMetrics.captionLead)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
        }
    }
}

/// A mono readout on the art.
struct ArtPill: View {
    let text: String
    var small = false

    var body: some View {
        Text(text)
            .font(Theme.Typography.mono(small ? 9.5 : 10.5))
            .foregroundStyle(Theme.Surface.artInk)
            .lineLimit(1)
            .fixedSize()
            .shadow(color: .black.opacity(0.7), radius: 1, y: 1)
            .frame(height: small ? GridMetrics.smallPill : GridMetrics.pill)
    }
}

/// A clip whose disk is not connected: an amber LED tag.
struct OfflineBadge: View {
    /// nil draws the LED alone, where the word does not fit.
    let text: String?

    var body: some View {
        FrameTag(text: text?.uppercased(), led: .warn)
    }
}

/// A clip the decoder reads short: the disk is fine, the picture is not.
struct DecodeBadge: View {
    let text: String?

    var body: some View {
        FrameTag(text: text?.uppercased(), led: .warn)
    }
}

/// A state you asked for (a mount, a proxy, a colour), not a fault: a plain tag.
struct MountBadge: View {
    /// nil draws the LED alone, where the word does not fit.
    let text: String?

    var body: some View {
        FrameTag(text: text?.uppercased(), led: text == nil ? .ok : nil)
    }
}

/// The phone sheet's selection check: a white disc with a dark tick (white is the graphite accent).
private struct TileCheck: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Color.black)
            .frame(width: GridMetrics.check, height: GridMetrics.check)
            .background(Circle().fill(Color.white))
    }
}

/// A landscape clip, letterboxed in the phone's 3:4 tile.
struct OrientationGlyph: View {
    var body: some View {
        Image(systemName: "rectangle")
            .font(BrowserMetrics.symbol(GridMetrics.orientGlyph))
            .foregroundStyle(Theme.Surface.artMeta)
            .frame(height: GridMetrics.pill)
            .help("Landscape, letterboxed")
    }
}
