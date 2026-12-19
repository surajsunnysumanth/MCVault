import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The phone screen
//
// Drawn from `design/mockup.html` screen 5 (`.crumb`, `.pth`, `.ptr`, `.cb`, `.st`, `.modes`, `.mode`,
// `.ftree`, `.rules`, `.optrow`, `.pbar`, `.stopb`, `.linkb`) in `Theme` tokens. The browser card is the
// phone's folder as a table with a "This batch" column; the inspector's column becomes the batch: Mode,
// Destination, the two switches, and the batch in flight with its receipt. Where the CSS writes a literal
// rather than a token, the literal is in `PhoneMetrics`.
//
// Nothing here decides anything: Copy and Offload, the space check, the confirmation sheet, verification
// and the receipt are the model's (PhoneBrowser.swift) and `AndroidOffload`'s, as before.

/// The mockup's phone-screen literals.
enum PhoneMetrics {
    /// `.pth,.ptr{grid-template-columns:34px 318px 86px 78px 78px 70px 96px 1fr}`. Name takes what is
    /// left (328 pt at 1600) and This batch is fixed, so the pills keep their place as the card resizes.
    static let check: CGFloat = 34
    static let shot: CGFloat = 86
    static let lens: CGFloat = 78
    static let duration: CGFloat = 78
    static let fps: CGFloat = 70
    static let size: CGFloat = 96
    static let batch: CGFloat = 190
    /// `.pth{height:28px}`; rows are `--phoneRow`.
    static let head: CGFloat = 28
    /// `.pth` Name `padding-left:28px`: the glyph and its gap.
    static let nameLead: CGFloat = 28
    /// `.ptr .nm{gap:7px}`, `.nm .i{13px}`; This batch `padding-left:16px`
    static let nameGap: CGFloat = 7
    static let nameGlyph: CGFloat = 13
    static let batchLead: CGFloat = 16
    /// `.cb{15px;border-radius:4px;inset 1.5px}`, `.cb .i{11px}`
    static let box: CGFloat = 15
    static let boxRadius: CGFloat = 4
    static let boxRing: CGFloat = 1.5
    static let boxGlyph: CGFloat = 11
    /// `.st{line-height:18px;padding:0 8px;gap:5px}`, `.st .i{11px}`, the spinner inside 10 / 1.5
    static let pill: CGFloat = 18
    static let pillPad: CGFloat = 8
    static let pillGap: CGFloat = 5
    static let pillGlyph: CGFloat = 11
    static let pillSpin: CGFloat = 10
    static let pillSpinLine: CGFloat = 1.5
    /// `.modes{gap:8px}`, `.mode{height:60px;border-radius:12px;padding:9px 11px}`, `.on{border:1.5px}`
    static let modeGap: CGFloat = 8
    static let modeHeight: CGFloat = 60
    static let modeRadius: CGFloat = 12
    static let modePadV: CGFloat = 9
    static let modePadH: CGFloat = 11
    static let modeRing: CGFloat = 1.5
    static let modeGlyph: CGFloat = 14
    static let modeSubTop: CGFloat = 3
    /// `.tagd` notched into the tile's top edge (the mockup's corner tag overprinted "Offload").
    static let tagRight: CGFloat = 10
    static let tagHeight: CGFloat = 12
    static let tagPad: CGFloat = 4
    static let tagTracking: CGFloat = 0.06
    /// The explanation under the tiles: `margin-top:9px;line-height:15px`
    static let noteTop: CGFloat = 9
    static let noteLine: CGFloat = 15
    /// `.ftree{border-radius:12px;padding:8px 10px}`, rows 20, `.i{12px}`, `.in{16px}`, `.in2{34px}`,
    /// `.hot.in{26px}`
    static let treeRadius: CGFloat = 12
    static let treePadV: CGFloat = 8
    static let treePadH: CGFloat = 10
    static let treeRow: CGFloat = 20
    static let treeGlyph: CGFloat = 12
    static let treeIn: CGFloat = 16
    static let treeIn2: CGFloat = 34
    static let treeTop: CGFloat = 10
    /// `.rules{margin-top:10px;gap:6px}`, `.rules .i{11px}`, the continuation `padding-left:17px`
    static let rulesTop: CGFloat = 10
    static let rulesGap: CGFloat = 6
    static let rulesGlyph: CGFloat = 11
    static let rulesIndent: CGFloat = 17
    /// The destination `.field{height:32px}` with a 20 pt plate
    static let destHeight: CGFloat = 32
    static let destPlate: CGFloat = 20
    /// `.badge{border-radius:5px;padding:0 5px;line-height:15px}`
    static let badgeRadius: CGFloat = 5
    static let badgePad: CGFloat = 5
    static let badgeLine: CGFloat = 15
    /// The switches card: `padding-top:10px;padding-bottom:10px`, `.optrow{height:30px;gap:9px}`,
    /// `.i{15px}`, `small{line-height:13px}`, second row `margin-top:6px`
    static let optPadV: CGFloat = 10
    static let optRow: CGFloat = 30
    static let optGap: CGFloat = 9
    static let optGlyph: CGFloat = 15
    static let optSmall: CGFloat = 13
    static let optSecond: CGFloat = 6
    /// `.pbar{height:6px;border-radius:3px}`, `margin-top:8px`, the file line `margin-top:7px`
    static let bar: CGFloat = 6
    static let barTop: CGFloat = 8
    static let fileTop: CGFloat = 7
    /// `.hr{margin:12px 0}`
    static let ruleGap: CGFloat = 12
    /// `.stopb{height:22px;padding:0 8px;gap:4px}`, `.i{10px}`
    static let stop: CGFloat = 22
    static let stopPad: CGFloat = 8
    static let stopGap: CGFloat = 4
    static let stopGlyph: CGFloat = 10
    /// `.linkb{gap:4px}`, `margin-top:8px`
    static let linkGap: CGFloat = 4
    static let linkTop: CGFloat = 8
}

// MARK: - Small shared pieces

/// `.st`: a row's state in the batch.
struct BatchPill: View {
    enum Tone { case ok, live, queued, none, error }
    let text: String
    let tone: Tone
    var glyph: String?
    var spinning = false

    var body: some View {
        let shape = Capsule()
        HStack(spacing: PhoneMetrics.pillGap) {
            if spinning {
                Spinner(size: PhoneMetrics.pillSpin, line: PhoneMetrics.pillSpinLine)
            } else if let glyph {
                Image(systemName: glyph).font(BrowserMetrics.symbol(PhoneMetrics.pillGlyph, weight: .semibold))
            }
            Text(text).lineLimit(1)
        }
        .font(Theme.Typography.system(Theme.Typography.caption,
                                      weight: tone == .none ? Theme.Typography.weightRegular
                                                            : Theme.Typography.weightSemibold))
        .foregroundStyle(ink)
        .padding(.horizontal, tone == .none ? 0 : PhoneMetrics.pillPad)
        .frame(height: PhoneMetrics.pill)
        .background(shape.fill(wash))
        .overlay(shape.strokeBorder(edge, lineWidth: Theme.Layout.stroke))
        .fixedSize()
    }

    private var ink: Color {
        switch tone {
        case .ok: Theme.Status.ok
        case .live: Theme.Accent.text
        case .queued: Theme.Text.secondary
        case .none: Theme.Text.tertiary
        case .error: Theme.Status.error
        }
    }
    private var wash: Color {
        switch tone {
        case .ok: Theme.Status.okWash
        case .live: Theme.Accent.wash
        case .queued: Theme.Surface.field
        case .none: .clear
        case .error: Theme.Status.errorWash
        }
    }
    private var edge: Color {
        switch tone {
        case .ok: Theme.Status.okEdge
        case .live: Theme.Accent.brandLine
        case .error: Theme.Status.errorEdge
        case .queued, .none: .clear
        }
    }
}

/// `.stopb`: Stop, on `--errorWash`. Stops between files; the file in flight finishes.
struct StopButton: View {
    @ObservedObject var model: LibraryModel
    /// Another job's Stop (a graded export); a phone transfer's by default.
    var action: (() -> Void)? = nil
    var isStopping: Bool? = nil
    var tip = "Stop after the file in progress; nothing is deleted mid-file"

    var body: some View {
        let stopping = isStopping ?? (model.transferBatch?.stopRequested == true)
        Button { if let action { action() } else { model.stopTransfer() } } label: {
            HStack(spacing: PhoneMetrics.stopGap) {
                Image(systemName: "stop.fill").font(BrowserMetrics.symbol(PhoneMetrics.stopGlyph))
                Text(stopping ? "Stopping…" : "Stop")
            }
            .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(stopping ? Theme.Text.tertiary : Theme.Status.error)
            .padding(.horizontal, PhoneMetrics.stopPad)
            .frame(height: PhoneMetrics.stop)
            .background(Capsule().fill(stopping ? Theme.Surface.field : Theme.Status.errorWash))
            .overlay(Capsule().strokeBorder(stopping ? Theme.Surface.hairline : Theme.Status.errorEdge,
                                            lineWidth: Theme.Layout.stroke))
            .fixedSize()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(stopping)
        .help(tip)
    }
}

/// Which MotionCam folder a row or tile is in (`DCIM`, `DOCUMENTS`), when the browser shows several at once:
/// mono, tertiary, in a hairline capsule — quiet enough to read past, there when it matters.
struct PhoneSourceTag: View {
    let text: String
    var small = false

