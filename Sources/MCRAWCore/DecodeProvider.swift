import Foundation

/// Where decoded pixels come from. The two sinks in a DAM have opposite bottlenecks, so the
/// provider is chosen per job rather than globally:
///
/// - **Interactive display / scrubbing** keeps pixels on the GPU and never reads them back.
///   A GPU pipeline wins decisively there (measured: 145–249 fps at 4K across two runs).
/// - **Batch work** (poster frames, inspection, DNG export) must bring pixels back to the CPU.
///   There the MoltenVK round trip and readback lose to the in-process CPU codec
///   (measured: 3.6 ms/frame at 4080×3060, ~1.5 Gfps across 10 threads).
public enum DecodeSink: Sendable {
    case interactiveDisplay
    case batchFrame
    case virtualMount
}

/// Whether a provider can do the job right now, and if not, why — in words a user can act on.
public struct Readiness: Sendable {
    public var ready: Bool
    public var reason: String?
    public init(ready: Bool, reason: String? = nil) {
        self.ready = ready
        self.reason = reason
    }
    public static let ok = Readiness(ready: true)
}

/// A decode backend we can delegate to. Implementations are external processes on purpose:
/// it keeps GPL-licensed engines (mcraw4vulkan, RawPreamp) at arm's length from our binary,
/// gives crash isolation for free, and means a crash in a decoder kills a child, not the app.
///
/// Ordering is by *integration contract*, not by whichever happens to work on one machine:
/// a provider with verbs, exit codes and a mountpoint can be driven reliably; one that can only
/// be launched with a file argument cannot be queried at all.
public protocol DecodeProvider: Sendable {
    var name: String { get }
    var isAvailable: Bool { get }
    /// Sinks this provider can serve well enough to be worth choosing over the built-in CPU path.
    var supportedSinks: Set<DecodeSink> { get }

    func readiness(for sink: DecodeSink) -> Readiness

    /// Launches an interactive viewer for `clip`. Returns the child process, or nil if unavailable.
    @discardableResult
    func openInteractive(clip: URL) throws -> Process?

    /// Mounts `clip` as a virtual DNG sequence.
    @discardableResult
    func mount(clip: URL) throws -> Process?

    func unmount(clip: URL) throws
}

public enum ExternalToolError: Error, CustomStringConvertible {
    case notFound(String)
    case notExecutable(String)
    case notReady(String, String)
    case failed(String, Int32, String)

    public var description: String {
        switch self {
        case .notFound(let n): "\(n) not found on this system"
        case .notExecutable(let p): "\(p) is not executable"
        case .notReady(let tool, let why): "\(tool) is not ready — \(why)"
        case .failed(let c, let code, let err):
            "\(c) exited \(code)\(err.isEmpty ? "" : ": " + err)"
        }
    }
}

/// Runs a child process to completion and captures output — used for probe/version checks,
/// never for the interactive viewer (which stays attached to the user's session).
func runCapturing(_ exe: URL, _ args: [String], timeout: TimeInterval = 8) -> (code: Int32, out: String) {
    let p = Process()
    p.executableURL = exe
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "\(error)") }

    let deadline = Date().addingTimeInterval(timeout)
    while p.isRunning && Date() < deadline { usleep(20_000) }
    if p.isRunning { p.terminate() }
    p.waitUntilExit()
    let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// mcraw4vulkan — Rust/wgpu engine, GPL-3.0-or-later, invoked as a separate process.
///
/// **Primary engine for both playback and mounts.** It is the only candidate with a real
/// integration contract: `display`, `dng`, `dng unmount`, `--mountpoint`, meaningful exit codes,
/// and a documented promise that a mounting failure leaves the app usable.
///
/// Its DNG mount is gated on an exact macFUSE release: `supported_release()` in
/// `mcraw4vulkan-core/src/macfuse_location.rs` compares `CFBundleShortVersionString` to `"5.4.0"`
/// and refuses anything else, *and* it requires macFUSE's File System Extension to be enabled.
/// So "macFUSE is installed" is not the same as "mounting will work" — 5.5.0 is installed and
/// signed on this machine and still refused. Readiness mirrors their gate instead of checking for
/// the file, because a false green light is worse than an explanation.
public struct MCRAW4Vulkan: DecodeProvider {
    public let name = "mcraw4vulkan"
    public let executable: URL?

