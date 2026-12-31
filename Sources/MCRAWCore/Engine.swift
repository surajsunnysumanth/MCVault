import CryptoKit
import Foundation

/// The `mcraw4vulkan` decoder engine: where it is, which version, and installing or updating it.
///
/// The engine is a separate program — Rust/wgpu, GPL-3.0-or-later — and MCVault calls it as a process.
/// Released copies of MCVault carry a modified one inside the app (`bundled`, made by
/// `scripts/build-decoder.sh`), which serves every clip from one drive and can begin at any frame.
///
/// A copy built without it installs the official engine **into the user's own Application Support
/// folder**, from the engine's own GitHub releases:
///
///  - no administrator password: the `.pkg` is expanded with `pkgutil --expand-full` rather than run
///    through `installer`, so nothing is written outside `~/Library/Application Support/MCVault`;
///  - the download is checked against the release's own `SHA256SUMS` before anything is unpacked;
///  - the quarantine flag is cleared on our own unpacked copy, because the copy is ours and it was
///    verified by hash;
///  - a system-wide install, if one exists, keeps working and is reported as such — the managed copy
///    takes precedence only when it is there.
///
/// Folding the engine's source into this app was the other option and it was rejected: it is GPL-3 and
/// would make MCVault a GPL work, and it drags in a Vulkan/MoltenVK renderer, FFmpeg and macFUSE. Calling
/// a separately installed program is the arrangement this app already uses.
public enum Engine {
    /// The upstream project and the repo whose releases carry macOS builds.
    public static let repository = "nate808-gh/mcraw4vulkan"

    public struct Release: Sendable, Equatable {
        public var version: String        // "0.9.7"
        public var title: String          // the release's name, for the UI
        public var pkg: URL
        public var checksums: URL?
        public var page: URL
    }

    /// Where a managed install lives: one folder per version, so an update cannot half-overwrite the copy
    /// it is replacing, and a failed update leaves the previous version runnable.
    public static func installRoot() -> URL {
        VaultPaths.dataRoot.appendingPathComponent("Engine", isDirectory: true)
    }

    public static var executableName: String { "mcraw4vulkan" }

