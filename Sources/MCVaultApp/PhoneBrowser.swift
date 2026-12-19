import AppKit
import MCRAWCore
import SwiftUI

/// A USB phone as a browsable volume: the PHONES sidebar section, a live folder browser over adb, and the
/// Copy / Offload transfer shared with the offload sheet.
///
/// Every adb call runs detached; the main thread only ever sees results. A listing that comes back after
/// the user has already moved on is dropped (see `phoneListingToken`).

/// A batch waiting to start. Offload batches wait here for the confirmation sheet.
struct PendingTransfer: Identifiable {
    enum Origin { case sheet, browser }
    let id = UUID()
    let origin: Origin
    let files: [AndroidOffload.RemoteFile]
    /// The phone's MotionCam folders. A batch may draw from several; each file is filed relative to its own.
    let roots: [String]
    let serial: String
    let mode: AndroidOffload.Mode
    let destination: URL
    /// Stock-camera items picked with (or instead of) the MotionCam files.
    var stock: [StockCamera.StockItem] = []
    var bytes: Int64 { files.reduce(0) { $0 + $1.size } + stock.reduce(0) { $0 + $1.size } }
    /// The roots this batch's files actually come from.
    var usedRoots: [String] { AndroidOffload.roots(of: files, in: roots) }
    /// What the receipt calls the source: the one root, or the folder above them all.
    var source: String { AndroidOffload.batchSource(files, roots: roots, fallback: roots.first ?? AndroidOffload.defaultSource) }
}

struct TransferSummary: Identifiable {
    let id = UUID()
    let origin: PendingTransfer.Origin
    let mode: AndroidOffload.Mode
    let report: AndroidOffload.Report
    /// Only stock-camera items: no MotionCam file, so no receipt was expected (receipts are MotionCam's
    /// record of what left the phone, and what "new since" counts from).
    var stockOnly = false
}

/// A request to make thumbnails for phone clips that do not have one yet. The sheet confirms the cost:
/// an MCRAW or DirectLog file has to be pulled in full before a frame can be decoded, even though the
/// temporary copy is removed once the JPEG exists.
struct PhoneThumbRequest: Identifiable {
    let id = UUID()
    let serial: String
    let entries: [AndroidOffload.RemoteEntry]
    var bytes: Int64 { entries.reduce(0) { $0 + $1.size } }
}

/// The running thumbnail fetch. It is deliberately not a `TransferBatch`: nothing is filed in the
/// library, no receipt is written, and the phone is never touched. It is one decode at a time.
struct PhoneThumbJob: Identifiable {
    let id = UUID()
    let serial: String
    let total: Int
    let totalBytes: Int64
    var done = 0
    var doneBytes: Int64 = 0
    var saved = 0
    var failed = 0
    var current: String?
    var running = true
    var stopping = false
    var startedAt = Date()
}

/// The batch the phone screen shows: the one running, or after it ends, the last one, until the next starts.
/// Built from the transfer's own callbacks, so every row's state is what the transfer reported.
struct TransferBatch {
    let mode: AndroidOffload.Mode
    let serial: String
    let files: [AndroidOffload.RemoteFile]
    let destination: URL
    let verified: Bool
    /// The phone folders the batch draws from (one, or `DCIM` and `Documents` together).
    var sourceRoots: [String] = []
    /// When it started and ended, and its speed: sampled from the bytes that have actually landed, every
    /// time the part file is read (twice a second), so the peek shows a rate rather than a guess.
    let startedAt: Date
    private(set) var endedAt: Date?
    private(set) var meter: TransferMeter
    private let order: [String: Int]
    private(set) var results: [Int: AndroidOffload.FileResult] = [:]
    /// The file being pulled, its partial file, and how much of it has landed.
    private(set) var current: Int?
    private(set) var currentPart: URL?
    var currentBytes: Int64 = 0
    var done = 0
    var doneBytes: Int64 = 0
    private(set) var running = true
    var stopRequested = false
    private(set) var report: AndroidOffload.Report?
    private(set) var receiptURL: URL?
    private(set) var receiptError: String?
    var indexed: Int?
    /// The stock-camera items in the batch, by phone path. They come after the MotionCam files in `files`,
    /// go through `StockCamera.copy`, and are in the receipt only when they are offloaded.
    let stock: [String: StockCamera.StockItem]
    /// Cataloguing the stock copies after the batch: under way, then how many rows (new ones among them).
    var stockIndexing = false
    var stockIndexed: Int?
    var stockIndexNew = 0
    var stockIndexFailures = 0

