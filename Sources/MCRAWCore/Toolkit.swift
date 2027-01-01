import CryptoKit
import Foundation

/// Free command-line tools MCVault calls, and installing them into its own folder.
///
/// A released MCVault has ffmpeg inside (`Tool.find`); one built without it, and adb always, can be installed here. Each is fetched from the people who build it, at one fixed version whose SHA-256 is
/// written here, so what gets installed is the file MCVault was tested with and nothing else. No password, and nothing
/// outside `~/.mcvault/Tools`, except for FUSE-T. A copy that is already on the Mac is used first.
public enum Toolkit: String, CaseIterable, Sendable {
    /// Movies that macOS cannot read, log clips, and proxies. RAW clips play without it.
    case ffmpeg
    /// Android phones.
    case adb
    /// Magic Lantern clips. The one that is not MCVault's own copy: it goes into the system, so Apple's Installer does it.
    case fuseT = "FUSE-T"

    struct Download: Sendable {
        let url: String, sha256: String
        let size: Int64
        /// What to take out of the archive.
        let files: [String]
    }

    public var version: String {
        switch self {
        case .ffmpeg: "9.1"
        case .adb: "37.0.3"
        case .fuseT: "1.2.9"
        }
    }
    var programs: [String] {
        switch self {
        case .ffmpeg: ["ffmpeg", "ffprobe"]
        case .adb: ["adb"]
        case .fuseT: []
        }
    }

    var downloads: [Download] {
        switch self {
        case .ffmpeg:
            let base = "https://ffmpeg.martin-riedl.de/download/macos/arm64/1795207104_9.1/"
            return [.init(url: base + "ffmpeg.zip", sha256: "1f66e9a690a7f1c9e60b012379f8869c11818d1797f45b21dbb2f2564ba61ae1",
                          size: 28_623_086, files: ["ffmpeg"]),
                    .init(url: base + "ffprobe.zip", sha256: "6ef2df5f575042923a28537ab37adf936f28bf3e7b85de23a1447ed447ec1dbd",
                          size: 28_541_295, files: ["ffprobe"])]
        case .adb:
            return [.init(url: "https://dl.google.com/android/repository/platform-tools_r37.0.3-darwin.zip",
                          sha256: "df21339b9371fef9b19264404338dc686f59a88a1dce634b963da344909001d6",
                          size: 16_597_626, files: ["platform-tools/adb", "platform-tools/NOTICE.txt"])]
        case .fuseT:
            return [.init(url: "https://github.com/macos-fuse-t/fuse-t/releases/download/1.2.9/fuse-t-macos-installer-1.2.9.pkg",
                          sha256: "a1b893740ded8ea034f1acc522ded1144f4a567a1f416daef8c1441cf2662f7f", size: 25_715_679, files: [])]
        }
    }
    public var size: Int64 { downloads.reduce(0) { $0 + $1.size } }

    public static var folder: URL { VaultPaths.dataRoot.appendingPathComponent("Tools", isDirectory: true) }
    public var isInstalled: Bool {
        guard self == .fuseT else { return programs.allSatisfy { Tool.find($0) != nil } }
        return getenv("MCVAULT_BARE_MAC") == nil && FileManager.default.fileExists(atPath: "/usr/local/lib/libfuse-t.dylib")
    }

    /// Said wherever something cannot go on without ffmpeg.
    public static let needsFFmpeg = "This needs ffmpeg, a free tool. Install it in Settings (⌘,), under App and plug-ins."
    public static let needsFuseT = "Magic Lantern clips need FUSE-T, a free tool. Install it in Settings (⌘,), under App and plug-ins."

    public struct Failure: Error, CustomStringConvertible { public let description: String }

    /// Downloads, checks, and only then puts the programs in place, all of them or none. Returns an installer that has to be
    /// opened for the rest, if there is one.
    @discardableResult
    public func install(progress: @escaping @Sendable (Double) -> Void) throws -> URL? {
        if self == .fuseT { return try Self.installer(downloads[0], in: Self.folder, progress: progress) }
        try Self.install(downloads, into: Self.folder, progress: progress)
        return nil
    }

    /// Removes a downloaded installer that has done its work.
    public func tidy() {
        guard self == .fuseT else { return }
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent((downloads[0].url as NSString).lastPathComponent))
    }

    /// A package, checked and kept until it has been used, so cancelling the Installer does not cost a second download.
    static func installer(_ d: Download, in folder: URL, progress: @escaping @Sendable (Double) -> Void) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let to = folder.appendingPathComponent((d.url as NSString).lastPathComponent)
        if (try? check(d, at: to)) == nil {
            let part = folder.appendingPathComponent(".download-\(UUID().uuidString)")
            defer { try? fm.removeItem(at: part) }
            try fetch(d, to: part) { progress(0.97 * Double(min($0, d.size)) / Double(max(1, d.size))) }
            try check(d, at: part)
            guard rename(part.path, to.path) == 0 else { throw Failure(description: "\(to.path) could not be written.") }
        }
        progress(1)
        return to
    }

    private static func check(_ d: Download, at file: URL) throws {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == d.sha256 else {
            throw Failure(description: "The download was not the expected file, so it was thrown away. Try again, or look for a newer MCVault.")
        }
    }

    static func install(_ downloads: [Download], into folder: URL, progress: @escaping @Sendable (Double) -> Void) throws {
        let fm = FileManager.default
        // Beside where they go, so that putting them in place is a rename.
        let work = folder.appendingPathComponent(".download-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let total = max(1, downloads.reduce(0) { $0 + $1.size })
        var done: Int64 = 0, ready: [URL] = []
        for (i, d) in downloads.enumerated() {
            let zip = work.appendingPathComponent("\(i).zip")
            let before = done
            try fetch(d, to: zip) { progress(0.97 * Double(before + min($0, d.size)) / Double(total)) }
            done += d.size
            try check(d, at: zip)
            let out = work.appendingPathComponent("\(i)", isDirectory: true)
            Tool.run("/usr/bin/unzip", ["-q", "-o", "-j", zip.path] + d.files + ["-d", out.path], timeout: 120)
            for name in d.files.map({ ($0 as NSString).lastPathComponent }) {
                let file = out.appendingPathComponent(name)
                guard fm.fileExists(atPath: file.path) else { throw Failure(description: "The download could not be unpacked. Is the disk full?") }
                ready.append(file)
            }
        }
        for file in ready {
            let to = folder.appendingPathComponent(file.lastPathComponent)
            // rename(2) replaces an older copy in one step, even one that is running.
            guard rename(file.path, to.path) == 0 else { throw Failure(description: "\(to.path) could not be written.") }
        }
        progress(1)
    }

    private static func fetch(_ d: Download, to file: URL, progress: (Int64) -> Void) throws {
        let p = Process(), said = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        // Gives up after half a minute of next to nothing, not after a total time: some connections are just slow.
        p.arguments = ["-sS", "-L", "--fail", "--connect-timeout", "20", "--speed-limit", "1000", "--speed-time", "30",
                       "-o", file.path, d.url]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = said
        do { try p.run() } catch { throw Failure(description: "The download could not start: \(error.localizedDescription)") }
        while p.isRunning {
            usleep(150_000)
            progress(FileStamp.of(file.path)?.size ?? 0)
        }
        guard p.terminationStatus == 0 else {
            let why = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .split(separator: "\n").last.map { $0.replacingOccurrences(of: #"^curl: \(\d+\) "#, with: "", options: .regularExpression) }
            throw Failure(description: "The download did not finish. Check the connection and try again." + (why.map { " (\($0))" } ?? ""))
        }
    }
}
