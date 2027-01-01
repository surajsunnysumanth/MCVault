import CSharedMemory
import Foundation
import Metal

/// The Spektrafilm plug-in on this Mac: whether it is there, what it offers, and whether it still works.
public enum FilmPlugin {
    public enum Status: Equatable, Sendable {
        case missing
        /// Installed, and not asked yet.
        case installed
        case ready(FilmCatalogue)
        /// It crashed, hung or refused to draw. It is left alone until somebody asks for another try.
        case stopped(String)

        public var catalogue: FilmCatalogue? { if case .ready(let c) = self { return c } else { return nil } }
    }

    public enum Problem: LocalizedError, Equatable {
        case missing, stopped(String), lacks(String)
        public var errorDescription: String? {
            switch self {
            case .missing:
                FilmPlugin.outdated.map { "Spektrafilm \($0) is too old, and this clip uses one of its films. It needs \(FilmPlugin.minimumVersion) or later" }
                    ?? "Spektrafilm is not installed, and this clip uses one of its films"
            case .stopped(let why): "Spektrafilm stopped working (\(why))"
            case .lacks(let what): "The installed Spektrafilm does not have \(what)"
            }
        }
    }

    /// Posted on the main thread when `status` changes.
    public static let changed = Notification.Name("mcvault.film.changed")
    static let identifier = "org.spektrafilm"
    private static let lock = NSLock()
    private static var held: Status?
    /// Tests and snapshots: a status to show instead of the real one.
    public static var pretend: Status? { didSet { announce() } }

    public static var status: Status {
        if let pretend { return pretend }
        lock.lock(); defer { lock.unlock() }
        if let held { return held }
        let s: Status = bundle() == nil ? .missing : .installed
        held = s
        return s
    }

    static func set(_ new: Status) {
        lock.lock()
        let same = held == new
        held = new
        lock.unlock()
        if !same { announce() }
    }

    private static func announce() { DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) } }

    /// The oldest version MCVault works with.
    public static let minimumVersion = "0.6"

    /// The installed version, when it is too old to use. It then counts as missing.
    public static var outdated: String? {
        guard let url = found(), let version = PlugInFile.version(of: url), isOld(version) else { return nil }
        return version
    }

    static func isOld(_ version: String) -> Bool { version.compare(minimumVersion, options: .numeric) == .orderedAscending }

    static func bundle() -> URL? { outdated == nil ? found() : nil }

    /// The plug-in in the standard OpenFX folder. Its sibling `org.spektrafilm.flow` is a different plug-in.
    private static func found() -> URL? {
        let env = ProcessInfo.processInfo.environment["MCVAULT_FILM_PLUGIN"]
        if let env, !env.isEmpty { return FileManager.default.fileExists(atPath: env) ? URL(fileURLWithPath: env) : nil }
        let root = URL(fileURLWithPath: "/Library/OFX/Plugins")
        func inside(_ u: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [] }
        let top = inside(root)
        let all = top + top.filter { $0.pathExtension.isEmpty }.flatMap(inside)
        return all.first { $0.lastPathComponent.hasSuffix(".ofx.bundle") && id(of: $0) == identifier }
    }

    /// The version on disk, which needs no question to the plug-in.
    public static var installedVersion: String? {
        guard pretend != .missing, let url = bundle() else { return nil }
        return PlugInFile.version(of: url)
    }

    /// From the file, not `Bundle`, which remembers a plug-in that has since been removed.
    private static func id(of url: URL) -> String? {
        PlugInFile.info(of: url)?["CFBundleIdentifier"] as? String
    }

    /// Looks for the plug-in and asks it what it offers. "Check again" and "Try again" come here too. Takes a fraction
    /// of a second, so not for the main thread.
    @discardableResult
    public static func check() -> Status {
        if let pretend { return pretend }
        FilmEngine.preview.close()
        set(bundle() == nil ? .missing : .installed)
        return load()
    }

    /// `check`, once: a plug-in that is ready, gone or stopped stays so.
    @discardableResult
    public static func load() -> Status {
        guard status == .installed else { return status }
        do { set(.ready(try FilmEngine.preview.catalogue())) } catch {
            if status == .installed { set(.stopped("\(error.localizedDescription)")) }
        }
        return status
    }
}

