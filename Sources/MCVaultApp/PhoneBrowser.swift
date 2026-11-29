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
    let source: String
    let serial: String
    let mode: AndroidOffload.Mode
    let destination: URL
    var bytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

struct TransferSummary: Identifiable {
    let id = UUID()
    let origin: PendingTransfer.Origin
    let mode: AndroidOffload.Mode
    let report: AndroidOffload.Report
}

/// The batch the phone screen shows: the one running, or after it ends, the last one, until the next starts.
/// Built from the transfer's own callbacks, so every row's state is what the transfer reported.
struct TransferBatch {
    let mode: AndroidOffload.Mode
    let serial: String
    let files: [AndroidOffload.RemoteFile]
    let destination: URL
    let verified: Bool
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

    init(mode: AndroidOffload.Mode, serial: String, files: [AndroidOffload.RemoteFile], destination: URL,
         verified: Bool) {
        self.mode = mode; self.serial = serial; self.files = files; self.destination = destination
        self.verified = verified
        order = Dictionary(files.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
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
        if current == index { current = nil; currentPart = nil }
        if let receipt { receiptURL = receipt }
    }

    mutating func end(_ report: AndroidOffload.Report, receiptError: String?) {
        running = false; current = nil; currentPart = nil
        self.report = report
        if let url = report.receiptURL { receiptURL = url }
        self.receiptError = report.receiptURL == nil ? (receiptError ?? "unknown") : nil
        for (i, r) in report.results.enumerated() where results[i] == nil { results[i] = r }
    }

    /// The verification-only stand-in `--snapshot --batch` draws: the first `done` files landed and
    /// verified (and removed, for Offload), the next one part-way through its pull, the rest queued.
    static func simulated(mode: AndroidOffload.Mode, serial: String, files: [AndroidOffload.RemoteFile],
                          destination: URL, done: Int, receipt: URL?) -> TransferBatch {
        var b = TransferBatch(mode: mode, serial: serial, files: files, destination: destination, verified: true)
        var organiser = DateFolderOrganiser(root: destination)
        for (i, f) in files.prefix(done).enumerated() {
            let day = organiser.relativePath(forFileName: f.name) ?? ""
            let local = destination.appendingPathComponent(day).appendingPathComponent(f.name).path
            b.results[i] = AndroidOffload.FileResult(remotePath: f.path, localPath: local, size: f.size,
                                                     outcome: .copied, phoneDeleted: mode == .offload)
            b.doneBytes += f.size
        }
        b.done = min(done, files.count)
        if done < files.count {
            b.current = done
            b.currentPart = destination.appendingPathComponent(".snapshot.mcvault-part")
            b.currentBytes = files[done].size * 41 / 100
        }
        b.receiptURL = receipt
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
        let roots = Dictionary(uniqueKeysWithValues: offloadDevices.map { ($0.serial, phoneRoot(for: $0.serial)) })
        let fallbackRoot = phoneRoot(for: "")
        Task { @MainActor in
            struct Found: Sendable {
                var adbMissing = false
                var error: String?
                var devices: [AndroidOffload.Device] = []
                var storage: [String: AndroidOffload.Storage] = [:]
                var fresh: [String: AndroidOffload.NewSince] = [:]
                var files: [String: [AndroidOffload.RemoteFile]] = [:]
            }
            let found = await Task.detached(priority: .utility) { () -> Found in
                var f = Found()
                guard AndroidOffload.adbPath != nil else { f.adbMissing = true; return f }
                do { f.devices = try AndroidOffload.devices() } catch { f.error = "\(error)"; return f }
                let receipts = ReceiptStore.load().map(\.receipt)
                for d in f.devices where d.isUsable {
                    f.storage[d.serial] = try? AndroidOffload.storage(serial: d.serial)
                    // One recursive listing per phone, for the "new since" badge.
                    let files = (try? AndroidOffload.list(source: roots[d.serial] ?? fallbackRoot,
                                                          serial: d.serial, timeout: 30)) ?? []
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

    func phoneRoot(for serial: String) -> String {
        let saved = UserDefaults.standard.dictionary(forKey: "phoneSources") as? [String: String]
        return saved?[serial] ?? offloadSource
    }

    func setPhoneRoot(_ path: String, for serial: String) {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var saved = UserDefaults.standard.dictionary(forKey: "phoneSources") as? [String: String] ?? [:]
        saved[serial] = trimmed
        UserDefaults.standard.set(saved, forKey: "phoneSources")
        if selectedPhone == serial { openPhoneFolder(trimmed) }
    }

    // MARK: browsing

    func selectPhone(_ serial: String) {
        let changed = selectedPhone != serial
        // A preview belongs to the phone page it was opened from: a different phone must not inherit
        // a strip playing a clip from the last one.
        if changed { closePhonePreview() }
        selectedPhone = serial
        if changed || phoneEntries.isEmpty {
            phoneEntries = []
            // A root the person has chosen is respected. Otherwise ask the phone where it keeps its
            // recordings: a folder that no longer exists (or never did on this Android version) used to
            // leave the browser empty with no explanation.
            if savedPhoneRoot(for: serial) != nil {
                openPhoneFolder(phoneRoot(for: serial))
            } else {
                resolvePhoneRoot(for: serial)
            }
        }
    }

    /// One adb round trip, off the main thread, to find MotionCam's folder on this phone.
    func resolvePhoneRoot(for serial: String) {
        phoneLoading = true
        phoneFolder = phoneRoot(for: serial)
        Task { @MainActor in
            let found = await Task.detached(priority: .userInitiated) {
                AndroidOffload.discoverSource(serial: serial)
            }.value
            guard selectedPhone == serial else { return }
            if let found {
                setPhoneRoot(found, for: serial)
                offloadSource = found
            } else {
                openPhoneFolder(phoneRoot(for: serial))
            }
        }
    }

    private func savedPhoneRoot(for serial: String) -> String? {
        let saved = UserDefaults.standard.dictionary(forKey: "phoneSources") as? [String: String]
        return saved?[serial]
    }

    /// Leaving the phone page stops the preview. The strip used to vanish while its decoder kept
    /// running, and the clip stayed in the model — so the next visit drew a strip that was already
    /// playing a file nobody had asked for again.
    func leavePhone() {
        closePhonePreview()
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
        guard let indexed = try? Scanner.indexOne(url: url) else {
            phonePreviewPending = nil
            phonePreviewRemote = nil
            notice = "The preview copy of \(url.lastPathComponent) could not be read."
            return
        }
        phonePreviewClip = indexed.clip
        phonePreviewRotation = indexed.rotation
        phonePreviewRemote = entry?.path
        phonePreviewPending = nil
        notice = "Previewing a temporary copy — the phone still has the original."
        // The copy is on disk now, so the tile can have a picture. One decode, off the main thread.
        if let entry {
            let serial = selectedPhone, mid = (indexed.clip.durationS ?? 1) / 2
            Task { @MainActor in
                let made = await Task.detached(priority: .utility) {
                    AndroidOffload.renderThumb(from: url, remote: entry.path, size: entry.size,
                                               serial: serial, at: mid)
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

    var phoneCurrentRoot: String { selectedPhone.map(phoneRoot(for:)) ?? offloadSource }

    var phoneCanGoUp: Bool {
        let root = phoneCurrentRoot.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let here = phoneFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return here.count > root.count && here.hasPrefix(root)
    }

    func phoneUp() {
        guard phoneCanGoUp else { return }
        openPhoneFolder((phoneFolder as NSString).deletingLastPathComponent)
    }

    /// Breadcrumb from the source folder down to the current one.
    var phoneBreadcrumb: [(name: String, path: String)] {
        let root = phoneCurrentRoot.hasSuffix("/") && phoneCurrentRoot.count > 1
            ? String(phoneCurrentRoot.dropLast()) : phoneCurrentRoot
        var crumbs = [(name: (root as NSString).lastPathComponent, path: root)]
        guard phoneFolder.hasPrefix(root + "/") else { return crumbs }
        var path = root
        for part in phoneFolder.dropFirst(root.count + 1).split(separator: "/") {
            path += "/" + part
            crumbs.append((String(part), path))
        }
        return crumbs
    }

    func reloadPhoneFolder() {
        guard let serial = selectedPhone else { return }
        phoneListingToken += 1
        let token = phoneListingToken
        let folder = phoneFolder
        phoneLoading = true
        phoneError = nil
        Task { @MainActor in
            let result: Result<[AndroidOffload.RemoteEntry], Error> = await Task.detached(priority: .userInitiated) {
                Result { try AndroidOffload.listFolder(folder, serial: serial) }
            }.value
            guard token == phoneListingToken else { return }   // the user has moved on
            phoneLoading = false
            switch result {
            case .success(let entries):
                phoneEntries = entries
                phoneSelection.reconcile(with: phoneVisibleClips.map { phoneId($0.path) }, autoSelectFirst: false)
                fillPhoneThumbs()
            case .failure(let error):
                phoneEntries = []
                phoneError = "\(error)"
            }
        }
    }

    /// Folders first (by name), then clips in the app's current sort order, filtered by the toolbar's
    /// filter field.
    var phoneVisible: [AndroidOffload.RemoteEntry] {
        let q = search.lowercased()
        let rows = phoneEntries.filter { ($0.isDirectory || $0.isClip) && (q.isEmpty || $0.name.lowercased().contains(q)) }
        let dirs = rows.filter(\.isDirectory)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var clips = rows.filter(\.isClip)
        switch sortKey {
        case .shot: clips.sort { ($0.mtime, $0.name) < ($1.mtime, $1.name) }
        case .size: clips.sort { ($0.size, $0.name) < ($1.size, $1.name) }
        default:    clips.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return dirs + (sortAscending ? clips : clips.reversed())
    }

    var phoneVisibleClips: [AndroidOffload.RemoteEntry] { phoneVisible.filter(\.isClip) }

    /// Stable ids for SelectionState, which works in Int64. Kept for the session so a refresh does not
    /// lose the selection.
    func phoneId(_ path: String) -> Int64 {
        if let id = phoneIds[path] { return id }
        let id = Int64(phoneIds.count + 1)
        phoneIds[path] = id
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
    }

    /// The transform the phone preview bakes into its frames, or nil to show them as recorded.
    var phonePreviewLook: DirectLogCST.Profile? {
        guard !showLog, let clip = phonePreviewClip else { return nil }
        return DirectLogCST.profile(filename: (clip.path as NSString).lastPathComponent,
                                    colorSpace: clip.colorSpace, transfer: clip.transfer)
    }

    /// What the colour chip names: the transfer of the clip in front — a phone clip's own, when the phone page
    /// is open, because "Apple Log" is the wrong word for an ARRI file. The name is read before the catalogue's
    /// colour columns, which carry whatever the container claimed.
    var colourLookName: String {
        func named(_ path: String, _ fallback: String?) -> String? {
            DirectLog.recognise(filename: (path as NSString).lastPathComponent)?.transfer ?? fallback
        }
        var transfer: String?
        if let entry = phoneFocusEntry {
            transfer = named(entry.path, nil)
        } else if let clip = phonePreviewClip {
            transfer = named(clip.path, clip.transfer)
        } else if let clip = selectedClip {
            transfer = named(clip.path, clip.transfer)
        }
        let name = transfer ?? "Apple Log"
        return showLog ? name : "\(name) → Rec.709"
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
        let pending = phoneEntries.filter { entry in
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
                    guard let indexed = try? Scanner.indexOne(url: copy) else { return nil }
                    let mid = (indexed.clip.durationS ?? 1) / 2
                    return AndroidOffload.renderThumb(from: copy, remote: entry.path, size: entry.size,
                                                      serial: serial, at: mid)
                }.value
                if made != nil { phoneThumbVersion += 1 }
            }
            phoneThumbsRunning = false
        }
    }

    var phoneSelectedEntries: [AndroidOffload.RemoteEntry] {
        phoneVisibleClips.filter { phoneSelection.contains(phoneId($0.path)) }
    }

    /// A local clip with the same file name and size: the same recording, already decoded once, so its
    /// poster can stand in for a thumbnail the phone cannot provide.
    func localClipId(for entry: AndroidOffload.RemoteEntry) -> Int64? {
        localByNameSize["\(entry.name)|\(entry.size)"]
    }

    func phoneSidecar(for entry: AndroidOffload.RemoteEntry) -> AndroidOffload.RemoteEntry? {
        AndroidOffload.sidecars(for: entry, in: phoneEntries).first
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
    func requestTransfer(files: [AndroidOffload.RemoteFile], source: String, serial: String,
                         mode: AndroidOffload.Mode, origin: PendingTransfer.Origin) {
        guard !offloadRunning, !files.isEmpty else { return }
        let destination = URL(fileURLWithPath: NSString(string: offloadDestination).expandingTildeInPath)
        do {
            try AndroidOffload.checkSpace(files, source: source, destination: destination, mode: mode)
        } catch {
            offloadStatus = "Refusing to start: \(error)"
            return
        }
        let pending = PendingTransfer(origin: origin, files: files, source: source, serial: serial,
                                      mode: mode, destination: destination)
        if mode == .offload { pendingTransfer = pending } else { startTransfer(pending) }
    }

    func startTransfer(_ p: PendingTransfer) {
        guard !offloadRunning else { return }
        // Again, in case the disk filled while the confirmation sheet was up.
        do { try AndroidOffload.checkSpace(p.files, source: p.source, destination: p.destination, mode: p.mode) }
        catch { offloadStatus = "Refusing to start: \(error)"; return }

        // Offload always verifies md5; there is deliberately no way to switch that off here.
        let verify = p.mode == .offload ? true : copyVerifyHash
        let model = offloadDevices.first { $0.serial == p.serial }?.model
        let writer = ReceiptWriter(OffloadReceipt(serial: p.serial, model: model, source: p.source,
                                                  destination: p.destination.path, mode: p.mode,
                                                  hashVerified: verify))
        let stop = StopFlag()
        transferStop = stop
        transferBatch = TransferBatch(mode: p.mode, serial: p.serial, files: p.files, destination: p.destination,
                                      verified: verify)
        offloadRunning = true
        offloadProgress = 0
        offloadStatus = p.mode == .offload ? "Offloading…" : "Copying…"
        let indexAfter = offloadIndexAfter
        let dbURL = catalog?.url

        pollPartFile()
        Task { @MainActor in
            let report = await Task.detached(priority: .userInitiated) {
                AndroidOffload.transfer(p.files, source: p.source, to: p.destination, serial: p.serial,
                                        mode: p.mode, verifyHash: verify, receipt: writer,
                                        progress: { done, total, bytes in
                    let fraction = Double(done) / Double(max(1, total))
                    let text = "\(done)/\(total) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
                    Task { @MainActor in
                        self.offloadProgress = fraction; self.offloadStatus = text
                        self.transferBatch?.done = done; self.transferBatch?.doneBytes = bytes
                    }
                }, shouldStop: { stop.isSet },
                fileStarted: { index, part in
                    Task { @MainActor in self.transferBatch?.begin(index, part: part) }
                }, fileFinished: { index, result in
                    let url = writer.url
                    Task { @MainActor in self.transferBatch?.finish(index, result, receipt: url) }
                })
            }.value
            offloadRunning = false
            offloadProgress = 1
            transferBatch?.end(report, receiptError: writer.lastError.map { "\($0)" })
            var status = "Copied \(report.copied), skipped \(report.skipped), failed \(report.failed) · \(bytes(report.bytes))"
            if p.mode == .offload { status += " · deleted \(report.deleted) from phone" }
            if report.stopped { status += " · stopped" }
            if report.receiptURL == nil { status += " · RECEIPT NOT WRITTEN: \(writer.lastError.map { "\($0)" } ?? "unknown")" }
            offloadStatus = status
            transferSummary = TransferSummary(origin: p.origin, mode: p.mode, report: report)
            refreshReceipts()
            if p.origin == .sheet { offloadFiles = [] }
            if selectedPhone == p.serial { reloadPhoneFolder() }
            discoverPhones(force: true)

            if indexAfter, report.copied + report.skipped > 0, let dbURL {
                let destination = p.destination
                let ok = await Task.detached(priority: .utility) { () -> Int in
                    guard let catalog = try? Catalog(url: dbURL) else { return 0 }
                    return Scanner.scan(roots: [destination], catalog: catalog) { _ in }.ok
                }.value
                notice = "Indexed \(ok) clip(s) from \(destination.lastPathComponent)"
                transferBatch?.indexed = ok
                reload()
            }
        }
    }

    /// Stops between files; the file in flight finishes (or fails) normally.
    func stopTransfer() {
        transferStop.set(true)
        transferBatch?.stopRequested = true
    }

    /// The pull itself reports nothing, so the row's "Pulling · 41%" is the partial file's size against
    /// the phone's, read twice a second while a batch runs. It only reads.
    private func pollPartFile() {
        Task { @MainActor in
            while offloadRunning {
                if let part = transferBatch?.currentPart {
                    let size = await Task.detached(priority: .utility) {
                        (try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value
                    }.value
                    if transferBatch?.currentPart == part, let size { transferBatch?.currentBytes = size }
                }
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

    /// At or under the phone's source folder: the browser opens these. Above it is context only.
    func phoneReachable(_ path: String) -> Bool {
        let root = Self.trimmed(phoneCurrentRoot)
        return path == root || path.hasPrefix(root + "/")
    }

    /// Clips under a phone's source folder, from the listing discovery already made for "new since".
    func phoneClipCount(_ serial: String) -> Int? { phoneClipFiles[serial]?.count }

    /// The sidebar's Folders · Phone: the source folder's path from the storage root, then every folder
    /// beneath it that holds clips, each with its subtotal. Above the source folder the subtotal is the
    /// source folder's, since nothing else is listed.
    var phoneTree: [FolderNode] {
        guard let serial = selectedPhone else { return [] }
        let root = Self.trimmed(phoneCurrentRoot)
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

    /// Where `names` would be filed: the same `DateFolderOrganiser` the transfer runs, asked in advance.
    /// Remembered per destination and batch, since the card is redrawn on every progress tick.
    func destinationPlan(for names: [String]) -> DestinationPlan {
        let dest = offloadDestinationURL
        let key = dest.path + "\n" + names.joined(separator: "\n")
        if let cached = destinationPlanCache, cached.key == key { return cached.plan }
        let fm = FileManager.default
        var organiser = DateFolderOrganiser(root: dest)
        var counts: [String: Int] = [:]
        var pattern: [String: String] = [:]
        var plan = DestinationPlan()
        for name in names {
            guard let folder = organiser.relativePath(forFileName: name) else { plan.undated += 1; continue }
            if counts[folder] == nil { pattern[folder] = "\(name.prefix(6))_*.mcraw" }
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
    func simulateBatch(count: Int, done: Int) {
        guard let serial = selectedPhone else { return }
        let picked = Array(phoneVisibleClips.prefix(count))
        phoneSelection.selectAll(picked.map { phoneId($0.path) })
        transferMode = .offload
        let receipt = ReceiptStore.directory.appendingPathComponent("snapshot-receipt.json")
        var batch = TransferBatch.simulated(mode: .offload, serial: serial, files: picked.map(\.remoteFile),
                                            destination: offloadDestinationURL, done: done, receipt: receipt)
        if done >= picked.count, !picked.isEmpty {
            var report = AndroidOffload.Report()
            report.results = (0 ..< picked.count).compactMap { batch.result(at: $0) }
            report.copied = report.results.count
            report.deleted = report.results.filter(\.phoneDeleted).count
            report.bytes = batch.doneBytes
            report.receiptURL = receipt
            batch.end(report, receiptError: nil)
            transferBatch = batch
            offloadRunning = false
            offloadProgress = 1
            return
        }
        transferBatch = batch
        offloadRunning = true
        offloadProgress = Double(done) / Double(max(1, picked.count))
        offloadStatus = "\(done)/\(picked.count)"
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
        ArtTile(small: small, selected: selected, landscape: landscape,
                title: small ? ClipTile.shortName(entry.name) : entry.name,
                detail: small ? nil : "\(model.bytes(entry.size)) · \(LibraryModel.dateFmt.string(from: entry.date))") {
            PhoneThumb(entry: entry, model: model, large: true) { size in landscape = size.width > size.height }
        } lead: {
            if isNew { ArtPill(text: "New", small: small) }
            if landscape { OrientationGlyph() }
        } trail: {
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
        .help("\(entry.name) — double-click or hover to preview")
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
                        Image(systemName: "film").font(.system(size: 18, weight: .light))
                            .foregroundStyle(Theme.Surface.artMeta)
                    } else {
                        Theme.Surface.field
                        Image(systemName: "iphone").font(.system(size: 10)).foregroundStyle(Theme.Text.tertiary.opacity(0.6))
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

/// The only door to deleting anything from a phone. Cancel is the default button (Return), so the
/// destructive choice always takes a deliberate click.
struct OffloadConfirmSheet: View {
    let pending: PendingTransfer
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let n = pending.files.count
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
            ForEach(Array(items.enumerated()), id: \.offset) { _, f in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(f.name).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                    Text(f.note ?? model.bytes(f.size)).font(.system(size: 11)).foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(2).truncationMode(.middle)
                }
            }
        }
    }
}
