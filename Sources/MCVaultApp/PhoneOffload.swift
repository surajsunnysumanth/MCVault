import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The phone screen
//
// The column beside the phone's sheet (PhoneSheet.swift), set like the library's inspector: the viewfinder and
// what the phone says about the item in front, then where the batch lands, the switches and the batch itself,
// with Copy or Offload and its key pinned at the foot where the library keeps Send.
//
// Nothing here decides anything: Copy and Offload, the space check, the confirmation sheet, verification
// and the receipt are the model's (PhoneBrowser.swift) and `AndroidOffload`'s, as before.

/// The mockup's phone-screen literals.
enum PhoneMetrics {
    /// `.st{line-height:18px;padding:0 8px;gap:5px}`, `.st .i{11px}`, the spinner inside 10 / 1.5
    static let pill: CGFloat = 18
    static let pillPad: CGFloat = 8
    static let pillGap: CGFloat = 5
    static let pillGlyph: CGFloat = 11
    static let pillSpin: CGFloat = 10
    static let pillSpinLine: CGFloat = 1.5
    /// `.pbar{height:6px;border-radius:3px}`, `margin-top:8px`, the file line `margin-top:7px`
    static let bar: CGFloat = 6
    static let stopGap: CGFloat = 4
    static let stopGlyph: CGFloat = 10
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
            .font(Theme.Typography.system(12))
            .padding(.horizontal, 10)
            .fixedSize()
        }
        .buttonStyle(HWKeyStyle(tone: .reject, height: 24))
        .disabled(stopping)
        .hint(tip)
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
            .hint("In \(text == "DCIM" ? "DCIM/MotionCam" : text == "DOCUMENTS" ? "Documents/MotionCam" : text) on the phone")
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
                Text(title)
            }
            .font(Theme.Typography.system(12))
            .padding(.horizontal, 10)
            .fixedSize()
        }
        .buttonStyle(HWKeyStyle(height: 26))
        .hint(help)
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

// MARK: - The column: the clip, the batch, and the keys that start it

struct PhoneOffloadColumn: View {
    @ObservedObject var model: LibraryModel
    @StateObject private var clock = PlayClock()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    // The clip first, set as the library sets it, then where the batch goes.
                    PhonePreviewCard(model: model, clock: clock)
                    VStack(alignment: .leading, spacing: 18) {
                        PhoneClipCard(model: model, clock: clock)
                        // A batch in flight, or just done, is the news; before one, its receipts can wait.
                        if hasBatch { BatchCard(model: model) }
                        DestinationCard(model: model)
                        OptionsCard(model: model)
                        if !hasBatch { BatchCard(model: model) }
                    }
                    .padding(.horizontal, InspectorMetrics.side)
                    .padding(.top, 10)
                }
                .padding(.bottom, 18)
            }
            .scrollIndicators(.never)
            // Pinned, where the library keeps Send: the choice and the key that carries it out.
            ModeCard(model: model)
        }
    }

    private var hasBatch: Bool { model.transferBatch.map { $0.serial == model.selectedPhone } ?? false }
}

