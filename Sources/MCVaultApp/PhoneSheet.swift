import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The phone in the browser
//
// A phone is browsed the way the library is: the same strip of filters floating over the same justified sheet
// or ledger, the same frames, selection marks, size slider and pager. What differs is what a phone can say
// before its files are here: no review state, no calendar, and few pictures. In their place, which cameras are
// listed, what is already on disk, and what the batch is doing to each file.
//
// The shared pieces are the library's own (`SheetFrame`, `LedgerHeader`, `LedgerDayHead`, `OSDButton`), so the
// two cannot drift apart. The column on the right is PhoneOffload.swift.

struct PhoneBrowserView: View {
    @ObservedObject var model: LibraryModel
    let pager: TablePager
    var solid = false
    @State private var editingSource = false
    @State private var sourceDraft = ""

    var body: some View {
        ZStack(alignment: .top) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            PhoneStrip(model: model, solid: solid) { sourceDraft = model.phoneCurrentRoot; editingSource = true }
                .padding(.horizontal, BrowserMetrics.osdInset)
                .padding(.top, BrowserMetrics.osdTop)
            if model.phoneWarning != nil {
                PhoneBanner(model: model)
                    .padding(.horizontal, BrowserMetrics.osdInset)
                    .padding(.top, BrowserMetrics.sheetTop)
            }
        }
        .sheet(item: Binding(
            get: { model.pendingTransfer?.origin == .browser ? model.pendingTransfer : nil },
            set: { model.pendingTransfer = $0 })) { OffloadConfirmSheet(pending: $0, model: model) }
        .sheet(item: Binding(
            get: { model.transferSummary?.origin == .browser ? model.transferSummary : nil },
            set: { model.transferSummary = $0 })) { TransferSummarySheet(summary: $0, model: model) }
        .sheet(item: $model.phoneThumbRequest) { PhoneThumbConfirmSheet(request: $0, model: model).apertureSheet() }
        .alert("Source folder", isPresented: $editingSource) {
            TextField(AndroidOffload.defaultSource, text: $sourceDraft)
            Button("Cancel", role: .cancel) {}
            Button("Browse") { if let s = model.selectedPhone { model.setPhoneRoot(sourceDraft, for: s) } }
        } message: {
            Text("Browse and offload from this one folder only, instead of every camera folder the phone has. "
                 + "Remembered for this phone; “Use All Camera Folders” under More undoes it.")
        }
    }

    @ViewBuilder private var content: some View {
        if let error = model.phoneError {
            message("Cannot read the phone", detail: error, glyph: "exclamationmark.triangle", tone: Theme.Status.warning) {
                GhostButton(title: "Try Again", glyph: "arrow.clockwise") {
                    model.discoverPhones(force: true)
                    model.reloadPhoneFolder()
                }
            }
        } else if model.phoneLoading && model.phoneEntries.isEmpty {
            VStack(spacing: Theme.Space.s) {
                Spinner()
                Text("Reading \(model.phoneFolderTitle)…")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
            }
        } else if model.phoneVisible.isEmpty {
            empty
        } else if model.mode == .grid {
            PhoneGrid(model: model, pager: pager)
        } else {
            PhoneLedger(model: model, pager: pager)
        }
    }

    /// Nothing listed, and why: the search, a filter (with the way out of it), or an empty folder.
    @ViewBuilder private var empty: some View {
        if !model.search.isEmpty {
            message("Nothing matches “\(model.search)”", detail: model.phoneFiltered ? "Some items are also hidden by the filters above." : nil) {
                if model.phoneFiltered { showEverything }
            }
        } else if model.phoneMedia == .photos, !model.phoneStockEnabledHere {
            message("No photos listed", detail: "Photos are in the phone’s own camera roll, which MCVault reads only when you turn it on.") {
                if let serial = model.selectedPhone {
                    GhostButton(title: "Show the Stock Camera", glyph: "camera") { model.setPhoneStockEnabled(true, for: serial) }
                }
                showEverything
            }
        } else if model.phoneFiltered {
            message("Nothing matches the filters") { showEverything }
        } else {
            message("No clips or folders here") {}
        }
    }

    private var showEverything: some View {
        GhostButton(title: "Show Everything", glyph: "eye") { model.clearPhoneFilters() }
    }

    private func message<Buttons: View>(_ title: String, detail: String? = nil, glyph: String? = nil,
                                        tone: Color = Theme.Text.tertiary,
                                        @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(spacing: Theme.Space.m) {
            if let glyph {
                Image(systemName: glyph).font(.system(size: 24, weight: .light)).foregroundStyle(tone)
            }
            Text(title)
                .font(Theme.Typography.display(15))
                .foregroundStyle(Theme.Text.primary)
            if let detail {
                Text(detail)
                    .font(Theme.Typography.system(Theme.Typography.callout))
                    .foregroundStyle(Theme.Text.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            HStack(spacing: Theme.Space.s) { buttons() }
        }
    }
}

// MARK: - Model helpers

extension LibraryModel {
    /// What part of the phone could not be read, while the rest of it could.
    var phoneWarning: String? {
        let parts = [phoneStockEnabledHere ? phoneStockError.map { "Stock camera: \($0)" } : nil, phoneListingWarning]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The library's copies of these phone clips, by phone path: one pass over the catalogue for the page.
    func phoneLocalClips(_ entries: [AndroidOffload.RemoteEntry]) -> [String: Clip] {
        var wanted: [Int64: [String]] = [:]
        for e in entries { if let id = localClipId(for: e) { wanted[id, default: []].append(e.path) } }
        guard !wanted.isEmpty else { return [:] }
        var out: [String: Clip] = [:]
        for clip in allClips { for path in wanted[clip.id] ?? [] { out[path] = clip } }
        return out
    }

    /// The batch's word on a row, when the batch belongs to this phone.
    func phoneRowState(_ path: String) -> TransferBatch.RowState? {
        transferBatch.flatMap { $0.serial == selectedPhone ? $0.state(of: path) : nil }
    }

    func isNewOnPhone(_ path: String) -> Bool {
        selectedPhone.flatMap { phoneNew[$0] }?.paths.contains(path) == true
    }

    /// Pick a row and play it. With another preview open the click alone moves it here.
    func openPhonePreview(_ entry: AndroidOffload.RemoteEntry) {
        let follows = phonePreviewRemote.map { $0 != entry.path } ?? false
        phoneClick(entry)
        if !follows { previewPhone(entry) }
    }

    /// What a row's menu acts on: the whole selection when the row is in it, as in the library.
    func phoneActionEntries(for entry: AndroidOffload.RemoteEntry) -> [AndroidOffload.RemoteEntry] {
        phoneSelection.contains(phoneId(entry.path)) ? phoneSelectedEntries : [entry]
    }
}

extension AndroidOffload.RemoteEntry {
    /// The library's format for it, read from the name and MediaStore, before the file is here.
    var mediaFormat: MediaFormat {
        if let stock { return stock.kind == .still ? .still : .stockMovie }
        if name.lowercased().hasSuffix(".mcraw") { return .mcraw }
        return BlackmagicCamera.recognise(filename: name) ? .blackmagic : .directLog
    }

    var shotDate: Date { Date(timeIntervalSince1970: TimeInterval(PhoneGallery.shotTime(self))) }

    /// A camera-roll item whose capture time the phone did not give has no day to file it under.
    var dated: Bool { stock.map { $0.captureDate != nil } ?? true }
}

/// Each phone item's display aspect, so the sheet can lay its rows: the library's poster when the clip is
/// already here, the fetched thumbnail, what MediaStore says, else 4:3 until something is known.
@MainActor
final class PhoneAspects: ObservableObject {
    static let shared = PhoneAspects()
    @Published private(set) var revision = 0
    private var cache: [Int64: CGFloat] = [:]
    private var requested = Set<Int64>()
    private var version = Int.min

    func aspect(for entry: AndroidOffload.RemoteEntry, id: Int64, local: Clip?) -> CGFloat {
        if let local { return PosterAspects.shared.aspect(for: local) }
        if let known = cache[id] { return known }
        if let s = entry.stock, s.width > 0, s.height > 0 {
            let long = CGFloat(max(s.width, s.height)), short = CGFloat(min(s.width, s.height))
            return s.isPortrait ? short / long : long / short
        }
        return 4.0 / 3.0
    }

    /// Reads the thumbnails that are on disk and not read yet; a new version (one just landed) looks again.
    func prime(_ entries: [AndroidOffload.RemoteEntry], model: LibraryModel) {
        if model.phoneThumbVersion != version {
            version = model.phoneThumbVersion
            requested.removeAll()
        }
        var urls: [(Int64, URL)] = []
        for e in entries where !e.isDirectory {
            let id = model.phoneId(e.path)
            guard requested.insert(id).inserted, let url = model.phoneThumbURL(for: e) else { continue }
            urls.append((id, url))
        }
        guard !urls.isEmpty else { return }
        let files = urls
        Task.detached(priority: .userInitiated) {
            var read: [(Int64, CGFloat)] = []
            for (id, url) in files { if let a = PosterAspects.readAspect(url) { read.append((id, a)) } }
            let found = read
            await MainActor.run { for (id, a) in found { PhoneAspects.shared.note(id, a) } }
        }
    }

    /// A picture arrived by another road (a sidecar the phone wrote): its own shape wins.
    func note(_ id: Int64, _ aspect: CGFloat) {
        guard aspect > 0, abs((cache[id] ?? 0) - aspect) > 0.001 else { return }
        cache[id] = aspect
        revision += 1
    }
}

// MARK: - The strip

/// The library's filter strip, for a phone: `TYPE ALL`, a tick box per camera, then the sort and the page's
/// tools. Inside a folder the cameras give way to the path back.
private struct PhoneStrip: View {
    @ObservedObject var model: LibraryModel
    var solid = false
    let onSourceFolder: () -> Void

    /// Everything; then the tools fold into More; then the cameras fold into one menu as well.
    private enum Fit { case full, compact, tight }

    private struct Source: Identifiable {
        let id: String
        let name: String
        let count: Int?
        let detail: String
        var loading = false
        var failed = false
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip(.full)
            strip(.compact)
            strip(.tight)
        }
        .padding(.horizontal, 6)
        .frame(height: BrowserMetrics.osdHeight)
        .frame(maxWidth: .infinity)
        .smoke(solid: solid)
    }

    private func strip(_ fit: Fit) -> some View {
        let key = model.phoneSortKey
        return HStack(spacing: 2) {
            if model.phoneShowingSources {
                type
                flag
                sources(fit)
            } else {
                path(fit)
                OSDDivider().padding(.horizontal, 4)
                type
                flag
            }
            if model.phoneFiltered {
                OSDButton(key: "Clear", help: "Show everything: videos and photos, from every camera") { model.clearPhoneFilters() }
            }
            if model.phoneLoading { Spinner(size: 10, line: 1.4).padding(.leading, 6) }
            Spacer(minLength: 8)
            if fit == .full {
                OSDButton(key: "Select all", help: "Select everything listed (⌘A)") { model.selectAllClips() }
                OSDButton(key: model.phoneThumbJob?.running == true ? "Fetching…" : "Thumbnails",
                          help: "Pull the clips that have no picture yet and make their thumbnails") { model.requestPhoneThumbnails() }
                    .disabled(!canFetchThumbnails)
                    .opacity(canFetchThumbnails ? 1 : 0.4)
                OSDDivider().padding(.horizontal, 4)
            }
            OSDButton(key: "Sort", value: "\(fit == .tight ? "" : key.title + " ")\(model.sortAscending ? "↑" : "↓")",
                      help: "Sorted by \(key.label), \(key.order(ascending: model.sortAscending))") {
                PopupMenu.show("Sort", [SortKey.shot, .file, .size].map { k in
                    PopupItem(k == key ? "\(k.label): change to \(k.order(ascending: !model.sortAscending))" : k.label, on: k == key) {
                        if k == .file, model.sortKey != .file, key == .file { model.sortKey = .file }
                        model.toggleSort(k)
                    }
                })
            }
            OSDButton(key: "More", help: "Re-read the phone, choose its folder, show receipts") { PopupMenu.show("Phone", tools(fit)) }
        }
    }

    // MARK: type

    /// Photo or video. The same two-tone readout and × as every library filter.
    private var type: some View {
        let media = model.phoneMedia
        return OSDButton(key: "Type", value: Self.label(media), active: media != .all,
                         help: media == .all ? "Show only videos or only photos" : "Change the type filter") {
            let tally = model.phoneMediaTally
            PopupMenu.show("Type", groups: [[PopupItem("Any type", on: media == .all) { model.setPhoneMedia(.all) }],
                                            [PopupItem("Videos", count: tally.videos, mark: .icon(.film, HW.ink2), on: media == .videos) { model.setPhoneMedia(.videos) },
                                             PopupItem("Photos", count: tally.photos, mark: .icon(.still, HW.ink2), on: media == .photos) { model.setPhoneMedia(.photos) }]])
        } clear: { model.setPhoneMedia(.all) }
    }

    /// Picks or rejects, named and counted as the library's Flag filter names them.
    private var flag: some View {
        let on = model.phoneFlagFilter
        return OSDButton(key: "Flag", value: on.map { $0 == 1 ? "Picks" : "Rejects" } ?? "Any", active: on != nil,
                         help: "Show only picks or only rejects. P picks, X rejects, U clears") {
            let tally = model.phoneFlagTally
            PopupMenu.show("Flag", groups: [[PopupItem("Any flag", on: on == nil) { model.setPhoneFlagFilter(nil) }],
                                            [PopupItem("Picks", count: tally.picks, mark: .icon(.flag, HW.pick), on: on == 1) { model.setPhoneFlagFilter(1) },
                                             PopupItem("Rejects", count: tally.rejects, mark: .icon(.reject, HW.reject), on: on == -1) { model.setPhoneFlagFilter(-1) }]])
        } clear: { model.setPhoneFlagFilter(nil) }
    }

    private static func label(_ media: PhoneGallery.Media) -> String {
        switch media { case .all: "All"; case .videos: "Videos"; case .photos: "Photos" }
    }

    // MARK: sources

    private var allSources: [Source] {
        let roots = model.phoneCurrentRoots
        let files = model.selectedPhone.map { model.phoneClipFiles[$0] ?? [] } ?? []
        var out = roots.map { root in
            Source(id: root, name: model.phoneHasManyRoots ? AndroidOffload.sourceName(root, among: roots) : model.phoneHomeName,
                   count: files.filter { AndroidOffload.sourceRoot(for: $0.path, in: roots) == root }.count, detail: root)
        }
        if model.phoneStockEnabledHere {
            out.append(Source(id: PhoneGallery.stockSource, name: "Stock",
                              count: model.phoneStockListing[model.selectedPhone ?? ""] == nil ? nil : model.phoneStockItemsHere.count,
                              detail: model.phoneIsIPhone ? "the iPhone’s own photos and videos" : "the phone’s own camera roll, DCIM/Camera",
                              loading: model.phoneStockLoading, failed: model.phoneStockError != nil))
        }
        return out
    }

    /// One tick box per camera, when there is more than one to choose between.
    @ViewBuilder private func sources(_ fit: Fit) -> some View {
        let all = allSources
        if all.count > 1 {
            OSDDivider().padding(.horizontal, 4)
            if fit == .tight {
                let shown = all.filter { model.isPhoneSourceShown($0.id) }
                OSDButton(key: "Cameras", value: shown.count == all.count ? "All" : "\(shown.count) of \(all.count)",
                          active: shown.count < all.count, help: "Which cameras are listed") {
                    PopupMenu.show("Cameras", groups: [all.map { s in
                        let shown = model.isPhoneSourceShown(s.id)
                        return PopupItem(s.name, count: s.count, mark: shown ? .icon(.check, HW.lamp) : .none) { model.togglePhoneSource(s.id) }
                    }, model.phoneSourcesHidden ? [PopupItem("Show all") { model.showAllPhoneSources() }] : []])
                } clear: { model.showAllPhoneSources() }
            } else {
                ForEach(all) { s in
                    let on = model.isPhoneSourceShown(s.id)
                    OSDCheck(name: s.name, on: on, count: s.count, loading: s.loading, failed: s.failed,
                             help: "\(on ? "Listed" : "Not listed"): \(s.detail). Click to \(on ? "hide" : "show") it, ⌥-click to show only this") {
                        if NSEvent.modifierFlags.contains(.option) { model.showOnlyPhoneSource(s.id) } else { model.togglePhoneSource(s.id) }
                    }
                    .contextMenu {
                        Button("Show Only \(s.name)") { model.showOnlyPhoneSource(s.id) }
                        Button("Show All") { model.showAllPhoneSources() }.disabled(!model.phoneSourcesHidden)
                    }
                }
            }
        }
    }

    // MARK: path

    /// `‹ ALL CAMERAS / DCIM / TRIP`, each step a click.
    @ViewBuilder private func path(_ fit: Fit) -> some View {
        if model.phoneCanGoUp {
            OSDButton(key: "‹", help: "Up one folder") { model.phoneUp() }
        }
        let crumbs = model.phoneBrowserCrumbs.filter { model.phoneReachable($0.path) }
        let shown = fit == .tight ? Array(crumbs.suffix(1)) : crumbs
        ForEach(Array(shown.enumerated()), id: \.element) { i, crumb in
            if i > 0 {
                Text("/").font(Theme.Typography.mono(10.5)).foregroundStyle(Theme.Text.tertiary)
            }
            if i == shown.count - 1 {
                Text(crumb.name.uppercased())
                    .font(Theme.Typography.mono(10.5, weight: Theme.Typography.weightMedium))
                    .tracking(Theme.Typography.tracking(Theme.Typography.osdTracking, size: 10.5))
                    .foregroundStyle(Theme.Text.primary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .hint(crumb.path)
            } else {
                OSDButton(key: crumb.name, help: "Open \(crumb.name)") { model.openPhoneFolder(crumb.path) }
            }
        }
    }

    // MARK: tools

    private var canFetchThumbnails: Bool {
        !model.phoneThumbnailCandidates.isEmpty && !model.offloadRunning && model.phoneThumbJob?.running != true
    }

    private func tools(_ fit: Fit) -> [PopupItem] {
        var out: [PopupItem] = []
        if fit != .full {
            out.append(PopupItem("Select All", pick: { model.selectAllClips() }))
            if canFetchThumbnails { out.append(PopupItem("Fetch Thumbnails…", pick: { model.requestPhoneThumbnails() })) }
        }
        if !model.phoneSelection.isEmpty { out.append(PopupItem("Deselect All", pick: { model.clearSelection() })) }
        out.append(PopupItem("Re-read This Folder", pick: { model.reloadPhoneFolder() }))
        if model.phoneStockEnabledHere, !model.phoneStockLoading, let serial = model.selectedPhone {
            out.append(PopupItem("Re-read the Camera Roll", pick: { model.refreshPhoneStock(for: serial) }))
        }
        if !model.phoneIsIPhone { out.append(PopupItem("Source Folder…", pick: onSourceFolder)) }
        if model.phoneHasChosenRoot, let serial = model.selectedPhone {
            out.append(PopupItem("Use All Camera Folders", pick: { model.useAllPhoneRoots(for: serial) }))
        }
        out.append(PopupItem("Show Receipts in Finder", pick: { model.revealReceipts() }))
        return out
    }
}

/// Part of the phone could not be read: said in the library's banner, with the way to try again.
private struct PhoneBanner: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 11))
            Text((model.phoneWarning ?? "").uppercased())
                .font(Theme.Typography.mono(10.5, weight: Theme.Typography.weightMedium))
                .tracking(Theme.Typography.tracking(0.05, size: 10.5))
                .lineLimit(1)
                .truncationMode(.tail)
                .hint(model.phoneWarning ?? "")
            Spacer(minLength: 8)
            OSDButton(key: "Try again", help: "Read the phone again") {
                if model.phoneListingWarning != nil { model.reloadPhoneFolder() }
                if model.phoneStockError != nil, let serial = model.selectedPhone { model.refreshPhoneStock(for: serial) }
            }
        }
        .foregroundStyle(Theme.Status.warning)
        .padding(.horizontal, 12)
        .frame(height: BrowserMetrics.bannerHeight)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Glass.solidFill))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(Theme.Status.warningEdge, lineWidth: Theme.Layout.stroke))
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - The contact sheet

