import Foundation
import ImageCaptureCore
import IOKit

/// The photos and videos in an iPhone's own camera roll, as the phone page's stock source.
///
/// macOS itself offers them, through the same framework the Image Capture app uses, to a phone that is on the
/// cable and unlocked. That is used rather than the phone's `DCIM` folder: the folder also holds what the person
/// has already deleted, and a file removed from it behind the Photos library's back leaves the library broken.
///
/// Items appear as `/iPhone/Camera Roll/<folder>/<name>` and travel as `StockCamera.StockItem`s, so listing,
/// preview, copying into day folders and cataloguing are the ones Android's camera roll already has.
public enum IPhoneRoll {
    public static let root = "/iPhone/Camera Roll"
    /// What these items name as the app that made them. The iPhone does not say, so it is never `ownerConfident`.
    public static let owner = "com.apple.camera"

    /// `path` is an item of the roll.
    public static func holds(_ path: String) -> Bool {
        path.hasPrefix(root + "/") && !path.split(separator: "/").contains("..")
    }

    public enum Failure: Error, CustomStringConvertible, Equatable {
        case needsCable, locked, notOffered, stalled, gone, changed
        case refused(String)

        public var description: String {
            switch self {
            case .needsCable: return "plug the iPhone into the Mac: its photos can only be read over the cable"
            case .locked: return "unlock the iPhone, then try again"
            case .notOffered: return "macOS is not offering this iPhone’s photos. Unlock it, replug the cable, and try again"
            case .stalled: return "the iPhone stopped answering. Unlock it, and try again"
            case .gone: return "it is no longer in the iPhone’s camera roll"
            case .changed: return "it changed on the phone since it was listed"
            case .refused(let why): return why
            }
        }
    }

    /// One file of the roll, as the phone describes it.
    struct Photo: Sendable, Equatable {
        var folder: String
        var name: String
        var size: Int64
        var type: String            // a uniform type identifier
        var width = 0
        var height = 0
        var duration: TimeInterval = 0
        var created: Date?
        var degrees: Int?
        /// The phone itself says other files belong to it.
        var linked = false
        var path: String { root + "/" + folder + "/" + name }
    }

    protocol Reader: Sendable {
        /// Everything in the roll, and whether the phone keeps some of it only in iCloud.
        func photos(serial: String) throws -> (photos: [Photo], inCloud: Bool)
        func copy(_ path: String, to local: URL, size: Int64?, serial: String) throws
        func thumbnail(_ path: String, serial: String) throws -> Data
        /// Ask for these to be deleted: path → why it was not.
        func delete(_ paths: [String], serial: String) throws -> [String: String]
    }

    /// A stand-in phone never reaches a real one.
    static var reader: Reader { getenv("MCVAULT_IDEVICE_DIR") != nil ? FolderRoll() : CameraRoll.shared }

    // MARK: listing

    static func list(serial: String) throws -> StockCamera.Listing {
        let answer = try reader.photos(serial: serial)
        var listing = assemble(answer.photos)
        listing.someInCloud = answer.inCloud
        return listing
    }

    /// Photos and videos, oldest first. Left out and counted: screenshots, which are the only PNGs an iPhone makes,
    /// and the short movie behind each Live Photo, which has its photo's name.
    static func assemble(_ photos: [Photo]) -> StockCamera.Listing {
        func stem(_ p: Photo) -> String { p.folder + "/" + (p.name as NSString).deletingPathExtension.uppercased() }
        func kind(_ p: Photo) -> StockCamera.Kind? {
            switch StockCamera.mediaKind(forExtension: (p.name as NSString).pathExtension) {
            case .still: .still
            case .movie: .video
            default: nil
            }
        }
        let stills = Set(photos.filter { kind($0) == .still }.map(stem))
        var listing = StockCamera.Listing(), seen = Set<String>()
        for p in photos {
            guard let kind = kind(p), p.size > 0 else { listing.excluded[.notMedia, default: 0] += 1; continue }
            if (p.name as NSString).pathExtension.lowercased() == "png" { listing.excluded[.screenshot, default: 0] += 1; continue }
            if kind == .video, stills.contains(stem(p)) { listing.excluded[.livePhotoMovie, default: 0] += 1; continue }
            guard seen.insert(p.path).inserted else { continue }
            listing.items.append(.init(remotePath: p.path, displayName: p.name, size: p.size, captureDate: p.created,
                                       duration: kind == .video && p.duration > 0 ? p.duration : nil,
                                       width: p.width, height: p.height, orientation: p.degrees, mime: mime(p),
                                       ownerPackage: owner, kind: kind, ownerConfident: false))
        }
        listing.items.sort {
            ($0.captureDate ?? .distantFuture, $0.remotePath) < ($1.captureDate ?? .distantFuture, $1.remotePath)
        }
        return listing
    }