/// Copy or Offload, per batch, and the key that starts it. Offload goes through the confirmation sheet; Copy
/// starts at once.
private struct ModeCard: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let chosen = model.phoneSelectedEntries
        let bytes = chosen.reduce(Int64(0)) { $0 + $1.size }
        let stock = chosen.filter(\.isStock).count
        let offload = model.transferMode == .offload
        VStack(alignment: .leading, spacing: 9) {
            PhoneMarksRow(model: model)
            HStack(spacing: 0) {
                mode(.copy, title: "Copy", icon: .copy, help: "Copy and verify; the phone keeps its files")
                mode(.offload, title: "Offload", icon: .move, help: "Copy, verify size and MD5, then delete each file from the phone")
            }
            .padding(3)
            .screen()
            // Not `.disabled`: that greys the keys, and the batch's mode should read at full strength.
            .allowsHitTesting(!model.offloadRunning)
            Text(note(offload: offload, stock: stock))
                .font(Theme.Typography.system(12))
                .foregroundStyle(HW.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
            HStack(spacing: 8) {
                Button {
                    LibraryModel.log("click: phone \(offload ? "offload" : "copy")")
                    guard !chosen.isEmpty, !model.offloadRunning, !model.phoneDeleting else { return }
                    model.requestPhoneBatch(chosen, mode: model.transferMode)
                } label: {
                    HStack(spacing: 10) {
                        if model.offloadRunning { Spinner(size: 18, line: 2) } else { HWIconView(icon: .phoneToMac, size: 22, plain: true) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(startLabel(count: chosen.count, stock: stock))
                                .font(Theme.Typography.system(14, weight: Theme.Typography.weightMedium))
                            if !chosen.isEmpty, !model.offloadRunning {
                                Text(model.bytes(bytes)).font(Theme.Typography.mono(10.5)).opacity(0.85)
                            }
                        }
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(HWKeyStyle(tone: offload ? .reject : .main, on: offload, height: 44))
                .disabled(chosen.isEmpty || model.offloadRunning || model.phoneDeleting)
                .hint(offload ? "Copy, verify, then delete each file from the phone (asks first)"
                              : "Copy the selected items; the phone keeps them")
                PhoneDeleteButton(model: model)
            }
            if model.offloadStatus.hasPrefix("Refusing") {
                Text(model.offloadStatus)
                    .font(Theme.Typography.system(12))
                    .foregroundStyle(HW.reject)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, InspectorMetrics.side)
        .padding(.top, 11)
        .padding(.bottom, 12)
        .overlay(alignment: .top) { BodyRule() }
    }

    private func mode(_ mode: AndroidOffload.Mode, title: String, icon: HWIcon, help: String) -> some View {
        let on = model.transferMode == mode
        return Button { model.transferMode = mode } label: {
            HStack(spacing: 8) {
                HWIconView(icon: icon, size: 17)
                Text(title).font(Theme.Typography.system(13, weight: on ? Theme.Typography.weightMedium : Theme.Typography.weightRegular))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(HWKeyStyle(tone: !on ? .dark : mode == .copy ? .tileAdd : .tileRemove, height: 34))
        .hint(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func startLabel(count: Int, stock: Int) -> String {
        if model.offloadRunning { return model.transferBatch?.mode == .offload ? "Offloading…" : "Copying…" }
        guard count > 0 else { return "Select clips" }
        let noun = stock == 0 ? "clip" : stock == count ? "stock item" : "item"
        let what = "\(count) \(noun)\(count == 1 ? "" : "s")"
        return model.transferMode == .offload ? "Offload \(what)…" : "Copy \(what)"
    }

    private func note(offload: Bool, stock: Int) -> String {
        let wifi = model.phoneIsWireless ? "Connected over Wi-Fi; plug in the cable if copying is slow. " : ""
        if offload {
            return wifi + (model.phoneIsIPhone
                ? "Deletes from the phone. Each file is read twice and deleted only when both readings match, so it takes about twice as long as Copy."
                : "Deletes from the phone: each file goes only after its own copy verifies, size first, then MD5.")
                + (stock > 0 ? " This includes \(stock) from the phone’s own camera roll." : "")
        }
        if stock > 0 {
            return wifi + "The phone is left as it is. Stock items file by capture day and join the library as STOCK."
        }
        return wifi + "The phone is left as it is. A file already on disk at the same size is skipped."
    }
}

/// Where the batch lands: the folder, and each day it files into.
private struct DestinationCard: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let dest = model.offloadDestinationURL
        let batch = model.transferBatch.flatMap { $0.serial == model.selectedPhone && $0.running ? $0 : nil }
        let files = batch.map { b in b.files.map { (name: $0.name, stock: b.stock[$0.path]) } }
            ?? model.phoneSelectedEntries.map { (name: $0.name, stock: $0.stock) }
        let plan = model.destinationPlan(for: files)
        let external = dest.path.hasPrefix("/Volumes/")
        let volume = model.volumeName(forFolder: dest.path) ?? (external ? dest.pathComponents.dropFirst(2).first : nil) ?? Sidebar.bootVolume ?? ""
        Board(title: "Destination") {
            Button { model.chooseOffloadDestination() } label: {
                HStack(spacing: 10) {
                    DotPicture(rows: (external ? DotDevice.drive : .mac).rows, pitch: 2.2, colour: model.lineColour(volume)).frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dest.lastPathComponent).font(Theme.Typography.system(13, weight: Theme.Typography.weightMedium)).foregroundStyle(HW.ink)
                        Text("\(model.destinationClipCount) clips there").font(Theme.Typography.mono(10.5)).foregroundStyle(HW.lampDim)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("Change…").font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                }
                .padding(.horizontal, 12)
                .frame(height: 48)
                .litRow(false)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!model.offloadRunning)
            .hint("\(dest.path): click to choose another folder")
            if let day = dayNamedRoot(plan) { nestingCaution(day: day, dest: dest, plan: plan) }
            // The latest day already there is context for the days being added, so it is only shown beside them.
            if !plan.folders.isEmpty, let previous = plan.previous {
                line(.folder, previous, "last day there", dim: true)
            }
            ForEach(plan.folders.prefix(3), id: \.name) { f in
                let filed = batch?.filed(in: f.name)
                line(.folder, f.name, filed.map { "\($0) of \(f.count) filed" } ?? (f.exists ? "+\(f.count)" : "new, +\(f.count)"))
                    .hint("\(f.pattern) × \(f.count) in this batch")
            }
            if plan.folders.count > 3 { line(.more, "\(plan.folders.count - 3) more days", "") }
            if plan.undated > 0 { line(.phone, "The phone’s own path", "+\(plan.undated)") }
        } note: {
            Text(plan.folders.isEmpty && plan.undated == 0 ? "Filed by shooting day. Select clips to see where they land."
                                                          : "Filed by shooting day.")
                .hint(Hint(title: "How files are sorted", detail: rules))
        }
    }

    private func line(_ icon: HWIcon, _ name: String, _ state: String, dim: Bool = false) -> some View {
        HStack(spacing: 8) {
            HWIconView(icon: icon, size: 14, plain: true).foregroundStyle(dim ? HW.lampDim : HW.ink2)
            Text(name).font(Theme.Typography.mono(11.5)).foregroundStyle(dim ? HW.lampDim : HW.ink)
            Spacer(minLength: 6)
            Text(state).font(Theme.Typography.mono(11)).foregroundStyle(dim ? HW.lampDim : HW.add)
        }
        .lineLimit(1)
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .frame(height: 28)
        .overlay(alignment: .top) { ScreenRule() }
    }

    /// A destination whose own name is a day folder, while there are days to file: the day rule would bury them a
    /// level deeper, `20261127/20261129/`. Named, with the one click that undoes it.
    private func dayNamedRoot(_ plan: DestinationPlan) -> String? {
        let name = model.offloadDestinationURL.lastPathComponent
        guard !plan.folders.isEmpty, name.count == 8, name.allSatisfy(\.isNumber) else { return nil }
        return name
    }

    private func nestingCaution(day: String, dest: URL, plan: DestinationPlan) -> some View {
        let parent = dest.deletingLastPathComponent()
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                HWIconView(icon: .warn, size: 14, plain: true)
                Text("A day inside a day: \(day)/\(plan.folders[0].name)").font(Theme.Typography.system(12)).lineLimit(1)
            }
            .foregroundStyle(HW.amber)
            HWWordKey(title: "Use \(parent.lastPathComponent) instead",
                      help: "Set the destination to \(parent.path), so the day folders sit where they belong", height: 24) {
                model.offloadDestination = parent.path
            }
            .fixedSize()
        }
        .padding(.leading, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { ScreenRule() }
    }

    /// The filing rule (DateFolder.swift).
    private var rules: String {
        var out = ["260622_143012_VIDEO_23mm.mcraw goes into 20260622.",
                   "A day with one project folder, such as “20260221 - Immersive Experience”, keeps filling it.",
                   "Two projects on one day: a plain date folder.", "No date in the name: the phone’s own path."]
        if model.phoneStockEnabledHere { out.append("Stock camera: its capture day, or Undated.") }
        return out.joined(separator: "\n")
    }
}

private struct OptionsCard: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let offload = model.transferMode == .offload, iPhone = model.phoneIsIPhone
        Board(title: "Options") {
            option("Verify with MD5",
                   offload ? "Always on for Offload" : iPhone ? "Offload only; size is checked" : "After the size check",
                   first: true, on: offload || (!iPhone && model.copyVerifyHash), locked: offload || iPhone,
                   help: offload ? "Offload always verifies size and MD5 before deleting; there is no way to switch it off"
                                 : "Hash both copies after the size check") { model.copyVerifyHash.toggle() }
            option("Add to the library", "When the batch ends", on: model.offloadIndexAfter,
                   help: "Index \(model.offloadDestinationURL.lastPathComponent) when the batch ends, so the clips appear in the library") {
                model.offloadIndexAfter.toggle()
            }
            if let serial = model.selectedPhone {
                let on = model.isPhoneStockEnabled(serial)
                option(iPhone ? "Camera roll" : "Stock camera", model.phoneStockStatus, on: on, help: stockHelp(on: on, serial: serial)) {
                    model.setPhoneStockEnabled(!on, for: serial)
                }
            }
            thumbnails
        }
    }

    /// Pulls each selected or visible clip once and keeps one frame. MCRAW needs the raw decoder, so this is asked
    /// for, never done silently on every folder.
    @ViewBuilder private var thumbnails: some View {
        let job = model.phoneThumbJob, n = model.phoneThumbnailCandidates.count
        BoardRow(title: "Thumbnails", detail: thumbnailNote) {
            if let job, job.running {
                HWWordKey(title: job.stopping ? "Stopping…" : "Stop", tone: .reject, help: "Stop after the clip being fetched", height: 26) {
                    model.stopPhoneThumbnails()
                }
                .disabled(job.stopping)
            } else {
                HWWordKey(title: n == 0 ? "All here" : "Fetch \(n)", help: "Copy each missing clip once, keep one frame, and remove the copy", height: 26) {
                    model.requestPhoneThumbnails()
                }
                .disabled(n == 0 || model.offloadRunning)
            }
        }
        if let job, job.running {
            UsageDots(own: job.total > 0 ? Double(job.done) / Double(job.total) : 0, colour: HW.lamp)
                .padding(.horizontal, 13)
                .padding(.bottom, 11)
                .hint(job.current ?? "")
        }
    }

    private var thumbnailNote: String {
        if let job = model.phoneThumbJob {
            return job.running ? "\(job.done) of \(job.total) fetched" : "\(job.saved) fetched, \(job.failed) failed"
        }
        return model.phoneThumbnailCandidates.isEmpty ? "Every clip has one" : "Copies each clip once"
    }

    private func stockHelp(on: Bool, serial: String) -> String {
        var text = model.phoneIsIPhone
            ? "List the iPhone’s own photos and videos in this gallery, tagged STOCK. Copy files them by capture day into the "
                + "destination and catalogues them as STOCK. Offload does the same, then deletes each verified file. Needs the cable, with the iPhone unlocked."
            : "List what the phone’s own camera app saved in DCIM/Camera — by MediaStore owner and type, never "
            + "MotionCam files — in this gallery, tagged STOCK. Copy files them by capture day into the destination "
            + "and catalogues them as STOCK. Offload does the same, then deletes each verified file from the phone."
        if on, let listing = model.phoneStockListing[serial] {
            if let left = LibraryModel.stockLeftOut(listing) { text += "\n" + left }
            if listing.someInCloud { text += "\nThis iPhone uses iCloud Photos: anything it keeps only in iCloud is not listed." }
            if listing.degraded {
                text += "\nThis phone does not say which app made each file (Android 9 or older): items are listed "
                    + "because they are in DCIM/Camera, marked “Unknown app”."
            }
        }
        if on, let error = model.phoneStockError { text += "\n" + error }
        return text
    }

    private func option(_ title: String, _ detail: String, first: Bool = false, on: Bool, locked: Bool = false, help: String,
                        toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            BoardRow(title: title, detail: detail, first: first) { HWSwitch(on: on).opacity(locked ? 0.45 : 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!locked)
        .hint(help)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// The batch: in flight with Stop, or the last one's outcome, or with no batch yet, this phone's receipts.
private struct BatchCard: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let phone = model.selectedDevice.map(LibraryModel.phoneName) ?? "this phone"
        let b = model.transferBatch.flatMap { $0.serial == model.selectedPhone ? $0 : nil }
        Board(title: b.map { $0.running ? "In flight" : $0.report?.stopped == true ? "Last batch, stopped" : "Last batch" } ?? "Receipts") {
            if let b { batch(b) } else { receiptsOnly }
        } note: {
            HStack(spacing: 8) {
                if let b, !b.running, let report = b.report {
                    HWWordKey(title: "Batch details", help: "Every file in the batch and what happened to it", height: 26) {
                        model.transferSummary = TransferSummary(origin: .browser, mode: b.mode, report: report, stockOnly: !b.expectsReceipt)
                    }
                }
                HWWordKey(title: "All receipts", help: "Open the folder of offload receipts for \(phone) (\(ReceiptStore.directory.path))", height: 26) {
                    model.revealReceipts()
                }
            }
        }
    }

    @ViewBuilder
    private func batch(_ b: TransferBatch) -> some View {
        let verb = b.mode == .offload ? "offloaded" : "copied"
        let bytes = b.doneBytes + (b.running ? b.currentBytes : 0)
        BoardRow(title: "\(b.running ? b.done : b.landed) of \(b.files.count) \(verb)", detail: model.bytesPair(bytes, b.totalBytes), first: true) {
            if b.running { StopButton(model: model) }
        }
        VStack(alignment: .leading, spacing: 8) {
            UsageDots(own: b.totalBytes > 0 ? Double(bytes) / Double(b.totalBytes) : Double(b.done) / Double(max(1, b.files.count)),
                      colour: model.selectedPhone.map(model.phoneLineColour) ?? HW.lamp)
            if b.running {
                Text(b.currentName ?? "…").font(Theme.Typography.mono(10.5)).foregroundStyle(HW.ink2).lineLimit(1).truncationMode(.middle)
                Text(b.stopRequested ? "Stopping after this file." : "Stop finishes the current file first.").foregroundStyle(HW.lampDim)
            } else {
                Text(outcome(b)).foregroundStyle(HW.ink2)
                if b.failed > 0 {
                    Text(b.mode == .offload ? "\(b.failed) failed and stayed on the phone." : "\(b.failed) failed.").foregroundStyle(HW.reject)
                }
            }
        }
        .font(Theme.Typography.system(12))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 13)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        if b.expectsReceipt {
            receiptRow(title: "Receipt: \(b.mode == .offload ? "\(b.removed) removed" : "\(b.landed - b.stockLanded) copied")",
                       note: b.receiptError.map { "Not written: \($0)" } ?? (b.running ? "Rewritten after every file" : "Written"),
                       tone: b.receiptError == nil ? HW.lampDim : HW.reject, url: b.receiptURL)
        }
        if b.hasStock { stockRow(b) }
    }

    /// The stock part of a batch: how many landed in their day folders, and what cataloguing made of them.
    /// A Copy of stock writes no receipt, because the phone keeps every file; an Offload's is in the batch's own.
    private func stockRow(_ b: TransferBatch) -> some View {
        let landed = b.stockLanded
        let offload = b.mode == .offload
        let note: String = {
            if b.running { return offload ? "Each removed once verified" : "No receipt; phone unchanged" }
            if b.stockIndexing { return "Indexing in the library…" }
            if let n = b.stockIndexed {
                var s = "\(n) in the library"
                if b.stockIndexNew < n { s += ", \(b.stockIndexNew) new" }
                if b.stockIndexFailures > 0 { s += ", \(b.stockIndexFailures) not catalogued" }
                return s
            }
            return landed > 0 ? "Filed by capture day" + (offload ? "" : "; no receipt") : "Nothing landed"
        }()
        return BoardRow(title: "Stock: \(landed) of \(b.stockCount) copied", detail: note, tone: b.stockIndexFailures > 0 ? HW.amber : HW.lampDim) {
            if b.stockIndexing { Spinner() } else { StockTag() }
        }
    }

    private func outcome(_ b: TransferBatch) -> String {
        var parts: [String] = []
        if let r = b.report, r.stopped { parts.append("Stopped: \(b.files.count - r.results.count) not attempted") }
        if let n = b.indexed { parts.append("Indexed \(n) clip\(n == 1 ? "" : "s")") }
        else if b.landed > 0 { parts.append("Filed under \(b.destination.lastPathComponent) by day") }
        return parts.isEmpty ? "Nothing was filed." : parts.joined(separator: ". ") + "."
    }

    @ViewBuilder
    private var receiptsOnly: some View {
        let mine = model.selectedPhone.map(model.receipts(for:)) ?? []
        if let newest = mine.first {
            let r = newest.receipt
            receiptRow(title: "Last: \(r.mode == .offload ? "\(r.deleted) removed from phone" : "\(r.copied) copied")",
                       note: "\(InspectorFormat.shortDate.string(from: r.createdAt)) to \((r.destination as NSString).lastPathComponent)",
                       url: newest.url, first: true)
        } else {
            BoardRow(title: "None yet", detail: "Every batch writes one", first: true) {}
        }
    }

    private func receiptRow(title: String, note: String, tone: Color = HW.lampDim, url: URL?, first: Bool = false) -> some View {
        BoardRow(title: title, detail: note, tone: tone, first: first) {
            if let url {
                HWKey(icon: .folder, name: "Show the receipt in Finder", width: 34, height: 28) { model.revealReceipts(url) }
            }
        }
    }
}