/// The library's justified sheet over the phone's items. Folders, which have no picture, are a band of
/// compact cells above the frames.
private struct PhoneGrid: View {
    @ObservedObject var model: LibraryModel
    let pager: TablePager
    @ObservedObject private var aspects = PhoneAspects.shared
    @ObservedObject private var posters = PosterAspects.shared
    @Environment(\.chromeInsets) private var insets

    private static let folderHeight: CGFloat = 40
    private static let folderWidth: CGFloat = 300

    private struct OffsetKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }

    private struct Item: Identifiable {
        let id: Int64
        let index: Int
        let entry: AndroidOffload.RemoteEntry
        let aspect: Double
    }
    private struct SheetRow: Identifiable {
        let id: Int64
        let row: JustifiedRows.Row
    }

    var body: some View {
        GeometryReader { outer in
            let visible = model.phoneVisible
            let folders = visible.filter(\.isDirectory)
            let clips = visible.filter(\.isClip)
            let local = model.phoneLocalClips(clips)
            let flags = model.phoneFlags(clips)
            let items = clips.enumerated().map { i, e in
                let id = model.phoneId(e.path)
                return Item(id: id, index: i, entry: e, aspect: Double(aspects.aspect(for: e, id: id, local: local[e.path])))
            }
            let width = max(1, outer.size.width - 2 * GridMetrics.sheetSide)
            let ratios = items.map(\.aspect)
            let laid = JustifiedRows.layout(aspects: ratios, width: Double(width),
                                            target: Double(model.tileWidth), gap: Double(GridMetrics.gutter))
            let rows = laid.map { SheetRow(id: items[$0.items.lowerBound].id, row: $0) }
            let band = outer.size.height - insets.top - insets.bottom
            let dim: FrameDim = model.phoneSelection.isEmpty ? .none : (model.phoneSelection.count > 1 ? .multi : .single)
            let columns = max(1, Int((width + GridMetrics.gutter) / (Self.folderWidth + GridMetrics.gutter)))
            let folderRows = (folders.count + columns - 1) / columns
            let lead = CGFloat(folderRows) * (Self.folderHeight + GridMetrics.gutter)
            let paged = laid.map { TablePager.Row(start: $0.items.lowerBound, top: lead + CGFloat($0.y), height: CGFloat($0.height)) }
            let ids = items.map(\.id)
            let _ = record(ids: ids, rows: laid, ratios: ratios)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: GridMetrics.gutter) {
                        if !folders.isEmpty {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: GridMetrics.gutter), count: columns),
                                      spacing: GridMetrics.gutter) {
                                ForEach(folders, id: \.path) { PhoneFolderCell(entry: $0, model: model).frame(height: Self.folderHeight) }
                            }
                            .environment(\.colorScheme, .dark)
                        }
                        LazyVStack(spacing: GridMetrics.gutter) {
                            ForEach(rows) { sheetRow in
                                HStack(spacing: GridMetrics.gutter) {
                                    ForEach(items[sheetRow.row.items]) { item in
                                        PhoneFrame(entry: item.entry, index: item.index, local: local[item.entry.path],
                                                   flag: flags[item.entry.path] ?? 0, model: model,
                                                   size: CGSize(width: CGFloat(item.aspect * sheetRow.row.height),
                                                                height: CGFloat(sheetRow.row.height)),
                                                   selected: model.phoneSelection.contains(item.id),
                                                   anchor: model.phoneFocus == item.entry.path && model.phoneSelection.contains(item.id),
                                                   dim: dim)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: CGFloat(sheetRow.row.height))
                            }
                        }
                    }
                    .padding(.horizontal, GridMetrics.sheetSide)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: OffsetKey.self, value: g.frame(in: .named("phoneGrid")).minY)
                    })
                }
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: insets.top) }
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: insets.bottom) }
                .scrollIndicators(.never)
                .onPreferenceChange(OffsetKey.self) { minY in
                    pager.update(offset: insets.top - minY, viewport: band, count: items.count)
                }
                .onAppear {
                    aspects.prime(clips, model: model)
                    pager.layout(rows: paged)
                    pager.update(viewport: band, count: items.count)
                }
                .onChange(of: model.phoneThumbVersion) { aspects.prime(clips, model: model) }
                .onChange(of: ids) {
                    aspects.prime(clips, model: model)
                    pager.update(count: items.count)
                }
                .onChange(of: paged) { _, new in pager.layout(rows: new) }
                .onChange(of: band) { pager.update(viewport: band) }
                .onReceive(pager.$target) { target in
                    guard let target, let r = JustifiedRows.row(of: target, in: laid) else { return }
                    proxy.scrollTo(rows[r].id, anchor: .top)
                    pager.target = nil
                }
                .onChange(of: model.scrollRequest) { _, id in
                    guard let id, let i = ids.firstIndex(of: id), let r = JustifiedRows.row(of: i, in: laid) else { return }
                    withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(rows[r].id, anchor: .center) }
                    model.scrollRequest = nil
                }
            }
            .coordinateSpace(name: "phoneGrid")
        }
        .background(Theme.Surface.matte)
    }

    private func record(ids: [Int64], rows: [JustifiedRows.Row], ratios: [Double]) {
        let g = GridGeometry.shared
        g.ids = ids
        g.rows = rows
        g.aspects = ratios
    }
}

