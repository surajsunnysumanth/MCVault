import AppKit
import MCRAWCore
import SwiftUI

// MARK: - Stock camera: the phone's own camera roll, in the phone gallery
//
// An opt-in source per phone (the Options card's "Stock camera (DCIM/Camera)" switch). MediaStore says what
// the stock camera app (Samsung Camera, Pixel Camera, …) wrote to DCIM/Camera; those items join the phone
// page's own list and grid as `RemoteEntry(stock:)` while the STOCK source chip is on, with the same
// selection, sorting and filtering as MotionCam's recordings — but never in MotionCam's counts, "new since"
// badge, receipts or Offload. The page's ordinary Copy files them into the destination's day folders
// (`<destination>/<yyyyMMdd>/<name>`), and what lands is catalogued straight after as STOCK rows.
//
// An iPhone's camera roll (`IPhoneRoll`) is the same source with another reader: Copy and Delete, no Offload.
//
// The phone's files go only through Offload, or Delete from Phone (`PhoneDeleteUI.swift`), both confirmed.

extension LibraryModel {
    func isPhoneStockEnabled(_ serial: String?) -> Bool {
        serial.map { phoneStockEnabled[$0] == true } ?? false
    }

    /// The Options switch. On: the source chip comes on and the roll is read. Off: the listing, any stock rows
    /// in the selection, and a stock preview all go; a copy already running finishes its current file and stops.
    func setPhoneStockEnabled(_ on: Bool, for serial: String) {
        phoneStockEnabled[serial] = on ? true : nil
        if !AppSnapshot.active {
            UserDefaults.standard.set(phoneStockEnabled, forKey: "phoneStockSources")
        }
        if on {
            phoneStockShown = true
            if selectedPhone == serial { refreshPhoneStock(for: serial) }
        } else {
            if offloadRunning, transferBatch?.serial == serial, transferBatch?.hasStock == true { stopTransfer() }
            phoneStockToken += 1
            phoneStockLoading = false
            phoneStockError = nil
            phoneStockItems[serial] = nil
            phoneStockListing[serial] = nil
            if selectedPhone == serial { forgetStockRows() }
        }
    }

    /// Nothing from the stock source may outlive it on screen: not in the selection, not under the hand, not
    /// playing in the Preview card.
    func forgetStockRows() {
        phoneSelection.reconcile(with: phoneVisibleClips.map { phoneId($0.path) }, autoSelectFirst: false)
        if let focus = phoneFocus, !phoneVisibleClips.contains(where: { $0.path == focus }),
           phoneStockPathSeen(focus) {
            phoneFocus = nil
        }
        if phonePreviewClip?.isStock == true || phonePreviewPending?.isStock == true { closePhonePreview() }
    }

    private func phoneStockPathSeen(_ path: String) -> Bool {
        // Stock paths are DCIM/Camera; MotionCam's are its own folders. A focus outside every MotionCam root
        // can only have been a stock row.
        !phoneCurrentRoots.contains { AndroidOffload.isUnder(path, root: $0) }
    }

    /// Ask MediaStore, off the main thread. Only for the phone on screen, and only an answer to the latest
    /// question lands: a slower answer about another phone, or after the source was switched off, is dropped.
    func refreshPhoneStock(for serial: String) {
        guard !AppSnapshot.active, isPhoneStockEnabled(serial), selectedPhone == serial else { return }
        phoneStockToken += 1
        let token = phoneStockToken
        phoneStockLoading = true
        phoneStockError = nil
        Task { @MainActor in
            struct Answer: Sendable { var listing: StockCamera.Listing?; var error: String? }
            let answer = await Task.detached(priority: .userInitiated) { () -> Answer in
                do { return Answer(listing: try StockCamera.list(serial: serial)) }
                catch { return Answer(error: "\(error)") }
            }.value
            guard token == phoneStockToken else { return }
            phoneStockLoading = false
            guard selectedPhone == serial else { return }
            applyPhoneStock(answer.listing, error: answer.error, for: serial)
        }
    }

    /// What the roll said, or why it could not say. No list rather than the last one after an error: a stale
    /// list would look current.
    func applyPhoneStock(_ listing: StockCamera.Listing?, error: String?, for serial: String) {
        phoneStockListing[serial] = listing
        phoneStockItems[serial] = listing?.items
        phoneStockError = listing == nil ? (error ?? "unknown error") : nil
        if selectedPhone == serial {
            if listing == nil { forgetStockRows() }
            else { phoneSelection.reconcile(with: phoneVisibleClips.map { phoneId($0.path) }, autoSelectFirst: false) }
            fillPhoneThumbs()
            fillRollThumbs(for: serial)
        }
    }