    /// A copy this app installed itself comes first (`Engine.resolve`), then any system-wide install.
    public static var defaultCandidates: [String] {
        var out: [String] = []
        if let resolved = Engine.resolve() { out.append(resolved.executable.path) }
        out += [
            "/usr/local/bin/mcraw4vulkan",
            "/opt/homebrew/bin/mcraw4vulkan",
            "/Applications/mcraw4vulkan.app/Contents/Helpers/mcraw4vulkan",
        ]
        return out
    }
    public static let macFuseBundle = "/Library/Filesystems/macfuse.fs"
    /// The release mcraw4vulkan pins its mount path to.
    public static let requiredMacFuse = "5.4.0"

    public init(executable: URL? = nil) {
        if let executable {
            self.executable = executable
        } else {
            self.executable = Self.defaultCandidates
                .map { URL(fileURLWithPath: $0) }
                .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        }
    }

    public var isAvailable: Bool { executable != nil }
    public var supportedSinks: Set<DecodeSink> { [.interactiveDisplay, .virtualMount] }

    /// The installed macFUSE release, read from the filesystem bundle so it reflects what the
    /// mount path actually sees rather than what a package receipt claims.
    public static func installedMacFuseVersion() -> String? {
        let plist = macFuseBundle + "/Contents/Info.plist"
        guard let data = FileManager.default.contents(atPath: plist),
              let obj = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = obj as? [String: Any]
        else { return nil }
        return dict["CFBundleShortVersionString"] as? String
    }

    public func readiness(for sink: DecodeSink) -> Readiness {
        guard isAvailable else { return Readiness(ready: false, reason: "mcraw4vulkan is not installed") }
        guard sink == .virtualMount else { return .ok }

        guard let version = Self.installedMacFuseVersion() else {
            return Readiness(ready: false,
                             reason: "macFUSE is not installed; mounting needs \(Self.requiredMacFuse) with its File System Extension enabled")
        }
        guard version == Self.requiredMacFuse else {
            return Readiness(ready: false,
                             reason: "macFUSE \(version) is installed, but mcraw4vulkan accepts only \(Self.requiredMacFuse) — an exact-match gate, not a missing component")
        }
        return .ok
    }

    private func exe() throws -> URL {
        guard let e = executable else { throw ExternalToolError.notFound("mcraw4vulkan") }
        return e
    }

    @discardableResult
    public func openInteractive(clip: URL) throws -> Process? {
        let p = Process()
        p.executableURL = try exe()
        p.arguments = ["display", "--gpu", clip.path]
        p.standardInput = FileHandle.nullDevice
        try p.run()
        return p
    }