    init(mode: AndroidOffload.Mode, serial: String, files: [AndroidOffload.RemoteFile], destination: URL,
         verified: Bool, sourceRoots: [String] = [], stock: [StockCamera.StockItem] = [], startedAt: Date = Date()) {
        self.mode = mode; self.serial = serial; self.destination = destination
        self.verified = verified
        self.sourceRoots = sourceRoots
        self.startedAt = startedAt
        // A stock item is listed once even if the caller also passed its file.
        let stockPaths = Set(stock.map(\.remotePath))
        let all = files.filter { !stockPaths.contains($0.path) } + stock.map(TransferBatch.remoteFile(for:))
        self.files = all
        self.stock = Dictionary(stock.map { ($0.remotePath, $0) }, uniquingKeysWith: { a, _ in a })
        meter = TransferMeter(startedAt: startedAt)
        order = Dictionary(all.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
    }

    static func remoteFile(for item: StockCamera.StockItem) -> AndroidOffload.RemoteFile {
        AndroidOffload.RemoteFile(path: item.remotePath, size: item.size,
                                  mtime: item.captureDate.map { Int64($0.timeIntervalSince1970) })
    }

    var hasStock: Bool { !stock.isEmpty }
    var stockCount: Int { stock.count }
    var motionCamCount: Int { files.count - stock.count }
    func isStock(_ path: String) -> Bool { stock[path] != nil }
    /// A Copy of stock items alone writes no receipt, and none is missing. Anything that deletes always does.
    var expectsReceipt: Bool { motionCamCount > 0 || mode == .offload }
    /// Stock items that landed (copied, or already on disk at their size).
    var stockLanded: Int { results.values.filter { $0.outcome != .failed && stock[$0.remotePath] != nil }.count }

    /// Bytes actually pulled: the files that landed by a pull, and the part of the current one written so
    /// far. A file skipped as already on disk moved nothing, so it does not count towards the speed.
    var transferredBytes: Int64 {
        results.values.filter { $0.outcome == .copied }.reduce(0) { $0 + $1.size } + (current != nil ? currentBytes : 0)
    }

    /// The batch's bytes accounted for so far, the current file's partial bytes included.
    var shownBytes: Int64 { doneBytes + (running ? currentBytes : 0) }

    /// Seconds the batch has run (or ran).
    func elapsed(at now: Date) -> TimeInterval { (endedAt ?? now).timeIntervalSince(startedAt) }

    /// The whole run's speed: what was pulled over how long it took.
    func averageRate(at now: Date) -> Double? {
        let e = elapsed(at: now)
        guard e >= 0.5, transferredBytes > 0 else { return nil }
        return Double(transferredBytes) / e
    }

    /// Seconds left at the smoothed speed, for what is neither landed nor skipped yet.
    var eta: TimeInterval? {
        guard running else { return nil }
        return meter.eta(remaining: max(0, totalBytes - shownBytes))
    }

    mutating func sample(at now: Date) {
        guard running else { return }
        meter.record(bytes: transferredBytes, at: now)
    }

    enum RowState: Equatable {
        case queued
        case pulling(Double?)
        case copied(removed: Bool)
        case skipped
        case failed(String?)
        case notAttempted
    }

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    var removed: Int { results.values.filter(\.phoneDeleted).count }
    var failed: Int { results.values.filter { $0.outcome == .failed }.count }
    var landed: Int { results.values.filter { $0.outcome != .failed }.count }
    var currentName: String? { current.map { files[$0].name } }

    func result(at index: Int) -> AndroidOffload.FileResult? { results[index] }

    func contains(_ path: String) -> Bool { order[path] != nil }

    func state(of path: String) -> RowState? {
        guard let i = order[path] else { return nil }
        if let r = results[i] {
            switch r.outcome {
            case .copied: return .copied(removed: r.phoneDeleted)
            case .skipped: return .skipped
            case .failed: return .failed(r.note)
            }
        }
        if i == current {
            let size = files[i].size
            return .pulling(size > 0 ? min(1, Double(currentBytes) / Double(size)) : nil)
        }
        return running ? .queued : .notAttempted
    }

    /// How many of this batch's files are in `folder` (a day folder under the destination) so far.
    func filed(in folder: String) -> Int {
        results.values.filter {
            $0.outcome != .failed && ($0.localPath.map { ($0 as NSString).deletingLastPathComponent } ?? "")
                .hasSuffix("/" + folder)
        }.count
    }

    mutating func begin(_ index: Int, part: URL) {
        guard results[index] == nil else { return }
        current = index; currentPart = part; currentBytes = 0
    }

    mutating func finish(_ index: Int, _ result: AndroidOffload.FileResult, receipt: URL?) {
        results[index] = result
        // The file's bytes now count through `results`; the part counter starts again for the next one, so
        // the landed file is not counted twice before the transfer's own tally catches up.
        if current == index { current = nil; currentPart = nil; currentBytes = 0 }
        if let receipt { receiptURL = receipt }
    }

    mutating func end(_ report: AndroidOffload.Report, receiptError: String?, at now: Date = Date()) {
        running = false; current = nil; currentPart = nil; currentBytes = 0
        endedAt = now
        self.report = report
        if let url = report.receiptURL { receiptURL = url }
        self.receiptError = report.receiptURL == nil && expectsReceipt ? (receiptError ?? "unknown") : nil
        for (i, r) in report.results.enumerated() where results[i] == nil { results[i] = r }
    }

    /// The verification-only stand-in `--snapshot --batch` draws: the first `done` files landed and
    /// verified (and removed, for Offload), the next one part-way through its pull, the rest queued.
    ///
    /// The speed is staged too: the batch is given a start time that a pull at `rate` bytes a second would
    /// need to have reached this point, and twelve seconds of samples around that rate (with the jitter a
    /// polled part file really has), so the peek's speed, elapsed and ETA are the meter's own output.
    static func simulated(mode: AndroidOffload.Mode, serial: String, files: [AndroidOffload.RemoteFile],
                          destination: URL, done: Int, receipt: URL?, sourceRoots: [String] = [],
                          stock: [StockCamera.StockItem] = [],
                          rate: Double = 41_600_000, now: Date = Date()) -> TransferBatch {
        let all = files + stock.map(remoteFile(for:))
        let landed = all.prefix(done).reduce(Int64(0)) { $0 + $1.size }
        let partial = done < all.count ? all[done].size * 41 / 100 : 0
        let moved = landed + partial
        let started = now.addingTimeInterval(-max(4, Double(moved) / rate))
        var b = TransferBatch(mode: mode, serial: serial, files: files, destination: destination, verified: true,
                              sourceRoots: sourceRoots, stock: stock, startedAt: started)
        var organiser = DateFolderOrganiser(root: destination)
        for (i, f) in b.files.prefix(done).enumerated() {
            if let item = b.stock[f.path] {
                // Where `StockCamera.copy` files it: its capture day, never a `Stock/` folder.
                let local = StockCamera.target(for: item, in: destination, organiser: &organiser)?.path
                b.results[i] = AndroidOffload.FileResult(remotePath: f.path, localPath: local, size: f.size,
                                                         outcome: .copied, phoneDeleted: mode == .offload,
                                                         sourceRoot: PhoneGallery.stockSource)
            } else {
                let day = organiser.relativePath(forFileName: f.name) ?? ""
                let local = destination.appendingPathComponent(day).appendingPathComponent(f.name).path
                b.results[i] = AndroidOffload.FileResult(remotePath: f.path, localPath: local, size: f.size,
                                                         outcome: .copied, phoneDeleted: mode == .offload,
                                                         sourceRoot: AndroidOffload.sourceRoot(for: f.path, in: sourceRoots))
            }
            b.doneBytes += f.size
        }
        b.done = min(done, all.count)
        if done < all.count {
            b.current = done
            b.currentPart = destination.appendingPathComponent(".snapshot.mcvault-part")
            b.currentBytes = partial
            let jitter: [Double] = [0.94, 1.07, 0.98, 1.03, 0.91, 1.05, 1.0, 0.96, 1.08, 0.99, 1.02, 0.97,
                                    1.04, 0.95, 1.01, 1.06, 0.98, 1.0, 0.97, 1.03, 0.99, 1.02, 0.96, 1.0]
            var bytes = moved - Int64(rate * 12)
            for (k, j) in jitter.enumerated() {
                bytes += Int64(rate * 0.5 * j)
                b.meter.record(bytes: min(bytes, moved), at: now.addingTimeInterval(-12 + Double(k + 1) * 0.5))
            }
        }
        b.receiptURL = b.expectsReceipt ? receipt : nil
        return b
    }
}

final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set(_ v: Bool) { lock.lock(); value = v; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// One sidecar pull at a time: a grid full of tiles must not fork a hundred adb processes at once.
private actor SidecarPuller {
    static let shared = SidecarPuller()
    func fetch(_ remote: String, serial: String, to local: URL) -> URL? {
        if FileManager.default.fileExists(atPath: local.path) { return local }
        do { try AndroidOffload.pullSmall(remote, to: local, serial: serial); return local } catch { return nil }
    }
}

// MARK: - Model

extension LibraryModel {
    var usablePhones: [AndroidOffload.Device] { offloadDevices.filter(\.isUsable) }

    /// Look for phones. Called on launch, on app activation, and by the Refresh buttons — there is no
    /// polling timer. Activation is debounced because a tiling window manager activates the app often.
    func discoverPhones(force: Bool = false) {
        if !force, let last = lastPhoneDiscovery, Date().timeIntervalSince(last) < 10 { return }
        guard !phoneDiscovering else { return }
        lastPhoneDiscovery = Date()
        phoneDiscovering = true
        let chosen = chosenPhoneRoots()
        Task { @MainActor in
            struct Found: Sendable {
                var adbMissing = false
                var error: String?
                var devices: [AndroidOffload.Device] = []
                var storage: [String: AndroidOffload.Storage] = [:]
                var fresh: [String: AndroidOffload.NewSince] = [:]
                var files: [String: [AndroidOffload.RemoteFile]] = [:]
                var roots: [String: [String]] = [:]
            }
            let found = await Task.detached(priority: .utility) { () -> Found in
                var f = Found()
                guard AndroidOffload.adbPath != nil else { f.adbMissing = true; return f }
                do { f.devices = try AndroidOffload.devices() } catch { f.error = "\(error)"; return f }
                let receipts = ReceiptStore.load().map(\.receipt)
                for d in f.devices where d.isUsable {
                    f.storage[d.serial] = try? AndroidOffload.storage(serial: d.serial)
                    // A folder the person chose wins; otherwise every MotionCam folder that holds anything.
                    let roots = chosen[d.serial].map { [$0] } ?? AndroidOffload.discoverSources(serial: d.serial)
                    f.roots[d.serial] = roots
                    // One recursive listing per root, for the "new since" badge and the sidebar. A root that
                    // cannot be read drops out on its own; the others are still counted.
                    let files = AndroidOffload.list(roots: roots, serial: d.serial, timeout: 30).files
                    f.files[d.serial] = files
                    if let n = AndroidOffload.newSince(files, receipt: ReceiptStore.newest(for: d.serial, in: receipts)) {
                        f.fresh[d.serial] = n
                    }
                }
                return f
            }.value
            phoneDiscovering = false
            adbMissing = found.adbMissing
            phoneDiscoveryError = found.error
            offloadDevices = found.devices
            phoneStorage = found.storage
            phoneNew = found.fresh
            phoneClipFiles = found.files
            for (serial, roots) in found.roots { applyPhoneRoots(roots, for: serial) }
            if offloadSerial == nil || !found.devices.contains(where: { $0.serial == offloadSerial }) {
                offloadSerial = found.devices.first(where: \.isUsable)?.serial
            }
            if let s = selectedPhone {
                if found.devices.contains(where: { $0.serial == s && $0.isUsable }) {
                    if phoneError?.hasPrefix("Phone disconnected") == true { reloadPhoneFolder() }
                } else {
                    phoneError = "Phone disconnected. Reconnect it by USB, unlock it, and press Refresh."
                }
            }
        }
    }

    // MARK: per-phone source folder

    /// The folder the browser shows when it shows every MotionCam folder of the phone at once. Not a phone
    /// path: nothing on a phone can be called this, so it can never be mistaken for one.
    static let phoneCombined = "mcvault:motioncam"

    /// Folders the person chose by hand, per serial. These win over discovery.
    ///
    /// Until a phone could have more than one folder, discovery *saved* what it found under `phoneSources`,
    /// in the same place a hand-typed folder went — so a phone whose `DCIM/MotionCam` was found first was
    /// pinned to it for good, and `Documents/MotionCam` never appeared. A saved value that is one of the
    /// candidates is therefore read as discovery's, not the person's; anything else in it was typed and
    /// still wins. New choices are written to `phoneChosenSources` only.
    func chosenPhoneRoots() -> [String: String] {
        let defaults = UserDefaults.standard
        var chosen = defaults.dictionary(forKey: "phoneChosenSources") as? [String: String] ?? [:]
        let candidates = Set(AndroidOffload.candidateSources)
        for (serial, path) in defaults.dictionary(forKey: "phoneSources") as? [String: String] ?? [:]
        where chosen[serial] == nil && !candidates.contains(path) {
            chosen[serial] = path
        }
        return chosen
    }

    /// Every folder the phone page reads for this phone, in priority order.
    func phoneRootList(for serial: String) -> [String] {
        if let chosen = chosenPhoneRoots()[serial] { return [chosen] }
        if let found = phoneRoots[serial], !found.isEmpty { return found }
        return [offloadSource]
    }

    /// The first of them, where one folder is all a control has room for.
    func phoneRoot(for serial: String) -> String { phoneRootList(for: serial)[0] }

    /// "Source Folder…": browse exactly this folder on this phone, from now on.
    func setPhoneRoot(_ path: String, for serial: String) {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !AppSnapshot.active else { return }
        var saved = UserDefaults.standard.dictionary(forKey: "phoneChosenSources") as? [String: String] ?? [:]
        saved[serial] = trimmed
        UserDefaults.standard.set(saved, forKey: "phoneChosenSources")
        phoneRoots[serial] = [trimmed]
        if selectedPhone == serial { openPhoneFolder(trimmed) }
    }

    /// Forget a chosen folder and go back to every MotionCam folder discovery finds.
    func useAllPhoneRoots(for serial: String) {
        guard !AppSnapshot.active else { return }
        for key in ["phoneChosenSources", "phoneSources"] {
            var saved = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
            saved[serial] = nil
            UserDefaults.standard.set(saved, forKey: key)
        }
        phoneRoots[serial] = nil
        if selectedPhone == serial { resolvePhoneRoots(for: serial) }
    }

    var phoneHasChosenRoot: Bool { selectedPhone.map { chosenPhoneRoots()[$0] != nil } ?? false }

    /// What discovery found. The page follows only when it was showing a home that no longer matches —
    /// the combined view with one folder left, or the one folder with a second one now present — so a
    /// person who has opened a subfolder is never moved out of it by a refresh.
    func applyPhoneRoots(_ roots: [String], for serial: String) {
        let before = phoneRootList(for: serial)
        phoneRoots[serial] = roots
        guard selectedPhone == serial else { return }
        let after = phoneRootList(for: serial)
        guard before != after else { return }
        let wasHome = phoneFolder == Self.phoneCombined || (before.count == 1 && phoneFolder == before[0])
        if wasHome { openPhoneHome() }
    }

    // MARK: browsing

    func selectPhone(_ serial: String) {
        let changed = selectedPhone != serial
        // A preview belongs to the phone page it was opened from: a different phone must not inherit
        // a strip playing a clip from the last one.
        if changed {
            closePhonePreview()
            // A stock listing on its way belongs to the phone it was asked of.
            phoneStockToken += 1
            phoneStockLoading = false
            phoneStockError = nil
            phoneStockShown = true
            phoneHiddenRoots = []
        }
        selectedPhone = serial
        if changed, isPhoneStockEnabled(serial) { refreshPhoneStock(for: serial) }
        if changed || phoneEntries.isEmpty {
            phoneEntries = []
            // A root the person has chosen is respected; so are the folders discovery has already found.
            // Otherwise ask the phone where it keeps its recordings: a folder that no longer exists (or never
            // did on this Android version) used to leave the browser empty with no explanation.
            if chosenPhoneRoots()[serial] != nil || !(phoneRoots[serial] ?? []).isEmpty {
                openPhoneHome()
            } else {
                resolvePhoneRoots(for: serial)
            }
        }
    }

    /// Off the main thread: every MotionCam folder this phone has that holds anything.
    func resolvePhoneRoots(for serial: String) {
        phoneLoading = true
        phoneFolder = phoneRoot(for: serial)
        Task { @MainActor in
            let found = await Task.detached(priority: .userInitiated) {
                AndroidOffload.discoverSources(serial: serial)
            }.value
            guard selectedPhone == serial else { return }
            phoneRoots[serial] = found
            openPhoneHome()
        }
    }

    /// The page a phone opens on: every MotionCam folder together when it has more than one, else the one.
    func openPhoneHome() {
        guard let serial = selectedPhone else { return }
        let roots = phoneRootList(for: serial)
        openPhoneFolder(roots.count > 1 ? Self.phoneCombined : roots[0])
    }

    /// Leaving the phone page stops the preview. The strip used to vanish while its decoder kept
    /// running, and the clip stayed in the model — so the next visit drew a strip that was already
    /// playing a file nobody had asked for again.
    func leavePhone() {
        closePhonePreview()
        phoneStockToken += 1
        phoneStockLoading = false
        phoneFocus = nil
        selectedPhone = nil
    }

    // MARK: previewing a phone clip

    /// Play a phone clip before copying it. The decoder needs a file it can seek, so the clip is pulled into
    /// a capped cache first — a preview is not an offload: the phone keeps its file and gets no receipt.
    ///
    /// Asking for another clip takes the strip over immediately: the pending name goes up, the previous
    /// decoder is torn down with its view, and only the copy that is still wanted is allowed to open. Every
    /// click takes a new ticket; a fetch that lands on an old ticket clears the way for the queued one
    /// instead of returning — that early return left `phonePreviewFetching` stuck and every later click
    /// quietly queued forever, which is what "clicking another file does nothing" was.
    func previewPhone(_ entry: AndroidOffload.RemoteEntry) {
        guard !entry.isDirectory, let serial = selectedPhone else { return }
        if phonePreviewRemote == entry.path, phonePreviewClip != nil, phonePreviewPending == nil { return }
        previewTicket += 1
        let ticket = previewTicket
        pendingPreview = nil
        takeOverStrip(with: entry)
        if let cached = AndroidOffload.cachedPreview(remote: entry.path, size: entry.size, serial: serial) {
            openPreviewCopy(cached, entry: entry)
            return
        }
        guard phonePreviewFetching == nil else {
            // Already pulling something: the newest wish waits behind it. The strip already says its name.
            pendingPreview = entry
            notice = "Fetching \(entry.name) once the clip already on its way has arrived."
            return
        }
        phonePreviewFetching = entry.name
        notice = "Fetching \(entry.name) (\(bytes(entry.size))) for preview — a temporary copy; the phone keeps the original."
        let remote = entry.path, size = entry.size
        Task { @MainActor in
            let result: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                Result { try AndroidOffload.fetchForPreview(remote, size: size, serial: serial) }
            }.value
            self.phonePreviewFetching = nil
            guard ticket == self.previewTicket else {
                // Superseded while the copy was on its way: drop it, and pull what was asked for since.
                if let next = self.pendingPreview {
                    self.pendingPreview = nil
                    self.previewPhone(next)
                }
                return
            }
            switch result {
            case .success(let url):
                self.openPreviewCopy(url, entry: entry)
                if let next = self.pendingPreview {
                    self.pendingPreview = nil
                    self.previewPhone(next)
                }
            case .failure(let error):
                self.pendingPreview = nil
                self.phonePreviewPending = nil
                self.phonePreviewRemote = nil
                self.notice = "Could not preview \(entry.name): \(error)"
            }
        }
    }

    /// The strip becomes about `entry` now, before its copy exists.
    private func takeOverStrip(with entry: AndroidOffload.RemoteEntry) {
        phonePreviewClip = nil          // stops the old player: its view goes away with the clip
        phonePreviewRotation = 0
        phonePreviewRemote = entry.path
        phonePreviewPending = entry
        phoneFocus = entry.path         // the column describes what it is showing
    }

    private func openPreviewCopy(_ url: URL, entry: AndroidOffload.RemoteEntry?) {
        let indexed: Catalog.IndexResult? = entry.flatMap { try? Self.previewIndex(url, entry: $0) }
            ?? (try? Scanner.indexOne(url: url))
        guard let indexed else {
            phonePreviewPending = nil
            phonePreviewRemote = nil
            notice = "The preview copy of \(url.lastPathComponent) could not be read."
            return
        }
        phonePreviewClip = indexed.clip
        phonePreviewRotation = indexed.rotation
        phonePreviewRemote = entry?.path
        phonePreviewPending = nil
        notice = indexed.clip.kind == .still ? "Showing a temporary copy of the photo — the phone still has the original."
                                             : "Previewing a temporary copy — the phone still has the original."
        // The copy is on disk now, so the tile can have a picture. One decode, off the main thread.
        if let entry {
            let serial = selectedPhone
            Task { @MainActor in
                let made = await Task.detached(priority: .utility) {
                    self.renderPhoneThumb(from: url, entry: entry, indexed: indexed, serial: serial)
                }.value
                if made != nil { phoneThumbVersion += 1 }
            }
        }
    }

    func closePhonePreview() {
        phonePreviewClip = nil
        phonePreviewRotation = 0
        phonePreviewRemote = nil
        phonePreviewPending = nil
        pendingPreview = nil
        previewTicket += 1                // a fetch in flight is no longer wanted
        phonePreviewFetching = nil
    }

    /// Escape, from anywhere. Back out of what is on top and nothing more: closing a preview must not
    /// also throw away the batch the person was assembling, and clearing a selection must not leave a
    /// decoder running behind a panel they can no longer see.
    func escape() {
        if phonePreviewClip != nil || phonePreviewPending != nil { closePhonePreview(); return }
        if previewClipId != nil { stopPreview(); return }
        clearSelection()
    }

    func openPhoneFolder(_ path: String) {
        phoneFolder = path
        phoneSelection.clear()
        phoneFocus = nil
        reloadPhoneFolder()
    }

    /// The selected phone's MotionCam folders.
    var phoneCurrentRoots: [String] { selectedPhone.map(phoneRootList(for:)) ?? [offloadSource] }

    /// The folder that holds the one being shown, or the first when the view is the combined one.
    var phoneCurrentRoot: String {
        AndroidOffload.sourceRoot(for: phoneFolder, in: phoneCurrentRoots) ?? phoneCurrentRoots[0]
    }

    /// The combined view: every MotionCam folder of the phone, listed together.
    var phoneShowingCombined: Bool { phoneFolder == Self.phoneCombined }

    /// More than one folder, so rows say which one they are in.
    var phoneHasManyRoots: Bool { phoneCurrentRoots.count > 1 }

    /// Up: a subfolder to its parent, a root to the combined view when there is one.
    var phoneCanGoUp: Bool {
        guard !phoneShowingCombined else { return false }
        guard let root = AndroidOffload.sourceRoot(for: phoneFolder, in: phoneCurrentRoots) else { return false }
        return phoneFolder != root || phoneHasManyRoots
    }

    func phoneUp() {
        guard phoneCanGoUp else { return }
        if phoneCurrentRoots.contains(phoneFolder) { openPhoneFolder(Self.phoneCombined); return }
        openPhoneFolder((phoneFolder as NSString).deletingLastPathComponent)
    }

    /// The `DCIM` / `DOCUMENTS` tag for a phone path, when the phone has more than one MotionCam folder.
    func phoneSourceLabel(for path: String) -> String? {
        guard phoneHasManyRoots, let root = AndroidOffload.sourceRoot(for: path, in: phoneCurrentRoots) else { return nil }
        return AndroidOffload.sourceName(root, among: phoneCurrentRoots).uppercased()
    }

    /// What the current folder is called in a sentence ("Reading …").
    var phoneFolderTitle: String {
        phoneShowingCombined ? phoneCurrentRoots.map { AndroidOffload.sourceName($0, among: phoneCurrentRoots) }.joined(separator: " + ") : phoneFolder
    }

    func reloadPhoneFolder() {
        guard let serial = selectedPhone else { return }
        phoneListingToken += 1
        let token = phoneListingToken
        let folder = phoneFolder
        // The combined view reads the top of every root; one root failing leaves the others on screen.
        let dirs = folder == Self.phoneCombined ? phoneRootList(for: serial) : [folder]
        phoneLoading = true
        phoneError = nil
        Task { @MainActor in
            let listing = await Task.detached(priority: .userInitiated) {
                AndroidOffload.listFolders(dirs, serial: serial)
            }.value
            guard token == phoneListingToken else { return }   // the user has moved on
            phoneLoading = false
            if listing.failures.count == dirs.count, let first = dirs.first, let error = listing.failures[first] {
                phoneEntries = []
                phoneListingWarning = nil
                phoneError = dirs.count == 1 ? error
                    : dirs.map { "\(AndroidOffload.sourceName($0, among: dirs)): \(listing.failures[$0] ?? "")" }.joined(separator: "\n")
                return
            }
            phoneEntries = listing.entries
            phoneListingWarning = listing.failures.isEmpty ? nil
                : listing.failures.keys.sorted().map { "\(AndroidOffload.sourceName($0)) could not be read" }
                    .joined(separator: " · ")
            phoneSelection.reconcile(with: phoneVisibleClips.map { phoneId($0.path) }, autoSelectFirst: false)
            fillPhoneThumbs()
        }
        ensurePhoneStock()
    }

    /// Folders first (by name), then clips in the app's current sort order, filtered by the toolbar's
    /// filter field. The recordings of every folder ticked in the source bar, and the stock source's items
    /// while it is ticked (`phoneStockIncluded`), sorted together.
    var phoneVisible: [AndroidOffload.RemoteEntry] {
        let sort: PhoneGallery.Sort = switch sortKey {
        case .shot: .shot
        case .size: .size
        default: .name
        }
        return PhoneGallery.arrange(phoneEntries, stock: phoneStockItemsHere, includeStock: phoneStockIncluded,
                                    hidden: phoneShowingSources ? phoneHiddenRoots : [],
                                    query: search, sort: sort, ascending: sortAscending)
    }

    /// Everything selectable in view: MotionCam recordings and, when included, stock items.
    var phoneVisibleClips: [AndroidOffload.RemoteEntry] { phoneVisible.filter(\.isClip) }

    /// The MotionCam recordings in view, for the counts that were always MotionCam's.
    var phoneVisibleRecordings: [AndroidOffload.RemoteEntry] { phoneVisibleClips.filter(\.isRecording) }

    /// Every entry the page knows for this phone: the folder listing and the stock source's items.
    var phoneAllEntries: [AndroidOffload.RemoteEntry] {
        phoneEntries + phoneStockItemsHere.map(AndroidOffload.RemoteEntry.init(stock:))
    }

    /// Stable ids for SelectionState, which works in Int64. Kept for the session so a refresh does not
    /// lose the selection. Keyed on the phone as well as the path: two phones share every folder name, and
    /// the full path already keeps `DCIM/…` and `Documents/…` apart.
    func phoneId(_ path: String) -> Int64 {
        let key = (selectedPhone ?? "") + "\n" + path
        if let id = phoneIds[key] { return id }
        let id = Int64(phoneIds.count + 1)
        phoneIds[key] = id
        return id
    }

    func phoneClick(_ entry: AndroidOffload.RemoteEntry, command: Bool = false, shift: Bool = false) {
        phoneFocus = entry.path
        phoneSelection.click(phoneId(entry.path), order: phoneVisibleClips.map { phoneId($0.path) },
                             command: command, shift: shift)
        // With a preview open, picking another clip shows that clip: the preview follows the click, the
        // way a contact sheet does, instead of making the person close the first one to look at the next.
        // ⌘ and ⇧ are selection and stay selection.
        if !command, !shift, let showing = phonePreviewRemote, showing != entry.path {
            previewPhone(entry)
        }
    }

    /// The clip the right column describes: the one last clicked, whether or not it is playing.
    var phoneFocusEntry: AndroidOffload.RemoteEntry? {
        guard let phoneFocus else { return nil }
        return phoneEntries.first { !$0.isDirectory && $0.path == phoneFocus }
            ?? phoneStockItemsHere.first { $0.remotePath == phoneFocus }.map(AndroidOffload.RemoteEntry.init(stock:))
    }

    /// The transform the phone preview bakes into its frames, or nil to show them as recorded. A stock movie
    /// is shown as recorded: it is the phone camera's Rec.709 video, never DirectLog, whatever its name says.
    var phonePreviewLook: DirectLogCST.Profile? {
        guard !showLog, let clip = phonePreviewClip, !clip.isStock else { return nil }
        return DirectLogCST.profile(filename: (clip.path as NSString).lastPathComponent,
                                    colorSpace: clip.colorSpace, transfer: clip.transfer)
    }

    /// What the colour chip names: the transfer of the clip in front — a phone clip's own, when the phone page
    /// is open, because "Apple Log" is the wrong word for an ARRI file. The name is read before the catalogue's
    /// colour columns, which carry whatever the container claimed.
    var colourLookName: String {
        func named(_ path: String, _ fallback: String?) -> String? {
            let name = (path as NSString).lastPathComponent
            return DirectLog.recognise(filename: name)?.transfer ?? fallback
                // The name carries no colour: the file says, once a copy of it has been read.
                ?? (BlackmagicCamera.recognise(filename: name) ? "As recorded" : nil)
        }
        var transfer: String?
        // A stock item carries no log to develop: it is shown as the phone recorded it.
        if phoneFocusEntry?.isStock == true || phonePreviewClip?.isStock == true { return "As recorded" }
        if let entry = phoneFocusEntry {
            transfer = named(entry.path, phonePreviewRemote == entry.path ? phonePreviewClip?.transfer : nil)
        } else if let clip = phonePreviewClip {
            transfer = named(clip.path, clip.transfer)
        } else if let clip = selectedClip {
            transfer = named(clip.path, clip.transfer)
        }
        let name = transfer ?? "Apple Log"
        if showLog { return name }
        // A user look plays on MCRAW only; a DirectLog or phone clip in front keeps its CST.
        if case .user = activeLook.source, colourFrontIsRaw, let look = selectedUserLook { return look.shortName }
        // A recording with no conversion plays as it is, switch or no switch.
        if let transfer, DirectLogCST.profile(colorSpace: nil, transfer: transfer) == nil { return transfer }
        return "\(name) → Rec.709"
    }

    /// True when the clip the colour chip describes plays through the MCRAW chain (or nothing is in front).
    var colourFrontIsRaw: Bool {
        if phoneFocusEntry != nil || phonePreviewClip != nil { return false }
        return (selectedClip?.kind ?? .mcraw) == .mcraw
    }

    /// The tile's own picture once the clip has been previewed: the frame ffmpeg took of the copy in the
    /// cache. The library's poster is preferred when the clip is already on disk, because that is the same
    /// picture the library grid shows.
    func phoneThumbURL(for entry: AndroidOffload.RemoteEntry) -> URL? {
        guard let serial = selectedPhone else { return nil }
        return AndroidOffload.cachedThumb(remote: entry.path, size: entry.size, serial: serial)
    }

    func posterExists(_ id: Int64) -> Bool {
        FileManager.default.fileExists(atPath: VaultPaths.posterURL(id).path)
    }

    /// Fill in the tiles for clips whose preview copy is already in the cache — no adb round trip, just a
    /// decode of a file that is already here. Sequential: each one is an ffmpeg run.
    func fillPhoneThumbs() {
        guard let serial = selectedPhone, !phoneThumbsRunning else { return }
        let pending = phoneAllEntries.filter { entry in
            guard !entry.isDirectory else { return false }
            return AndroidOffload.cachedThumb(remote: entry.path, size: entry.size, serial: serial) == nil
                && AndroidOffload.cachedPreview(remote: entry.path, size: entry.size, serial: serial) != nil
        }
        guard !pending.isEmpty else { return }
        phoneThumbsRunning = true
        Task { @MainActor in
            for entry in pending.prefix(40) {
                guard selectedPhone == serial else { break }
                guard let copy = AndroidOffload.cachedPreview(remote: entry.path, size: entry.size,
                                                              serial: serial) else { continue }
                let made = await Task.detached(priority: .utility) { () -> URL? in
                    guard let indexed = try? LibraryModel.previewIndex(copy, entry: entry) else { return nil }
                    return self.renderPhoneThumb(from: copy, entry: entry, indexed: indexed, serial: serial)
                }.value
                if made != nil { phoneThumbVersion += 1 }
            }
            phoneThumbsRunning = false
        }
    }

    /// The selected clips in the phone view.
    var phoneSelectedEntries: [AndroidOffload.RemoteEntry] {
        phoneVisibleClips.filter { phoneSelection.contains(phoneId($0.path)) }
    }

    /// The clips a Fetch Thumbnails action would cover: the selection when there is one, else the
    /// visible clips. Only clips without a cached tile are included.
    var phoneThumbnailCandidates: [AndroidOffload.RemoteEntry] {
        guard let serial = selectedPhone else { return [] }
        let chosen = phoneSelectedEntries
        let base = chosen.isEmpty ? phoneVisibleClips : chosen
        return base.filter { entry in
            AndroidOffload.cachedThumb(remote: entry.path, size: entry.size, serial: serial) == nil
        }
    }

    /// Open the confirmation for a thumbnail fetch. Nothing is pulled until the sheet is accepted.
    func requestPhoneThumbnails() {
        guard let serial = selectedPhone, phoneThumbJob?.running != true,
              !offloadRunning, !phoneLoading else { return }
        let entries = phoneThumbnailCandidates
        guard !entries.isEmpty else {
            notice = "Every clip in this view already has a thumbnail."
            return
        }
        phoneThumbRequest = PhoneThumbRequest(serial: serial, entries: entries)
    }

    /// Pull, decode and cache one thumbnail at a time. MCRAW needs the raw decoder; DirectLog can use the
    /// movie path. A temporary copy is removed after its JPEG exists unless it is the clip being previewed.
    func startPhoneThumbnails(_ request: PhoneThumbRequest) {
        guard phoneThumbJob?.running != true, !offloadRunning else { return }
        let stop = StopFlag()
        phoneThumbStop = stop
        phoneThumbRequest = nil
        var job = PhoneThumbJob(serial: request.serial, total: request.entries.count,
                                totalBytes: request.bytes)
        phoneThumbJob = job

        Task { @MainActor in
            for entry in request.entries {
                if stop.isSet { break }
                job.current = entry.name
                job.stopping = stop.isSet
                phoneThumbJob = job
                let hadCopy = AndroidOffload.cachedPreview(remote: entry.path, size: entry.size,
                                                           serial: request.serial) != nil
                struct Outcome { var made = false; var copy: URL?; var error: String? }
                let outcome = await Task.detached(priority: .utility) { () -> Outcome in
                    var result = Outcome()
                    do {
                        let copy = try AndroidOffload.cachedPreview(remote: entry.path, size: entry.size,
                                                                     serial: request.serial)
                            ?? AndroidOffload.fetchForPreview(entry.path, size: entry.size, serial: request.serial)
                        result.copy = hadCopy ? nil : copy
                        guard let indexed = try? LibraryModel.previewIndex(copy, entry: entry) else {
                            result.error = "the copy could not be read"
                            return result
                        }
                        result.made = self.renderPhoneThumb(from: copy, entry: entry, indexed: indexed,
                                                            serial: request.serial) != nil
                        if !result.made { result.error = "the thumbnail could not be rendered" }
                    } catch {
                        result.error = "\(error)"
                    }
                    return result
                }.value

                // The copy was only pulled to make one frame. Keep it if it is the preview on screen, or
                // if it was already in the cache before this job (the person may want it).
                if let copy = outcome.copy, phonePreviewRemote != entry.path {
                    try? FileManager.default.removeItem(at: copy)
                }
                job.done += 1
                job.doneBytes += entry.size
                if outcome.made { job.saved += 1; phoneThumbVersion += 1 } else { job.failed += 1 }
                if let error = outcome.error { notice = "Thumbnail \(entry.name): \(error)" }
                phoneThumbJob = job
            }
            job.running = false
            job.stopping = false
            job.current = nil
            phoneThumbJob = job
            phoneThumbStop = nil
            if job.failed == 0 {
                notice = "Fetched \(job.saved) thumbnail\(job.saved == 1 ? "" : "s")."
            } else {
                notice = "Fetched \(job.saved) thumbnail\(job.saved == 1 ? "" : "s") · \(job.failed) failed."
            }
            fillPhoneThumbs()
        }
    }

    func stopPhoneThumbnails() {
        phoneThumbStop?.set(true)
        phoneThumbJob?.stopping = true
    }

    /// A phone thumbnail for a copy that is already on this Mac. A DirectLog movie can be read by ffmpeg,
    /// but an MCRAW container cannot: it needs the raw decoder, or every MCRAW tile stays on the film
    /// placeholder and the Preview card never gets a poster. `PosterGenerator` is the same renderer the
    /// library uses, so the tile matches a library poster rather than inventing a second look.
    nonisolated private func renderPhoneThumb(from copy: URL, entry: AndroidOffload.RemoteEntry,
                                  indexed: Catalog.IndexResult, serial: String?) -> URL? {
        let clip = indexed.clip
        let out = AndroidOffload.thumbURL(remote: entry.path, size: entry.size, serial: serial)
        // A photo is read by ImageIO, upright; a stock movie by ffmpeg like DirectLog, below.
        if clip.kind == .still {
            return PhoneGallery.renderStillThumb(from: copy, remote: entry.path, size: entry.size, serial: serial)
        }
        if clip.kind == .mcraw {
            let request = PosterGenerator.Request(clipId: 0, path: copy.path,
                                                  width: clip.width, height: clip.height,
                                                  fps: clip.fps ?? 24, rotation: indexed.rotation,
                                                  frameCount: clip.numFrames, kind: .mcraw)
            if case .written(let url) = PosterGenerator.render(request, to: out, maxWidth: 480) {
                return url
            }
            return nil
        }
        return AndroidOffload.renderThumb(from: copy, remote: entry.path, size: entry.size,
                                          serial: serial, at: (clip.durationS ?? 1) / 2)
    }

    /// A local clip with the same file name and size: the same recording, already decoded once, so its
    /// poster can stand in for a thumbnail the phone cannot provide.
    func localClipId(for entry: AndroidOffload.RemoteEntry) -> Int64? {
        localByNameSize["\(entry.name)|\(entry.size)"]
    }

    func phoneSidecar(for entry: AndroidOffload.RemoteEntry) -> AndroidOffload.RemoteEntry? {
        guard !entry.isStock else { return nil }
        return AndroidOffload.sidecars(for: entry, in: phoneEntries).first
    }

    func phoneSidecarImage(_ sidecar: AndroidOffload.RemoteEntry) async -> NSImage? {
        guard let serial = selectedPhone else { return nil }
        // Keyed on path, size and date, so a replaced sidecar is fetched again.
        var h: UInt64 = 0xcbf29ce484222325
        for b in sidecar.path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let ext = (sidecar.name as NSString).pathExtension
        let local = URL(fileURLWithPath: NSString(string: "~/.mcvault/phone-thumbs").expandingTildeInPath)
            .appendingPathComponent(serial.replacingOccurrences(of: ":", with: "_"))
            .appendingPathComponent(String(format: "%016llx-%lld-%lld.%@", h, sidecar.size, sidecar.mtime, ext))
        guard let url = await SidecarPuller.shared.fetch(sidecar.path, serial: serial, to: local) else { return nil }
        return NSImage(contentsOf: url)
    }

    // MARK: transfers

    /// Validate and stage a batch. Copy starts at once; Offload waits for the confirmation sheet.
    /// A batch that will not fit on the destination is refused here, with the shortfall.
    func requestTransfer(files: [AndroidOffload.RemoteFile], roots: [String], serial: String,
                         mode: AndroidOffload.Mode, origin: PendingTransfer.Origin,
                         stock: [StockCamera.StockItem] = []) {
        guard !offloadRunning, !files.isEmpty || !stock.isEmpty else { return }
        let destination = URL(fileURLWithPath: NSString(string: offloadDestination).expandingTildeInPath)
        let pending = PendingTransfer(origin: origin, files: files, roots: roots, serial: serial,
                                      mode: mode, destination: destination, stock: stock)
        do { try checkSpace(pending) } catch {
            offloadStatus = "Refusing to start: \(error)"
            return
        }
        if mode == .offload { pendingTransfer = pending } else { startTransfer(pending) }
    }

    /// The phone page's Copy / Offload button: the selection split by source.
    func requestPhoneBatch(_ entries: [AndroidOffload.RemoteEntry], mode: AndroidOffload.Mode) {
        guard let serial = selectedPhone else { return }
        let batch = PhoneGallery.batch(entries)
        guard !batch.isEmpty else { return }
        // Every root of the phone, not just the one in view: a selection may span DCIM and Documents, and
        // each file is filed relative to its own folder.
        requestTransfer(files: batch.motionCam, roots: phoneRootList(for: serial), serial: serial,
                        mode: mode, origin: .browser, stock: batch.stock)
    }

    private func checkSpace(_ p: PendingTransfer) throws {
        try PhoneGallery.checkSpace(PhoneGallery.Batch(motionCam: p.files, stock: p.stock), source: p.source,
                                    sourceRoots: p.roots, destination: p.destination, mode: p.mode)
    }

    /// One batch on the phone page, whatever its sources: the MotionCam files through `AndroidOffload.transfer`
    /// (Copy or Offload, with its receipt), then the stock items through `StockCamera.copy` (the same mode, into
    /// the same destination's day folders; an Offload adds them to the same receipt). The same `TransferBatch` draws both — one progress bar, one Stop, one
    /// row state per file — and what landed is indexed afterwards: MotionCam by the scan the Options switch asks
    /// for, stock always, from this batch's own results.
    func startTransfer(_ p: PendingTransfer) {
        guard !offloadRunning else { return }
        // Again, in case the disk filled while the confirmation sheet was up.
        do { try checkSpace(p) } catch { offloadStatus = "Refusing to start: \(error)"; return }

        // Offload always verifies md5; there is deliberately no way to switch that off here.
        let verify = p.mode == .offload ? true : copyVerifyHash
        let model = offloadDevices.first { $0.serial == p.serial }?.model
        let used = p.usedRoots
        let stockReceipted = p.mode == .offload && !p.stock.isEmpty
        let sources = used + (stockReceipted ? [PhoneGallery.stockSource] : [])
        let writer = ReceiptWriter(OffloadReceipt(serial: p.serial, model: model,
                                                  source: p.files.isEmpty ? "/sdcard/DCIM/Camera" : p.source,
                                                  sources: sources.count > 1 ? sources : nil,
                                                  destination: p.destination.path, mode: p.mode,
                                                  hashVerified: verify))
        let stop = StopFlag()
        transferStop = stop
        let batch = TransferBatch(mode: p.mode, serial: p.serial, files: p.files, destination: p.destination,
                                  verified: verify, sourceRoots: used, stock: p.stock)
        let started = batch.startedAt
        transferBatch = batch
        offloadRunning = true
        offloadProgress = 0
        offloadStatus = p.mode == .offload ? "Offloading…" : "Copying…"
        let indexAfter = offloadIndexAfter
        let dbURL = catalog?.url
        let total = batch.files.count
        let first = p.files.count      // where the stock items start in the batch

        pollPartFile()
        Task { @MainActor in
            var report = AndroidOffload.Report()
            if !p.files.isEmpty {
                report = await Task.detached(priority: .userInitiated) {
                    AndroidOffload.transfer(p.files, source: p.source, sourceRoots: p.roots,
                                            to: p.destination, serial: p.serial,
                                            mode: p.mode, verifyHash: verify, receipt: writer,
                                            progress: { done, _, bytes in
                        Task { @MainActor in self.batchTick(done, of: total, bytes: bytes) }
                    }, shouldStop: { stop.isSet },
                    fileStarted: { index, part in
                        Task { @MainActor in self.transferBatch?.begin(index, part: part) }
                    }, fileFinished: { index, result in
                        let url = writer.url
                        Task { @MainActor in self.transferBatch?.finish(index, result, receipt: url) }
                    })
                }.value
            }

            var stockReport: StockCamera.CopyReport?
            if !p.stock.isEmpty {
                if stop.isSet {
                    report.stopped = true   // the stock items were not reached
                } else {
                    // What the MotionCam part accounted for, so the bar carries on from where it stopped.
                    let base = report.results.filter { $0.outcome != .failed }.reduce(Int64(0)) { $0 + $1.size }
                    let items = p.stock
                    let byPath = Dictionary(items.map { ($0.remotePath, $0) }, uniquingKeysWith: { a, _ in a })
                    let copied = await Task.detached(priority: .userInitiated) {
                        StockCamera.copy(items, to: p.destination, serial: p.serial, mode: p.mode,
                                         progress: { done, _, bytes in
                            Task { @MainActor in self.batchTick(first + done, of: total, bytes: base + bytes) }
                        }, shouldStop: { stop.isSet },
                        fileStarted: { index, part in
                            Task { @MainActor in self.transferBatch?.begin(first + index, part: part) }
                        }, fileFinished: { index, result in
                            let file = PhoneGallery.fileResult(result, item: byPath[result.remotePath])
                            // Here, not on the main actor: the record of a deletion is on disk before the next file.
                            if stockReceipted { writer.record(file) }
                            let url = stockReceipted ? writer.url : nil
                            Task { @MainActor in self.transferBatch?.finish(first + index, file, receipt: url) }
                        })
                    }.value
                    stockReport = copied
                    report.results += copied.results.map { PhoneGallery.fileResult($0, item: byPath[$0.remotePath]) }
                    report.copied += copied.copied
                    report.skipped += copied.skipped
                    report.failed += copied.failed
                    report.bytes += copied.bytes
                    report.deleted += copied.deleted
                    report.stopped = report.stopped || copied.stopped
                    if stockReceipted, !copied.results.isEmpty { report.receiptURL = writer.finish(stopped: report.stopped) }
                }
            }

            offloadRunning = false
            offloadProgress = 1
            transferBatch?.end(report, receiptError: writer.lastError.map { "\($0)" })
            var status = "Copied \(report.copied), skipped \(report.skipped), failed \(report.failed) · \(bytes(report.bytes))"
            if p.mode == .offload { status += " · deleted \(report.deleted) from phone" }
            if report.stopped { status += " · stopped" }
            let wantsReceipt = !p.files.isEmpty || (stockReceipted && !report.results.isEmpty)
            if wantsReceipt, report.receiptURL == nil {
                status += " · RECEIPT NOT WRITTEN: \(writer.lastError.map { "\($0)" } ?? "unknown")"
            }
            offloadStatus = status
            transferSummary = TransferSummary(origin: p.origin, mode: p.mode, report: report, stockOnly: !wantsReceipt)
            refreshReceipts()
            if p.origin == .sheet { offloadFiles = [] }
            if let gone = stockReport.map({ Set($0.results.filter(\.phoneDeleted).map(\.remotePath)) }), !gone.isEmpty {
                phoneStockItems[p.serial]?.removeAll { gone.contains($0.remotePath) }
                refreshPhoneStock(for: p.serial)
            }
            if selectedPhone == p.serial { reloadPhoneFolder() }
            if !p.files.isEmpty { discoverPhones(force: true) }

            // Stock first: its marker is written, so the scan below leaves those files to it.
            if let stockReport {
                await indexStockCopy(stockReport, items: p.stock, serial: p.serial, batchStarted: started)
            }
            let motionCamLanded = report.results.filter { $0.outcome != .failed && $0.sourceRoot != PhoneGallery.stockSource }.count
            if indexAfter, motionCamLanded > 0, let dbURL {
                let destination = p.destination
                let ok = await Task.detached(priority: .utility) { () -> Int in
                    guard let catalog = try? Catalog(url: dbURL) else { return 0 }
                    return Scanner.scan(roots: [destination], catalog: catalog) { _ in }.ok
                }.value
                notice = "Indexed \(ok) clip(s) from \(destination.lastPathComponent)"
                if transferBatch?.startedAt == started { transferBatch?.indexed = ok }
                reload()
            }
        }
    }

    /// One progress report from either part of a batch, counted across the whole batch.
    func batchTick(_ done: Int, of total: Int, bytes: Int64) {
        guard offloadRunning else { return }
        offloadProgress = Double(done) / Double(max(1, total))
        offloadStatus = "\(done)/\(total) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
        transferBatch?.done = done; transferBatch?.doneBytes = bytes
    }

    /// Stops between files; the file in flight finishes (or fails) normally.
    func stopTransfer() {
        transferStop.set(true)
        transferBatch?.stopRequested = true
    }

    /// The pull itself reports nothing, so the row's "Pulling · 41%" is the partial file's size against
    /// the phone's, read twice a second while a batch runs. It only reads. Each read is also a sample for
    /// the batch's speed, so the peek's MB/s is measured over the last few seconds, not one tick.
    private func pollPartFile() {
        Task { @MainActor in
            while offloadRunning {
                if let part = transferBatch?.currentPart {
                    let size = await Task.detached(priority: .utility) {
                        (try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value
                    }.value
                    if transferBatch?.currentPart == part, let size { transferBatch?.currentBytes = size }
                }
                transferBatch?.sample(at: Date())
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    func refreshReceipts() {
        receipts = ReceiptStore.load()
    }

    func revealReceipts(_ url: URL? = nil) {
        if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        else { NSWorkspace.shared.open(ReceiptStore.directory) }
    }

    func chooseOffloadDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use folder"
        panel.directoryURL = URL(fileURLWithPath: NSString(string: offloadDestination).expandingTildeInPath)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in self.offloadDestination = url.path }
        }
    }

    static let newSinceFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "d MMM"; return f
    }()

    func newSinceText(_ n: AndroidOffload.NewSince) -> String {
        "\(n.count) new clip\(n.count == 1 ? "" : "s") since \(Self.newSinceFmt.string(from: n.since))"
    }
}

// MARK: - What the phone screen reads

/// Where the next batch will be filed, as the destination card previews it.
struct DestinationPlan: Equatable {
    struct Folder: Equatable {
        let name: String
        let count: Int
        /// Already on disk (a day folder or a project folder for that day) rather than about to be made.
        let exists: Bool
        /// `261121_*.mcraw`
        let pattern: String
    }
    var folders: [Folder] = []
    /// Names with no date: these keep the phone's own path.
    var undated = 0
    /// The latest dated folder already there that the batch does not touch, for context.
    var previous: String?
}

/// One step of a phone path, for the breadcrumb and the sidebar tree.
struct PhoneCrumb: Hashable {
    let name: String
    let path: String
}

extension LibraryModel {
    /// adb reports the model with its spaces as underscores (`Galaxy_S25_Ultra`); this puts them back.
    static func phoneName(_ device: AndroidOffload.Device) -> String {
        (device.model ?? device.serial).replacingOccurrences(of: "_", with: " ")
    }