    private static func mime(_ p: Photo) -> String {
        switch (p.name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": "image/jpeg"
        case "heic": "image/heic"
        case "heif": "image/heif"
        case "dng": "image/x-adobe-dng"
        case "webp": "image/webp"
        case "mov": "video/quicktime"
        case "mp4", "m4v": "video/mp4"
        case let other: (StockCamera.stillExtensions.contains(other) ? "image/" : "video/") + other
        }
    }

    /// Whether deleting this item would take something with it that the phone page does not list as part of it: the
    /// motion of a Live Photo, the record of an edit (`IMG_0001.AAE`, `IMG_E0001.JPG`), the other half of a RAW pair.
    static func hasOtherParts(_ path: String, serial: String) throws -> Bool {
        let photos = try reader.photos(serial: serial).photos
        guard let item = photos.first(where: { $0.path == path }) else { throw Failure.gone }
        return item.linked || photos.contains { $0.path != path && $0.folder == item.folder && shotName($0.name) == shotName(item.name) }
    }

    /// `IMG_E0001.JPG` is the edited `IMG_0001.HEIC`.
    static func shotName(_ name: String) -> String {
        (name as NSString).deletingPathExtension.uppercased()
            .replacingOccurrences(of: "_[EO]([0-9]+)$", with: "_$1", options: .regularExpression)
    }

    // MARK: one item

    static func pull(_ path: String, to local: URL, size: Int64?, serial: String) throws {
        guard holds(path) else { throw IPhone.Failure.notReadable(path) }
        try? FileManager.default.removeItem(at: local)
        do { try reader.copy(path, to: local, size: size, serial: serial) } catch {
            try? FileManager.default.removeItem(at: local)
            throw error
        }
    }

    /// The phone's own small picture of an item, put where the phone page looks for one: no need to copy a whole
    /// video to see a frame of it.
    @discardableResult
    public static func fetchThumb(_ item: StockCamera.StockItem, serial: String) throws -> URL {
        let data = try reader.thumbnail(item.remotePath, serial: serial)
        let out = AndroidOffload.thumbURL(remote: item.remotePath, size: item.size, serial: serial)
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: out, options: .atomic)
        return out
    }

    /// See `AndroidOffload.deleteFromPhone`. The roll is read before and after: what it lists decides.
    static func delete(_ files: [AndroidOffload.RemoteFile], serial: String) -> [AndroidOffload.PhoneDeletion] {
        do {
            func sizes() throws -> [String: Int64] {
                Dictionary(try reader.photos(serial: serial).photos.map { ($0.path, $0.size) }, uniquingKeysWith: { a, _ in a })
            }
            let before = try sizes()
            let wanted = files.map(\.path).filter { path in files.contains { $0.path == path && before[path] == $0.size } }
            let refusals = wanted.isEmpty ? [:] : try reader.delete(wanted, serial: serial)
            let after = wanted.isEmpty ? before : try sizes()
            return files.map { file in
                guard let size = before[file.path] else { return .gone }
                guard size == file.size else { return .kept("\(Failure.changed)") }
                if after[file.path] == nil { return .deleted }
                return .kept(refusals[file.path] ?? "the iPhone refused")
            }
        } catch {
            return files.map { _ in .kept("\(error)") }
        }
    }
}

// MARK: - The real thing

/// ImageCaptureCore speaks on the main thread and answers when it likes; callers here are on background threads and
/// want an answer. Every property is touched on the main thread only.
final class CameraRoll: NSObject, IPhoneRoll.Reader, @unchecked Sendable {
    static let shared = CameraRoll()

    private final class Phone {
        let camera: ICCameraDevice
        var opening = false, ready = false
        var error: Error?
        init(_ camera: ICCameraDevice) { self.camera = camera }
    }

    private var browser: ICDeviceBrowser?
    private var phones: [ObjectIdentifier: Phone] = [:]

    // MARK: threads