/// A folder on the phone: its name, where it is, and a click to open it.
private struct PhoneFolderCell: View {
    let entry: AndroidOffload.RemoteEntry
    @ObservedObject var model: LibraryModel
    @State private var hover = false

    var body: some View {
        Button { model.openPhoneFolder(entry.path) } label: {
            HStack(spacing: 9) {
                Image(systemName: "folder").font(.system(size: 13)).foregroundStyle(Theme.Text.secondary)
                Text(entry.name)
                    .font(Theme.Typography.mono(12)).foregroundStyle(Theme.Text.primary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if model.phoneShowingCombined, let source = model.phoneSourceLabel(for: entry.path) {
                    MonoLabel(text: source, size: 9.5, tracking: 0.08).fixedSize()
                }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.Text.tertiary)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(hover ? Theme.Surface.hover : Theme.Surface.field))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Open \(entry.name)")
    }
}

/// One phone item in the library's frame. A clip nobody has fetched a picture for keeps its caption up.
private struct PhoneFrame: View {
    let entry: AndroidOffload.RemoteEntry
    let index: Int
    let local: Clip?
    let flag: Int
    @ObservedObject var model: LibraryModel
    let size: CGSize
    let selected: Bool
    let anchor: Bool
    let dim: FrameDim
    @State private var pictured = false
    @State private var hover = false