    var body: some View {
        Text(text)
            .font(Theme.Typography.mono(small ? 8.5 : 9))
            .tracking(Theme.Typography.tracking(0.08, size: 9))
            .foregroundStyle(Theme.Text.tertiary)
            .padding(.horizontal, small ? 4 : 5)
            .frame(height: small ? 13 : 15)
            .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
            .fixedSize()
            .help("In \(text == "DCIM" ? "DCIM/MotionCam" : text == "DOCUMENTS" ? "Documents/MotionCam" : text) on the phone")
    }
}

/// `.linkb`: a `--text` semibold link with a glyph before or after it.
struct LinkButton: View {
    let title: String
    var lead: String?
    var trail: String?
    var size: CGFloat = Theme.Typography.callout
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: PhoneMetrics.linkGap) {
                if let lead { Image(systemName: lead).font(BrowserMetrics.symbol(BrowserMetrics.linkGlyph)) }
                if !title.isEmpty { Text(title).lineLimit(1) }
                if let trail { Image(systemName: trail).font(BrowserMetrics.symbol(BrowserMetrics.linkGlyph)) }
            }
            .font(Theme.Typography.system(size, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(Theme.Accent.text)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// `.ghost`: a quiet header button.
struct GhostButton: View {
    let title: String
    let glyph: String
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: glyph)
                    .font(BrowserMetrics.symbol(BrowserMetrics.glyph))
                    .foregroundStyle(Theme.Accent.text)
                Text(title).foregroundStyle(Theme.Text.primary)
            }
            .font(Theme.Typography.system(Theme.Typography.callout))
            .padding(.horizontal, Theme.Space.s + Theme.Space.hair)
            .frame(height: BrowserMetrics.smallButton)
            .fieldWell(radius: Theme.Radius.control)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// `.pbar` and the dock's `.bar`: a `--brandLine` fill on a `--hairline` track.
struct ProgressTrack: View {
    let fraction: Double
    var height: CGFloat = PhoneMetrics.bar

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Surface.hairline)
                Capsule().fill(Theme.Accent.brandLine)
                    .frame(width: g.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Browser card

struct PhoneBrowserView: View {
    @ObservedObject var model: LibraryModel
    @State private var editingSource = false
    @State private var sourceDraft = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            crumbRow
            content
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
                 + "Remembered for this phone; “Use All Camera Folders” in ⋯ undoes it.")
        }
    }

    // MARK: header