    private func onMain<T>(_ work: () -> T) -> T { Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work) }

    /// Until `done` is true, or `limit` seconds pass without `progress` changing.
    private func wait(_ limit: TimeInterval, progress: () -> Int64 = { 0 }, until done: () -> Bool) -> Bool {
        var last = onMain(progress), since = Date()
        while !onMain(done) {
            let now = onMain(progress)
            if now != last { last = now; since = Date() }
            if Date().timeIntervalSince(since) > limit { return false }
            if Thread.isMainThread { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.03)) } else { usleep(5_000) }
        }
        return true
    }

    // MARK: finding the phone

    /// The USB port the phone with this UDID is on. macOS gives its cameras other ids, so the port is what tells
    /// two iPhones apart.
    static func port(udid: String) -> Int? {
        var found: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &found) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(found) }
        let wanted = udid.replacingOccurrences(of: "-", with: "").lowercased()
        while case let device = IOIteratorNext(found), device != 0 {
            defer { IOObjectRelease(device) }
            func value(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            if (value("USB Serial Number") as? String)?.replacingOccurrences(of: "-", with: "").lowercased() == wanted {
                return (value("locationID") as? NSNumber)?.intValue
            }
        }
        return nil
    }

    /// The phone with its roll read, opening it if this is the first time.
    private func open(_ serial: String) throws -> Phone {
        guard let port = Self.port(udid: IPhone.udid(serial)) else { throw IPhoneRoll.Failure.needsCable }
        onMain {
            guard browser == nil else { return }
            let b = ICDeviceBrowser()
            b.delegate = self
            b.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
            b.start()
            browser = b
        }
        var phone: Phone?
        guard wait(10, until: {
            phone = phones.values.first { UInt32(truncatingIfNeeded: $0.camera.usbLocationID) == UInt32(truncatingIfNeeded: port) }
            return phone != nil
        }), let phone else { throw IPhoneRoll.Failure.notOffered }
        onMain {
            guard !phone.ready, !phone.opening else { return }
            phone.opening = true
            if !phone.camera.hasOpenSession { phone.error = nil }
            // As shot, not the copies iOS converts for other computers.
            phone.camera.mediaPresentation = .originalAssets
            // A session refused by a locked phone stays, and comes to life by itself when the phone is unlocked.
            if !phone.camera.hasOpenSession { phone.camera.requestOpenSession() }
        }
        // A large roll takes a while; it is stuck only when the count stops rising.
        let answered = wait(30, progress: { Int64(phone.camera.mediaFiles?.count ?? 0) + Int64(phone.camera.contentCatalogPercentCompleted) },
                            until: { phone.ready || phone.error != nil || self.phones[ObjectIdentifier(phone.camera)] !== phone })
        if let error = onMain({ phone.error }) {
            // macOS first repeats that the phone was locked when it last looked, then finds it unlocked: on a real
            // iPhone "locked" and the whole roll arrived a tenth of a second apart.
            guard Self.failure(error) == .locked, wait(3, until: { phone.ready }) else { throw Self.failure(error) }
            return phone
        }
        guard answered, onMain({ phone.ready }) else {
            onMain { phone.opening = false }
            throw onMain({ phone.camera.isAccessRestrictedAppleDevice }) ? IPhoneRoll.Failure.locked : .stalled
        }
        return phone
    }

    static func failure(_ error: Error) -> IPhoneRoll.Failure {
        let e = error as NSError
        // -9943: "Please unlock …", ImageCaptureCore's own number for a locked phone.
        return e.code == -9943 ? .locked : .refused(e.localizedDescription)
    }

    private static func files(_ phone: Phone) -> [ICCameraFile] { (phone.camera.mediaFiles ?? []).compactMap { $0 as? ICCameraFile } }

    private static func path(_ f: ICCameraFile) -> String {
        IPhoneRoll.root + "/" + (f.parentFolder?.name ?? "DCIM") + "/" + (f.name ?? "")
    }

    private func find(_ path: String, _ phone: Phone) throws -> ICCameraFile {
        guard let file = onMain({ Self.files(phone).first { Self.path($0) == path } }) else { throw IPhoneRoll.Failure.gone }
        return file
    }

    // MARK: reading

    func photos(serial: String) throws -> (photos: [IPhoneRoll.Photo], inCloud: Bool) {
        let phone = try open(serial)
        return onMain {
            (Self.files(phone).map { f in
                IPhoneRoll.Photo(folder: f.parentFolder?.name ?? "DCIM", name: f.name ?? "", size: Int64(f.fileSize), type: f.uti ?? "",
                                 width: f.width, height: f.height, duration: f.duration, created: f.creationDate,
                                 degrees: Self.degrees(f.orientation),
                                 linked: f.sidecarFiles?.isEmpty == false || f.pairedRawImage != nil)
            }, phone.camera.iCloudPhotosEnabled)
        }
    }

    static func degrees(_ o: ICEXIFOrientationType) -> Int {
        switch o.rawValue { case 3, 4: 180; case 5, 6: 90; case 7, 8: 270; default: 0 }
    }

    /// One request's answer, filled in on the main thread.
    private final class Answer<T> { var value: T?; var error: Error?; var done = false }

    func copy(_ path: String, to local: URL, size: Int64?, serial: String) throws {
        let phone = try open(serial), file = try find(path, phone)
        if let size, onMain({ Int64(file.fileSize) }) != size { throw IPhoneRoll.Failure.changed }
        let total = onMain { Int64(file.fileSize) }
        guard FileManager.default.createFile(atPath: local.path, contents: nil) else {
            throw IPhoneRoll.Failure.refused("could not write to \(local.deletingLastPathComponent().path)")
        }
        let out = try FileHandle(forWritingTo: local)
        defer { try? out.close() }
        // In pieces: the framework's own download says nothing until the whole file is there, so a long video could
        // not show its progress, or be told from a phone that has stopped answering. On an iPhone XS the pieces gave
        // the same bytes at 32 MB/s against 34.
        var done: Int64 = 0
        while done < total {
            let answer = Answer<Data>(), offset = done, length = min(4 << 20, total - done)
            onMain {
                file.requestReadData(atOffset: off_t(offset), length: off_t(length)) { data, error in
                    DispatchQueue.main.async { answer.value = data; answer.error = error; answer.done = true }
                }
            }
            guard wait(IPhone.stallLimit, until: { answer.done }) else { throw IPhoneRoll.Failure.stalled }
            if let error = onMain({ answer.error }) { throw Self.failure(error) }
            guard let data = onMain({ answer.value }), !data.isEmpty else { throw IPhoneRoll.Failure.refused("the copy is incomplete") }
            try out.write(contentsOf: data)
            done += Int64(data.count)
        }
    }

    func thumbnail(_ path: String, serial: String) throws -> Data {
        let phone = try open(serial), file = try find(path, phone)
        let answer = Answer<Data>()
        onMain {
            file.requestThumbnailData(options: [.imageSourceThumbnailMaxPixelSize: NSNumber(value: 480)]) { data, error in
                DispatchQueue.main.async { answer.value = data; answer.error = error; answer.done = true }
            }
        }
        guard wait(IPhone.stallLimit, until: { answer.done }) else { throw IPhoneRoll.Failure.stalled }
        if let error = onMain({ answer.error }) { throw Self.failure(error) }
        guard let data = onMain({ answer.value }), !data.isEmpty else { throw IPhoneRoll.Failure.refused("the iPhone has no picture of it") }
        return data
    }

    func delete(_ paths: [String], serial: String) throws -> [String: String] {
        let phone = try open(serial)
        guard onMain({ phone.camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanDeleteOneFile.rawValue) }) else {
            throw IPhoneRoll.Failure.refused("this iPhone does not let a Mac delete its photos"
                + (onMain { phone.camera.iCloudPhotosEnabled } ? ", because it uses iCloud Photos" : ""))
        }
        let wanted = Set(paths), answer = Answer<Void>()
        var refusals: [String: String] = [:]
        onMain {
            let files = Self.files(phone).filter { wanted.contains(Self.path($0)) }
            _ = phone.camera.requestDeleteFiles(files, deleteFailed: { failed in
                DispatchQueue.main.async {
                    for (item, error) in failed {
                        if let file = item as? ICCameraFile { refusals[Self.path(file)] = "\(error)" }
                    }
                }
            }, completion: { _, error in
                DispatchQueue.main.async { answer.error = error; answer.done = true }
            })
        }
        guard wait(60, progress: { Int64(phone.camera.mediaFiles?.count ?? 0) }, until: { answer.done }) else { throw IPhoneRoll.Failure.stalled }
        // The roll drops what went a moment after the answer; what it still lists then was not deleted.
        _ = wait(5, until: { !Self.files(phone).contains { wanted.contains(Self.path($0)) && refusals[Self.path($0)] == nil } })
        if let error = onMain({ answer.error }), onMain({ Self.files(phone).contains { wanted.contains(Self.path($0)) } }) {
            let why = "\(Self.failure(error))"
            return onMain { wanted.reduce(into: refusals) { $0[$1] = $0[$1] ?? why } }
        }
        return onMain { refusals }
    }
}