    var body: some View {
        let state = model.phoneRowState(entry.path)
        let fetching = model.phonePreviewFetching == entry.name
        SheetFrame(index: index, size: size, selected: selected, anchor: anchor, dim: dim,
                   format: ClipFormat.short(entry.mediaFormat), flag: flag,
                   dots: [(model.selectedPhone.map(model.phoneLineColour) ?? HW.place(.purple), false)]
                       + (local.map { [(model.lineColour($0.volume), model.isOffline($0))] } ?? []),
                   duration: entry.stock?.duration ?? local?.durationS,
                   title: entry.name, readout: PhoneRowText.readout(entry, local: local, model: model),
                   captioned: !pictured && size.width >= GridMetrics.narrow) {
            PhoneThumb(entry: entry, model: model) { picture in
                pictured = true
                if local == nil, picture.height > 0 {
                    PhoneAspects.shared.note(model.phoneId(entry.path), picture.width / picture.height)
                }
            }
        } tags: { narrow in
            if !narrow {
                if entry.isStock {
                    FrameTag(text: "STOCK", led: nil).help("Stock camera · \(StockCamera.ownerLabel(entry.stock?.ownerPackage))")
                }
                if model.isNewOnPhone(entry.path) { FrameTag(text: "NEW", led: nil).help("New since the last receipt") }
                if local != nil { FrameTag(text: "ON DISK", led: .ok).help("Already in the library") }
            } else if local != nil {
                FrameTag(text: nil, led: .ok).help("Already in the library")
            }
            batchTag(state, narrow: narrow)
        }
        .overlay { if hover || fetching || hoverPinned { previewPill(fetching) } }
        .onHover { hover = $0 }
        .highPriorityGesture(TapGesture(count: 2).onEnded { model.openPhonePreview(entry) })
        .onTapGesture { model.phoneClick(entry, command: NSEvent.modifierFlags.contains(.command),
                                         shift: NSEvent.modifierFlags.contains(.shift)) }
        .contextMenu { PhoneItemMenu(entry: entry, model: model) }
    }