    /// `.bhead`: where the phone is attached, its name, what this folder holds, then Select all and Deselect.
    private var header: some View {
        let device = model.selectedDevice
        let transport = (model.selectedPhone ?? "").contains(":") ? "Network" : "USB"
        // The library header's layout (`HeaderRows`): one row while it fits, the buttons below when not.
        return HeaderRows(spacing: Theme.Space.l, rowGap: Theme.Space.s, titleFloor: BrowserMetrics.titleFloor) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Direct attached · \(transport) · serial \(model.selectedPhone ?? "—")")
                    .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightSemibold))
                    .tracking(Theme.Typography.tracking(Theme.Typography.trackingEyebrow, size: Theme.Typography.caption))
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.Text.tertiary)
                    .lineLimit(1)
                    .frame(height: BrowserMetrics.eyebrowLine)
                Text(device.map(LibraryModel.phoneName) ?? "Phone")
                    .font(Theme.Typography.system(Theme.Typography.title, weight: BrowserMetrics.titleWeight))
                    .tracking(Theme.Typography.tracking(Theme.Typography.trackingDisplay, size: Theme.Typography.title))
                    .foregroundStyle(Theme.Text.primary)
                    .lineLimit(1)
                    .frame(height: BrowserMetrics.titleLine)
            }

            meta
                .font(Theme.Typography.system(Theme.Typography.body))
                .foregroundStyle(Theme.Text.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.bottom, BrowserMetrics.metaDrop)

            HStack(spacing: Theme.Space.s) {
                if model.phoneLoading { Spinner() }
                GhostButton(title: "Select all", glyph: "checkmark", help: "Select every clip in this folder (⌘A)") {
                    model.selectAllClips()
                }
                GhostButton(title: "Deselect", glyph: "xmark", help: "Clear the selection (Esc)") {
                    model.clearSelection()
                }
                GhostButton(title: model.phoneThumbJob?.running == true ? "Fetching…" : "Thumbnails",
                            glyph: "photo.stack",
                            help: "Pull missing clips and make their thumbnails") {
                    model.requestPhoneThumbnails()
                }
                .disabled(model.phoneThumbnailCandidates.isEmpty || model.offloadRunning)
                moreMenu
            }
            .padding(.bottom, BrowserMetrics.pagerDrop)
        }
        .padding(.horizontal, BrowserMetrics.headSide)
        .padding(.top, BrowserMetrics.headTop)
    }

    /// `.bmeta`: how many clips this folder holds and their size, and what is new since the last receipt.
    /// MotionCam's figures are MotionCam's alone; the stock source, when it is in view, is its own clause.
    private var meta: Text {
        let clips = model.phoneVisibleRecordings
        let tally = PhoneGallery.tally(model.phoneVisibleClips)
        var t = Text("\(clips.count)").fontWeight(.semibold).foregroundStyle(Theme.Text.primary)
            + Text(" clip\(clips.count == 1 ? "" : "s") · \(model.bytes(tally.motionCamBytes))")
        if model.phoneShowingCombined {
            // Where they are, so a second folder is never a secret: "7 in DCIM · 22 in Documents".
            let roots = model.phoneCurrentRoots
            let parts = roots.map { root -> String in
                let n = clips.filter { AndroidOffload.sourceRoot(for: $0.path, in: roots) == root }.count
                return "\(n) in \(AndroidOffload.sourceName(root))"
            }
            t = t + Text(" · " + parts.joined(separator: " · "))
        } else {
            t = t + Text(" in this folder")
        }
        if model.phoneStockIncluded, tally.stock > 0 {
            t = t + Text(" · ") + Text("\(tally.stock)").fontWeight(.semibold).foregroundStyle(Theme.Text.primary)
                + Text(" stock (\(tally.stockVideos) video · \(tally.stockStills) still\(tally.stockStills == 1 ? "" : "s"))")
        }
        if model.phoneStockEnabledHere, let error = model.phoneStockError {
            t = t + Text(" · ") + Text("Stock camera: \(error)").foregroundStyle(Theme.Status.warning)
        }
        if let warning = model.phoneListingWarning {
            t = t + Text(" · ") + Text(warning).foregroundStyle(Theme.Status.warning)
        }
        if let serial = model.selectedPhone, let fresh = model.phoneNew[serial], fresh.count > 0 {
            t = t + Text(" · ") + Text(model.newSinceText(fresh)).foregroundStyle(Theme.Accent.text)
        }
        return t
    }

    /// `.ib` ⋯: the folder tools the old header carried.
    private var moreMenu: some View {
        Menu {
            Button("Re-read This Folder") { model.reloadPhoneFolder() }
            if model.phoneStockEnabledHere, let serial = model.selectedPhone {
                Button("Re-read the Camera Roll") { model.refreshPhoneStock(for: serial) }
                    .disabled(model.phoneStockLoading)
            }
            Button("Up One Folder") { model.phoneUp() }.disabled(!model.phoneCanGoUp)
            Divider()
            Button("Source Folder…") { sourceDraft = model.phoneCurrentRoot; editingSource = true }
            if model.phoneHasChosenRoot, let serial = model.selectedPhone {
                Button("Use All Camera Folders") { model.useAllPhoneRoots(for: serial) }
            }
            Button("Show Receipts in Finder") { model.revealReceipts() }
        } label: {
            Image(systemName: "ellipsis")
                .font(BrowserMetrics.symbol(BrowserMetrics.glyph, weight: .semibold))
                .foregroundStyle(Theme.Text.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: BrowserMetrics.smallButton, height: BrowserMetrics.smallButton)
        .fieldWell(radius: Theme.Radius.control)
        .fixedSize()
        .help("Re-read the folder, go up, or change the phone's source folder")
    }

    // MARK: crumb

    /// `.filters` as `.crumb`s: the folder's path from the phone's storage, and the selection's size.
    private var crumbRow: some View {
        let crumbs = model.phoneBrowserCrumbs
        let chosen = model.phoneSelectedEntries
        return HStack(spacing: Theme.Space.xs) {
            Image(systemName: "smartphone")
                .font(BrowserMetrics.symbol(BrowserMetrics.sortGlyph))
                .foregroundStyle(Theme.Text.tertiary)
            ForEach(Array(crumbs.enumerated()), id: \.element) { i, crumb in
                if i > 0 {
                    Image(systemName: "chevron.right")
                        .font(BrowserMetrics.symbol(BrowserMetrics.sortGlyph))
                        .foregroundStyle(Theme.Text.tertiary)
                }
                let last = i == crumbs.count - 1
                let reachable = model.phoneReachable(crumb.path)
                Button { model.openPhoneFolder(crumb.path) } label: {
                    Text(crumb.name)
                        .fontWeight(last ? .semibold : .regular)
                        .foregroundStyle(last ? Theme.Text.primary : Theme.Text.secondary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(!reachable || last)
                .help(crumb.path == LibraryModel.phoneCombined ? "Every MotionCam and Blackmagic Camera folder on the phone, together"
                      : reachable ? "Open \(crumb.name)" : "Above the source folder; change it from ⋯ to browse here")
            }
            Spacer(minLength: Theme.Space.m)
            if model.phoneHasManyRoots || model.phoneStockEnabledHere { sourcePicker }
            (Text("\(chosen.count) of \(model.phoneVisibleClips.count) selected")
                .fontWeight(.semibold).foregroundStyle(Theme.Accent.text)
             + Text(chosen.isEmpty ? "" : " · \(model.bytes(chosen.reduce(0) { $0 + $1.size }))"))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
        .font(Theme.Typography.system(Theme.Typography.callout))
        .foregroundStyle(Theme.Text.secondary)
        .frame(height: BrowserMetrics.filtersHeight)
        .padding(.horizontal, BrowserMetrics.headSide)
        .padding(.top, BrowserMetrics.filtersTop)
    }

    /// `ALL · DCIM · DOCUMENTS ┊ STOCK`: which MotionCam folder the browser shows, and whether the phone's own
    /// camera roll is listed with it. All is the default and is always one click away; a single folder is a
    /// filter, not a different place to have to find. STOCK (only when the phone has the source switched on)
    /// is a separate switch: lit, the stock items are rows of the MotionCam home view, tagged STOCK.
    private var sourcePicker: some View {
        let roots = model.phoneCurrentRoots
        let here = AndroidOffload.sourceRoot(for: model.phoneFolder, in: roots)
        let counts = model.selectedPhone.map { model.phoneClipFiles[$0] ?? [] } ?? []
        return HStack(spacing: 2) {
            if model.phoneHasManyRoots {
                chip("All", count: nil, on: model.phoneShowingCombined) { model.openPhoneFolder(LibraryModel.phoneCombined) }
                    .help("Every MotionCam and Blackmagic Camera folder on the phone, together")
                ForEach(roots, id: \.self) { root in
                    let n = counts.filter { AndroidOffload.sourceRoot(for: $0.path, in: roots) == root }.count
                    chip(AndroidOffload.sourceLabel(root), count: n, on: here == root && !model.phoneShowingCombined) {
                        model.openPhoneFolder(root)
                    }
                    .help("Only \(root)")
                }
            } else if let root = roots.first {
                chip(model.phoneHomeName, count: counts.count, on: model.phoneAtHome) { model.openPhoneHome() }
                    .help("The phone’s \(model.phoneHomeName) folder (\(root))")
            }
            if model.phoneStockEnabledHere {
                Rectangle().fill(Theme.Surface.hairline).frame(width: Theme.Layout.stroke, height: 12)
                    .padding(.horizontal, 3)
                stockChip
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.Surface.field))
        .fixedSize()
    }

    /// `STOCK 14`: the stock source in or out of the view. A spinner while MediaStore is asked, a warning
    /// glyph when it could not answer (the reason is in the header).
    private var stockChip: some View {
        let items = model.phoneStockItemsHere
        let on = model.phoneStockIncluded
        return Button { model.togglePhoneStockSource() } label: {
            HStack(spacing: 4) {
                Text("STOCK")
                if model.phoneStockLoading {
                    Spinner(size: 8, line: 1.2)
                } else if model.phoneStockError != nil {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.Status.warning)
                } else if model.phoneStockListing[model.selectedPhone ?? ""] != nil {
                    Text("\(items.count)").foregroundStyle(on ? Theme.Text.secondary : Theme.Text.tertiary)
                }
            }
            .font(Theme.Typography.mono(9.5))
            .tracking(Theme.Typography.tracking(0.08, size: 9.5))
            .foregroundStyle(on ? Theme.Text.primary : Theme.Text.tertiary)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(on ? Theme.Accent.selection : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(on ? "Stock camera (DCIM/Camera) is listed with the other cameras — click to hide it"
                 : "List the phone’s own camera roll (DCIM/Camera) here, tagged STOCK · copy only")
    }

    private func chip(_ title: String, count: Int?, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title.uppercased())
                if let count { Text("\(count)").foregroundStyle(on ? Theme.Text.secondary : Theme.Text.tertiary) }
            }
            .font(Theme.Typography.mono(9.5))
            .tracking(Theme.Typography.tracking(0.08, size: 9.5))
            .foregroundStyle(on ? Theme.Text.primary : Theme.Text.tertiary)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(on ? Theme.Accent.selection : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: content

    @ViewBuilder
    private var content: some View {
        if let error = model.phoneError {
            VStack(spacing: Theme.Space.m) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(Theme.Status.warning)
                Text("Cannot read the phone")
                    .font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightSemibold))
                    .foregroundStyle(Theme.Text.primary)
                Text(error)
                    .font(Theme.Typography.mono(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                GhostButton(title: "Try Again", glyph: "arrow.clockwise") {
                    model.discoverPhones(force: true)
                    model.reloadPhoneFolder()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.phoneLoading && model.phoneEntries.isEmpty {
            VStack(spacing: Theme.Space.s) {
                Spinner()
                Text("Reading \(model.phoneFolderTitle)…")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.phoneVisible.isEmpty {
            Text(model.search.isEmpty ? "No clips or folders here" : "Nothing matches “\(model.search)”")
                .font(Theme.Typography.system(Theme.Typography.body))
                .foregroundStyle(Theme.Text.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.mode == .grid {
            PhoneGrid(model: model).padding(.top, BrowserMetrics.tableTop - GridMetrics.top)
        } else {
            PhoneOffloadTable(model: model)
        }
    }
}

// MARK: - Table

struct PhoneOffloadTable: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.phoneVisible, id: \.path) { entry in
                        if entry.isDirectory { folderRow(entry) } else { clipRow(entry) }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, BrowserMetrics.tableSide)
        .padding(.top, BrowserMetrics.tableTop)
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: PhoneMetrics.check)
            column("Name", sort: .file, width: nil, lead: PhoneMetrics.nameLead)
            column("Shot", sort: .shot, width: PhoneMetrics.shot)
            column("Lens", width: PhoneMetrics.lens)
            column("Duration", width: PhoneMetrics.duration, trailing: true)
            column("fps", width: PhoneMetrics.fps, trailing: true)
            column("Size", sort: .size, width: PhoneMetrics.size, trailing: true)
            column("This batch", width: PhoneMetrics.batch, lead: PhoneMetrics.batchLead)
        }
        .frame(height: PhoneMetrics.head)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke) }
    }

    @ViewBuilder
    private func column(_ title: String, sort: SortKey? = nil, width: CGFloat?, trailing: Bool = false,
                        lead: CGFloat = BrowserMetrics.cellPad) -> some View {
        let on = sort != nil && model.sortKey == sort
        let label = HStack(spacing: BrowserMetrics.headGap) {
            Text(title.uppercased())
            if on {
                Image(systemName: model.sortAscending ? "arrow.up" : "arrow.down")
                    .font(BrowserMetrics.symbol(BrowserMetrics.sortGlyph, weight: .semibold))
            }
        }
        .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
        .tracking(Theme.Typography.tracking(Theme.Typography.columnTracking, size: Theme.Typography.micro))
        .foregroundStyle(on ? Theme.Accent.text : Theme.Text.tertiary)
        .lineLimit(1)
        .padding(.leading, lead)
        .padding(.trailing, BrowserMetrics.cellPad)
        .frame(width: width, alignment: trailing ? .trailing : .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        if let sort {
            Button { model.toggleSort(sort) } label: { label }
                .buttonStyle(.plain)
                .help("Sort by \(title.lowercased())")
        } else {
            label
        }
    }

    // MARK: rows

    private func folderRow(_ e: AndroidOffload.RemoteEntry) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: PhoneMetrics.check)
            Group {
                if model.phoneShowingCombined, let source = model.phoneSourceLabel(for: e.path) {
                    // The tag only while the name keeps room beside it; a narrow table drops it, never the name.
                    ViewThatFits(in: .horizontal) {
                        folderName(e, source: source)
                        folderName(e, source: nil)
                    }
                } else {
                    folderName(e, source: nil)
                }
            }
            .padding(.horizontal, BrowserMetrics.cellPad)
            .frame(maxWidth: .infinity, alignment: .leading)
            cell(LibraryModel.dateFmt.string(from: e.date), PhoneMetrics.shot + PhoneMetrics.lens)
            Color.clear.frame(width: PhoneMetrics.duration + PhoneMetrics.fps + PhoneMetrics.size)
            HStack(spacing: PhoneMetrics.linkGap) {
                Text("Open")
                Image(systemName: "chevron.right").font(BrowserMetrics.symbol(BrowserMetrics.linkGlyph))
            }
            .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(Theme.Accent.text)
            .padding(.leading, PhoneMetrics.batchLead)
            .frame(width: PhoneMetrics.batch, alignment: .leading)
        }
        .font(Theme.Typography.system(Theme.Typography.callout))
        .frame(height: Theme.Layout.phoneRow)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke) }
        .contentShape(Rectangle())
        .onTapGesture { model.openPhoneFolder(e.path) }
        .help("Open \(e.name)")
    }

    private func clipRow(_ e: AndroidOffload.RemoteEntry) -> some View {
        let chosen = model.phoneSelection.contains(model.phoneId(e.path))
        let isNew = model.selectedPhone.flatMap { model.phoneNew[$0] }?.paths.contains(e.path) == true
        let local = model.localClip(for: e)
        let state = model.transferBatch.flatMap { $0.serial == model.selectedPhone ? $0.state(of: e.path) : nil }
        let done: Bool = {
            if case .copied = state { return true }
            if case .skipped = state { return true }
            return false
        }()
        return HStack(spacing: 0) {
            Button { model.phoneClick(e, command: true) } label: {
                checkbox(chosen).frame(width: PhoneMetrics.check, height: Theme.Layout.phoneRow).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(chosen ? "Leave out of the batch" : "Add to the batch")

            Group {
                if model.phoneShowingCombined, let source = model.phoneSourceLabel(for: e.path) {
                    ViewThatFits(in: .horizontal) {
                        clipName(e, done: done, isNew: isNew, local: local, source: source)
                        clipName(e, done: done, isNew: isNew, local: local, source: nil)
                    }
                } else {
                    clipName(e, done: done, isNew: isNew, local: local, source: nil)
                }
            }
            .padding(.horizontal, BrowserMetrics.cellPad)
            .frame(maxWidth: .infinity, alignment: .leading)

            if let item = e.stock {
                // MediaStore's facts: the capture time, a video's length. No lens, and no frame rate or frame
                // count that MediaStore does not give — a still has neither, and a dash says so.
                cell(item.captureDate.map { InspectorFormat.time.string(from: $0) } ?? "—", PhoneMetrics.shot)
                cell("—", PhoneMetrics.lens)
                cell(item.duration.map { String(format: "%.1f s", $0) } ?? "—", PhoneMetrics.duration, trailing: true)
                cell("—", PhoneMetrics.fps, trailing: true)
            } else {
                cell(LibraryModel.phoneShotTime(e.name) ?? InspectorFormat.time.string(from: e.date), PhoneMetrics.shot)
                cell(LibraryModel.phoneLens(e.name) ?? "—", PhoneMetrics.lens)
                cell(local?.durationS.map { String(format: "%.1f s", $0) } ?? "—", PhoneMetrics.duration, trailing: true)
                cell(local?.fps.map { String(format: "%.2f", $0) } ?? "—", PhoneMetrics.fps, trailing: true)
            }
            cell(InspectorFormat.megabytes(e.size), PhoneMetrics.size, trailing: true)
            batchCell(state, chosen: chosen, stock: e.isStock)
                .padding(.leading, PhoneMetrics.batchLead)
                .frame(width: PhoneMetrics.batch, alignment: .leading)
        }
        .font(Theme.Typography.system(Theme.Typography.callout))
        .frame(height: Theme.Layout.phoneRow)
        .background(chosen ? Theme.Accent.selection : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke) }
        .contentShape(Rectangle())
        .onTapGesture { model.phoneClick(e, command: NSEvent.modifierFlags.contains(.command),
                                         shift: NSEvent.modifierFlags.contains(.shift)) }

        // A clip on the phone cannot be played in place, so a double-click fetches a temporary copy and
        // plays that. It reads as a preview because it is one: nothing is filed and nothing is deleted.
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.previewPhone(e) })
        .help(e.stock.map { "\(StockCamera.ownerLabel($0.ownerPackage)) · \($0.pictureText) · \($0.mime) — double-click to preview" }
              ?? "Double-click to preview this clip")
    }

    /// The folder's name, with its source tag when `source` is given. With a tag the name asks for room of
    /// its own, so `ViewThatFits` drops the tag before the name is squeezed out.
    private func folderName(_ e: AndroidOffload.RemoteEntry, source: String?) -> some View {
        HStack(spacing: PhoneMetrics.nameGap) {
            Image(systemName: "folder")
                .font(BrowserMetrics.symbol(PhoneMetrics.nameGlyph))
                .foregroundStyle(Theme.Accent.text)
            if let source {
                Text(e.name).foregroundStyle(Theme.Text.primary).lineLimit(1).truncationMode(.middle)
                    .frame(minWidth: 0, idealWidth: 80, maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                PhoneSourceTag(text: source)
            } else {
                Text(e.name).foregroundStyle(Theme.Text.primary).lineLimit(1).truncationMode(.middle)
            }
        }
    }

    /// The clip's name cell: glyph, name, tags, Preview. With `source`, the name asks for 120 pt of its own.
    private func clipName(_ e: AndroidOffload.RemoteEntry, done: Bool, isNew: Bool, local: Clip?,
                          source: String?) -> some View {
        HStack(spacing: PhoneMetrics.nameGap) {
                Image(systemName: e.isStill ? "photo" : "film")
                    .font(BrowserMetrics.symbol(PhoneMetrics.nameGlyph))
                    .foregroundStyle(Theme.Accent.text)
                if source != nil {
                    Text(e.name)
                        .foregroundStyle(done ? Theme.Text.secondary : Theme.Text.primary)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(minWidth: 0, idealWidth: 120, maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(1)
                } else {
                    Text(e.name)
                        .foregroundStyle(done ? Theme.Text.secondary : Theme.Text.primary)
                        .lineLimit(1).truncationMode(.middle)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                if let source { PhoneSourceTag(text: source) }
                if let item = e.stock { StockSourceTag(item: item) }
                if isNew { tag("New", ink: Theme.Accent.text, wash: Theme.Accent.wash).help("New since the last receipt") }
                if local != nil { tag("On disk", ink: Theme.Status.ok, wash: Theme.Status.okWash).help("Already in the library") }
                // The only way to look at a phone clip before committing it. It has to be visible: a
                // double-click nobody is told about is not an option, it is a secret.
                Button { model.previewPhone(e) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: model.phonePreviewFetching == e.name ? "hourglass" : "play.rectangle")
                        Text(model.phonePreviewFetching == e.name ? "Fetching" : "Preview")
                    }
                    .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightMedium))
                    .foregroundStyle(Theme.Accent.text)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.Accent.wash))
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .help("Preview this clip — it fetches a temporary copy; the phone keeps the original")
        }
    }

    private func cell(_ text: String, _ width: CGFloat, trailing: Bool = false) -> some View {
        Text(text)
            .monospacedDigit()
            .foregroundStyle(Theme.Text.secondary)
            .lineLimit(1)
            .padding(.horizontal, BrowserMetrics.cellPad)
            .frame(width: width, alignment: trailing ? .trailing : .leading)
    }

    /// `.cb` / `.cb.on`
    private func checkbox(_ on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: PhoneMetrics.boxRadius, style: .continuous)
        return ZStack {
            if on {
                shape.fill(Theme.Accent.fill)
                Image(systemName: "checkmark")
                    .font(BrowserMetrics.symbol(PhoneMetrics.boxGlyph, weight: .bold))
                    .foregroundStyle(Theme.Accent.onFill)
            } else {
                shape.strokeBorder(Theme.Control.controlEdge, lineWidth: PhoneMetrics.boxRing)
            }
        }
        .frame(width: PhoneMetrics.box, height: PhoneMetrics.box)
    }

    private func tag(_ text: String, ink: Color, wash: Color) -> some View {
        Text(text)
            .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(ink)
            .padding(.horizontal, Theme.Space.xs)
            .frame(height: GridMetrics.smallPill)
            .background(Capsule().fill(wash))
            .fixedSize()
    }

    /// "This batch": what the transfer reported for the row, or before a batch, what Start would do to it.
    @ViewBuilder
    private func batchCell(_ state: TransferBatch.RowState?, chosen: Bool, stock: Bool) -> some View {
        let offload = (model.transferBatch?.mode ?? model.transferMode) == .offload
        switch state {
        case .copied(let removed)?:
            // A stock copy is checked against MediaStore's size; it has no MD5 pass and is never removed.
            let verified = model.transferBatch?.verified == true && !stock
            BatchPill(text: removed ? "Verified · removed" : (verified ? "Verified · copied" : "Copied · size checked"),
                      tone: .ok, glyph: "checkmark")
        case .skipped?:
            BatchPill(text: "Already on disk", tone: .queued)
        case .failed(let note)?:
            BatchPill(text: offload ? "Failed · kept on phone" : "Failed", tone: .error, glyph: "exclamationmark.triangle")
                .help(note ?? "failed")
        case .pulling(let fraction)?:
            BatchPill(text: fraction.map { "Pulling · \(Int(($0 * 100).rounded(.down)))%" } ?? "Pulling",
                      tone: .live, spinning: true)
        case .queued?:
            BatchPill(text: "Queued", tone: .queued)
        case .notAttempted?:
            BatchPill(text: "Not attempted · stopped", tone: .queued)
        case nil:
            if chosen && !model.offloadRunning && stock && model.transferMode == .offload {
                // Picked, but Offload will not take it: said on the row, not discovered at Start.
                BatchPill(text: "Copy only", tone: .queued, glyph: "doc.on.doc")
                    .help("Stock camera items are copied, never deleted from the phone. Choose Copy to include it.")
            } else if chosen && !model.offloadRunning {
                BatchPill(text: model.transferMode == .offload ? "Will offload" : "Will copy", tone: .queued)
            } else {
                // Copy leaves every file on the phone, so only Offload has anything to say about the rest.
                BatchPill(text: model.transferMode == .offload || model.offloadRunning ? "Stays on phone" : "—",
                          tone: .none)
            }
        }
    }
}

