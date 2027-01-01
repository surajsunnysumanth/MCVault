import Foundation
import UniformTypeIdentifiers

/// An iPhone on a USB cable or the same Wi-Fi, behind the same calls the phone page already makes for Android.
///
/// MotionCam Pro and Blackmagic Camera keep their recordings in their own app folders and share those folders
/// with a trusted Mac: the ones the Finder lists under the phone's Files tab. `afcclient`, from the open-source
/// libimobiledevice, reads them. A released MCVault has its programs inside (`Tool.find`).
///
/// The folders appear to the rest of the app as `/iPhone/MotionCam` and `/iPhone/Blackmagic Camera`, and an
/// iPhone's serial carries `serialPrefix`, so `AndroidOffload`'s listing, preview and copy calls can tell whom
/// they are asking. The adb path refuses its serials. Nothing here changes an iPhone except `delete`, which the
/// person asks for by name and confirms.
public enum IPhone {
    public static let serialPrefix = "iphone-"

    public static func isIPhone(_ serial: String?) -> Bool { serial?.hasPrefix(serialPrefix) == true }

    static func udid(_ serial: String) -> String { String(serial.dropFirst(serialPrefix.count)) }

    struct App: Sendable {
        let root: String
        let bundle: String
        let folder: String
    }

    static let apps = [
        App(root: "/iPhone/MotionCam", bundle: "com.motioncam.MotionCam-Pro-iOS", folder: "/Documents/Recordings"),
        App(root: "/iPhone/Blackmagic Camera", bundle: "com.blackmagic-design.DaVinciCamera", folder: "/Documents/Media"),
    ]

    public static var roots: [String] { apps.map(\.root) }

    /// `/iPhone/MotionCam/a.mcraw` → MotionCam's app, `/Documents/Recordings/a.mcraw`. nil for anything outside
    /// the two folders, `..` included.
    static func resolve(_ path: String) -> (app: App, remote: String)? {
        guard !path.split(separator: "/").contains("..") else { return nil }
        guard let app = apps.first(where: { AndroidOffload.isUnder(path, root: $0.root) }) else { return nil }
        return (app, app.folder + AndroidOffload.trimSlash(path).dropFirst(app.root.count))
    }

    public enum Failure: Error, CustomStringConvertible {
        case noTool
        case notReadable(String)
        case disconnected
        case command(String)
        case refused

        public var description: String {
            switch self {
            case .noTool: return "this copy of MCVault was built without its iPhone part. Install libimobiledevice with `brew install libimobiledevice`"
            case .notReadable(let path): return "\(path) is not a camera folder on an iPhone"
            case .disconnected:
                return "the iPhone is disconnected. Plug it straight into the Mac, not through a hub, and try again"
            case .command(let why): return why
            case .refused: return "an Android command was aimed at an iPhone"
            }
        }
    }

    // MARK: tools

    /// `MCVAULT_IDEVICE_DIR` names a folder of stand-ins, so this can be tested without a phone.
    static func tool(_ name: String) -> String? {
        if let raw = getenv("MCVAULT_IDEVICE_DIR"), let dir = String(validatingUTF8: raw) {
            let path = dir + "/" + name
            return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        }
        let path = Tool.locate(name)
        return path.hasPrefix("/") ? path : nil
    }

    static let programs = ["afcclient", "idevice_id", "ideviceinfo"]
    public static var isAvailable: Bool { programs.allSatisfy { tool($0) != nil } }

    @discardableResult
    static func run(_ name: String, _ args: [String], timeout: TimeInterval? = nil,
                    stall: AndroidOffload.StallWatch? = nil) throws -> String {
        guard let path = tool(name) else { throw Failure.noTool }
        return try AndroidOffload.spawn(path, args, label: name, timeout: timeout, stall: stall).out
    }

    /// One command on an app's shared folder. `afcclient` exits 0 even when the phone refuses, so its
    /// `Error:` line is what counts. `--` keeps `ls -l`'s flag from being read as one of its own.
    /// It waits for ever for a phone that is not there, so the link is looked up first.
    static func afc(_ app: App, serial: String, _ args: [String], over known: Link? = nil, timeout: TimeInterval? = nil,
                    stall: AndroidOffload.StallWatch? = nil) throws -> String {
        guard let link = known ?? link(serial) else { throw Failure.disconnected }
        let out = try run("afcclient", link.flag + ["-u", udid(serial), "--documents", app.bundle, "--"] + args,
                          timeout: timeout, stall: stall)
        if let why = errorLine(out) { throw Failure.command(why) }
        return out
    }