    private var hoverPinned: Bool { AppSnapshot.hoveredPhoneTile.map(entry.name.contains) ?? false }

    @ViewBuilder private func batchTag(_ state: TransferBatch.RowState?, narrow: Bool) -> some View {
        switch state {
        case .pulling(let f)? where (f ?? 0) >= 1 && model.transferBatch?.mode == .offload:
            FrameTag(text: narrow ? nil : "VERIFYING", led: .idle)
        case .pulling(let f)?:
            FrameTag(text: f.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? (narrow ? nil : "PULLING"), led: .idle)
        case .queued?: if !narrow { FrameTag(text: "QUEUED", led: .idle) }
        case .copied(let removed)?: FrameTag(text: narrow ? nil : (removed ? "REMOVED" : "COPIED"), led: .ok)
        case .failed(let note)?: FrameTag(text: narrow ? nil : "FAILED", led: .warn).help(note ?? "failed")
        case .skipped?, .notAttempted?, nil: EmptyView()
        }
    }

    /// The word, over the picture, under the pointer: a phone item has to be fetched to be looked at, and a
    /// double-click nobody is told about is a secret.
    private func previewPill(_ fetching: Bool) -> some View {
        Button { model.openPhonePreview(entry) } label: {
            HStack(spacing: 5) {
                if fetching { ProgressView().controlSize(.mini) }
                else { Image(systemName: entry.isStill ? "photo" : "play.fill").font(.system(size: 8, weight: .bold)) }
                Text(fetching ? "Fetching…" : entry.isStill ? "View" : "Preview").font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.black.opacity(0.66)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(fetching)
        .hint("Fetches a temporary copy to show here; the phone keeps the original")
    }
}

/// What a phone row says about itself, in the sheet and the ledger alike.
@MainActor
private enum PhoneRowText {
    /// `29.97 FPS · 3840×2160 · 1.2 GB · 12 DEC 10:15`
    static func readout(_ e: AndroidOffload.RemoteEntry, local: Clip?, model: LibraryModel) -> String {
        [local?.fps.map { String(format: "%.2f fps", $0) }, resolution(e, local: local, model: model), model.bytes(e.size), shot(e)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func shot(_ e: AndroidOffload.RemoteEntry) -> String {
        e.dated ? LibraryModel.dateFmt.string(from: e.shotDate) : "undated"
    }

    static func resolution(_ e: AndroidOffload.RemoteEntry, local: Clip?, model: LibraryModel) -> String? {
        if let local { return model.res(local) }
        guard let s = e.stock, s.width > 0, s.height > 0 else { return nil }
        return "\(s.width)×\(s.height)"
    }
}

/// The right-click and ⋯ menu of a phone item.
private struct PhoneItemMenu: View {
    let entry: AndroidOffload.RemoteEntry
    @ObservedObject var model: LibraryModel

    var body: some View {
        let chosen = model.phoneActionEntries(for: entry)
        let what = chosen.count == 1 ? "" : " \(chosen.count) Items"
        Button(entry.isStill ? "View Photo" : "Preview Clip") { model.openPhonePreview(entry) }
        Divider()
        Button("Pick\(what)") { model.setPhoneFlag(1, on: chosen) }
        Button("Reject\(what)") { model.setPhoneFlag(-1, on: chosen) }
        Button("Clear Flag") { model.setPhoneFlag(0, on: chosen) }
            .disabled(model.phoneFlags(chosen).isEmpty)
        Divider()
        Button("Copy\(what) to Destination") { model.requestPhoneBatch(chosen, mode: .copy) }
            .disabled(model.offloadRunning)
        Button("Offload\(what)…") { model.requestPhoneBatch(chosen, mode: .offload) }
            .disabled(model.offloadRunning)
        Divider()
        Button("Delete\(what) from Phone…", role: .destructive) { model.requestPhoneDelete(chosen) }
            .disabled(model.offloadRunning || model.phoneDeleting)
    }
}

// MARK: - The ledger

/// The library's list over the phone's items, with one column of its own: what the batch is doing to each.
private struct PhoneLedger: View {
    @ObservedObject var model: LibraryModel
    let pager: TablePager
    @Environment(\.chromeInsets) private var insets

    static let columns: [ClipTable.Column] = [
        .init(key: .file, title: "File", width: nil, trailing: false),
        .init(key: nil, title: "Format", width: 48, trailing: false),
        .init(key: .shot, title: "Shot", width: 90, trailing: false),
        .init(key: nil, title: "Dur", width: 56, trailing: true),
        .init(key: nil, title: "FPS", width: 48, trailing: true),
        .init(key: nil, title: "Res", width: 78, trailing: true),
        .init(key: nil, title: "Lens", width: 52, trailing: true),
        .init(key: .size, title: "Size", width: 68, trailing: true),
        .init(key: nil, title: "This batch", width: 172, trailing: false),
    ]
    private static let naturalWidth: CGFloat =
        ClipTable.indexWidth + ClipTable.thumbWidth + columns.compactMap(\.width).reduce(0, +) + BrowserMetrics.moreWidth
        + ClipTable.fileFloor + 2 * BrowserMetrics.tableSide

    private struct OffsetKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }

    private enum Line: Identifiable {
        case folder(AndroidOffload.RemoteEntry)
        case day(key: String, day: Date?, clips: ArraySlice<AndroidOffload.RemoteEntry>)
        case clip(AndroidOffload.RemoteEntry, index: Int, id: Int64)
        var id: String {
            switch self {
            case .folder(let e): "f" + e.path
            case .day(let key, _, _): "g" + key
            case .clip(_, _, let id): "c\(id)"
            }
        }
        var height: CGFloat { if case .day = self { ClipTable.groupHeight } else { ClipTable.rowHeight } }
    }

    /// Folders, then the clips, under a heading per shooting day while the list is sorted by Shot.
    private func lines(_ visible: [AndroidOffload.RemoteEntry], clips: [AndroidOffload.RemoteEntry]) -> [Line] {
        var out = visible.filter(\.isDirectory).map(Line.folder)
        func add(_ range: Range<Int>) { for i in range { out.append(.clip(clips[i], index: i, id: model.phoneId(clips[i].path))) } }
        guard model.phoneSortKey == .shot else { add(clips.indices); return out }
        let cal = Calendar.current
        let days = clips.map { $0.dated ? cal.startOfDay(for: $0.shotDate) : nil }
        var start = 0
        while start < clips.count {
            var end = start + 1
            while end < clips.count, days[end] == days[start] { end += 1 }
            out.append(.day(key: "\(days[start].map { Int($0.timeIntervalSince1970) } ?? -1)-\(start)", day: days[start],
                            clips: clips[start ..< end]))
            add(start ..< end)
            start = end
        }
        return out
    }

    private func pagerRows(_ lines: [Line]) -> [TablePager.Row] {
        var rows: [TablePager.Row] = []
        var y = ClipTable.headHeight
        for line in lines {
            if case .clip(_, let index, _) = line { rows.append(.init(start: index, top: y, height: line.height)) }
            y += line.height
        }
        return rows
    }

    var body: some View {
        let visible = model.phoneVisible
        let clips = visible.filter(\.isClip)
        let lines = lines(visible, clips: clips)
        let local = model.phoneLocalClips(clips)
        let flags = model.phoneFlags(clips)
        GeometryReader { box in
            let width = max(box.size.width, Self.naturalWidth)
            let scrolls = width > box.size.width
            ScrollView(.horizontal) {
                rows(lines, clips: clips, local: local, flags: flags, band: box.size.height - insets.top - insets.bottom)
                    .frame(width: width, height: box.size.height)
            }
            .scrollDisabled(!scrolls)
            .scrollIndicators(scrolls ? .automatic : .never)
        }
        .background(Theme.Surface.page)
    }

    private func rows(_ lines: [Line], clips: [AndroidOffload.RemoteEntry], local: [String: Clip], flags: [String: Int], band: CGFloat) -> some View {
        let paged = pagerRows(lines)
        let single = model.phoneSelection.count
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    LedgerHeader(columns: Self.columns, sortKey: model.phoneSortKey, model: model)
                    ForEach(lines) { line in
                        switch line {
                        case .folder(let e): PhoneFolderRow(entry: e, model: model)
                        case .day(_, let day, let c): dayHead(day, c, local)
                        case .clip(let e, let i, let id):
                            PhoneLedgerRow(entry: e, index: i, local: local[e.path], flag: flags[e.path] ?? 0, model: model,
                                           selected: model.phoneSelection.contains(id), selecting: single > 1)
                        }
                    }
                    LedgerFooter(text: "⌘A selects all \(clips.count.formatted()) · P pick · X reject · U clear · Double-click to preview",
                                 sortKey: model.phoneSortKey, ascending: model.sortAscending)
                }
                .padding(.horizontal, BrowserMetrics.tableSide)
                .background(GeometryReader { g in
                    Color.clear.preference(key: OffsetKey.self, value: g.frame(in: .named("phoneTable")).minY)
                })
            }
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: insets.top) }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: insets.bottom) }
            .scrollIndicators(.never)
            .onPreferenceChange(OffsetKey.self) { minY in
                pager.update(offset: insets.top - minY, viewport: band, count: clips.count)
            }
            .onAppear {
                PhoneAspects.shared.prime(clips, model: model)
                pager.layout(rows: paged)
                pager.update(viewport: band, count: clips.count)
            }
            .onChange(of: model.phoneThumbVersion) { PhoneAspects.shared.prime(clips, model: model) }
            .onChange(of: band) { pager.update(viewport: band) }
            .onChange(of: clips.count) { pager.update(count: clips.count) }
            .onChange(of: paged) { _, new in pager.layout(rows: new) }
            .onReceive(pager.$target) { target in
                guard let target, clips.indices.contains(target) else { return }
                proxy.scrollTo("c\(model.phoneId(clips[target].path))", anchor: .top)
                pager.target = nil
            }
            .onChange(of: model.scrollRequest) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo("c\(id)", anchor: .center) }
                model.scrollRequest = nil
            }
        }
        .coordinateSpace(name: "phoneTable")
    }

    private func dayHead(_ day: Date?, _ clips: ArraySlice<AndroidOffload.RemoteEntry>, _ local: [String: Clip]) -> some View {
        let tally = PhoneGallery.tally(Array(clips))
        let what = [tally.videos > 0 ? "\(tally.videos) video\(tally.videos == 1 ? "" : "s")" : nil,
                    tally.photos > 0 ? "\(tally.photos) photo\(tally.photos == 1 ? "" : "s")" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        let formats = Set(clips.map(\.mediaFormat))
        return LedgerDayHead(day: day, sums: "\(what) · \(model.bytes(clips.reduce(0) { $0 + $1.size }))",
                             shotOn: ClipFormat.order.filter(formats.contains).map(ClipFormat.plural).joined(separator: " · "))
    }
}