// MARK: - The column: Mode, Destination, switches, the batch

struct PhoneOffloadColumn: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: InspectorMetrics.gap) {
                // The clip first, the batch under it: the same order as the library's inspector, because
                // it is the same question — what is this, and what am I about to do with it.
                PhonePreviewCard(model: model)
                PhoneClipCard(model: model)
                ModeCard(model: model)
                DestinationCard(model: model)
                OptionsCard(model: model)
                BatchCard(model: model)
            }
        }
        .scrollIndicators(.never)
    }
}

/// Mode: Copy or Offload, per batch, and the button that starts it. Offload goes through the
/// confirmation sheet, as before; Copy starts at once.
private struct ModeCard: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let chosen = model.phoneSelectedEntries
        let bytes = chosen.reduce(Int64(0)) { $0 + $1.size }
        let stock = chosen.filter(\.isStock).count
        let offload = model.transferMode == .offload
        // Stock in the selection makes it a Copy-only batch: Offload is not offered, and if it was already the
        // mode, Start says why it will not go rather than quietly doing half of it.
        let blocked = offload && stock > 0
        VStack(alignment: .leading, spacing: 0) {
            CardHead(title: "Mode") { HeadNote(text: stock > 0 ? "copy only · stock selected" : "per batch") }
            HStack(spacing: PhoneMetrics.modeGap) {
                tile(.copy, title: "Copy", glyph: "doc.on.doc", note: "Phone left untouched")
                tile(.offload, title: "Offload", glyph: "trash",
                     note: stock > 0 ? "Not for stock camera" : "Deletes from phone", unavailable: stock > 0)
            }
            Text(note(offload: offload, stock: stock, mixed: stock > 0 && stock < chosen.count))
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(blocked ? Theme.Status.warning : Theme.Text.secondary)
                .lineSpacing(PhoneMetrics.noteLine - Theme.Typography.caption - 2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, PhoneMetrics.noteTop)
            FillButton(title: blocked ? "Stock is copy only — choose Copy" : startLabel(count: chosen.count, stock: stock, bytes: bytes),
                       glyph: offload ? "trash" : "doc.on.doc",
                       dim: chosen.isEmpty || model.offloadRunning || blocked,
                       help: blocked ? "Stock camera items are never deleted from the phone; Offload cannot take them"
                           : offload ? "Copy, verify, then delete each file from the phone (asks first)"
                                     : "Copy the selected items; the phone keeps them") {
                guard !chosen.isEmpty, !model.offloadRunning, !blocked else { return }
                model.requestPhoneBatch(chosen, mode: model.transferMode)
            }
            .padding(.top, InspectorMetrics.rowTop)
            if model.offloadStatus.hasPrefix("Refusing") {
                Text(model.offloadStatus)
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Status.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.Space.xs)
            }
        }
        .inspectorCard()
    }

    private func startLabel(count: Int, stock: Int, bytes: Int64) -> String {
        if model.offloadRunning { return model.transferBatch?.mode == .offload ? "Offloading…" : "Copying…" }
        guard count > 0 else { return "Select clips to start" }
        let what: String
        if stock == 0 { what = "\(count) clip\(count == 1 ? "" : "s")" }
        else if stock == count { what = "\(count) stock item\(count == 1 ? "" : "s")" }
        else { what = "\(count) items" }
        let noun = "\(what) · \(model.bytes(bytes))"
        return model.transferMode == .offload ? "Offload \(noun)…" : "Copy \(noun)"
    }

    private func note(offload: Bool, stock: Int, mixed: Bool) -> String {
        if offload && stock > 0 {
            return "Stock camera items are copy only — the phone’s camera roll is never deleted from. "
                + "Choose Copy\(mixed ? ", or leave them out to offload the other clips" : "")."
        }
        if offload { return "A file is deleted from the phone only after its own pull verifies — size first, then MD5." }
        if stock > 0 {
            return "The phone is left as it is. Stock items file by capture day and join the library as STOCK."
        }
        return "The phone is left as it is. A file already on disk at the same size is skipped."
    }

    /// `.mode` / `.mode.on`. Offload chosen is the mockup's: `--errorWash` in a 1.5 pt `--error` edge, with
    /// "Destructive" notched into the edge. Copy chosen is the app's ordinary choice: `--wash` in `--brandLine`.
    /// `unavailable`: Offload with stock in the selection — dimmed and not clickable.
    private func tile(_ mode: AndroidOffload.Mode, title: String, glyph: String, note: String,
                      unavailable: Bool = false) -> some View {
        let on = model.transferMode == mode
        let destructive = mode == .offload
        let shape = RoundedRectangle(cornerRadius: PhoneMetrics.modeRadius, style: .continuous)
        let ink: Color = on ? (destructive ? Theme.Status.error : Theme.Accent.text) : Theme.Text.primary
        return Button { model.transferMode = mode } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Space.xs) {
                    Image(systemName: glyph)
                        .font(BrowserMetrics.symbol(PhoneMetrics.modeGlyph))
                        .foregroundStyle(on ? ink : Theme.Accent.text)
                    Text(title)
                        .font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightSemibold))
                        .foregroundStyle(ink)
                }
                Text(note)
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(on && destructive ? Theme.Status.error : Theme.Text.secondary)
                    .lineLimit(1)
                    .padding(.top, PhoneMetrics.modeSubTop)
            }
            .padding(.vertical, PhoneMetrics.modePadV)
            .padding(.horizontal, PhoneMetrics.modePadH)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: PhoneMetrics.modeHeight, alignment: .topLeading)
            .background(shape.fill(on ? (destructive ? Theme.Status.errorWash : Theme.Accent.wash) : Theme.Surface.field))
            .overlay(shape.strokeBorder(on ? (destructive ? Theme.Status.error : Theme.Accent.brandLine) : Theme.Surface.hairline,
                                        lineWidth: on ? PhoneMetrics.modeRing : Theme.Layout.stroke))
            .overlay(alignment: .topTrailing) {
                if destructive {
                    Text("DESTRUCTIVE")
                        .font(Theme.Typography.system(Theme.Typography.micro, weight: 700))
                        .tracking(Theme.Typography.tracking(PhoneMetrics.tagTracking, size: Theme.Typography.micro))
                        .foregroundStyle(Theme.Status.error)
                        .padding(.horizontal, PhoneMetrics.tagPad)
                        .frame(height: PhoneMetrics.tagHeight)
                        .background(RoundedRectangle(cornerRadius: PhoneMetrics.boxRadius).fill(Theme.Surface.card))
                        .offset(y: -PhoneMetrics.tagHeight / 2)
                        .padding(.trailing, PhoneMetrics.tagRight)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        // Not `.disabled`: that greys the tiles, and the mockup draws the batch's mode at full strength.
        .allowsHitTesting(!model.offloadRunning && !unavailable)
        .opacity(unavailable && !on ? 0.45 : 1)
        .help(unavailable ? "Stock camera items are copy only; take them out of the selection to offload"
              : destructive ? "Copy, verify size and MD5, then delete each file from the phone"
                            : "Copy and verify; the phone keeps its files")
    }
}