/// One plug-in process (`mcvault-ofx`) and the picture memory shared with it. Whatever the plug-in does, it does there:
/// a crash is an error here.
public final class FilmEngine: @unchecked Sendable {
    /// What is on screen. Its failures stop the plug-in for the whole app (`FilmPlugin.status`).
    public static let preview = FilmEngine(watched: true)
    /// Movies and thumbnails, which run beside it.
    public static let exports = FilmEngine()
    public static let swatches = FilmEngine()

    /// Where the helper is, when it is not beside the program (tests).
    public static var helperOverride: URL?
    /// The first picture compiles the plug-in's GPU programs.
    static var patience = 30.0
    /// An idle plug-in gives its memory back.
    static let idle = 120.0

    private let watched: Bool
    private let lock = NSLock()
    private var process: Process?
    private var ask: FileHandle?, answers: FileHandle?
    private var pending = Data()
    private var memory: [MTLBuffer] = []
    private var version = ""
    private var used = Date.distantPast
    private let device = MTLCreateSystemDefaultDevice()

    init(watched: Bool = false) { self.watched = watched }

    public var processID: Int32? { lock.lock(); defer { lock.unlock() }; return process?.processIdentifier }

    static func helper() -> URL? {
        let beside = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("mcvault-ofx")
        let env = ProcessInfo.processInfo.environment["MCVAULT_OFX_HELPER"].map { URL(fileURLWithPath: $0) }
        return [helperOverride, env, Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/mcvault-ofx"), beside]
            .compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    func catalogue() throws -> FilmCatalogue {
        try use {
            try send("list")
            guard let c = FilmCatalogue(version: version, json: try reply()) else { throw Fault("it did not say what films it has") }
            return c
        }
    }

    /// One picture through the film. `fill` writes graded Apple Log, float RGBA with the bottom row first, and `take`
    /// reads the film's Rec.709 (gamma 2.4) in the same form. Both must be done with the memory when they return.
    /// `time` seeds the grain.
    public func frame<T>(width: Int, height: Int, time: Int, film: Film, fill: (MTLBuffer) throws -> Void,
                         take: (MTLBuffer) throws -> T) throws -> T {
        try use {
            try share(width * height * 16)
            do { try fill(memory[0]) } catch { throw Ours(error) }
            let settings = film.settings
            try send((["frame \(width) \(height) \(time) \(settings.count)"] + settings).joined(separator: "\n"))
            guard try reply() == "ok" else { throw Fault("it did not draw the picture") }
            do { return try take(memory[1]) } catch { throw Ours(error) }
        }
    }

    public func close() { lock.lock(); shut(); lock.unlock() }

    // MARK: inside the lock

    private struct Fault: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }
    /// A failure on this side, which says nothing about the plug-in.
    private struct Ours: Error {
        let error: Error
        init(_ e: Error) { error = e }
    }

    private func use<T>(_ work: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        if watched {
            switch FilmPlugin.status {
            case .missing: throw FilmPlugin.Problem.missing
            case .stopped(let why): throw FilmPlugin.Problem.stopped(why)
            default: break
            }
        }
        do {
            try open()
            let out = try work()
            used = Date()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.idle + 1) { [weak self] in self?.closeIfIdle() }
            return out
        } catch let ours as Ours {
            throw ours.error
        } catch let problem as FilmPlugin.Problem {
            if problem == .missing { shut(); if watched { FilmPlugin.set(.missing) } }
            throw problem
        } catch {
            shut()
            if watched { FilmPlugin.set(.stopped(error.localizedDescription)) }
            throw FilmPlugin.Problem.stopped(error.localizedDescription)
        }
    }

    private func closeIfIdle() {
        lock.lock(); defer { lock.unlock() }
        if Date().timeIntervalSince(used) > Self.idle { shut() }
    }