/// A folder at the top of the list.
private struct PhoneFolderRow: View {
    let entry: AndroidOffload.RemoteEntry
    @ObservedObject var model: LibraryModel
    @State private var hover = false

    var body: some View {
        Button { model.openPhoneFolder(entry.path) } label: {
            HStack(spacing: 0) {
                Color.clear.frame(width: ClipTable.indexWidth + 4)
                Image(systemName: "folder").font(.system(size: 14)).foregroundStyle(Theme.Text.secondary)
                    .frame(width: ClipTable.thumbWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(Theme.Typography.mono(12)).foregroundStyle(Theme.Text.primary)
                    if model.phoneShowingCombined, let source = model.phoneSourceLabel(for: entry.path) {
                        MonoLabel(text: source, size: 9.5, tracking: 0.06)
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, BrowserMetrics.cellPad)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.Text.tertiary)
                    .frame(width: BrowserMetrics.moreWidth)
            }
            .frame(height: ClipTable.rowHeight)
            .background(hover ? Theme.Surface.rowHover : .clear)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: Theme.Layout.stroke) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Open \(entry.name)")
    }
}

/// One phone item as a ledger row.
private struct PhoneLedgerRow: View {
    let entry: AndroidOffload.RemoteEntry
    let index: Int
    let local: Clip?
    let flag: Int
    @ObservedObject var model: LibraryModel
    let selected: Bool
    /// Several rows are chosen, so every row shows its tick box.
    let selecting: Bool
    @ObservedObject private var aspects = PhoneAspects.shared
    @State private var hover = false