/// Destination: the folder, filed by shooting day, with a preview of where this batch lands and the rule.
private struct DestinationCard: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let dest = model.offloadDestinationURL
        let batch = model.transferBatch.flatMap { $0.serial == model.selectedPhone && $0.running ? $0 : nil }
        let files = batch.map { b in b.files.map { (name: $0.name, stock: b.stock[$0.path]) } }
            ?? model.phoneSelectedEntries.map { (name: $0.name, stock: $0.stock) }
        let plan = model.destinationPlan(for: files)
        let external = dest.path.hasPrefix("/Volumes/")
        VStack(alignment: .leading, spacing: 0) {
            CardHead(title: "Destination") { badge }
            Button { model.chooseOffloadDestination() } label: {
                HStack(spacing: Theme.Space.xs) {
                    Image(systemName: external ? "externaldrive" : "folder")
                        .font(BrowserMetrics.symbol(InspectorMetrics.fieldGlyph))
                        .foregroundStyle(Theme.Accent.text)
                        .frame(width: PhoneMetrics.destPlate, height: PhoneMetrics.destPlate)
                        .background(RoundedRectangle(cornerRadius: SidebarMetrics.plateRadius, style: .continuous)
                            .fill(Theme.Accent.wash))
                    Text(dest.lastPathComponent).foregroundStyle(Theme.Text.primary).lineLimit(1)
                    Text("\(model.destinationClipCount) clips · \(external ? "external" : "on this Mac")")
                        .foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(1)
                        .padding(.leading, Theme.Space.xxs)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(BrowserMetrics.symbol(InspectorMetrics.fieldGlyph))
                        .foregroundStyle(Theme.Accent.text)
                }
                .font(Theme.Typography.system(Theme.Typography.callout))
                .padding(.horizontal, InspectorMetrics.fieldPad)
                .frame(height: PhoneMetrics.destHeight)
                .fieldWell(radius: Theme.Radius.control)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!model.offloadRunning)
            .help("\(dest.path) — click to choose another folder")

            tree(dest: dest, plan: plan, batch: batch)
                .padding(.top, PhoneMetrics.treeTop)
            rules.padding(.top, PhoneMetrics.rulesTop)
        }
        .inspectorCard()
    }

    /// `.badge` in the accent: the rule's name.
    private var badge: some View {
        Text("Filed by shooting day")
            .font(Theme.Typography.system(Theme.Typography.micro, weight: 700))
            .tracking(Theme.Typography.tracking(PhoneMetrics.tagTracking, size: Theme.Typography.micro))
            .foregroundStyle(Theme.Accent.text)
            .padding(.horizontal, PhoneMetrics.badgePad)
            .frame(height: PhoneMetrics.badgeLine)
            .background(RoundedRectangle(cornerRadius: PhoneMetrics.badgeRadius).fill(Theme.Accent.wash))
            .overlay(RoundedRectangle(cornerRadius: PhoneMetrics.badgeRadius)
                .strokeBorder(Theme.Accent.brandLine, lineWidth: Theme.Layout.stroke))
            .fixedSize()
    }

    /// `.ftree`: the destination, the latest day already there, and each day this batch files into.
    private func tree(dest: URL, plan: DestinationPlan, batch: TransferBatch?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            treeRow(glyph: dest.path.hasPrefix("/Volumes/") ? "externaldrive" : "folder", text: dest.lastPathComponent + "/")
            if let day = dayNamedRoot(plan) {
                nestingCaution(day: day, dest: dest, plan: plan)
            }
            // The day already there is context for the days being added, not a target: it used to be
            // drawn as a bare folder row above them, so an empty selection read "Target: 20261127" for a
            // folder of 29 November clips. Only shown when there are days to compare it with, and said
            // out loud when it is.
            if !plan.folders.isEmpty, let previous = plan.previous {
                treeRow(glyph: "folder", text: previous + "/", indent: PhoneMetrics.treeIn, note: "last day there")
            }
            ForEach(plan.folders.prefix(3), id: \.name) { f in
                hotRow(f, filed: batch?.filed(in: f.name))
                HStack(spacing: Theme.Space.xxs) {
                    Text(f.pattern)
                    Text("× \(f.count) this batch").foregroundStyle(Theme.Text.tertiary)
                }
                .padding(.leading, PhoneMetrics.treeIn2)
                .frame(height: PhoneMetrics.treeRow)
            }
            if plan.folders.count > 3 {
                treeRow(glyph: "ellipsis", text: "\(plan.folders.count - 3) more days", indent: PhoneMetrics.treeIn)
            }
            if plan.undated > 0 {
                treeRow(glyph: "smartphone", text: "phone’s own path × \(plan.undated)", indent: PhoneMetrics.treeIn)
            }
            if plan.folders.isEmpty && plan.undated == 0 {
                Text("Select clips to see where they land")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
                    .padding(.leading, PhoneMetrics.treeIn)
                    .frame(height: PhoneMetrics.treeRow)
            }
        }
        .font(Theme.Typography.mono(Theme.Typography.caption))
        .foregroundStyle(Theme.Text.secondary)
        .lineLimit(1)
        .padding(.vertical, PhoneMetrics.treePadV)
        .padding(.horizontal, PhoneMetrics.treePadH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fieldWell(radius: PhoneMetrics.treeRadius)
    }

    private func treeRow(glyph: String, text: String, indent: CGFloat = 0, note: String? = nil) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: glyph).font(BrowserMetrics.symbol(PhoneMetrics.treeGlyph)).foregroundStyle(Theme.Accent.text)
            Text(text)
            if let note {
                Text(note)
                    .font(Theme.Typography.system(Theme.Typography.micro))
                    .foregroundStyle(Theme.Text.tertiary)
            }
        }
        .padding(.leading, indent)
        .frame(height: PhoneMetrics.treeRow)
    }

    /// A destination whose own name is a day folder, while there are days to file: the panel then reads
    /// as a target of that day ("20261127") for clips shot on another, and the day rule quietly buries
    /// them a level deeper — `20261127/20261129/`. Named, with the one click that undoes it.
    private func dayNamedRoot(_ plan: DestinationPlan) -> String? {
        let name = model.offloadDestinationURL.lastPathComponent
        guard !plan.folders.isEmpty, name.count == 8, name.allSatisfy(\.isNumber) else { return nil }
        return name
    }

    private func nestingCaution(day: String, dest: URL, plan: DestinationPlan) -> some View {
        let parent = dest.deletingLastPathComponent()
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "exclamationmark.triangle")
                    .font(BrowserMetrics.symbol(PhoneMetrics.treeGlyph))
                    .foregroundStyle(Theme.Status.warning)
                Text("Day inside a day — \(day)/\(plan.folders[0].name)/")
                    .foregroundStyle(Theme.Status.warning)
                    .lineLimit(1)
            }
            Button("Use \(parent.lastPathComponent) instead") { model.offloadDestination = parent.path }
                .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
                .foregroundStyle(Theme.Accent.text)
                .buttonStyle(.plain)
                .help("Set the destination to \(parent.path), so the day folders sit where they belong")
        }
        .padding(.leading, PhoneMetrics.treeIn)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hotRow(_ f: DestinationPlan.Folder, filed: Int?) -> some View {
        let state = f.exists ? (filed.map { "\($0) of \(f.count) filed" } ?? "adds \(f.count)")
                             : "new · " + (filed.map { "\($0) of \(f.count) filed" } ?? "\(f.count) to file")
        return HStack(spacing: Theme.Space.xs) {
            Image(systemName: f.exists ? "folder" : "folder.badge.plus")
                .font(BrowserMetrics.symbol(PhoneMetrics.treeGlyph))
                .foregroundStyle(Theme.Accent.text)
            Text(f.name + "/").foregroundStyle(Theme.Text.primary)
            Spacer(minLength: Theme.Space.xs)
            Text(state)
                .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
                .foregroundStyle(Theme.Accent.text)
        }
        .padding(.leading, PhoneMetrics.treeIn + PhoneMetrics.treePadH)
        .padding(.trailing, PhoneMetrics.treePadH)
        .frame(height: PhoneMetrics.treeRow)
        .background(Theme.Accent.wash)
        .padding(.horizontal, -PhoneMetrics.treePadH)
    }

    /// `.rules`: the filing rule in four lines (DateFolder.swift).
    private var rules: some View {
        VStack(alignment: .leading, spacing: PhoneMetrics.rulesGap) {
            rule {
                Text("260622_143012_VIDEO_23mm.mcraw").font(Theme.Typography.mono(Theme.Typography.micro))
                    .foregroundStyle(Theme.Text.primary)
                    + Text(" → ")
                    + Text("20260622/").font(Theme.Typography.mono(Theme.Typography.micro))
                    .foregroundStyle(Theme.Text.primary)
            }
            rule { Text("Day has a project folder → it keeps collecting") }
            Text("20260221 - Immersive Experience/")
                .font(Theme.Typography.mono(Theme.Typography.micro))
                .padding(.leading, PhoneMetrics.rulesIndent)
            rule { Text("Two projects on one day → plain date folder") }
            rule { Text("No date in the name → phone’s own path") }
            if model.phoneStockEnabledHere {
                // The same day folders, dated by MediaStore rather than by the name; no Stock/ root.
                rule { Text("Stock camera → its capture day; else Undated/") }
            }
        }
        .font(Theme.Typography.system(Theme.Typography.caption))
        .foregroundStyle(Theme.Text.secondary)
        .lineLimit(1)
    }

    private func rule(@ViewBuilder _ text: () -> Text) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: "chevron.right")
                .font(BrowserMetrics.symbol(PhoneMetrics.rulesGlyph))
                .foregroundStyle(Theme.Accent.text)
                .frame(width: PhoneMetrics.rulesGlyph)
            text()
        }
    }
}