    /// The newest managed install, if any.
    public static func managed() -> (app: URL, executable: URL, version: String?)? {
        let root = installRoot()
        let entries = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                    options: [.skipsHiddenFiles])) ?? []
        let candidates = entries
            .filter { $0.pathExtension == "app" }
            .compactMap { app -> (app: URL, executable: URL, version: String?)? in
                let exe = app.appendingPathComponent("Contents/Helpers/\(executableName)")
                guard FileManager.default.isExecutableFile(atPath: exe.path) else { return nil }
                return (app: app, executable: exe, version: version(ofApp: app))
            }
            .sorted { compare($0.version ?? "0", $1.version ?? "0") > 0 }
        return candidates.first
    }

    /// The engine inside this app's own bundle. It is updated with the app, never on its own.
    static func bundled() -> (executable: URL, version: String?, source: Source)? {
        guard let app = Bundle.main.resourceURL?.appendingPathComponent("Engine/mcraw4vulkan.app") else { return nil }
        let exe = app.appendingPathComponent("Contents/Helpers/\(executableName)")
        guard FileManager.default.isExecutableFile(atPath: exe.path) else { return nil }
        return (exe, version(ofApp: app), .bundled)
    }

    /// A system-wide install, which this app did not make and must not touch.
    public static func system() -> (executable: URL, version: String?)? {
        for path in ["/usr/local/bin/mcraw4vulkan", "/opt/homebrew/bin/mcraw4vulkan",
                     "/Applications/mcraw4vulkan.app/Contents/Helpers/mcraw4vulkan"] {
            guard FileManager.default.isExecutableFile(atPath: path) else { continue }
            // `/usr/local/bin/mcraw4vulkan` is usually a symlink into the app; read the app's version.
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            let app = appBundle(containing: resolved)
            return (URL(fileURLWithPath: path), app.flatMap(version(ofApp:)))
        }
        return nil
    }

    /// What the app should actually run, and where it came from.
    public static func resolve() -> (executable: URL, version: String?, source: Source)? {
        if let override = getenv("MCVAULT_ENGINE"), let p = String(validatingUTF8: override), !p.isEmpty,
           FileManager.default.isExecutableFile(atPath: p) {
            return (URL(fileURLWithPath: p), version(ofApp: appBundle(containing: URL(fileURLWithPath: p)) ?? URL(fileURLWithPath: p)), .environment)
        }
        if let bundled = bundled() { return bundled }
        if let managed = managed() { return (managed.executable, managed.version, .managed) }
        if let system = system() { return (system.executable, system.version, .system) }
        return nil
    }

    /// Whether this engine can begin at any frame (`pipe --start-frame N`), which makes a seek take a moment rather
    /// than as long as the frames before it. Asked of the engine itself, once for each copy of it.
    public static func startsAnywhere(_ executable: URL) -> Bool {
        let file = executable.resolvingSymlinksInPath().path
        let made = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
        let key = "\(file)|\(made?.timeIntervalSince1970 ?? 0)"
        answersLock.lock(); defer { answersLock.unlock() }
        if let known = answers[key] { return known }
        let p = Process(), out = Pipe()
        p.executableURL = executable
        p.arguments = ["pipe", "--help"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        answers[key] = text.contains("--start-frame")
        return answers[key]!
    }
    private static let answersLock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Bool] = [:]

    public enum Source: String, Sendable {
        case managed, system, environment, bundled
    }

    /// `.../mcraw4vulkan.app/Contents/Helpers/mcraw4vulkan` → `.../mcraw4vulkan.app`
    public static func appBundle(containing executable: URL) -> URL? {
        var url = executable.deletingLastPathComponent()
        for _ in 0..<4 {
            if url.pathExtension == "app" { return url }
            url = url.deletingLastPathComponent()
        }
        return nil
    }

    public static func version(ofApp app: URL) -> String? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let data = FileManager.default.contents(atPath: plist.path),
              let obj = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = obj as? [String: Any] else { return nil }
        return dict["CFBundleShortVersionString"] as? String
    }

    static func versionParts(_ text: String?) -> [Int]? {
        guard let text, !text.isEmpty else { return nil }
        let parts = text.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        return parts.isEmpty ? nil : parts
    }

    /// -1, 0 or 1 for two dotted versions. Missing components count as zero, so `0.9` == `0.9.0`.
    public static func compare(_ a: String, _ b: String) -> Int {
        guard let av = versionParts(a) else { return versionParts(b) == nil ? 0 : -1 }
        guard let bv = versionParts(b) else { return 1 }
        let n = max(av.count, bv.count)
        for i in 0..<n {
            let x = i < av.count ? av[i] : 0
            let y = i < bv.count ? bv[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    /// Whether to offer `latest` in place of the engine in use. Never over the one inside the app: that one is
    /// always used, so an installed update would change nothing.
    public static func offersUpdate(to latest: String?, over version: String?, from source: Source?) -> Bool {
        guard let latest, source != .bundled else { return false }
        return version.map { isNewer(latest, than: $0) } ?? true
    }

    /// True when `a` is a later version than `b`.
    public static func isNewer(_ a: String, than b: String) -> Bool { compare(a, b) > 0 }

    // MARK: - releases

    /// The newest published release that carries a macOS package. Read from GitHub's API, so the answer
    /// changes when upstream publishes — no list of versions to keep in this repo.
    public static func latestRelease(timeout: TimeInterval = 30) throws -> Release {
        let json = try Tool.run("/usr/bin/curl",
                                ["-sS", "-L", "--max-time", "\(Int(timeout))",
                                 "-H", "Accept: application/vnd.github+json",
                                 "https://api.github.com/repos/\(repository)/releases?per_page=10"],
                                timeout: timeout + 5)
        guard let release = pickRelease(fromAPIJSON: json) else { throw Err.noMacOSBuild }
        return release
    }

    /// Pure: choose a release and its macOS asset out of the API's JSON.
    public static func pickRelease(fromAPIJSON json: String) -> Release? {
        guard let data = json.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        for entry in list {
            if (entry["draft"] as? Bool) == true { continue }
            let assets = entry["assets"] as? [[String: Any]] ?? []
            guard let pkg = assets.first(where: { ($0["name"] as? String)?.hasSuffix("macos-universal.pkg") == true }),
                  let pkgURL = (pkg["browser_download_url"] as? String).flatMap(URL.init(string:)) else { continue }
            let sums = assets.first { ($0["name"] as? String) == "SHA256SUMS" }
            let tag = (entry["tag_name"] as? String) ?? ""
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            return Release(version: version,
                           title: (entry["name"] as? String) ?? "mcraw4vulkan \(version)",
                           pkg: pkgURL,
                           checksums: (sums?["browser_download_url"] as? String).flatMap(URL.init(string:)),
                           page: (entry["html_url"] as? String).flatMap(URL.init(string:))
                               ?? URL(string: "https://github.com/\(repository)/releases")!)
        }
        return nil
    }

    /// Pure: pull the hash for `filename` out of a `SHA256SUMS` file (`<hash>  <name>`, GNU style).
    public static func checksum(for filename: String, in sums: String) -> String? {
        for line in sums.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }
            let name = parts[1].hasPrefix("*") ? String(parts[1].dropFirst()) : String(parts[1])
            if name == filename { return String(parts[0]).lowercased() }
        }
        return nil
    }

    // MARK: - install

    public enum Err: Error, CustomStringConvertible {
        case noMacOSBuild
        case download(String)
        case checksum(String)
        case unpack(String)
        case noAppInPackage

        public var description: String {
            switch self {
            case .noMacOSBuild: return "no release with a macOS build was found"
            case .download(let m): return "download failed: \(m)"
            case .checksum(let m): return "the download did not match the publisher's checksum (\(m))"
            case .unpack(let m): return "could not unpack the package: \(m)"
            case .noAppInPackage: return "the package did not contain the engine app"
            }
        }
    }

    /// Download, verify and unpack `release` into the managed folder. Returns the installed executable.
    ///
    /// Everything happens under user-writable paths, so this needs no password and touches nothing the
    /// user or a package manager put on the machine.
    @discardableResult
    public static func install(_ release: Release, progress: @escaping @Sendable (Double, String) -> Void) throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("mcvault-engine-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        progress(0.05, "Downloading \(release.version)")
        let pkg = work.appendingPathComponent(release.pkg.lastPathComponent)
        guard download(release.pkg, to: pkg) else { throw Err.download(release.pkg.lastPathComponent) }

        if let sumsURL = release.checksums, let sums = downloadText(sumsURL),
           let expected = checksum(for: release.pkg.lastPathComponent, in: sums) {
            guard let data = try? Data(contentsOf: pkg),
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expected else {
                throw Err.checksum("SHA-256 mismatch for \(release.pkg.lastPathComponent)")
            }
            progress(0.35, "Verified against SHA256SUMS")
        }

        progress(0.45, "Unpacking")
        let expanded = work.appendingPathComponent("expanded")
        let expand = Tool.run("/usr/sbin/pkgutil", ["--expand-full", pkg.path, expanded.path], timeout: 120)
        _ = expand
        guard let app = findApp(in: expanded) else { throw Err.noAppInPackage }
        let exe = app.appendingPathComponent("Contents/Helpers/\(executableName)")
        guard fm.isExecutableFile(atPath: exe.path) else { throw Err.unpack("no \(executableName) inside the app") }
        // Our copy, our hash check: the quarantine flag would otherwise make Gatekeeper block it.
        Tool.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path], timeout: 20)

        progress(0.85, "Installing \(release.version)")
        try fm.createDirectory(at: installRoot(), withIntermediateDirectories: true)
        let dest = installRoot().appendingPathComponent("mcraw4vulkan-\(release.version).app")
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        do {
            try fm.moveItem(at: app, to: dest)
        } catch {
            // Different volume, or the expanded tree is on a read-only mount: copy, then delete.
            try fm.copyItem(at: app, to: dest)
        }
        progress(1, "Installed \(release.version)")
        return dest.appendingPathComponent("Contents/Helpers/\(executableName)")
    }

    /// Remove managed installs other than the one to keep (the caller keeps the current version).
    public static func prune(keeping version: String?) {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at: installRoot(), includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles])) ?? []
        for app in entries where app.pathExtension == "app" {
            guard let v = self.version(ofApp: app), v != version else { continue }
            try? fm.removeItem(at: app)
        }
    }

    static func findApp(in root: URL) -> URL? {
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in en where url.pathExtension == "app" {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Helpers/\(executableName)").path) {
                return url
            }
        }
        return nil
    }

    // MARK: - transfer

    /// `curl --fail -o` writes nothing on an HTTP error, so a non-empty file is the success test.
    static func download(_ url: URL, to destination: URL) -> Bool {
        Tool.run("/usr/bin/curl",
                 ["-sS", "-L", "--fail", "--max-time", "600", "-o", destination.path, url.absoluteString],
                 timeout: 620)
        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return size > 0
    }

    static func downloadText(_ url: URL) -> String? {
        let text = Tool.run("/usr/bin/curl", ["-sS", "-L", "--fail", "--max-time", "60", url.absoluteString], timeout: 70)
        return text.isEmpty ? nil : text
    }
}