extension CameraRoll: ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        // Phones and tablets only: a card reader or another camera is left alone.
        guard let camera = device as? ICCameraDevice, (device.productKind ?? "").hasPrefix("iP") else { return }
        camera.delegate = self
        phones[ObjectIdentifier(camera)] = Phone(camera)
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) { phones[ObjectIdentifier(device)] = nil }
    func didRemove(_ device: ICDevice) { phones[ObjectIdentifier(device)] = nil }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        guard let error, let phone = phones[ObjectIdentifier(device)] else { return }
        phone.error = error; phone.opening = false
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        phones[ObjectIdentifier(device)]?.ready = false
        phones[ObjectIdentifier(device)]?.opening = false
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        phones[ObjectIdentifier(device)]?.ready = true
        phones[ObjectIdentifier(device)]?.error = nil
        phones[ObjectIdentifier(device)]?.opening = false
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}

// MARK: - A stand-in

/// `FAKE_IPHONE_ROOT/Camera Roll/<folder>/<file>` as the roll of the iPhone `scripts/fakeidevice` plays. Files beside
/// `Camera Roll` steer it: `locked` and `wifi-only` refuse as the phone would, `short` ends copies half-way, `flaky`
/// changes a byte of every second copy, `norm` refuses deletes, `cloud` says some photos are only in iCloud.
struct FolderRoll: IPhoneRoll.Reader {
    private var phone: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["FAKE_IPHONE_ROOT"] ?? "/nonexistent") }
    private func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: phone.appendingPathComponent(name).path) }
    private func file(_ path: String) -> URL { phone.appendingPathComponent("Camera Roll" + path.dropFirst(IPhoneRoll.root.count)) }

    func photos(serial: String) throws -> (photos: [IPhoneRoll.Photo], inCloud: Bool) {
        if has("wifi-only") { throw IPhoneRoll.Failure.needsCable }
        if has("locked") { throw IPhoneRoll.Failure.locked }
        let top = phone.appendingPathComponent("Camera Roll"), fm = FileManager.default
        var out: [IPhoneRoll.Photo] = []
        for folder in try fm.contentsOfDirectory(atPath: top.path).sorted() where !folder.hasPrefix(".") {
            for name in try fm.contentsOfDirectory(atPath: top.appendingPathComponent(folder).path).sorted() where !name.hasPrefix(".") {
                let url = top.appendingPathComponent(folder).appendingPathComponent(name)
                let a = try fm.attributesOfItem(atPath: url.path)
                var p = IPhoneRoll.Photo(folder: folder, name: name, size: (a[.size] as? NSNumber)?.int64Value ?? 0, type: "",
                                         created: a[.modificationDate] as? Date)
                if let still = StockCamera.stillFacts(url: url) { p.width = still.width; p.height = still.height }
                else if StockCamera.mediaKind(forExtension: url.pathExtension) == .movie, let movie = StockCamera.movieFacts(url: url) {
                    p.width = movie.width; p.height = movie.height; p.duration = movie.durationS ?? 0; p.degrees = movie.rotation
                }
                out.append(p)
            }
        }
        return (out, has("cloud"))
    }

    func copy(_ path: String, to local: URL, size: Int64?, serial: String) throws {
        if has("locked") { throw IPhoneRoll.Failure.locked }
        guard var data = try? Data(contentsOf: file(path)) else { throw IPhoneRoll.Failure.gone }
        if let size, Int64(data.count) != size { throw IPhoneRoll.Failure.changed }
        if has("short") { data = data.prefix(data.count / 2) }
        if has("flaky"), local.pathExtension == "mcvault-check", !data.isEmpty { data[data.startIndex] ^= 1 }
        try data.write(to: local)
    }

    func thumbnail(_ path: String, serial: String) throws -> Data {
        let url = file(path)
        if StockCamera.mediaKind(forExtension: url.pathExtension) == .still,
           let made = PhoneGallery.renderStillThumb(from: url, remote: path, size: 0, serial: serial) { return try Data(contentsOf: made) }
        guard let made = AndroidOffload.renderThumb(from: url, remote: path, size: 0, serial: serial, at: 0) else { throw IPhoneRoll.Failure.refused("the iPhone has no picture of it") }
        return try Data(contentsOf: made)
    }

    func delete(_ paths: [String], serial: String) throws -> [String: String] {
        if has("norm") { return Dictionary(uniqueKeysWithValues: paths.map { ($0, "the iPhone refused") }) }
        for path in paths { try FileManager.default.removeItem(at: file(path)) }
        return [:]
    }
}