/// The two switches: Verify with MD5 and Index after offload.
private struct OptionsCard: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let offload = model.transferMode == .offload
        let verb = offload ? "offload" : "copy"
        VStack(alignment: .leading, spacing: PhoneMetrics.optSecond) {
            option(glyph: "checkmark.shield", title: "Verify with MD5",
                   note: offload ? "after the size check · always on for Offload" : "after the size check, per file",
                   on: offload || model.copyVerifyHash, locked: offload) {
                model.copyVerifyHash.toggle()
            }
            .help(offload ? "Offload always verifies size and MD5 before deleting; there is no way to switch it off"
                          : "Hash both copies after the size check")
            option(glyph: "text.magnifyingglass", title: "Index after \(verb)",
                   note: "runs the indexer on \(model.offloadDestinationURL.lastPathComponent)",
                   on: model.offloadIndexAfter, locked: false) {
                model.offloadIndexAfter.toggle()
            }
            .help("Index the destination when the batch ends, so the clips appear in the library")
            Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
                .padding(.vertical, PhoneMetrics.optSecond)
            thumbnailRow
            Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
                .padding(.vertical, PhoneMetrics.optSecond)
            if let serial = model.selectedPhone {
                let on = model.isPhoneStockEnabled(serial)
                option(glyph: "camera", title: "Stock camera (DCIM/Camera)",
                       note: model.phoneStockStatus, on: on, locked: false) {
                    model.setPhoneStockEnabled(!on, for: serial)
                }
                .help(stockHelp(on: on, serial: serial))
            }
        }
        .padding(.vertical, PhoneMetrics.optPadV + Theme.Layout.stroke)
        .padding(.horizontal, InspectorMetrics.padH + Theme.Layout.stroke)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
    }

    /// "Fetch thumbnails": pulls each selected/visible clip once, decodes one frame and writes the tile
    /// JPEG. MCRAW needs the raw decoder, so this is deliberately an explicit, confirmable action rather
    /// than something the phone page does silently on every folder load.
    @ViewBuilder private var thumbnailRow: some View {
        VStack(alignment: .leading, spacing: PhoneMetrics.optGap) {
            HStack(spacing: PhoneMetrics.optGap) {
                Image(systemName: "photo.stack")
                    .font(BrowserMetrics.symbol(PhoneMetrics.optGlyph))
                    .foregroundStyle(Theme.Accent.text)
                    .frame(width: PhoneMetrics.optGlyph)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Fetch thumbnails")
                        .font(Theme.Typography.system(Theme.Typography.body))
                        .foregroundStyle(Theme.Text.primary)
                    Text(thumbnailNote)
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: Theme.Space.s)
                if let job = model.phoneThumbJob, job.running {
                    Text("\(job.done)/\(job.total)")
                        .font(Theme.Typography.mono(10))
                        .foregroundStyle(Theme.Text.secondary)
                        .monospacedDigit()
                    GhostButton(title: job.stopping ? "Stopping…" : "Stop", glyph: "stop.fill",
                                help: "Stop after the clip being fetched") {
                        model.stopPhoneThumbnails()
                    }
                    .disabled(job.stopping)
                } else {
                    GhostButton(title: fetchLabel, glyph: "arrow.down.circle",
                                help: "Pull missing clips and make their thumbnails") {
                        model.requestPhoneThumbnails()
                    }
                    .disabled(model.phoneThumbnailCandidates.isEmpty || model.offloadRunning)
                }
            }
            if let job = model.phoneThumbJob, job.running {
                ProgressTrack(fraction: job.total > 0 ? Double(job.done) / Double(job.total) : 0)
                if let current = job.current {
                    Text(current)
                        .font(Theme.Typography.mono(9.5))
                        .foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .padding(.top, PhoneMetrics.optSecond)
    }

    private func stockHelp(on: Bool, serial: String) -> String {
        var text = "List what the phone’s own camera app saved in DCIM/Camera — by MediaStore owner and type, never "
            + "MotionCam files — in this gallery, tagged STOCK. Copy files them by capture day into the destination "
            + "and catalogues them as STOCK. Copy only: nothing is ever deleted from the phone."
        if on, let listing = model.phoneStockListing[serial] {
            if let left = LibraryModel.stockLeftOut(listing) { text += "\n" + left }
            if listing.degraded {
                text += "\nThis phone does not say which app made each file (Android 9 or older): items are listed "
                    + "because they are in DCIM/Camera, marked “Unknown app”."
            }
        }
        if on, let error = model.phoneStockError { text += "\n" + error }
        return text
    }

    private var fetchLabel: String {
        let n = model.phoneThumbnailCandidates.count
        return n == 0 ? "All cached" : "Fetch \(n)"
    }

    private var thumbnailNote: String {
        if let job = model.phoneThumbJob {
            if job.running { return "decoding \(job.done) of \(job.total) · temporary copies removed" }
            return "Fetched \(job.saved) · \(job.failed) failed"
        }
        let n = model.phoneThumbnailCandidates.count
        return n == 0 ? "Every visible clip has a thumbnail"
                      : "pulls each clip once · temporary copies removed"
    }

    /// `.optrow`
    private func option(glyph: String, title: String, note: String, on: Bool, locked: Bool,
                        toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: PhoneMetrics.optGap) {
                Image(systemName: glyph)
                    .font(BrowserMetrics.symbol(PhoneMetrics.optGlyph))
                    .foregroundStyle(Theme.Accent.text)
                    .frame(width: PhoneMetrics.optGlyph)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(Theme.Typography.system(Theme.Typography.body))
                        .foregroundStyle(Theme.Text.primary)
                    Text(note)
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .frame(height: PhoneMetrics.optSmall)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                SwitchKnob(on: on)
            }
            .frame(height: PhoneMetrics.optRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!locked)
    }
}