    var selectedDevice: AndroidOffload.Device? {
        offloadDevices.first { $0.serial == selectedPhone }
    }

    /// The paths a phone calls its internal storage.
    static let internalStorage = ["/sdcard", "/storage/emulated/0", "/storage/self/primary"]

    private static func trimmed(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// `/sdcard/Documents/MotionCam` → Internal storage › Documents › MotionCam.
    func phoneCrumbs(_ path: String) -> [PhoneCrumb] {
        let p = Self.trimmed(path)
        var crumbs: [PhoneCrumb] = []
        var acc = ""
        var rest = Substring(p)
        if let base = Self.internalStorage.first(where: { p == $0 || p.hasPrefix($0 + "/") }) {
            crumbs.append(PhoneCrumb(name: "Internal storage", path: base))
            acc = base
            rest = p.dropFirst(base.count)
        }
        for part in rest.split(separator: "/") {
            acc += "/" + part
            crumbs.append(PhoneCrumb(name: String(part), path: acc))
        }
        return crumbs
    }

    /// At or under one of the phone's source folders (or the combined view of them): the browser opens these.
    /// Above them is context only.
    func phoneReachable(_ path: String) -> Bool {
        if path == Self.phoneCombined { return phoneHasManyRoots }
        return phoneCurrentRoots.contains { AndroidOffload.isUnder(path, root: $0) }
    }

    /// What the phone's recordings are called as a whole, by the apps whose folders are read.
    nonisolated static func phoneHomeName(_ roots: [String]) -> String {
        let blackmagic = roots.filter { ($0 as NSString).lastPathComponent == "Blackmagic Camera" }.count
        if blackmagic == 0 { return "MotionCam" }
        return blackmagic == roots.count ? "Blackmagic Camera" : "All cameras"
    }
    var phoneHomeName: String { Self.phoneHomeName(phoneCurrentRoots) }

    /// The browser's breadcrumb. One folder: its path from the phone's storage, as it always was. Several:
    /// `MotionCam` (all of them) › the folder's root (`Documents`) › the subfolders under it — so two roots
    /// that both hold a `Trip` folder are never confused, and the way back to the combined view is one click.
    var phoneBrowserCrumbs: [PhoneCrumb] {
        guard phoneHasManyRoots else { return phoneCrumbs(phoneFolder) }
        var crumbs = [PhoneCrumb(name: phoneHomeName, path: Self.phoneCombined)]
        guard let root = AndroidOffload.sourceRoot(for: phoneFolder, in: phoneCurrentRoots) else { return crumbs }
        crumbs.append(PhoneCrumb(name: AndroidOffload.sourceName(root, among: phoneCurrentRoots), path: root))
        var acc = root
        for part in phoneFolder.dropFirst(root.count).split(separator: "/") {
            acc += "/" + part
            crumbs.append(PhoneCrumb(name: String(part), path: acc))
        }
        return crumbs
    }

    /// Clips under a phone's source folders, from the listing discovery already made for "new since".
    func phoneClipCount(_ serial: String) -> Int? { phoneClipFiles[serial]?.count }

    /// The sidebar's Folders · Phone: the source folder's path from the storage root, then every folder
    /// beneath it that holds clips, each with its subtotal. Above the source folder the subtotal is the
    /// source folder's, since nothing else is listed.
    ///
    /// With more than one source folder: `MotionCam` (the combined view) at the top with everything's total,
    /// each source folder under it with its own, and each one's clip folders under that.
    var phoneTree: [FolderNode] {
        guard let serial = selectedPhone else { return [] }
        let roots = phoneCurrentRoots.map(Self.trimmed)
        if roots.count > 1 { return phoneTree(roots: roots, files: phoneClipFiles[serial] ?? []) }
        let root = roots[0]
        let files = (phoneClipFiles[serial] ?? []).filter { $0.path.hasPrefix(root + "/") }
        var counts: [String: Int] = [:]
        for f in files {
            var dir = (f.path as NSString).deletingLastPathComponent
            while dir.count > root.count {
                counts[dir, default: 0] += 1
                dir = (dir as NSString).deletingLastPathComponent
            }
        }
        let crumbs = phoneCrumbs(root)
        var nodes: [FolderNode] = []
        for (i, c) in crumbs.enumerated() {
            var n = FolderNode(path: c.path, name: c.name, depth: i)
            n.subtotal = files.count
            if i + 1 < crumbs.count { n.children = [crumbs[i + 1].path] }
            else { n.children = counts.keys.filter { ($0 as NSString).deletingLastPathComponent == root } }
            nodes.append(n)
        }
        let base = crumbs.count - 1
        let below = counts.keys.sorted {
            $0.split(separator: "/").lexicographicallyPrecedes($1.split(separator: "/")) {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
        }
        for dir in below {
            let depth = base + dir.dropFirst(root.count).split(separator: "/").count
            var n = FolderNode(path: dir, name: (dir as NSString).lastPathComponent, depth: depth)
            n.subtotal = counts[dir] ?? 0
            n.children = counts.keys.filter { ($0 as NSString).deletingLastPathComponent == dir }
            nodes.append(n)
        }
        return nodes
    }

    private func phoneTree(roots: [String], files: [AndroidOffload.RemoteFile]) -> [FolderNode] {
        var top = FolderNode(path: Self.phoneCombined, name: Self.phoneHomeName(roots), depth: 0)
        top.subtotal = files.filter { f in roots.contains { AndroidOffload.isUnder(f.path, root: $0) } }.count
        top.children = roots
        var nodes = [top]
        for root in roots {
            let mine = files.filter { AndroidOffload.sourceRoot(for: $0.path, in: roots) == root }
            var counts: [String: Int] = [:]
            for f in mine {
                var dir = (f.path as NSString).deletingLastPathComponent
                while dir.count > root.count {
                    counts[dir, default: 0] += 1
                    dir = (dir as NSString).deletingLastPathComponent
                }
            }
            var node = FolderNode(path: root, name: AndroidOffload.sourceName(root, among: roots), depth: 1)
            node.subtotal = mine.count
            node.children = counts.keys.filter { ($0 as NSString).deletingLastPathComponent == root }
            nodes.append(node)
            let below = counts.keys.sorted {
                $0.split(separator: "/").lexicographicallyPrecedes($1.split(separator: "/")) {
                    $0.localizedStandardCompare($1) == .orderedAscending
                }
            }
            for dir in below {
                var n = FolderNode(path: dir, name: (dir as NSString).lastPathComponent,
                                   depth: 1 + dir.dropFirst(root.count).split(separator: "/").count)
                n.subtotal = counts[dir] ?? 0
                n.children = counts.keys.filter { ($0 as NSString).deletingLastPathComponent == dir }
                nodes.append(n)
            }
        }
        return nodes
    }

    /// `261121_151521_VIDEO_117mm.mcraw` → `15:15:21`, read from the name MotionCam gives a clip.
    static func phoneShotTime(_ name: String) -> String? {
        let c = Array(name)
        guard c.count >= 13, c[6] == "_", c[0 ..< 6].allSatisfy(\.isNumber), c[7 ..< 13].allSatisfy(\.isNumber)
        else { return nil }
        return "\(String(c[7 ..< 9])):\(String(c[9 ..< 11])):\(String(c[11 ..< 13]))"
    }

    /// `…_VIDEO_117mm.mcraw` → `117 mm`.
    static func phoneLens(_ name: String) -> String? {
        guard let r = name.range(of: #"_[0-9]+(\.[0-9]+)?mm"#, options: .regularExpression) else { return nil }
        return String(name[r].dropFirst().dropLast(2)) + " mm"
    }

    /// The library's copy of a phone clip (same name and size), whose header gives duration and fps.
    func localClip(for entry: AndroidOffload.RemoteEntry) -> Clip? {
        guard let id = localClipId(for: entry) else { return nil }
        return allClips.first { $0.id == id }
    }

    var offloadDestinationURL: URL {
        URL(fileURLWithPath: NSString(string: offloadDestination).expandingTildeInPath)
    }

    /// Clips the catalogue already holds under the destination.
    var destinationClipCount: Int {
        let root = offloadDestinationURL.path + "/"
        return allClips.filter { $0.path.hasPrefix(root) }.count
    }

    /// Where `files` would be filed: the same `DateFolderOrganiser` the transfer runs, asked in advance — by the
    /// name's date for a MotionCam clip, by MediaStore's capture day for a stock item (`stock`, by phone path),
    /// which lands in the same day folders. Remembered per destination and batch, since the card is redrawn on
    /// every progress tick.
    func destinationPlan(for files: [(name: String, stock: StockCamera.StockItem?)]) -> DestinationPlan {
        let dest = offloadDestinationURL
        let key = dest.path + "\n" + files.map { $0.name + ($0.stock.map { "@" + StockCamera.dayFolder(for: $0) } ?? "") }
            .joined(separator: "\n")
        if let cached = destinationPlanCache, cached.key == key { return cached.plan }
        let fm = FileManager.default
        var organiser = DateFolderOrganiser(root: dest)
        var counts: [String: Int] = [:]
        var pattern: [String: String] = [:]
        var plan = DestinationPlan()
        for (name, stock) in files {
            let folder: String
            let shape: String
            if let stock {
                folder = StockCamera.relativeFolder(for: stock, organiser: &organiser)
                shape = stock.kind == .still ? "stock stills" : "stock movies"
            } else {
                guard let day = organiser.relativePath(forFileName: name) else { plan.undated += 1; continue }
                folder = day
                shape = "\(name.prefix(6))_*.mcraw"
            }
            if let had = pattern[folder], had != shape {
                pattern[folder] = had.hasPrefix("stock") && shape.hasPrefix("stock") ? "stock stills + movies" : "mixed"
            } else if pattern[folder] == nil {
                pattern[folder] = shape
            }
            counts[folder, default: 0] += 1
        }
        plan.folders = counts.keys.sorted().map {
            DestinationPlan.Folder(name: $0, count: counts[$0] ?? 0,
                                   exists: fm.fileExists(atPath: dest.appendingPathComponent($0).path),
                                   pattern: pattern[$0] ?? "")
        }
        let dated = ((try? fm.contentsOfDirectory(atPath: dest.path)) ?? [])
            .filter { $0.count >= 8 && $0.prefix(8).allSatisfy(\.isNumber) && counts[$0] == nil }
            .sorted()
        if let first = plan.folders.first?.name { plan.previous = dated.last { $0 < first } }
        else { plan.previous = dated.last }
        destinationPlanCache = (key, plan)
        return plan
    }

    func receipts(for serial: String) -> [(url: URL, receipt: OffloadReceipt)] {
        receipts.filter { $0.receipt.serial == serial }
    }

    /// "6.09 of 11.23 GB": the unit once when both sides share it.
    func bytesPair(_ part: Int64, _ whole: Int64) -> String {
        let a = bytes(part), b = bytes(whole)
        let x = a.split(whereSeparator: \.isWhitespace), y = b.split(whereSeparator: \.isWhitespace)
        if x.count == 2, y.count == 2, x[1] == y[1] { return "\(x[0]) of \(b)" }
        return "\(a) of \(b)"
    }

    /// Verification only (`--snapshot --batch <n>`): selects the folder's first `count` clips and draws
    /// an Offload batch over them part-way through, without adb or a disk being touched. With `done`
    /// equal to `count` the batch is ended as a finished one is, for the card's "Last batch" state.
    func simulateBatch(count: Int, done: Int, mode: AndroidOffload.Mode = .offload, stock: Int = 0) {
        guard let serial = selectedPhone else { return }
        // With two MotionCam folders the staged batch takes from both in turn, so the picture shows a batch
        // that spans them — the case a single-root batch could never draw.
        let roots = phoneRootList(for: serial)
        var picked: [AndroidOffload.RemoteEntry]
        if roots.count > 1 {
            let byRoot = roots.map { root in phoneVisibleClips.filter { AndroidOffload.sourceRoot(for: $0.path, in: roots) == root } }
            picked = []
            var i = 0
            while picked.count < count, byRoot.contains(where: { i < $0.count }) {
                for list in byRoot where i < list.count && picked.count < count { picked.append(list[i]) }
                i += 1
            }
        } else {
            picked = Array(phoneVisibleRecordings.prefix(count))
        }
        // `stock` stock items join the batch after the MotionCam files, as a mixed batch has them.
        let stockPicked = Array(phoneVisibleClips.filter(\.isStock).prefix(stock))
        phoneSelection.selectAll((picked + stockPicked).map { phoneId($0.path) })
        transferMode = mode
        let receipt = ReceiptStore.directory.appendingPathComponent("snapshot-receipt.json")
        let files = picked.map(\.remoteFile)
        let items = stockPicked.compactMap(\.stock)
        var batch = TransferBatch.simulated(mode: mode, serial: serial, files: files,
                                            destination: offloadDestinationURL, done: done, receipt: receipt,
                                            sourceRoots: AndroidOffload.roots(of: files, in: roots), stock: items)
        let total = batch.files.count
        if done >= total, total > 0 {
            var report = AndroidOffload.Report()
            report.results = (0 ..< total).compactMap { batch.result(at: $0) }
            report.copied = report.results.count
            report.deleted = report.results.filter(\.phoneDeleted).count
            report.bytes = batch.doneBytes
            report.receiptURL = batch.expectsReceipt ? receipt : nil
            batch.end(report, receiptError: nil)
            // Drawn, not run: the stock rows a real batch would index next. The count is the batch's own.
            if !items.isEmpty { batch.stockIndexed = items.count; batch.stockIndexNew = items.count }
            transferBatch = batch
            offloadRunning = false
            offloadProgress = 1
            return
        }
        transferBatch = batch
        offloadRunning = true
        offloadProgress = Double(done) / Double(max(1, total))
        offloadStatus = "\(done)/\(total)"
    }
}

// MARK: - Sidebar

/// The sidebar's DIRECT ATTACHED section: USB (or network) phones as sources.
struct PhonesSection: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        if !model.adbMissing {
            VStack(alignment: .leading, spacing: 0) {
                SidebarSectionHeader(title: "Direct attached") {
                    if model.phoneDiscovering {
                        ProgressView().controlSize(.mini).scaleEffect(0.7)
                            .frame(width: SidebarMetrics.glyph, height: SidebarMetrics.glyph)
                    } else {
                        Button { model.discoverPhones(force: true) } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(SidebarMetrics.symbolFont(Theme.Typography.caption).weight(.semibold))
                                .frame(width: SidebarMetrics.glyph, height: SidebarMetrics.glyph)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Look for USB phones again")
                    }
                }

                ForEach(model.offloadDevices, id: \.serial) { device in
                    if device.isUsable {
                        PhoneRow(device: device, storage: model.phoneStorage[device.serial],
                             count: model.phoneClipCount(device.serial),
                                 fresh: model.phoneNew[device.serial],
                                 selected: model.selectedPhone == device.serial,
                                 model: model)
                    } else {
                        HStack(spacing: Theme.Space.s) {
                            SidebarPlate(symbol: "iphone.slash", warning: true)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(device.model ?? device.serial)
                                    .font(Theme.Typography.system(Theme.Typography.body))
                                    .foregroundStyle(Theme.Text.primary)
                                    .lineLimit(1)
                                Text(device.state == "unauthorized" ? "Accept the USB debugging prompt" : device.state)
                                    .font(Theme.Typography.system(Theme.Typography.caption))
                                    .foregroundStyle(Theme.Status.warning)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Theme.Space.s)
                        .frame(height: SidebarMetrics.navTwoHeight)
                        .help("Unlock the phone and accept the USB debugging prompt, then Refresh")
                    }
                }
                if model.offloadDevices.isEmpty {
                    SidebarNote(text: model.phoneDiscoveryError ?? "no phone attached")
                }
            }
        }
    }
}

struct PhoneRow: View {
    let device: AndroidOffload.Device
    let storage: AndroidOffload.Storage?
    /// Clips under the phone's source folder, from discovery's listing.
    let count: Int?
    let fresh: AndroidOffload.NewSince?
    let selected: Bool
    @ObservedObject var model: LibraryModel