    private func open() throws {
        if process != nil { return }
        guard let bundle = FilmPlugin.bundle() else { throw FilmPlugin.Problem.missing }
        guard let helper = Self.helper() else { throw Fault("MCVault’s own plug-in helper is missing") }
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = helper
        p.arguments = [bundle.path]
        p.standardInput = i
        p.standardOutput = o
        p.standardError = FileHandle.nullDevice
        // Writing to a plug-in that has gone is an error to handle, not a signal that ends the app.
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try p.run() } catch { throw Fault("it would not start") }
        (process, ask, answers, pending) = (p, i.fileHandleForWriting, o.fileHandleForReading, Data())
        let hello = try reply()
        guard hello.hasPrefix("ready ") else { throw Fault("it would not start") }
        version = String(hello.dropFirst(6))
    }

    private func shut() {
        if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process = nil; ask = nil; answers = nil
        memory = []
    }

    /// Two pieces of shared memory of at least `bytes`, seen by the GPU on both sides. Grown, never shrunk.
    private func share(_ bytes: Int) throws {
        if let m = memory.first, m.length >= bytes { return }
        guard let device else { throw Ours(MetalFrameRenderer.Err.noDevice) }
        let page = Int(getpagesize()), size = (bytes + page - 1) / page * page
        memory = []
        for slot in 0 ..< 2 {
            let name = "/mcv\(getpid()).\(UInt32.random(in: 0 ... .max))"
            let fd = mcv_shm_open(name, O_RDWR | O_CREAT | O_EXCL, 0o600)
            guard fd >= 0 else { throw Ours(MetalFrameRenderer.Err.alloc("shared memory")) }
            defer { Darwin.close(fd); shm_unlink(name) }   // both sides keep their view; nothing is left behind
            guard ftruncate(fd, off_t(size)) == 0, let at = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0), at != MAP_FAILED,
                  let buffer = device.makeBuffer(bytesNoCopy: at, length: size, options: .storageModeShared,
                                                 deallocator: { p, n in munmap(p, n) })
            else { throw Ours(MetalFrameRenderer.Err.alloc("shared memory")) }
            try send("map \(slot) \(name) \(size)")
            guard try reply() == "ok" else { throw Fault("it could not share pictures") }
            memory.append(buffer)
        }
    }

    private func send(_ text: String) throws {
        do { try ask?.write(contentsOf: Data((text + "\n").utf8)) } catch { throw Fault(Self.closed) }
    }
    private static let closed = "it closed by itself"

    private func reply() throws -> String {
        guard let answers else { throw Fault(Self.closed) }
        let fd = answers.fileDescriptor, end = Date().addingTimeInterval(Self.patience)
        var chunk = [UInt8](repeating: 0, count: 16384)
        while true {
            if let at = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[pending.startIndex ..< at], as: UTF8.self)
                pending = Data(pending[pending.index(after: at)...])
                guard line.hasPrefix("error ") else { return line }
                let why = String(line.dropFirst(6)), lacks = "this version has no "
                if why.hasPrefix(lacks) { throw FilmPlugin.Problem.lacks(String(why.dropFirst(lacks.count))) }
                throw Fault(why)
            }
            let left = end.timeIntervalSinceNow
            guard left > 0 else { throw Fault("it did not answer for \(Int(Self.patience)) seconds") }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let n = poll(&p, 1, Int32(min(left, 1) * 1000) + 1)
            if n < 0, errno != EINTR { throw Fault(Self.closed) }
            guard n > 0 else { continue }
            let got = read(fd, &chunk, chunk.count)
            if got > 0 { pending.append(contentsOf: chunk[0 ..< got]) } else if got == 0 || errno != EINTR { throw Fault(Self.closed) }
        }
    }
}

/// An OpenFX bundle as it is on disk.
enum PlugInFile {
    static func info(of url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    static func version(of url: URL) -> String? { info(of: url)?["CFBundleShortVersionString"] as? String }
}