/// The batch: in flight with Stop, or the last one's outcome, or with no batch yet, this phone's receipts.
private struct BatchCard: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let phone = model.selectedDevice.map(LibraryModel.phoneName) ?? "this phone"
        VStack(alignment: .leading, spacing: 0) {
            if let b = model.transferBatch, b.serial == model.selectedPhone {
                batch(b)
            } else {
                receiptsOnly
            }
            LinkButton(title: "All receipts for \(phone)", trail: "chevron.right",
                       help: "Open the folder of offload receipts (\(ReceiptStore.directory.path))") {
                model.revealReceipts()
            }
            .padding(.top, PhoneMetrics.linkTop)
        }
        .inspectorCard()
    }

    @ViewBuilder
    private func batch(_ b: TransferBatch) -> some View {
        let verb = b.mode == .offload ? "offloaded" : "copied"
        CardHead(title: b.running ? "In flight" : "Last batch") {
            if b.running { StopButton(model: model) }
            else if let r = b.report, r.stopped { HeadNote(text: "stopped") }
        }
        HStack {
            (Text("\(b.running ? b.done : b.landed) of \(b.files.count)").fontWeight(.semibold)
                .foregroundStyle(Theme.Text.primary) + Text(" \(verb)"))
            Spacer(minLength: Theme.Space.s)
            Text(model.bytesPair(b.doneBytes + (b.running ? b.currentBytes : 0), b.totalBytes))
                .foregroundStyle(Theme.Text.secondary)
        }
        .font(Theme.Typography.system(Theme.Typography.body).monospacedDigit())
        .foregroundStyle(Theme.Text.primary)
        .lineLimit(1)
        ProgressTrack(fraction: b.totalBytes > 0
                      ? Double(b.doneBytes + (b.running ? b.currentBytes : 0)) / Double(b.totalBytes)
                      : Double(b.done) / Double(max(1, b.files.count)))
            .padding(.top, PhoneMetrics.barTop)
        if b.running {
            Text("→ " + (b.currentName ?? "…"))
                .font(Theme.Typography.mono(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.tertiary)
                .lineLimit(1).truncationMode(.middle)
                .padding(.top, PhoneMetrics.fileTop)
            caption(b.stopRequested ? "Stopping after this file." : "Stop finishes the current file, then halts.")
        } else {
            caption(outcome(b))
                .padding(.top, PhoneMetrics.fileTop - Theme.Space.hair)
            if b.failed > 0 {
                caption(b.mode == .offload ? "\(b.failed) failed and stayed on the phone." : "\(b.failed) failed.",
                        tone: Theme.Status.error)
            }
        }
        Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
            .padding(.vertical, PhoneMetrics.ruleGap)
        if b.expectsReceipt {
            receiptRow(count: b.mode == .offload ? b.removed : b.landed - b.stockLanded,
                       verb: b.mode == .offload ? "removed from phone" : "copied",
                       note: b.receiptError.map { "not written: \($0)" } ?? (b.running ? "rewritten after every file" : "written"),
                       noteTone: b.receiptError == nil ? Theme.Text.tertiary : Theme.Status.error,
                       url: b.receiptURL)
        }
        if b.hasStock { stockRow(b).padding(.top, b.expectsReceipt ? PhoneMetrics.linkTop : 0) }
        if !b.running, let report = b.report {
            LinkButton(title: "Batch details", lead: "list.bullet", help: "Every file in the batch and what happened to it") {
                model.transferSummary = TransferSummary(origin: .browser, mode: b.mode, report: report,
                                                        stockOnly: !b.expectsReceipt)
            }
            .padding(.top, PhoneMetrics.linkTop)
        }
    }

    /// The stock part of a batch: how many landed in their day folders, and what cataloguing made of them.
    /// No receipt — receipts are MotionCam's, and the phone keeps every stock file.
    private func stockRow(_ b: TransferBatch) -> some View {
        let landed = b.stockLanded
        let note: String = {
            if b.running { return "filed by capture day · no receipt · phone unchanged" }
            if b.stockIndexing { return "indexing in the library…" }
            if let n = b.stockIndexed {
                var s = "\(n) in the library as STOCK"
                if b.stockIndexNew < n { s += " · \(b.stockIndexNew) new" }
                if b.stockIndexFailures > 0 { s += " · \(b.stockIndexFailures) not catalogued" }
                return s
            }
            return landed > 0 ? "filed by capture day · no receipt" : "nothing landed"
        }()
        return HStack(spacing: Theme.Space.s) {
            Image(systemName: "camera")
                .font(BrowserMetrics.symbol(InspectorMetrics.buttonGlyph))
                .foregroundStyle(Theme.Accent.text)
            VStack(alignment: .leading, spacing: 0) {
                (Text("Stock · ") + Text("\(landed)").fontWeight(.semibold) + Text(" of \(b.stockCount) copied"))
                    .font(Theme.Typography.system(Theme.Typography.callout))
                    .foregroundStyle(Theme.Text.primary)
                Text(note)
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(b.stockIndexFailures > 0 ? Theme.Status.warning : Theme.Text.tertiary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if b.stockIndexing { Spinner() } else { StockTag() }
        }
    }

    private func outcome(_ b: TransferBatch) -> String {
        var parts: [String] = []
        if let r = b.report, r.stopped { parts.append("Stopped: \(b.files.count - r.results.count) not attempted") }
        if let n = b.indexed { parts.append("indexed \(n) clip\(n == 1 ? "" : "s")") }
        else if b.landed > 0 { parts.append("filed under \(b.destination.lastPathComponent) by day") }
        return parts.isEmpty ? "Nothing was filed." : parts.joined(separator: " · ").capitalizedFirst
    }

    @ViewBuilder
    private var receiptsOnly: some View {
        let mine = model.selectedPhone.map(model.receipts(for:)) ?? []
        CardHead(title: "Receipts") {
            HeadNote(text: mine.isEmpty ? "none yet" : "\(mine.count) for this phone")
        }
        if let newest = mine.first {
            let r = newest.receipt
            receiptRow(count: r.mode == .offload ? r.deleted : r.copied,
                       verb: r.mode == .offload ? "removed from phone" : "copied",
                       note: "\(InspectorFormat.shortDate.string(from: r.createdAt)) · \(r.mode == .offload ? "Offload" : "Copy") to "
                           + (r.destination as NSString).lastPathComponent,
                       noteTone: Theme.Text.tertiary, url: newest.url, lead: "Last")
        } else {
            caption("No batch from this phone yet. Every batch writes a receipt, rewritten after each file.")
        }
    }

    private func receiptRow(count: Int, verb: String, note: String, noteTone: Color, url: URL?,
                            lead: String = "Receipt") -> some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "doc.text")
                .font(BrowserMetrics.symbol(InspectorMetrics.buttonGlyph))
                .foregroundStyle(Theme.Accent.text)
            VStack(alignment: .leading, spacing: 0) {
                (Text("\(lead) · ") + Text("\(count)").fontWeight(.semibold) + Text(" \(verb)"))
                    .font(Theme.Typography.system(Theme.Typography.callout))
                    .foregroundStyle(Theme.Text.primary)
                Text(note)
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(noteTone)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let url {
                // `#i-reveal`, drawn as the inspector's Reveal draws it.
                InspectorButton(title: "Reveal", glyph: "folder", help: "Show the receipt in Finder") {
                    model.revealReceipts(url)
                }
                .fixedSize()
            }
        }
    }

    private func caption(_ text: String, tone: Color = Theme.Text.tertiary) -> some View {
        Text(text)
            .font(Theme.Typography.system(Theme.Typography.caption))
            .foregroundStyle(tone)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Theme.Space.hair)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}



// MARK: - The clip, in the column

/// The phone clip under the hand, in the column where the library keeps the same thing: its picture at the
/// same height, its name and numbers under it, the same transport row, then what the phone reports about it.
///
/// There is no separate preview strip any more. A preview is not another screen — it is this card playing,
/// which is why it used to feel invented: the app already had a place for "the clip I am looking at".
private struct PhonePreviewCard: View {
    @ObservedObject var model: LibraryModel
    /// DirectLog and other movies go through ffmpeg; an MCRAW phone copy needs the raw decoder, because
    /// ffmpeg cannot read the container and used to leave the card on a black spinner.
    @StateObject private var player = MovieFrameStrip()
    @StateObject private var live = LivePlayerController()
    /// A stock photo's temporary copy, decoded upright. A still has nothing to play: no transport, no
    /// timeline, no look — the picture, and Close.
    @State private var still: NSImage?
    @State private var stillFailed = false

    private var playing: Clip? { model.phonePreviewClip }
    private var rawPreview: Bool { playing?.kind == .mcraw }
    private var stillPreview: Bool { playing?.kind == .still }
    private var pending: AndroidOffload.RemoteEntry? { model.phonePreviewPending }
    private var focus: AndroidOffload.RemoteEntry? { model.phoneFocusEntry }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHead(title: "Preview") { note }
            viewport
            identity.padding(.top, Theme.Space.xxs)
            transport.padding(.top, InspectorMetrics.stripTop)
        }
        .inspectorCard()
        // One player for the card, reopened when the clip it is about changes — the whole reason a switched
        // preview used to keep playing the old file.
        .onChange(of: playing?.path, initial: true) { _, _ in
            still = nil
            stillFailed = false
            guard let clip = playing else { player.stop(); live.stop(); return }
            if clip.kind == .still {
                player.stop(); live.stop()
                let path = clip.path
                Task {
                    let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                        guard let cg = PhoneGallery.stillImage(at: URL(fileURLWithPath: path)) else { return nil }
                        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                    }.value
                    guard playing?.path == path else { return }
                    still = image
                    stillFailed = image == nil
                }
                return
            }
            if clip.kind == .mcraw {
                player.stop()
                live.play(path: clip.path, width: clip.width, height: clip.height,
                          fps: clip.fps ?? 24, frameCount: clip.numFrames,
                          rotation: model.phonePreviewRotation, look: model.activeLook)
            } else {
                live.stop()
                player.open(path: clip.path, width: clip.width, height: clip.height,
                            rotation: model.phonePreviewRotation, fps: clip.fps ?? 24,
                            duration: clip.durationS ?? 0, look: model.phonePreviewLook)
            }
        }
        // A new look re-renders MCRAW phone previews through the same raw player; DirectLog bakes its
        // transform into the movie decoder, so its existing showLog reload handles it.
        .onChange(of: model.activeLook) { _, _ in
            guard let clip = playing, clip.kind == .mcraw else { return }
            live.play(path: clip.path, width: clip.width, height: clip.height,
                      fps: clip.fps ?? 24, frameCount: clip.numFrames,
                      rotation: model.phonePreviewRotation, look: model.activeLook)
        }
        // LOG / REC709 is a reload, not a filter on the decoded image: the transform is baked by ffmpeg.
        .onChange(of: model.showLog) { _, _ in
            guard let clip = playing, clip.kind == .movie, !clip.isStock else { return }
            player.open(path: clip.path, width: clip.width, height: clip.height,
                        rotation: model.phonePreviewRotation, fps: clip.fps ?? 24,
                        duration: clip.durationS ?? 0, look: model.phonePreviewLook)
        }
        .onDisappear { player.stop(); live.stop() }
    }

    /// `.ich` trailing: what the card is showing, in the same small voice the other cards use.
    private var note: some View {
        Text(pending != nil ? "fetching" : (playing != nil ? "temporary copy · phone untouched" : "on the phone"))
            .font(Theme.Typography.system(Theme.Typography.micro))
            .foregroundStyle(pending != nil ? Theme.Accent.text : Theme.Text.tertiary)
            .lineLimit(1)
    }

    @ViewBuilder private var viewport: some View {
        ZStack {
            Color.black
            if playing != nil {
                if stillPreview {
                    if let still {
                        Image(nsImage: still).resizable().aspectRatio(contentMode: .fit)
                    } else if stillFailed {
                        Text("The photo could not be read")
                            .font(Theme.Typography.system(Theme.Typography.caption))
                            .foregroundStyle(Theme.Status.error)
                            .padding(10)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else if rawPreview {
                    LivePreviewLayerView(displayLayer: live.displayLayer)
                        .allowsHitTesting(false)
                    if let failure = live.error {
                        DecoderFailureCard(message: failure)
                            .padding(Theme.Space.m)
                            .allowsHitTesting(false)
                    } else if live.isStarting {
                        ProgressView().controlSize(.small)
                    }
                } else if let image = player.frame {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else if let failure = player.failure {
                    Text(failure)
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Status.error)
                        .padding(10)
                } else {
                    ProgressView().controlSize(.small)
                }
            } else if let entry = focus {
                PhoneThumb(entry: entry, model: model, large: true)
            } else {
                Image(systemName: "iphone")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Theme.Surface.artMeta)
            }
            if let pending { waiting(pending) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: InspectorMetrics.playerHeight)
        .clipped()
    }

    /// The copy is still coming: whose clip, from where, and a way out.
    private func waiting(_ entry: AndroidOffload.RemoteEntry) -> some View {
        ZStack {
            Color.black.opacity(0.88)
            VStack(spacing: Theme.Space.s) {
                ProgressView().controlSize(.small)
                Text(entry.name)
                    .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightMedium))
                    .foregroundStyle(Color.white)
                    .lineLimit(1).truncationMode(.middle)
                Text("\(model.bytes(entry.size)) over adb — "
                     + (entry.isStill ? "shown when the copy lands" : "playing starts when the copy lands"))
                    .font(Theme.Typography.system(Theme.Typography.micro))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 18)
        }
    }

    private var identity: some View {
        let name = playing.map { ($0.path as NSString).lastPathComponent } ?? focus?.name
        let meta: String = {
            if let clip = playing {
                // A still is one picture: its size and type, never a duration or a frame count.
                if clip.kind == .still {
                    return ["STILL", clip.codec, "\(clip.width) × \(clip.height)", model.bytes(clip.fileSize)]
                        .compactMap { $0 }.joined(separator: " · ")
                }
                if clip.isStock {
                    return "\(InspectorFormat.duration(clip)) · \(clip.fps.map { String(format: "%.2f fps", $0) } ?? "— fps")"
                        + " · \(model.bytes(clip.fileSize))"
                }
                return "\(InspectorFormat.duration(clip)) · \(clip.numFrames) frames · \(model.bytes(clip.fileSize))"
            }
            if let entry = focus {
                let when = entry.stock.map { $0.captureDate.map(LibraryModel.dateFmt.string(from:)) ?? "undated" }
                    ?? LibraryModel.dateFmt.string(from: entry.date)
                return "\(model.bytes(entry.size)) · \(when)"
            }
            return ""
        }()
        return VStack(alignment: .leading, spacing: 0) {
            Text(name ?? "No clip selected")
                .font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightSemibold))
                .tracking(Theme.Typography.tracking(Theme.Typography.fileTracking, size: Theme.Typography.body))
                .foregroundStyle(name == nil ? Theme.Text.tertiary : Theme.Text.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if !meta.isEmpty {
                Text(meta)
                    .font(Theme.Typography.system(Theme.Typography.caption).monospacedDigit())
                    .foregroundStyle(Theme.Text.secondary)
                    .padding(.top, 2)
            }
            if player.finished {
                Text("End of clip")
                    .font(Theme.Typography.system(Theme.Typography.micro))
                    .foregroundStyle(Theme.Text.tertiary)
                    .padding(.top, 2)
            }
        }
    }

    /// `.strip`: play, stop, and the way out — the library's buttons, so the two columns agree.
    private var transport: some View {
        HStack(spacing: InspectorMetrics.stripGap) {
            if pending != nil {
                InspectorButton(title: "Cancel", glyph: "xmark",
                                help: "Stop waiting for the copy (Esc)") { model.closePhonePreview() }
            } else if stillPreview {
                InspectorButton(title: "Close", glyph: "xmark",
                                help: "Close the photo (Esc). The phone was never touched.") {
                    model.closePhonePreview()
                }
            } else if playing != nil {
                if rawPreview {
                    InspectorButton(title: live.isStarting ? "Loading" : (live.isPlaying ? "Pause" : "Play"),
                                    glyph: live.isStarting ? "hourglass" : (live.isPlaying ? "pause.fill" : "play.fill"),
                                    help: live.isPlaying ? "Pause the preview — the frame stays"
                                                         : "Play this clip from the start") {
                        live.togglePlayback()
                    }
                } else {
                    InspectorButton(title: player.playing ? "Pause" : (player.finished ? "Replay" : "Play"),
                                    glyph: player.playing ? "pause.fill" : (player.finished ? "arrow.clockwise" : "play.fill"),
                                    help: player.playing ? "Pause the preview — the frame stays"
                                                         : "Play this clip from the start") {
                        player.toggle()
                    }
                }
                InspectorButton(title: "Close", glyph: "xmark",
                                help: "Close the preview (Esc). The phone was never touched.") {
                    model.closePhonePreview()
                }
                // DirectLog only: a stock movie is the phone camera's own Rec.709 video, with no log to develop.
                if playing?.kind == .movie, playing?.isStock == false {
                    InspectorButton(title: model.showLog ? "LOG" : "REC709", glyph: "circle.lefthalf.filled",
                                    help: model.showLog
                                        ? "LOG: the flat image, as recorded. Press to develop it."
                                        : "REC709: \(model.colourLookName), the same transform the CST uses. "
                                          + "Press for the flat image.") {
                        model.showLog.toggle()
                    }
                    .frame(width: 86)
                }
            } else if focus?.isStill == true {
                InspectorButton(title: "View", glyph: "photo",
                                help: "Fetch a temporary copy of the photo and show it here") {
                    if let entry = focus { model.previewPhone(entry) }
                }
            } else {
                InspectorButton(title: "Play", glyph: "play.fill", dim: focus == nil,
                                help: focus == nil ? "Pick a clip first"
                                                   : "Fetch a temporary copy and play it here (⌘Y)") {
                    if let entry = focus { model.previewPhone(entry) }
                }
                .disabled(focus == nil)
                InspectorButton(glyph: "stop.fill", dim: true, help: "Nothing is playing") {}
                    .frame(width: InspectorMetrics.squareButton)
                    .disabled(true)
            }
            Spacer(minLength: 0)
        }
    }
}