    var body: some View {
        let cols = PhoneLedger.columns
        let ink = selected ? Theme.Text.primary : Theme.Text.secondary
        HStack(spacing: 0) {
            number
                .frame(width: ClipTable.indexWidth, alignment: .leading)
                .padding(.leading, 4)
            thumb.frame(width: ClipTable.thumbWidth)
            file
                .padding(.horizontal, BrowserMetrics.cellPad)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(ClipFormat.short(entry.mediaFormat))
                .font(Theme.Typography.mono(10))
                .tracking(Theme.Typography.tracking(0.08, size: 10))
                .foregroundStyle(Theme.Text.primary)
                .lineLimit(1)
                .cell(cols[1])
            mono(entry.dated ? PhoneRowText.shot(entry) : "—", cols[2], ink)
            mono((entry.stock?.duration ?? local?.durationS).map { String(format: "%.1f s", $0) } ?? "—", cols[3], ink)
            mono(local?.fps.map { String(format: "%.2f", $0) } ?? "—", cols[4], ink)
            mono(PhoneRowText.resolution(entry, local: local, model: model) ?? "—", cols[5], ink)
            mono(local.map(model.lens) ?? LibraryModel.phoneLens(entry.name) ?? "—", cols[6], ink)
            mono(model.bytes(entry.size), cols[7], ink)
            batch(model.phoneRowState(entry.path)).padding(.leading, 10).cell(cols[8])
            Menu {
                PhoneItemMenu(entry: entry, model: model)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(selected ? Theme.Text.primary : Theme.Text.tertiary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: BrowserMetrics.moreWidth)
            .hint("More actions")
        }
        .frame(height: ClipTable.rowHeight)
        .background(selected ? Color.white.opacity(0.12) : (hover ? Theme.Surface.rowHover : .clear))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: Theme.Layout.stroke) }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .highPriorityGesture(TapGesture(count: 2).onEnded { model.openPhonePreview(entry) })
        .onTapGesture { model.phoneClick(entry, command: NSEvent.modifierFlags.contains(.command),
                                         shift: NSEvent.modifierFlags.contains(.shift)) }
        .contextMenu { PhoneItemMenu(entry: entry, model: model) }
    }

    /// The row's number, and under the pointer (or once several are chosen) a tick box, so a batch can be
    /// built with the mouse alone.
    private var number: some View {
        Button { model.phoneClick(entry, command: true) } label: {
            Group {
                if hover || selecting {
                    Image(systemName: selected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13))
                        .foregroundStyle(selected ? HW.lamp : Theme.Text.tertiary)
                } else {
                    Text(String(format: "%02d", index + 1))
                        .font(Theme.Typography.mono(10.5))
                        .foregroundStyle(selected ? HW.lamp : Theme.Text.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hint(selected ? "Leave out of the batch" : "Add to the batch")
        .accessibilityLabel(selected ? "Leave out of the batch" : "Add to the batch")
    }

    private var thumb: some View {
        let aspect = aspects.aspect(for: entry, id: model.phoneId(entry.path), local: local)
        let w = min(ClipTable.thumbWidth - 8, max(12, aspect * BrowserMetrics.posterHeight))
        return Theme.Surface.art
            .overlay { PhoneThumb(entry: entry, model: model, small: true) }
            .frame(width: w, height: BrowserMetrics.posterHeight)
            .clipShape(RoundedRectangle(cornerRadius: 1, style: .continuous))
            .overlay {
                if selected { CropMarks(length: 6, weight: 1.5).fill(Color.white).padding(-4) }
            }
    }

    private var file: some View {
        let ext = (entry.name as NSString).pathExtension
        let stem = ext.isEmpty ? entry.name : String(entry.name.dropLast(ext.count + 1))
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                (Text(stem).foregroundStyle(selected ? HW.lamp : Theme.Text.primary)
                 + Text(ext.isEmpty ? "" : "." + ext)
                    .foregroundStyle(selected ? HW.lamp.opacity(0.6) : Theme.Text.tertiary))
                    .font(Theme.Typography.mono(12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subline {
                    subline
                        .font(Theme.Typography.mono(9.5))
                        .tracking(Theme.Typography.tracking(0.06, size: 9.5))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if hover || model.phonePreviewFetching == entry.name { preview }
        }
    }

    /// Where it is from, then what is known of it: `STOCK · SAMSUNG CAMERA · NEW · ON DISK`.
    private var subline: Text? {
        var parts: [Text] = []
        if flag != 0 { parts.append(Text((flag == 1 ? "⚑ PICK" : flag == -1 ? "✕ REJECT" : "")).foregroundStyle(Theme.Text.primary)) }
        if let item = entry.stock {
            parts.append(Text("STOCK").foregroundStyle(Theme.Text.secondary)
                         + Text(" · \(StockCamera.ownerLabel(item.ownerPackage).uppercased())").foregroundStyle(Theme.Text.tertiary))
        } else if model.phoneShowingCombined, let source = model.phoneSourceLabel(for: entry.path) {
            parts.append(Text(source).foregroundStyle(Theme.Text.tertiary))
        }
        if model.isNewOnPhone(entry.path) { parts.append(Text("NEW").foregroundStyle(Theme.Text.primary)) }
        if local != nil { parts.append(Text("ON DISK").foregroundStyle(Theme.Status.ok)) }
        guard var line = parts.first else { return nil }
        for p in parts.dropFirst() { line = line + Text(" · ").foregroundStyle(Theme.Text.tertiary) + p }
        return line
    }

    private var preview: some View {
        let fetching = model.phonePreviewFetching == entry.name
        return Button { model.openPhonePreview(entry) } label: {
            Text(fetching ? "Fetching…" : entry.isStill ? "View" : "Preview")
                .font(Theme.Typography.system(11.5))
                .foregroundStyle(Theme.Text.secondary)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.Surface.field))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(fetching)
        .fixedSize()
        .hint("Fetches a temporary copy to show here; the phone keeps the original")
    }

    private func mono(_ text: String, _ col: ClipTable.Column, _ ink: Color) -> some View {
        Text(text)
            .font(Theme.Typography.mono(11))
            .foregroundStyle(text == "—" ? Theme.Text.tertiary : ink)
            .lineLimit(1)
            .cell(col)
    }

    /// "This batch": what the transfer reported for the row, or before a batch, what Start would do to it.
    @ViewBuilder private func batch(_ state: TransferBatch.RowState?) -> some View {
        let offload = (model.transferBatch?.mode ?? model.transferMode) == .offload
        switch state {
        case .copied(let removed)?:
            // A stock Copy is checked against MediaStore's size alone; only its Offload has an MD5 pass.
            let verified = model.transferBatch?.verified == true && (!entry.isStock || offload)
            BatchPill(text: removed ? "Verified · removed" : (verified ? "Verified · copied" : "Copied · size checked"),
                      tone: .ok, glyph: "checkmark")
        case .skipped?:
            BatchPill(text: "Already on disk", tone: .queued)
        case .failed(let note)?:
            BatchPill(text: offload ? "Failed · kept on phone" : "Failed", tone: .error, glyph: "exclamationmark.triangle")
                .hint(note ?? "failed")
        case .pulling(let fraction)? where (fraction ?? 0) >= 1 && offload:
            BatchPill(text: "Verifying", tone: .live, spinning: true)
        case .pulling(let fraction)?:
            BatchPill(text: fraction.map { "Pulling · \(Int(($0 * 100).rounded(.down)))%" } ?? "Pulling",
                      tone: .live, spinning: true)
        case .queued?:
            BatchPill(text: "Queued", tone: .queued)
        case .notAttempted?:
            BatchPill(text: "Not attempted · stopped", tone: .queued)
        case nil:
            if selected && !model.offloadRunning {
                BatchPill(text: model.transferMode == .offload ? "Will offload" : "Will copy", tone: .queued)
            } else {
                // Copy leaves every file on the phone, so only Offload has anything to say about the rest.
                BatchPill(text: model.transferMode == .offload || model.offloadRunning ? "Stays on phone" : "—", tone: .none)
            }
        }
    }
}