    static func errorLine(_ out: String) -> String? {
        out.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first { $0.hasPrefix("Error:") || $0.hasPrefix("ERROR:") }
            .map { $0.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: .whitespaces) }
    }

    // MARK: devices

    /// The iPhones on USB and on Wi-Fi. One that cannot be read yet is listed with the reason as its state, so a phone that
    /// is plugged in never just fails to appear.
    public static func devices() -> [AndroidOffload.Device] {
        func waiting(_ state: String) -> [AndroidOffload.Device] {
            onBus() ? [.init(serial: serialPrefix + "unknown", model: "iPhone", state: state)] : []
        }
        guard isAvailable else { return waiting(needsTool) }
        let found = links()
        // A phone on the cable that only answers over Wi-Fi is still usable; only none at all needs explaining.
        if found.isEmpty { return waiting(notAnswering) }
        return found.sorted { $0.key < $1.key }.map { id, link in
            let wireless = link == .wifi
            // A sleeping phone stays listed on Wi-Fi without answering: do not hold up the others for long.
            let facts = (try? run("ideviceinfo", link.flag + ["-u", id], timeout: wireless ? 6 : 15)).map(parseInfo) ?? [:]
            guard let type = facts["ProductType"], facts["DeviceName"] != nil else {
                return .init(serial: serialPrefix + id, model: "iPhone", state: wireless ? asleep : needsTrust, wireless: wireless)
            }
            return .init(serial: serialPrefix + id, model: modelName(type), state: "device", wireless: wireless)
        }
    }

    static let needsTool = "Needs libimobiledevice", notAnswering = "Replug the cable", needsTrust = "Unlock it, tap Trust",
        asleep = "Wi-Fi: wake the phone"

    /// The whole of what the sidebar's short state means, for its tooltip.
    public static func help(for state: String) -> String {
        switch state {
        case needsTool: "To read an iPhone, run `brew install libimobiledevice` in Terminal, then Refresh"
        case notAnswering: "macOS sees the iPhone but it is not answering. Unplug it, plug it straight into the Mac, then Refresh"
        case asleep: "The iPhone is on this Wi-Fi network but not answering. Unlock it, or plug it in, then Refresh"
        default: "Unlock the iPhone, tap Trust if it asks, then Refresh"
        }
    }

    /// How a phone is reached. Wi-Fi works for one that syncs over it ("Show this iPhone when on Wi-Fi" in the
    /// Finder). On an iPhone XS it measured 2 to 2.5 MB/s, one file or four at a time, against 23 on the cable, so
    /// the cable is used whenever there is one.
    enum Link: Equatable {
        case usb, wifi
        var flag: [String] { self == .wifi ? ["-n"] : [] }
    }

    private static func ids(_ flag: String) -> [String] {
        ((try? run("idevice_id", [flag], timeout: 10)) ?? "")
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func links() -> [String: Link] {
        var out = Dictionary(ids("-n").map { ($0, Link.wifi) }, uniquingKeysWith: { a, _ in a })
        for id in ids("-l") { out[id] = .usb }
        return out
    }

    static func link(_ serial: String) -> Link? {
        let id = udid(serial)
        if ids("-l").contains(id) { return .usb }
        return ids("-n").contains(id) ? .wifi : nil
    }

    /// Whether macOS sees an iPhone on the cable at all, which says why nothing else can.
    private static func onBus() -> Bool {
        if getenv("MCVAULT_IDEVICE_DIR") != nil { return false }
        return Tool.run("/usr/sbin/ioreg", ["-p", "IOUSB", "-n", "iPhone", "-r", "-d", "1"]).contains("iPhone@")
    }

    static func parseInfo(_ output: String) -> [String: String] {
        var facts: [String: String] = [:]
        for line in output.split(separator: "\n") where !line.hasPrefix(" ") {
            guard let at = line.range(of: ": ") else { continue }
            facts[String(line[..<at.lowerBound])] = String(line[at.upperBound...])
        }
        return facts
    }

    /// `iPhone11,2` → `iPhone XS`, as macOS names it; a model newer than this macOS is an `iPhone`.
    static func modelName(_ type: String) -> String {
        UTType(tag: type, tagClass: UTTagClass(rawValue: "com.apple.device-model-code"), conformingTo: nil)?
            .localizedDescription ?? "iPhone"
    }

    public static func storage(serial: String) throws -> AndroidOffload.Storage {
        let facts = parseInfo(try run("ideviceinfo", (link(serial)?.flag ?? []) + ["-u", udid(serial), "-q", "com.apple.disk_usage"], timeout: 15))
        guard let total = facts["TotalDiskCapacity"].flatMap({ Int64($0) }),
              let free = (facts["AmountDataAvailable"] ?? facts["TotalDataAvailable"]).flatMap({ Int64($0) }) else {
            throw Failure.command("the iPhone did not state its storage")
        }
        return .init(total: total, free: free)
    }

    // MARK: listing

    private static let row = try! NSRegularExpression(
        pattern: #"^([a-z-])[a-zA-Z-]{9}\s+\d+\s+\S+\s+\S+\s+(\d+)\s+(\d{1,2} \w{3} \d{4} \d{2}:\d{2}:\d{2}) (.+)$"#)

    /// `ls -l` output → entries. The time is the Mac's own, to the second.
    static func parseListing(_ output: String, in dir: String, zone: TimeZone = .current) -> [AndroidOffload.RemoteEntry] {
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.timeZone = zone
        dates.dateFormat = "d MMM yyyy HH:mm:ss"
        let base = AndroidOffload.trimSlash(dir)
        return output.split(separator: "\n").compactMap { raw in
            let line = String(raw)
            guard let m = row.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
            let part = (1 ... 4).compactMap { Range(m.range(at: $0), in: line).map { String(line[$0]) } }
            guard part.count == 4, "-d".contains(part[0]), let size = Int64(part[1]), let date = dates.date(from: part[2]),
                  part[3] != ".", part[3] != ".." else { return nil }
            return .init(name: part[3], path: base + "/" + part[3], isDirectory: part[0] == "d", size: size,
                         mtime: Int64(date.timeIntervalSince1970))
        }
    }

    public static func listFolder(_ dir: String, serial: String, timeout: TimeInterval = 20) throws -> [AndroidOffload.RemoteEntry] {
        guard let (app, remote) = resolve(dir) else { throw Failure.notReadable(dir) }
        return parseListing(try afc(app, serial: serial, ["ls", "-l", remote], timeout: timeout), in: dir)
            // Blackmagic's small copies: never footage, and a page of duplicates if opened.
            .filter { !($0.isDirectory && $0.name.caseInsensitiveCompare("Proxy") == .orderedSame) }
    }

    /// Every recording under `dir`, subfolders included.
    public static func list(_ dir: String, serial: String, timeout: TimeInterval? = nil) throws -> [AndroidOffload.RemoteFile] {
        var files: [AndroidOffload.RemoteFile] = [], folders = [dir]
        while let next = folders.popLast() {
            for e in try listFolder(next, serial: serial, timeout: timeout ?? 20) {
                if e.isDirectory { folders.append(e.path) } else if e.isRecording { files.append(e.remoteFile) }
            }
        }
        return files
    }

    // MARK: copying

    /// Seconds without a new byte before a copy counts as stuck, and how long a phone that dropped off the bus
    /// gets to come back. Settable for the tests.
    nonisolated(unsafe) static var stallLimit: TimeInterval = 20
    nonisolated(unsafe) static var returnLimit: TimeInterval = 15

    /// Copy one file to `local`, replacing it. A connection that blinks gets one fresh start, from the beginning: on
    /// the cable if it comes back, else over Wi-Fi if the phone is there;
    /// whether the result is complete is for the caller to judge by size, as it is for adb.
    public static func pull(_ path: String, to local: URL, size: Int64?, serial: String) throws {
        guard let (app, remote) = resolve(path) else { throw Failure.notReadable(path) }
        guard var current = link(serial) else { throw Failure.disconnected }
        for attempt in 1 ... 2 {
            try? FileManager.default.removeItem(at: local)
            do {
                _ = try afc(app, serial: serial, ["get", remote, local.path], over: current,
                            stall: .init(file: local, limit: stallLimit))
                guard let size, AndroidOffload.localSize(local) != size else { return }
                throw Failure.command("the copy is incomplete")
            } catch {
                let partial = (AndroidOffload.localSize(local) ?? 0) > 0
                try? FileManager.default.removeItem(at: local)
                // Only a copy that had begun is worth another go, and only once the phone is back.
                let now = link(serial)
                guard attempt == 1, partial, let next = now == current ? now : waitForReturn(serial, on: current) else {
                    throw now == nil ? Failure.disconnected : error
                }
                current = next
            }
        }
    }

    /// The link the phone came back on, or whatever other one it has when the time is up.
    private static func waitForReturn(_ serial: String, on wanted: Link) -> Link? {
        let deadline = Date().addingTimeInterval(returnLimit)
        while Date() < deadline {
            // The cable is welcome either way.
            if let now = link(serial), now == wanted || now == .usb { return now }
            usleep(500_000)
        }
        return link(serial)
    }
}