/// `.ledger`: what the phone says about the focused clip. From the phone's own listing, and from the clip
/// itself once its copy has been indexed — the two are labelled apart, because they are not equally sure.
private struct PhoneClipCard: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let entry = model.phoneFocusEntry
        let clip = model.phonePreviewClip
        let local = entry.flatMap { model.localClip(for: $0) }
        VStack(alignment: .leading, spacing: 0) {
            CardHead(title: entry?.isStill == true ? "Still" : "Clip") { chips(entry: entry, local: local) }
            if let entry, let item = entry.stock {
                // What MediaStore says: the phone camera's facts, labelled as that, and nothing MotionCam-shaped.
                VStack(alignment: .leading, spacing: 0) {
                    row("Type", item.kind == .still ? "STILL · \(item.mime)" : "MOVIE · \(item.mime)")
                    row("Shot", item.captureDate.map { LibraryModel.dateFmt.string(from: $0) } ?? "—")
                    row("App", StockCamera.ownerLabel(item.ownerPackage) + (item.ownerConfident ? "" : " · not stated by the phone"))
                    row("Size", model.bytes(entry.size))
                    row("Picture", item.pictureText)
                    row("Duration", item.duration.map { String(format: "%.1f s", $0) } ?? "—")
                    row("Copies to", stockTarget(item))
                    row("On the phone", entry.path)
                }
                .padding(.top, InspectorMetrics.metaTop)
            } else if let entry {
                VStack(alignment: .leading, spacing: 0) {
                    row("Shot", LibraryModel.phoneShotTime(entry.name) ?? LibraryModel.dateFmt.string(from: entry.date))
                    row("Lens", LibraryModel.phoneLens(entry.name) ?? "—")
                    row("Size", model.bytes(entry.size))
                    row("Picture", picture(local: local, clip: clip))
                    row("Duration", duration(local: local, clip: clip))
                    row("Format", format(local: local, clip: clip))
                    row("Colour", colour(local: local, clip: clip))
                    row("On the phone", entry.path)
                }
                .padding(.top, InspectorMetrics.metaTop)
            } else {
                Text("Click a clip to see what the phone says about it.")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, InspectorMetrics.metaTop)
            }
        }
        .inspectorCard()
    }

    /// `20260314/` under the destination, as `StockCamera.copy` will file it.
    private func stockTarget(_ item: StockCamera.StockItem) -> String {
        let dest = model.offloadDestinationURL
        guard let target = StockCamera.target(for: item, in: dest) else { return "—" }
        return dest.lastPathComponent + "/" + target.deletingLastPathComponent().lastPathComponent + "/"
    }

    private func chips(entry: AndroidOffload.RemoteEntry?, local: Clip?) -> some View {
        HStack(spacing: Theme.Space.xs) {
            if entry?.isStock == true { StockTag(size: 8.5) }
            if entry == nil {
                Text("—").foregroundStyle(Theme.Text.tertiary)
            } else if local != nil {
                Text("On disk").foregroundStyle(Theme.Status.ok)
            } else {
                Text("On the phone").foregroundStyle(Theme.Text.tertiary)
            }
        }
        .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
        .lineLimit(1)
    }

    private func picture(local: Clip?, clip: Clip?) -> String {
        guard let c = [local, clip].compactMap({ $0 }).first(where: { $0.width > 0 }) else { return "—" }
        // The display matrix is only known once a copy has been read, so the size is labelled: stored until
        // then, turned after — the same distinction that made a squashed player possible.
        guard model.phonePreviewClip != nil else { return "\(c.width) × \(c.height) stored" }
        let turned = model.phonePreviewRotation % 180 != 0
        let w = turned ? c.height : c.width, h = turned ? c.width : c.height
        return "\(w) × \(h)" + (turned ? " · turned" : "")
    }

    private func duration(local: Clip?, clip: Clip?) -> String {
        guard let c = [local, clip].compactMap({ $0 }).first else { return "—" }
        let fps = c.fps.map { String(format: " · %.2f fps", $0) } ?? ""
        return "\(InspectorFormat.duration(c)) · \(c.numFrames) frames\(fps)"
    }

    private func format(local: Clip?, clip: Clip?) -> String {
        guard let c = local ?? clip else { return "not read yet — Play reads it" }
        let kind = c.format == .blackmagic ? "Blackmagic Camera movie" : c.kind == .movie ? "DirectLog movie" : "MCRAW container"
        guard let codec = c.codec else { return kind }
        return "\(Self.codecName(codec)) · \(kind)"
    }

    /// The container's fourcc reads as `cfhd`; the card says what people call it.
    private static func codecName(_ codec: String) -> String {
        switch codec.lowercased() {
        case "cfhd": return "CineForm"
        case "apv", "apv1": return "APV"
        case "apcn", "apch", "apcs", "apco", "ap4h", "ap4x": return "ProRes"
        case "hvc1", "hev1", "hevc": return "HEVC"
        case "avc1", "h264": return "H.264"
        default: return codec.uppercased()
        }
    }

    /// `colourBadge` needs both a space and a transfer; the container tags often name only one, and the one
    /// that matters for a phone recording is the transfer (the platform metadata is the only trustworthy
    /// source — an ARRI Log C3 file measures as `bt709`/`unknown` in the stream).
    private func colour(local: Clip?, clip: Clip?) -> String {
        guard let c = local ?? clip else { return "—" }
        // The transfer is what a phone recording is about ("ARRI Log C3"); the gamut rides along in the
        // container tags and is often wrong or absent. Name the transfer first.
        if let transfer = c.transfer { return transfer }
        if let badge = c.colourBadge { return badge }
        return c.colorSpace ?? "—"
    }

    /// `.ledger div{grid-template-columns:96px 1fr}`
    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
            Text(key)
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: InspectorMetrics.ledgerKey, alignment: .leading)
            Text(value)
                .foregroundStyle(Theme.Text.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(Theme.Typography.system(Theme.Typography.caption))
        .frame(height: InspectorMetrics.ledgerRow)
    }
}