    /// adb names a network phone `host:port`; anything else came over the cable.
    private var transport: String { device.serial.contains(":") ? "Network" : "USB" }

    private var storageLine: String {
        "\(transport) · " + (storage.map { "\(model.bytes($0.free)) free of \(model.bytes($0.total))" } ?? "storage unknown")
    }

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Button { model.selectPhone(device.serial) } label: {
                HStack(spacing: Theme.Space.s) {
                    SidebarPlate(symbol: "smartphone")
                    VStack(alignment: .leading, spacing: 0) {
                        Text(LibraryModel.phoneName(device))
                            .font(Theme.Typography.system(Theme.Typography.body,
                                                          weight: selected ? Theme.Typography.weightSemibold
                                                                           : Theme.Typography.weightRegular))
                            .foregroundStyle(selected ? Theme.Accent.text : Theme.Text.primary)
                            .lineLimit(1)
                        Text(storageLine)
                            .font(Theme.Typography.system(Theme.Typography.caption))
                            .foregroundStyle(Theme.Text.tertiary)
                            .lineLimit(1)
                        if let fresh, fresh.count > 0 {
                            Text(model.newSinceText(fresh))
                                .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
                                .foregroundStyle(Theme.Accent.text)
                                .padding(.horizontal, Theme.Space.xs)
                                .frame(height: SidebarMetrics.sumHeight)
                                .background(Capsule().fill(Theme.Accent.wash))
                                .lineLimit(1)
                                .padding(.top, Theme.Space.hair)
                        }
                    }
                    Spacer(minLength: 0)
                    if let count {
                        Text("\(count)")
                            .font(Theme.Typography.system(Theme.Typography.caption).monospacedDigit())
                            .foregroundStyle(selected ? Theme.Text.secondary : Theme.Text.tertiary)
                            .fixedSize()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A narrow sidebar cuts the storage line short; the tooltip carries it whole.
            .help("\(LibraryModel.phoneName(device)) · \(storageLine)")

            Button { model.discoverPhones(force: true); if selected { model.reloadPhoneFolder() } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(SidebarMetrics.symbolFont(Theme.Typography.caption).weight(.semibold))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            .buttonStyle(.plain)
            .help("Refresh this phone")
        }
        .padding(.horizontal, Theme.Space.s)
        .padding(.vertical, Theme.Space.xxs)
        .frame(minHeight: SidebarMetrics.navTwoHeight)
        .sidebarSelection(selected)
        .contextMenu {
            Button("Refresh") { model.discoverPhones(force: true); if selected { model.reloadPhoneFolder() } }
            // adb can only drop a phone it reached over the network; a USB phone is unplugged by hand.
            if device.serial.contains(":") {
                Button("Disconnect") {
                    let serial = device.serial
                    Task.detached { try? AndroidOffload.disconnect(serial: serial) }
                    if selected { model.leavePhone() }
                    model.discoverPhones(force: true)
                }
            }
        }
    }
}

// MARK: - Browser
//
// The phone screen's card and column are in PhoneOffload.swift; the contact sheet (Grid) is here.

/// The phone's contact sheet: the folder's clips as the library grid's 3:4 tiles (Grid.swift), at the
/// same tile size. A phone clip has no header yet, so the caption is its name and its size and date;
/// "New" and "On disk" sit where the library tile has its duration and lens.
struct PhoneGrid: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let small = model.tileWidth < GridMetrics.smallBelow
        let gap = small ? GridMetrics.smallGap : GridMetrics.gap
        GeometryReader { outer in
            let fit = GridMetrics.columns(width: outer.size.width - 2 * GridMetrics.side,
                                          target: model.tileWidth, gap: gap)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: fit.count),
                          spacing: gap) {
                    ForEach(model.phoneVisible, id: \.path) { e in
                        if e.isDirectory { folderTile(e, small: small) } else { PhoneTile(entry: e, model: model, small: small) }
                    }
                }
                .padding(.horizontal, GridMetrics.side)
                .padding(.top, GridMetrics.top)
                .padding(.bottom, GridMetrics.bottom)
            }
            .scrollIndicators(.never)
        }
    }

    /// A folder: the tile's shape on `--field`, the folder glyph in `--text` and its name.
    private func folderTile(_ e: AndroidOffload.RemoteEntry, small: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: small ? GridMetrics.smallRadius : GridMetrics.radius,
                                     style: .continuous)
        return VStack(spacing: Theme.Space.xs) {
            Image(systemName: "folder")
                .font(.system(size: small ? 26 : 34, weight: .light))
                .foregroundStyle(Theme.Accent.text)
            Text(e.name)
                .font(Theme.Typography.mono(small ? Theme.Typography.micro : Theme.Typography.caption))
                .foregroundStyle(Theme.Text.primary)
                .lineLimit(2).multilineTextAlignment(.center)
                .padding(.horizontal, GridMetrics.pad)
            if model.phoneShowingCombined, let source = model.phoneSourceLabel(for: e.path) {
                PhoneSourceTag(text: source, small: small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aspectRatio(GridMetrics.aspect, contentMode: .fit)
        .background(shape.fill(Theme.Surface.field))
        .overlay(shape.strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
        .contentShape(shape)
        .onTapGesture { model.openPhoneFolder(e.path) }
        .help("Open \(e.name)")
    }
}

/// One phone clip as a tile.
private struct PhoneTile: View {
    let entry: AndroidOffload.RemoteEntry
    @ObservedObject var model: LibraryModel
    let small: Bool
    @State private var landscape = false
    @State private var hovering = false

    private var fetching: Bool { model.phonePreviewFetching == entry.name }
    /// Hover, a real fetch in flight, or `--hover` in a snapshot: the states that show the pill.
    private var previewShown: Bool {
        hovering || fetching || (AppSnapshot.hoveredPhoneTile.map(entry.name.contains) ?? false)
    }

    var body: some View {
        let selected = model.phoneSelection.contains(model.phoneId(entry.path))
        let isNew = model.selectedPhone.flatMap { model.phoneNew[$0] }?.paths.contains(entry.path) == true
        let onDisk = model.localClipId(for: entry) != nil
        // In the combined view, which folder the clip is in: first in the caption, or a corner pill where the
        // small tile has no caption.
        // A stock item says where it is from (`STOCK`) and what it is (`MOVIE`/`STILL`) in the same quiet
        // pills; the folder tags are MotionCam's.
        let stock = entry.stock
        let source = stock != nil ? nil : (model.phoneShowingCombined ? model.phoneSourceLabel(for: entry.path) : nil)
        let when = stock.map { $0.captureDate.map(LibraryModel.dateFmt.string(from:)) ?? "undated" }
            ?? LibraryModel.dateFmt.string(from: entry.date)
        let detail = [stock.map { _ in "STOCK" }, source, model.bytes(entry.size), when]
            .compactMap { $0 }.joined(separator: " · ")
        ArtTile(small: small, selected: selected, landscape: landscape,
                title: small ? ClipTile.shortName(entry.name) : entry.name,
                detail: small ? nil : detail) {
            PhoneThumb(entry: entry, model: model, large: true) { size in landscape = size.width > size.height }
        } lead: {
            if isNew { ArtPill(text: "New", small: small) }
            if let stock {
                ArtPill(text: stock.kind == .still ? "STILL" : "MOVIE", small: small)
                    .help(stock.kind == .still ? "A photograph from the phone’s camera app"
                                               : "A video from the phone’s camera app")
            }
            if landscape { OrientationGlyph() }
        } trail: {
            if small, let source { ArtPill(text: source, small: true).help("In \(source) on the phone") }
            if stock != nil {
                ArtPill(text: "STOCK", small: small)
                    .help("Stock camera · \(StockCamera.ownerLabel(stock?.ownerPackage))")
            }
            if onDisk { ArtPill(text: "On disk", small: small).help("Already in the library") }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.phoneClick(entry, command: NSEvent.modifierFlags.contains(.command),
                                         shift: NSEvent.modifierFlags.contains(.shift)) }
        // The list rows have had a double-click since they were written; the tiles did not, so the same
        // gesture did nothing here. Both now preview: one click selects, two clicks play.
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.previewPhone(entry) })
        // The affordance the tile can actually be hit: a word, over the middle of the artwork, on hover —
        // and left up, greyed and unclickable, while the copy is being fetched.
        .overlay { previewPill }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
        .help(entry.isStock ? "\(entry.name) — stock camera · double-click or hover to preview"
                            : "\(entry.name) — double-click or hover to preview")
    }

    /// Centred rather than in a corner: in a 108 pt tile the corners belong to the badges, and a
    /// circular 11 pt glyph there was a target the owner could not hit (and nobody was told about).
    @ViewBuilder private var previewPill: some View {
        if previewShown {
            Button { model.previewPhone(entry) } label: {
                HStack(spacing: small ? 3 : 5) {
                    if fetching {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: small ? 7 : 8, weight: .bold))
                    }
                    Text(fetching ? "Fetching…" : "Preview")
                        .font(.system(size: small ? 9 : 10.5, weight: .semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, small ? 8 : 11)
                .padding(.vertical, small ? 3 : 5)
                .background(Capsule().fill(Color.black.opacity(0.66)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(fetching)
            .help("Preview this clip — fetches a temporary copy; the phone keeps the original")
        }
    }
}

/// What a phone clip looks like: the library's poster when the clip is already on disk (the same picture
/// the library grid shows), else the frame ffmpeg took of its preview copy, else a sidecar preview the
/// phone wrote, else an honest placeholder with the name, size and date.
struct PhoneThumb: View {
    let entry: AndroidOffload.RemoteEntry
    @ObservedObject var model: LibraryModel
    /// The contact sheet's tile: letterboxed on `--art`. Otherwise the table's small fill-cropped thumb.
    var large = false
    /// Called with the picture's size once there is one; the contact sheet uses it to tell landscape.
    var onLoad: ((CGSize) -> Void)? = nil
    @State private var sidecarImage: NSImage?
    @State private var thumbImage: NSImage?

    var body: some View {
        Group {
            if let id = model.localClipId(for: entry), model.posterExists(id) {
                Poster(id: id, version: model.posterVersion, fit: large, matte: large ? .clear : Theme.Surface.field, onLoad: onLoad)
                    .background(large ? Theme.Surface.art : Theme.Surface.page)
            } else if let image = thumbImage ?? sidecarImage {
                ZStack {
                    large ? Theme.Surface.art : Theme.Surface.page
                    Image(nsImage: image).resizable().aspectRatio(contentMode: large ? .fit : .fill)
                }
            } else {
                ZStack {
                    if large {
                        // No picture to show: the tile's caption already gives the name, size and date.
                        Theme.Surface.art
                        Image(systemName: entry.isStill ? "photo" : "film").font(.system(size: 18, weight: .light))
                            .foregroundStyle(Theme.Surface.artMeta)
                    } else {
                        Theme.Surface.field
                        Image(systemName: entry.isStill ? "photo" : "iphone").font(.system(size: 10))
                            .foregroundStyle(Theme.Text.tertiary.opacity(0.6))
                    }
                }
            }
        }
        // Keyed on the thumbnail counter as well as the entry: a picture written after the tile was drawn
        // (a preview that just finished, a poster backfilled in the background) arrives here.
        .task(id: "\(entry.path)#\(entry.size)#\(model.phoneThumbVersion)#\(model.posterVersion)") {
            if let url = model.phoneThumbURL(for: entry) {
                thumbImage = NSImage(contentsOf: url)
                if let thumbImage, (thumbImage.size.width > 0) { onLoad?(thumbImage.size) }
            }
            if thumbImage == nil, let sidecar = model.phoneSidecar(for: entry) {
                sidecarImage = await model.phoneSidecarImage(sidecar)
                if let sidecarImage { onLoad?(sidecarImage.size) }
            }
        }
    }
}

// MARK: - Confirmation + summary

/// Confirmation before a thumbnail fetch. It is not a transfer and writes nothing to the library, but it
/// does pull every chosen clip in full, so the number and bytes are shown before anything starts.
struct PhoneThumbConfirmSheet: View {
    let request: PhoneThumbRequest
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let n = request.entries.count
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "photo.stack")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(Theme.Accent.text)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Fetch \(n) thumbnail\(n == 1 ? "" : "s")?")
                        .font(Theme.Typography.system(15, weight: Theme.Typography.weightSemibold))
                        .foregroundStyle(Theme.Text.primary)
                    Text("\(model.bytes(request.bytes)) · from \(model.selectedDevice.map(LibraryModel.phoneName) ?? "the phone")")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.secondary)
                    Text("MCRAW and DirectLog files must be pulled in full before one frame can be decoded. Each temporary copy is removed once its thumbnail is written; the phone is never changed.")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Fetch") {
                    let req = request
                    dismiss()
                    model.startPhoneThumbnails(req)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 500)
        .onExitCommand { dismiss() }
    }
}