// MARK: - The clip, in the column

/// The phone clip under the hand, where the library keeps the same thing: its picture at the same height and the
/// same keys under it. A preview is this card playing a temporary copy.
private struct PhonePreviewCard: View {
    @ObservedObject var model: LibraryModel
    let clock: PlayClock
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
            viewport
            if let clip = playing, clip.kind != .still { ruler(clip) }
            transport
                .padding(.horizontal, InspectorMetrics.side)
                .padding(.top, 10)
        }
        .onChange(of: frame, initial: true) { _, new in clock.frame = new }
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

    /// The frame on show, 0 with nothing playing.
    private var frame: Int {
        guard let clip = playing, clip.kind != .still else { return 0 }
        return rawPreview ? live.currentFrame : Int((player.position * (clip.fps ?? 24)).rounded())
    }

    private func ruler(_ clip: Clip) -> some View {
        let fps = clip.fps ?? 24, frames = max(clip.numFrames, Int((clip.durationS ?? 0) * fps))
        return DotRuler(frames: frames, fps: fps, position: frame, scrub: { if rawPreview { live.previewScrub($0) } }, seek: frames < 2 ? nil : { frame in
            if rawPreview { live.seek(to: frame) } else { player.seek(to: Double(frame) / fps) }
        })
        .padding(.horizontal, InspectorMetrics.side)
        .padding(.top, 10)
    }

    /// The viewfinder's corners: what the file is, whose picture this is, and how much of it there is.
    private var corners: (tl: String, tr: String, bl: String, br: String) {
        guard let entry = focus else { return (playing.map(InspectorFormat.formatLine) ?? "", "", "", "") }
        return (ClipFormat.short(entry.mediaFormat) + (entry.isStock ? " · STOCK" : ""),
                pending != nil ? "FETCHING" : playing != nil ? "TEMPORARY COPY" : "ON THE PHONE",
                entry.stock?.duration.map { String(format: "%.1f s", $0) } ?? "", model.bytes(entry.size))
    }

    private var viewport: some View {
        Viewfinder(corners: corners, guides: playing == nil && focus?.isStill != true) {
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
                    if let scrub = live.scrubPreview {
                        Image(nsImage: scrub).resizable().scaledToFit().allowsHitTesting(false)
                    }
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
                PhoneThumb(entry: entry, model: model, large: true).id(entry.path)
            }
            if let pending { waiting(pending) }
        }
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
                Text("\(model.bytes(entry.size)) over \(model.phoneIsWireless ? "Wi-Fi" : "USB") — "
                     + (entry.isStill ? "shown when the copy lands" : "playing starts when the copy lands"))
                    .font(Theme.Typography.system(Theme.Typography.micro))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 18)
        }
    }

    /// The library's row of keys: play in the colour of time, then stop, which also closes the preview.
    private var transport: some View {
        let still = focus?.isStill == true || stillPreview, open = playing != nil || pending != nil
        let running = rawPreview ? live.isPlaying : player.playing
        return HStack(spacing: 6) {
            if still {
                HWKey(icon: .still, name: "View the photo", help: "Fetch a temporary copy of the photo and show it here", cap: .round, iconSize: 16) {
                    if let entry = focus { model.previewPhone(entry) }
                }
                .disabled(open || focus == nil)
            } else {
                HWKey(icon: running ? .pause : player.finished && !rawPreview && playing != nil ? .refresh : .play, name: running ? "Pause" : "Play",
                      keys: playing == nil ? "⌘Y" : nil,
                      help: focus == nil && playing == nil ? "Pick a clip first" : playing == nil ? "Fetch a temporary copy and play it here"
                          : running ? "Pause on this frame" : "Play from this frame",
                      tone: .time, cap: .round, on: running, iconSize: 16) {
                    if playing == nil { if let entry = focus { model.previewPhone(entry) } }
                    else if rawPreview { live.togglePlayback() } else { player.toggle() }
                }
                .disabled(pending != nil || (playing == nil && focus == nil) || (rawPreview && live.isStarting))
            }
            HWKey(icon: .stop, name: pending != nil ? "Cancel" : "Close the preview", keys: "Esc",
                  help: pending != nil ? "Stop waiting for the copy" : open ? "The phone was never touched" : "Nothing is open",
                  cap: .round, iconSize: 14) { model.closePhonePreview() }
                .disabled(!open)
            Spacer(minLength: 2)
            // DirectLog only: a stock movie is the phone camera's own Rec.709 video, with no log to develop.
            if playing?.kind == .movie, playing?.isStock == false { LogSwitch(model: model, movie: true).fixedSize() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// What the phone says about the clip in front, and what the file itself says once a copy has been read: its name,
/// its figures, where it is, its flag, and the rest.
private struct PhoneClipCard: View {
    @ObservedObject var model: LibraryModel
    let clock: PlayClock

    var body: some View {
        if let entry = model.phoneFocusEntry {
            let local = model.localClip(for: entry), read = local ?? model.phonePreviewClip
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    ClipTitle(name: entry.name)
                    MonoLabel(text: kindLine(entry), size: 10, tracking: 0.1)
                }
                if entry.isStill { DotReadouts(items: readouts(entry, read)) }
                else { ClockReadouts(clock: clock, items: readouts(entry, read), fps: read?.fps ?? 24) }
                route(local)
                flags(entry)
                VStack(alignment: .leading, spacing: 0) { details(entry, read) }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .well()
            }
        } else {
            VStack(alignment: .leading, spacing: 7) {
                Text("Nothing selected").font(Theme.Typography.display(18)).foregroundStyle(HW.ink)
                Text("Click a clip or photo to see what the phone says about it. ⌘ or ⇧ adds more to the batch.")
                    .font(Theme.Typography.system(13)).foregroundStyle(HW.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }

    private func kindLine(_ entry: AndroidOffload.RemoteEntry) -> String {
        let when = entry.stock.map { $0.captureDate.map(LibraryModel.dateFmt.string(from:)) ?? "undated" }
            ?? LibraryModel.dateFmt.string(from: entry.date)
        let many = model.phoneSelectedEntries.count
        return (many > 1 ? "\(many) selected · " : "") + "\(model.bytes(entry.size)) · \(when)"
    }

    private func readouts(_ entry: AndroidOffload.RemoteEntry, _ read: Clip?) -> [Readouts.Item] {
        func item(_ value: String?, _ label: String) -> Readouts.Item {
            .init(value: value ?? "—", label: label, tone: value == nil ? .mute : .normal)
        }
        let size = item(String(format: "%.0f", Double(entry.size) / 1_000_000), "MB")
        if entry.isStill { return [item((entry.name as NSString).pathExtension.uppercased(), "Type"), size] }
        let seconds = read?.durationS ?? entry.stock?.duration
        let lens = LibraryModel.phoneLens(entry.name)?.replacingOccurrences(of: "mm", with: "").trimmingCharacters(in: .whitespaces)
        return [item(read?.fps.map { String(format: "%.2f", $0) }, "FPS")]
            + (entry.isStock ? [] : [item(lens, "Lens mm")]) + [item(seconds.map { String(format: "%.1f", $0) }, "Seconds"), size]
    }

    /// Where the clip is, as stops on the phone's line and its drive's.
    private func route(_ local: Clip?) -> some View {
        let colour = model.selectedPhone.map(model.phoneLineColour) ?? HW.place(.purple)
        return HStack(spacing: 8) {
            stop(colour, model.selectedDevice.map(LibraryModel.phoneName) ?? "Phone")
            if let local {
                HStack(spacing: 0) {
                    Rectangle().fill(colour)
                    Rectangle().fill(model.lineColour(local.volume))
                }
                .frame(minWidth: 12, maxWidth: 60)
                .frame(height: 4)
                stop(model.lineColour(local.volume), model.displayVolume(local.volume))
            }
            Spacer(minLength: 0)
            if local == nil { Text("Not copied yet").foregroundStyle(HW.ink2) }
        }
        .font(Theme.Typography.system(12))
        .foregroundStyle(HW.ink)
        .lineLimit(1)
        .frame(minHeight: 16)
    }

    private func stop(_ colour: Color, _ text: String) -> some View {
        HStack(spacing: 8) {
            LineDot(colour: colour, size: 11).overlay { Circle().stroke(.white, lineWidth: 2).frame(width: 13, height: 13) }
            Text(text)
        }
    }

    /// Pick and Reject, on the selection. A mark made here goes with the file when it is copied.
    @ViewBuilder private func flags(_ entry: AndroidOffload.RemoteEntry) -> some View {
        let chosen = model.phoneSelectedEntries.filter(\.isClip), targets = chosen.isEmpty ? [entry].filter(\.isClip) : chosen
        if !targets.isEmpty {
            let marks = model.phoneFlags(targets), first = marks[targets[0].path] ?? 0
            let flag = targets.allSatisfy { (marks[$0.path] ?? 0) == first } ? first : 0
            FlagKeys(flag: flag, count: targets.count) { model.setPhoneFlag($0, on: targets) }
                .disabled(model.offloadRunning || model.phoneDeleting)
        }
    }

    @ViewBuilder private func details(_ entry: AndroidOffload.RemoteEntry, _ read: Clip?) -> some View {
        if let item = entry.stock {
            // What MediaStore says: the phone camera's facts, labelled as that, and nothing MotionCam-shaped.
            DataRow(key: "Source", value: item.kind == .still ? "Stock camera · still" : "Stock camera · movie")
            DataRow(key: "App", value: StockCamera.ownerLabel(item.ownerPackage), aside: item.ownerConfident ? nil : "NOT REPORTED")
            DataRow(key: "Type", value: item.mime)
            DataRow(key: "Picture", value: item.pictureText)
            DataRow(key: "Copies to", value: stockTarget(item))
        } else {
            DataRow(key: "Shot", value: LibraryModel.phoneShotTime(entry.name) ?? LibraryModel.dateFmt.string(from: entry.date))
            if let read {
                DataRow(key: "Picture", value: picture(read))
                DataRow(key: "Frames", value: "\(read.numFrames)")
                DataRow(key: "Format", value: format(read))
                DataRow(key: "Colour", value: colour(read))
            } else {
                DataRow(key: "Format", value: ClipFormat.short(entry.mediaFormat), aside: "PLAY READS THE REST")
            }
        }
        DataRow(key: "Folder", value: (entry.path as NSString).deletingLastPathComponent).hint(entry.path)
    }

    /// `20260314/` under the destination, as `StockCamera.copy` will file it.
    private func stockTarget(_ item: StockCamera.StockItem) -> String {
        let dest = model.offloadDestinationURL
        guard let target = StockCamera.target(for: item, in: dest) else { return "—" }
        return dest.lastPathComponent + "/" + target.deletingLastPathComponent().lastPathComponent + "/"
    }

    private func picture(_ c: Clip) -> String {
        guard c.width > 0 else { return "—" }
        // The display matrix is only known once a copy has been read: stored until then, turned after.
        guard model.phonePreviewClip != nil else { return "\(c.width) × \(c.height) stored" }
        let turned = model.phonePreviewRotation % 180 != 0
        return turned ? "\(c.height) × \(c.width) · turned" : "\(c.width) × \(c.height)"
    }

    private func format(_ c: Clip) -> String {
        let kind = c.format == .blackmagic ? "Blackmagic Camera" : c.kind == .movie ? "DirectLog" : "MCRAW"
        return c.codec.map { "\(Self.codecName($0)) · \(kind)" } ?? kind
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

    /// The transfer is what a phone recording is about ("ARRI Log C3"). The gamut beside it in the container tags is
    /// often wrong or absent, so the transfer is named first.
    private func colour(_ c: Clip) -> String { c.transfer ?? c.colourBadge ?? c.colorSpace ?? "—" }
}