    /// An iPhone hands over small pictures of its photos and videos by itself, so the page fills in without copying
    /// anything: newest first, one at a time, giving way to a transfer or another phone.
    func fillRollThumbs(for serial: String) {
        guard IPhone.isIPhone(serial), !AppSnapshot.active else { return }
        let token = phoneStockToken
        let missing = (phoneStockItems[serial] ?? []).reversed().filter {
            AndroidOffload.cachedThumb(remote: $0.remotePath, size: $0.size, serial: serial) == nil
        }
        Task { @MainActor in
            var made = 0, failed = 0
            for item in missing {
                while offloadRunning || phoneDeleting { try? await Task.sleep(for: .seconds(1)) }
                // A newer listing starts its own pass; three misses in a row mean the phone is locked or gone.
                guard token == phoneStockToken, selectedPhone == serial, failed < 3 else { break }
                let ok = await Task.detached(priority: .utility) { (try? IPhoneRoll.fetchThumb(item, serial: serial)) != nil }.value
                if ok { made += 1; failed = 0 } else { failed += 1 }
                if ok, made < 12 || made % 12 == 0 { phoneThumbVersion += 1 }
            }
            if made > 0 { phoneThumbVersion += 1 }
        }
    }

    /// The listing for the phone on screen, once per visit unless asked again.
    func ensurePhoneStock() {
        guard let serial = selectedPhone, isPhoneStockEnabled(serial), phoneStockItems[serial] == nil,
              !phoneStockLoading, phoneStockError == nil else { return }
        refreshPhoneStock(for: serial)
    }

    var phoneStockItemsHere: [StockCamera.StockItem] { selectedPhone.flatMap { phoneStockItems[$0] } ?? [] }

    var phoneStockEnabledHere: Bool { isPhoneStockEnabled(selectedPhone) }

    /// The page shows an iPhone: Copy only.
    var phoneIsIPhone: Bool { IPhone.isIPhone(selectedPhone) }

    /// Reached over Wi-Fi, not the cable.
    var phoneIsWireless: Bool { offloadDevices.first { $0.serial == selectedPhone }?.wireless == true }

    /// What the batch's button does here. An iPhone is only ever copied from.
    var phoneMode: AndroidOffload.Mode { phoneIsIPhone ? .copy : transferMode }

    /// A MotionCam folder's top: the combined view, or one of the phone's MotionCam folders itself. The stock
    /// source has no folders of its own, so it is only listed here, never inside a subfolder.
    var phoneAtHome: Bool { phoneShowingCombined || phoneCurrentRoots.contains(phoneFolder) }

    /// The page that lists the phone's sources together, where the source bar is and its ticks apply. Opening
    /// one folder shows that folder and nothing else, and the breadcrumb leads back.
    var phoneShowingSources: Bool { phoneShowingCombined || (!phoneHasManyRoots && phoneAtHome) }

    /// Stock items are rows of the current view: the phone has the source on, it is ticked, and the page is
    /// the one that lists sources.
    var phoneStockIncluded: Bool { phoneStockEnabledHere && phoneStockShown && phoneShowingSources }

    /// One tick of the source bar: a phone folder, or `PhoneGallery.stockSource`.
    func isPhoneSourceShown(_ source: String) -> Bool {
        source == PhoneGallery.stockSource ? phoneStockShown : !phoneHiddenRoots.contains(source)
    }

    func togglePhoneSource(_ source: String) {
        if source == PhoneGallery.stockSource { phoneStockShown.toggle() }
        else if phoneHiddenRoots.remove(source) == nil { phoneHiddenRoots.insert(source) }
        phoneFiltersChanged()
    }

    func showOnlyPhoneSource(_ source: String) {
        phoneStockShown = source == PhoneGallery.stockSource
        phoneHiddenRoots = Set(phoneCurrentRoots).subtracting([source])
        phoneFiltersChanged()
    }

    func showAllPhoneSources() {
        phoneStockShown = true
        phoneHiddenRoots = []
        phoneFiltersChanged()
    }

    func setPhoneMedia(_ media: PhoneGallery.Media) {
        phoneMedia = media
        phoneFiltersChanged()
    }

    /// Something is being left out of the page by its own filters (the search field has its own ×).
    var phoneFiltered: Bool { phoneMedia != .all || (phoneShowingSources && phoneSourcesHidden) }

    func clearPhoneFilters() {
        phoneMedia = .all
        showAllPhoneSources()
    }

    var phoneSourcesHidden: Bool { !phoneHiddenRoots.isEmpty || (phoneStockEnabledHere && !phoneStockShown) }

    /// A row that left the view is not selected, described or playing any more: nothing off screen is copied.
    private func phoneFiltersChanged() {
        let visible = Set(phoneVisibleClips.map(\.path))
        phoneSelection.reconcile(with: phoneVisibleClips.map { phoneId($0.path) }, autoSelectFirst: false)
        if let focus = phoneFocus, !visible.contains(focus) { phoneFocus = nil }
        if let playing = phonePreviewPending?.path ?? phonePreviewRemote, !visible.contains(playing) { closePhonePreview() }
        ensurePhoneStock()
        fillPhoneThumbs()
    }