/// The only door to deleting anything from a phone. Cancel is the default button (Return), so the
/// destructive choice always takes a deliberate click.
struct OffloadConfirmSheet: View {
    let pending: PendingTransfer
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let stock = pending.stock.count
        let n = pending.files.count + stock
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 24)).foregroundStyle(Theme.Status.error)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Copy \(n) file\(n == 1 ? "" : "s") (\(model.bytes(pending.bytes))) and delete them from the phone?")
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("This cannot be undone.")
                        .font(.system(size: 12, weight: .medium))
                    Text("Each file is deleted only after its copy in \(pending.destination.path) matches the phone's size and md5. A file that fails either check stays on the phone. A receipt of every file is written to \(ReceiptStore.directory.path).")
                        .font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    if stock > 0 {
                        Text("\(stock == n ? (n == 1 ? "This is" : "These are") : "\(stock) of these \(stock == 1 ? "is" : "are")") from the phone’s own camera roll. Deleted files skip the gallery’s Trash, and a gallery that syncs to the cloud may remove them there too.")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.Status.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Copy and Delete from Phone", role: .destructive) {
                    let p = pending
                    dismiss()
                    model.startTransfer(p)
                }
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 480)
        .onExitCommand { dismiss() }
    }
}

struct TransferSummarySheet: View {
    let summary: TransferSummary
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let r = summary.report
        let failed = r.results.filter { $0.outcome == .failed }
        let deleted = r.results.filter(\.phoneDeleted)
        let keptCopied = r.results.filter { $0.outcome == .copied && !$0.phoneDeleted }
        let skipped = r.results.filter { $0.outcome == .skipped }
        VStack(alignment: .leading, spacing: 10) {
            Text(title(r)).font(.system(size: 13, weight: .semibold))
            if summary.mode == .offload && !failed.isEmpty {
                Text("Files that failed were not deleted from the phone.")
                    .font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    section(summary.mode == .offload ? "Failed — kept on phone" : "Failed", failed, Theme.Status.error)
                    section("Copied — deleted from phone", deleted, Theme.Status.ok)
                    section(summary.mode == .offload ? "Copied — kept on phone" : "Copied", keptCopied, Theme.Status.ok)
                    section("Skipped — already on disk", skipped, Theme.Text.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120, maxHeight: 320)
            HStack {
                if let url = r.receiptURL {
                    Button("Reveal Receipt") { model.revealReceipts(url) }
                    Text(url.lastPathComponent).font(.system(size: 9, design: .monospaced)).foregroundStyle(Theme.Text.tertiary)
                } else if summary.stockOnly {
                    // A stock copy leaves the phone as it was and writes no receipt.
                    Text("No receipt · the phone was not changed")
                        .font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                } else {
                    Text("The receipt could not be written.").font(.system(size: 11)).foregroundStyle(Theme.Status.error)
                }
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 560)
    }

    private func title(_ r: AndroidOffload.Report) -> String {
        var t = "\(summary.mode == .offload ? "Offload" : "Copy"): copied \(r.copied)"
        if r.skipped > 0 { t += ", skipped \(r.skipped)" }
        if summary.mode == .offload { t += ", deleted \(r.deleted) from phone" }
        if r.failed > 0 { t += ", failed \(r.failed)" }
        if r.stopped { t += " (stopped)" }
        return t
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [AndroidOffload.FileResult], _ tint: Color) -> some View {
        if !items.isEmpty {
            Text("\(title.uppercased())  \(items.count)")
                .font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1.2)
                .foregroundStyle(tint).padding(.top, 6)
            // A batch drawn from more than one phone folder says which each file came from — as its receipt does.
            let roots = Set(summary.report.results.compactMap(\.sourceRoot)).subtracting([PhoneGallery.stockSource]).sorted()
            let spans = Set(summary.report.results.compactMap(\.sourceRoot)).count > 1
            ForEach(Array(items.enumerated()), id: \.offset) { _, f in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if spans, let root = f.sourceRoot {
                        if root == PhoneGallery.stockSource { StockTag() } else { PhoneSourceTag(text: AndroidOffload.sourceName(root, among: roots).uppercased()) }
                    }
                    Text(f.name).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                    Text(f.note ?? model.bytes(f.size)).font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(2).truncationMode(.middle)
                }
            }
        }
    }
}