    /// `mcraw4vulkan dng <clip>` is a **foreground server**: it stays running for as long as the volume
    /// is mounted. Waiting for it to exit is a hang, and terminating it leaves a wedged mount behind —
    /// so the contract is: launch detached, poll for the mount point to appear, hand back the process.
    @discardableResult
    public func mount(clip: URL) throws -> Process? {
        let e = try exe()
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcv-mount-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let logHandle = try FileHandle(forWritingTo: logURL)
        defer { try? logHandle.close() }

        let p = Process()
        p.executableURL = e
        p.arguments = ["dng", clip.path]
        p.standardOutput = logHandle
        p.standardError = logHandle
        p.standardInput = FileHandle.nullDevice
        try p.run()

        let stem = clip.deletingPathExtension().lastPathComponent
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("mcraw4vulkan")

        // A successful mount yields <root>/<stem>__<hash>/ containing frame_*.dng
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if let dir = Self.mountDirectory(root: root, stem: stem),
               let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path),
               items.contains(where: { $0.hasSuffix(".dng") }) {
                return p
            }
            if !p.isRunning { break }
            usleep(200_000)
        }

        // Nothing mounted: safe to stop the child, and report what it said.
        if p.isRunning { p.terminate() }
        let out = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: logURL)

        if out.contains("not enabled") {
            throw ExternalToolError.notReady(
                name,
                "macOS has the module registered but not enabled. Turn on \"macFUSE (local)\" in "
                + "System Settings → General → Login Items & Extensions → File System Extensions "
                + "(mcraw4vulkan mounts into the home directory, which uses the -local module)")
        }
        if out.contains("not found") {
            throw ExternalToolError.notReady(
                name,
                "the macFUSE launch daemon cannot see the FS module yet — it caches the list at start, "
                + "so reboot after installing or enabling macFUSE")
        }
        let last = out.split(separator: "\n")
            .map(String.init)
            .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "mount did not appear"
        throw ExternalToolError.failed(name, p.terminationStatus, last)
    }

    /// The per-clip mount directory mcraw4vulkan creates: `<stem>__<hash>`.
    public static func mountDirectory(root: URL, stem: String) -> URL? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return nil }
        return entries.first {
            $0.lastPathComponent.hasPrefix(stem) && $0.lastPathComponent.contains("__")
        }
    }

    /// Per-file unmount refuses once a second (stale) record for the same clip exists — which happens
    /// if a serving process was ever killed. The documented recovery is `dng unmount all`, so fall back
    /// to it rather than leaving the user with a volume they cannot clear. Note the side effect: it
    /// also unmounts any other clip this engine has mounted.
    public func unmount(clip: URL) throws {
        guard let e = executable else { return }
        let r = runCapturing(e, ["dng", "unmount", clip.path], timeout: 30)
        if r.out.contains("multiple DNG mounts exist") {
            _ = runCapturing(e, ["dng", "unmount", "all"], timeout: 60)
        }
    }

    /// True when this clip currently has a live mount directory with frames in it.
    public func isMounted(clip: URL) -> Bool {
        let stem = clip.deletingPathExtension().lastPathComponent
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("mcraw4vulkan")
        guard let dir = Self.mountDirectory(root: root, stem: stem),
              let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path)
        else { return false }
        return items.contains { $0.hasSuffix(".dng") }
    }
}

/// MotionCam Tools — first-party, free, mounts via `fuse-t` (no kernel extension needed).
///
/// **Fallback, not primary.** It is a Qt application with no CLI, no URL scheme and no AppleScript
/// dictionary: all we can do is hand it a file with `open -a`. No mountpoint, no unmount verb, no
/// exit status — we cannot distinguish "mounted", "queued" or "ignored". It is a good manual escape
/// hatch and it works on a stock Mac because `fuse-t` is bundled/installed, but it cannot be driven
/// from an app, which is why it sits behind the engine that can be.
public struct MotionCamTools: DecodeProvider {
    public let name = "MotionCam Tools"
    public let appURL: URL?

    public init(appURL: URL? = nil) {
        self.appURL = appURL ?? ["/Applications/MotionCamTools.app", "/Applications/MotionCamFuse.app"]
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public var isAvailable: Bool { appURL != nil }
    public var supportedSinks: Set<DecodeSink> { [.virtualMount, .interactiveDisplay] }

    public func readiness(for sink: DecodeSink) -> Readiness {
        guard isAvailable else { return Readiness(ready: false, reason: "MotionCam Tools is not installed") }
        if sink == .virtualMount {
            return Readiness(ready: true,
                             reason: "no CLI, so it mounts inside its own session and cannot be queried")
        }
        return .ok
    }

    @discardableResult
    public func openInteractive(clip: URL) throws -> Process? {
        guard let app = appURL else { throw ExternalToolError.notFound(name) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", app.path, clip.path]
        try p.run()
        return p
    }

    @discardableResult
    public func mount(clip: URL) throws -> Process? {
        try openInteractive(clip: clip)
    }

    public func unmount(clip: URL) throws {}
}

public enum Providers {
    public static func all() -> [any DecodeProvider] { [MCRAW4Vulkan(), MotionCamTools()] }

    /// Ordered by integration contract: the scriptable engine first, the hand-off-only app second.
    public static func ordered(for sink: DecodeSink) -> [any DecodeProvider] {
        all().filter { $0.isAvailable && $0.supportedSinks.contains(sink) }
    }

    public static func best(for sink: DecodeSink) -> (any DecodeProvider)? {
        ordered(for: sink).first { $0.readiness(for: sink).ready }
    }
}