    /// The device name a stock row carries: the catalogue's own spelling of this phone when one of its
    /// MotionCam clips already names it (`sm-s938b` for adb's `SM_S938B`), else the name the phone page shows.
    func stockDeviceName(serial: String) -> String? {
        guard let device = offloadDevices.first(where: { $0.serial == serial }) else { return nil }
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let adb = device.model ?? device.serial
        // MotionCam and Blackmagic write "Apple iPhone XS" for what the phone page calls "iPhone XS".
        if let known = deviceOptions.first(where: { key($0) == key(adb) || key($0) == "apple" + key(adb) }) { return known }
        if IPhone.isIPhone(serial) { return "Apple " + adb }
        return Self.phoneName(device)
    }

    /// Catalogue what a stock copy landed (or found already there) as STOCK rows, then reload and say so.
    /// Explicit entries from this batch's own report: nothing else in the day folders is touched.
    func indexStockCopy(_ report: StockCamera.CopyReport, items: [StockCamera.StockItem], serial: String,
                        batchStarted: Date) async {
        let entries = StockCamera.indexEntries(for: report, items: items)
        guard !entries.isEmpty, !AppSnapshot.active, let dbURL = catalog?.url else { return }
        if transferBatch?.startedAt == batchStarted { transferBatch?.stockIndexing = true }
        let device = stockDeviceName(serial: serial)
        let result = await Task.detached(priority: .userInitiated) { () -> StockCamera.IndexReport in
            guard let catalog = try? Catalog(url: dbURL) else {
                var r = StockCamera.IndexReport()
                r.failed = entries.map { ($0.url.path, "the catalogue could not be opened") }
                return r
            }
            return StockCamera.index(entries, into: catalog, device: device)
        }.value
        reload()
        for id in result.ids { NotificationCenter.default.post(name: .mcvaultPosterReady, object: id) }
        for f in result.failed.prefix(3) {
            problems.append("Stock camera: \((f.path as NSString).lastPathComponent) not catalogued — \(f.reason)")
        }
        if transferBatch?.startedAt == batchStarted {
            transferBatch?.stockIndexing = false
            transferBatch?.stockIndexed = result.ids.count
            transferBatch?.stockIndexNew = result.indexed.filter(\.isNew).count
            transferBatch?.stockIndexFailures = result.failed.count
        }
        notice = "Stock camera: \(result.indexed.count) in the library as STOCK"
            + (result.failed.isEmpty ? "" : ", \(result.failed.count) not catalogued")
    }

    /// "Left out: 3 from other apps · 1 MotionCam · 2 still being written."
    static func stockLeftOut(_ listing: StockCamera.Listing) -> String? {
        let e = listing.excluded
        var parts: [String] = []
        if let n = e[.otherApp] { parts.append("\(n) from other apps") }
        if let n = e[.motionCam] { parts.append("\(n) MotionCam") }
        if let n = e[.pending] { parts.append("\(n) still being written") }
        if let n = e[.screenshot] { parts.append("\(n) screenshot\(n == 1 ? "" : "s")") }
        if let n = e[.livePhotoMovie] { parts.append("the motion part of \(n) Live Photo\(n == 1 ? "" : "s")") }
        if let n = e[.trashed] { parts.append("\(n) in the phone’s trash") }
        let odd = (e[.notMedia] ?? 0) + (e[.noDimensions] ?? 0) + (e[.noDuration] ?? 0)
        if odd > 0 { parts.append("\(odd) with no picture size or length") }
        return parts.isEmpty ? nil : "Left out: " + parts.joined(separator: " · ") + "."
    }

    /// The Options switch's second line: what the source is doing now.
    var phoneStockStatus: String {
        guard let serial = selectedPhone, isPhoneStockEnabled(serial) else {
            return phoneIsIPhone ? "off · lists the iPhone’s own photos and videos" : "off · lists DCIM/Camera from MediaStore"
        }
        if phoneStockLoading { return phoneIsIPhone ? "reading the camera roll…" : "reading MediaStore…" }
        if phoneStockError != nil { return "could not read the camera roll" }
        guard let listing = phoneStockListing[serial] else { return "on · not read yet" }
        let base = "\(listing.videos) video · \(listing.stills) still\(listing.stills == 1 ? "" : "s")"
        if listing.someInCloud { return base + " · iCloud-only items not listed" }
        return listing.degraded ? base + " · owners unknown" : base
    }

    /// The preview's row for a temporary copy: a stock item is read as what MediaStore says it is (never as
    /// MCRAW or DirectLog); anything else as the scanner reads it.
    nonisolated static func previewIndex(_ copy: URL, entry: AndroidOffload.RemoteEntry) throws -> Catalog.IndexResult {
        if let item = entry.stock { return try StockCamera.previewResult(url: copy, item: item) }
        return try Scanner.indexOne(url: copy)
    }
}

extension StockCamera.StockItem {
    /// `3840 × 2160 · portrait`, as MediaStore stores it.
    var pictureText: String { "\(width) × \(height)" + (isPortrait ? " · portrait" : "") }
}
