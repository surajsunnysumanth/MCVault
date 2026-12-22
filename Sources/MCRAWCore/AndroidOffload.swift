import Foundation

/// Pull `.mcraw` files off a USB-attached Android phone with `adb`.
///
/// The phone's camera app writes to `/sdcard/Documents/MotionCam`, which is public storage, so this needs
/// no root and no MTP client. The contract is deliberately conservative:
///
/// - there are two modes. **Copy** leaves the phone untouched. **Offload** deletes the phone copy, one file
///   at a time, and only after that file's local copy has matched the phone's size and md5 (see `decide`);
/// - files are pulled to a hidden `.part` sibling and renamed into place once verified, so a file at its
///   final name is always complete, and an interrupted batch resumes by simply running again;
/// - every remote path is mirrored under the destination, so a phone-side folder structure survives;
/// - every remote command goes to the phone as one quoted shell string: `adb shell` joins its arguments
///   with spaces and the phone's `sh` re-parses them, so passing a path as its own argument breaks on the
///   first space in a filename.
public enum AndroidOffload {
    /// MotionCam's own folder on Android 11 and later. Older builds — and some people's own choice —
    /// use `Documents/MotionCam` or `MotionCam`, so the app looks for the one that exists rather than
    /// trusting a constant. An empty browser was the price of trusting it.
    public static let defaultSource = "/sdcard/DCIM/MotionCam"

    /// In order of likelihood. The first that exists and holds something wins.
    public static let candidateSources = [
        "/sdcard/DCIM/MotionCam",
        "/sdcard/Documents/MotionCam",
        "/sdcard/MotionCam",
        "/sdcard/DCIM/Blackmagic Camera",
    ]

    /// Where this phone actually keeps its recordings, or nil if none of the candidates has anything.
    public static func discoverSource(serial: String? = nil) -> String? {
        for candidate in candidateSources {
            if let entries = try? listFolder(candidate, serial: serial), !entries.isEmpty {
                return candidate
            }
        }
        return nil
    }

    public struct Device: Sendable, Equatable {
        public let serial: String
        public let model: String?
        public let state: String
        /// Reached over Wi-Fi rather than the cable: an iPhone, or an Android phone through wireless debugging.
        public let wireless: Bool
        /// A network Android phone's own serial (`ro.serialno`), the name it has on the cable. nil otherwise.
        public let identity: String?
        /// Other adb connections to this same phone, hidden behind this one (adb can hold a phone over Wi-Fi
        /// twice: by address after `adb connect`, and by mDNS name after it finds it on its own).
        public var aliases: [String] = []
        public var isUsable: Bool { state == "device" }
        /// What a phone is known by in receipts and preferences: the same on the cable and over Wi-Fi. `serial`
        /// stays the name adb is given.
        public var key: String { identity ?? serial }
        public init(serial: String, model: String?, state: String, wireless: Bool = false, identity: String? = nil) {
            self.serial = serial; self.model = model; self.state = state; self.wireless = wireless
            self.identity = identity
        }
    }

    public struct RemoteFile: Sendable, Equatable, Hashable {
        public let path: String
        public let size: Int64
        /// Modification time, seconds since the epoch, when the listing reported one.
        public let mtime: Int64?
        public var name: String { (path as NSString).lastPathComponent }
        public init(path: String, size: Int64, mtime: Int64? = nil) {
            self.path = path; self.size = size; self.mtime = mtime
        }
    }

    public enum Mode: String, Codable, Sendable, CaseIterable {
        /// Pull and verify; the phone is left untouched.
        case copy
        /// Pull, verify size and md5 on both sides, then delete the phone copy — file by file.
        case offload
    }

    /// What happened to one file. This is also the per-clip entry of an offload receipt.
    public struct FileResult: Sendable, Codable, Equatable {
        public enum Outcome: String, Codable, Sendable { case copied, skipped, failed }
        public var remotePath: String
        public var localPath: String?
        public var size: Int64
        public var mtime: Int64?
        public var md5: String?
        public var outcome: Outcome
        public var phoneDeleted: Bool
        public var note: String?
        /// The phone folder this file was filed relative to (`/sdcard/Documents/MotionCam`). Absent in
        /// receipts written before a phone could have more than one.
        public var sourceRoot: String?

        public init(remotePath: String, localPath: String?, size: Int64, mtime: Int64? = nil, md5: String? = nil,
                    outcome: Outcome, phoneDeleted: Bool = false, note: String? = nil, sourceRoot: String? = nil) {
            self.remotePath = remotePath; self.localPath = localPath; self.size = size; self.mtime = mtime
            self.md5 = md5; self.outcome = outcome; self.phoneDeleted = phoneDeleted; self.note = note
            self.sourceRoot = sourceRoot
        }
        public var name: String { (remotePath as NSString).lastPathComponent }
    }

    public struct Report: Sendable {
        public var copied = 0
        public var skipped = 0
        public var failed = 0
        public var bytes: Int64 = 0
        public var deleted = 0
        public var messages: [String] = []
        public var destinations: [URL] = []
        public var results: [FileResult] = []
        /// Set when the caller asked to stop between files; the rest were not attempted.
        public var stopped = false
        public var receiptURL: URL?
        public init() {}
    }

    public enum Failure: Error, CustomStringConvertible {
        case noADB
        case noDevice
        case command(String, String)
        case nothingFound(String)
        case timedOut(String, TimeInterval)
        case insufficientSpace(needed: Int64, available: Int64, volume: String)
        case driveNotConnected(String)

        public var description: String {
            switch self {
            case .noADB: return "adb not found — install it with `brew install android-platform-tools`"
            case .noDevice: return "no Android device in 'device' state — connect by USB and accept the debugging prompt"
            case .command(let cmd, let detail): return "`\(cmd)` failed: \(detail)"
            case .nothingFound(let path): return "no .mcraw files under \(path)"
            case .timedOut(let cmd, let t): return "`\(cmd)` did not answer within \(Int(t)) s — is the phone still connected and unlocked?"
            case .insufficientSpace(let needed, let available, let volume):
                let f = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
                return "not enough space on \(volume): the batch needs \(f(needed)), \(f(available)) free — \(f(needed - available)) short"
            case .driveNotConnected(let name):
                return "\(name) is not connected. Plug it in, or choose another destination"
            }
        }
    }

    /// Resolve adb once. An explicit `MCVAULT_ADB` wins, which is what lets the offload path be tested
    /// against a scripted stand-in without a phone attached. Then Homebrew, then PATH.
    public static var adbPath: String? {
        // getenv rather than ProcessInfo: Foundation snapshots the environment on first access, so a
        // value set later in-process (as the test harness does) would otherwise be invisible.
        if let raw = getenv("MCVAULT_ADB"), let override = String(validatingUTF8: raw),
           FileManager.default.isExecutableFile(atPath: override) { return override }
        for candidate in ["/opt/homebrew/bin/adb", "/usr/local/bin/adb", "/usr/bin/adb"]
        where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/adb"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    // MARK: parsing (pure, so it can be tested without a phone)

    /// One line per attached device: `<serial>\t<state>\t<model>` from `adb devices -l`.
    public static func parseDevices(_ output: String) -> [Device] {
        output.split(separator: "\n").compactMap { line -> Device? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("List of devices"),
                  !trimmed.hasPrefix("*") else { return nil }
            let parts = trimmed.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 2 else { return nil }
            let serial = parts[0], state = parts[1]
            let model = parts.first { $0.hasPrefix("model:") }?
                .replacingOccurrences(of: "model:", with: "")
                .replacingOccurrences(of: "_", with: " ")
            return Device(serial: serial, model: model, state: state, wireless: WirelessADB.isNetworkSerial(serial))
        }
    }

    /// `find -printf '%s %p\n'` output → files. Sizes and paths are whitespace-separated, and a path may
    /// contain spaces, so only the first token is a size.
    public static func parseFind(_ output: String) -> [RemoteFile] {
        output.split(separator: "\n").compactMap { line -> RemoteFile? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " ") else { return nil }
            guard let size = Int64(trimmed[trimmed.startIndex ..< space]) else { return nil }
            let path = String(trimmed[trimmed.index(after: space)...])
            guard AndroidOffload.isRecording(named: (path as NSString).lastPathComponent), !isProxy(path) else { return nil }
            return RemoteFile(path: path, size: size)
        }
    }

    /// The Blackmagic app's small copies, in a `Proxy` folder under the original's name.
    static func isProxy(_ path: String) -> Bool {
        BlackmagicCamera.recognise(filename: (path as NSString).lastPathComponent) && !BlackmagicCamera.recognise(path: path)
    }

    /// Fallback for toolboxes without `find -printf`: `<size> <path>` produced by a shell loop.
    public static func parseSized(_ output: String) -> [RemoteFile] { parseFind(output) }

    /// `stat -c '%s %Y %n'` output → files with dates. Only the first two tokens are numbers; the rest of
    /// the line is the path, spaces and all.
    public static func parseStat(_ output: String) -> [RemoteFile] {
        output.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line -> RemoteFile? in
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let size = Int64(parts[0]), let mtime = Int64(parts[1]),
                  !parts[2].isEmpty,
                  AndroidOffload.isRecording(named: (String(parts[2]) as NSString).lastPathComponent), !isProxy(String(parts[2])) else { return nil }
            return RemoteFile(path: String(parts[2]), size: size, mtime: mtime)
        }
    }

    /// Quote a string for the phone's `sh`. Single quotes protect everything except a single quote, which
    /// is closed, escaped, and reopened.
    public static func shQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func trimSlash(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    // MARK: running adb

    /// Runs adb with `posix_spawn` rather than `Process`. `Process` passes every argument through
    /// `fileSystemRepresentation`, which decomposes Unicode to NFD: harmless on APFS, which ignores the
    /// difference, but a phone's filesystem compares bytes, so `Café/één.mcraw` as listed (NFC) would come
    /// back as a different, missing name — and `rm -f` on a missing name still exits 0.
    @discardableResult
    static func run(_ args: [String], serial: String? = nil,
                    timeout: TimeInterval? = nil) throws -> (status: Int32, out: String) {
        // Every adb command passes here, `rm` included, so none can ever be aimed at an iPhone.
        guard !IPhone.isIPhone(serial) else { throw IPhone.Failure.refused }
        guard let adb = adbPath else { throw Failure.noADB }
        return try spawn(adb, (serial.map { ["-s", $0] } ?? []) + args, label: args.joined(separator: " "), timeout: timeout)
    }

    /// Ends a copy whose file has stopped growing: a tool waiting on a phone that has gone never returns.
    struct StallWatch: Sendable {
        var file: URL
        var limit: TimeInterval
    }

    static func spawn(_ tool: String, _ args: [String], label: String, timeout: TimeInterval? = nil,
                      stall: StallWatch? = nil) throws -> (status: Int32, out: String) {
        let argv = [tool] + args

        var outPipe: [Int32] = [0, 0], errPipe: [Int32] = [0, 0]
        guard pipe(&outPipe) == 0, pipe(&errPipe) == 0 else { throw Failure.command(label, "pipe failed") }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        // Only stdin/out/err reach adb; nothing else this process has open leaks into it.
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))

        let cArgs: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, tool, &actions, &attr, cArgs, environ)
        close(outPipe[1]); close(errPipe[1])
        let outHandle = FileHandle(fileDescriptor: outPipe[0], closeOnDealloc: true)
        let errHandle = FileHandle(fileDescriptor: errPipe[0], closeOnDealloc: true)
        guard spawned == 0 else { throw Failure.command(label, String(cString: strerror(spawned))) }

        // A phone that stops answering must surface as an error, not a spinner that never ends.
        let expired = Flag()
        var watchdog: DispatchWorkItem?
        if let timeout {
            let item = DispatchWorkItem { expired.set(); kill(pid, SIGTERM) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: item)
            watchdog = item
        }
        let finished = Flag(), stalled = Flag()
        if let stall {
            let child = pid
            DispatchQueue.global().async {
                var last: Int64 = -1, since = Date()
                while !finished.isSet {
                    let size = localSize(stall.file) ?? 0
                    if size != last { last = size; since = Date() }
                    if Date().timeIntervalSince(since) > stall.limit { stalled.set(); kill(child, SIGTERM); return }
                    usleep(250_000)
                }
            }
        }
        // stderr is drained concurrently so a chatty command cannot fill its pipe and stall stdout.
        let errBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { errBox.data = errHandle.readDataToEndOfFile(); group.leave() }
        let data = outHandle.readDataToEndOfFile()
        group.wait()
        finished.set()      // before the reap: after it the pid may belong to someone else
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        watchdog?.cancel()
        if stalled.isSet, let stall { throw Failure.timedOut(label, stall.limit) }
        if expired.isSet, let timeout { throw Failure.timedOut(label, timeout) }

        // WIFEXITED / WEXITSTATUS by hand: the macros do not import into Swift.
        let exitCode: Int32 = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        let text = String(decoding: data, as: UTF8.self)
        if exitCode != 0 {
            let detail = String(decoding: errBox.data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure.command(label, detail.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : detail)
        }
        return (exitCode, text)
    }

    /// Run one shell command line on the phone. The caller quotes paths with `shQuote`.
    static func shell(_ script: String, serial: String?, timeout: TimeInterval? = nil) throws -> String {
        try run(["shell", script], serial: serial, timeout: timeout).out
    }

    public static func devices() throws -> [Device] {
        let iPhones = IPhone.devices()
        do {
            return WirelessADB.resolve(parseDevices(try run(["devices", "-l"], timeout: 15).out)) + iPhones
        } catch {
            // adb missing or broken is no reason to hide an iPhone.
            if !iPhones.isEmpty { return iPhones }
            throw error
        }
    }

    /// Something on this Mac can read a phone.
    public static var canReadPhones: Bool { adbPath != nil || IPhone.isAvailable }

    /// Every `.mcraw` under `source`, recursively, with sizes and dates. One adb round trip: `find` hands
    /// every match to a single batched `stat`. Older toyboxes fall back to `find -printf`, then a loop.
    public static func list(source: String = defaultSource, serial: String? = nil,
                            timeout: TimeInterval? = nil) throws -> [RemoteFile] {
        if let serial, IPhone.isIPhone(serial) {
            let files = try IPhone.list(source, serial: serial, timeout: timeout)
            if files.isEmpty { throw Failure.nothingFound(trimSlash(source)) }
            return files
        }
        let q = shQuote(trimSlash(source))
        if let out = try? shell("find \(q) -type f \\( -name '*.mcraw' -o -name '*.mov' -o -name '*.mp4' \\) -exec stat -c '%s %Y %n' {} +",
                                serial: serial, timeout: timeout) {
            let parsed = parseStat(out)
            if !parsed.isEmpty { return parsed }
        }
        if let out = try? shell("find \(q) -type f \\( -name '*.mcraw' -o -name '*.mov' -o -name '*.mp4' \\) -printf '%s %p\\n'",
                                serial: serial, timeout: timeout) {
            let parsed = parseFind(out)
            if !parsed.isEmpty { return parsed }
        }
        let script = "find \(q) -type f \\( -name '*.mcraw' -o -name '*.mov' -o -name '*.mp4' \\) | while read -r f; do echo \"$(stat -c %s \"$f\") $f\"; done"
        let parsed = parseSized(try shell(script, serial: serial, timeout: timeout))
        if parsed.isEmpty { throw Failure.nothingFound(trimSlash(source)) }
        return parsed
    }

    /// Copy one file off a phone of either kind.
    static func pull(_ path: String, to local: URL, size: Int64?, serial: String?, timeout: TimeInterval? = nil) throws {
        if let serial, IPhone.isIPhone(serial) {
            if IPhoneRoll.holds(path) { try IPhoneRoll.pull(path, to: local, size: size, serial: serial) }
            else { try IPhone.pull(path, to: local, size: size, serial: serial) }
        }
        else { try run(["pull", path, local.path], serial: serial, timeout: timeout) }
    }

    // MARK: Copy vs Offload

    /// How a file's md5 check came out.
    public enum HashCheck: Equatable, Sendable {
        case notChecked
        case matched(String)
        case mismatched(remote: String, local: String)
        /// The phone or the Mac could not produce a hash (no `md5sum`, read error, garbled output).
        case unavailable(String)
    }

    /// Everything known about one file at the moment of deciding whether its phone copy may go.
    public struct Evidence: Equatable, Sendable {
        public enum Pull: Equatable, Sendable {
            /// A complete local copy already existed (Copy mode only); nothing was pulled.
            case skippedExisting
            case failed(String)
            case pulled(localSize: Int64)
        }
        public var expectedSize: Int64
        public var pull: Pull
        public var hash: HashCheck = .notChecked
        /// A different file already occupies the local name; neither copy is touched.
        public var conflict = false
        /// The verified copy is at its final local path.
        public var stored = true

        public init(expectedSize: Int64, pull: Pull, hash: HashCheck = .notChecked,
                    conflict: Bool = false, stored: Bool = true) {
            self.expectedSize = expectedSize; self.pull = pull; self.hash = hash
            self.conflict = conflict; self.stored = stored
        }
    }

    public struct Verdict: Equatable, Sendable {
        public var outcome: FileResult.Outcome
        public var deletePhoneCopy: Bool
        public var note: String?
    }

    /// The Copy/Offload decision table. Every file in a batch goes through this, so the table the tests
    /// check is the one that runs. The only path to `deletePhoneCopy == true` is: Offload mode, a real pull
    /// (never a skip), size equal, md5 matched when required, no conflict, and the copy stored.
    public static func decide(mode: Mode, requireHash: Bool, _ e: Evidence) -> Verdict {
        func keep(_ outcome: FileResult.Outcome, _ note: String?) -> Verdict {
            Verdict(outcome: outcome, deletePhoneCopy: false, note: note)
        }
        switch e.pull {
        case .skippedExisting:
            return keep(.skipped, mode == .offload
                        ? "already on disk, not re-pulled — phone copy kept"
                        : "already on disk")
        case .failed(let why):
            return keep(.failed, "pull failed: \(why)")
        case .pulled(let localSize) where localSize != e.expectedSize:
            return keep(.failed, "copied \(localSize) of \(e.expectedSize) bytes")
        case .pulled:
            break
        }
        switch e.hash {
        case .mismatched(let r, let l):
            return keep(.failed, "md5 mismatch (phone \(r.prefix(8)), local \(l.prefix(8)))")
        case .unavailable(let why) where requireHash:
            return keep(.failed, "md5 unavailable: \(why)")
        case .notChecked where requireHash:
            return keep(.failed, "md5 required but not checked")
        default:
            break
        }
        if e.conflict { return keep(.failed, "a different file with this name is already on disk") }
        if !e.stored { return keep(.failed, "verified, but could not be moved into place") }
        return Verdict(outcome: .copied, deletePhoneCopy: mode == .offload, note: nil)
    }

    /// Run a batch. `progress` is called with (completed, total, bytes so far); `shouldStop` is polled
    /// between files, never mid-file. `receipt`, when given, is rewritten after every file so even an
    /// interrupted batch leaves a record of what was deleted.
    ///
    /// `fileStarted` (index, the partial file being written) and `fileFinished` (index, result) only
    /// observe: the app uses them to draw each row's state and the pull's progress. They change nothing.
    ///
    /// `sourceRoots`, when given, are the phone's MotionCam folders: each file is filed relative to the root
    /// it lives under (so a batch may span `DCIM/MotionCam` and `Documents/MotionCam`), and its result
    /// records that root. Files under none of them fall back to `source`, which is the whole rule when
    /// `sourceRoots` is empty.
    public static func transfer(_ files: [RemoteFile], source: String = defaultSource,
                                sourceRoots: [String] = [],
                                to destination: URL, serial: String? = nil,
                                mode: Mode, verifyHash: Bool,
                                organiseByDate: Bool = true,
                                receipt: ReceiptWriter? = nil,
                                progress: ((Int, Int, Int64) -> Void)? = nil,
                                shouldStop: (() -> Bool)? = nil,
                                fileStarted: ((Int, URL) -> Void)? = nil,
                                fileFinished: ((Int, FileResult) -> Void)? = nil) -> Report {
        // An iPhone cannot hash a file for us: for a Copy size is the check, and for an Offload the file is read
        // twice (see `checkHash`), always.
        let iPhone = IPhone.isIPhone(serial)
        let verifyHash = iPhone ? mode == .offload : verifyHash
        var report = Report()
        let base = trimSlash(source)
        let fm = FileManager.default
        // Where each day's clips go, decided once per batch: a libary organised by shooting day is
        // the default, and a name with no usable date keeps the phone's own folder layout.
        var organiser = DateFolderOrganiser(root: destination)
        var done: Int64 = 0
        // Local names this batch has already claimed, and which phone file claimed each. Two phone files
        // that would land on one local name (the same name in two roots, or in two folders of one day)
        // must not be read as "already on disk": the second stays on the phone, said out loud.
        var claimed: [String: String] = [:]

        for (index, file) in files.enumerated() {
            if shouldStop?() == true {
                report.stopped = true
                report.messages.append("stopped by request; \(files.count - index) file(s) not attempted")
                break
            }
            defer { progress?(index + 1, files.count, done) }

            let root = sourceRoot(for: file.path, in: sourceRoots) ?? base
            var relative = relativePath(file.path, roots: sourceRoots, fallback: base)
            // Filed by shooting day: 260622_143012_VIDEO_23mm.mcraw → 20260622/. A name the rule
            // cannot date keeps the phone's own path, so nothing is lost when it does not apply.
            let name = (relative as NSString).lastPathComponent
            if organiseByDate, let day = organiser.relativePath(forFileName: name) {
                relative = (day as NSString).appendingPathComponent(name)
            } else if organiseByDate, let day = file.mtime.flatMap({ BlackmagicCamera.day(forFileName: name, writtenAt: TimeInterval($0)) }) {
                relative = (organiser.relativePath(forDay: day) as NSString).appendingPathComponent(name)
            }
            let target = destination.appendingPathComponent(relative)
            let key = MoveNaming.collisionKey(target)
            if let other = claimed[key] {
                let result = FileResult(remotePath: file.path, localPath: nil, size: file.size, mtime: file.mtime,
                                        outcome: .failed,
                                        note: "another file in this batch (\(other)) lands on the same name; left on the phone",
                                        sourceRoot: root)
                report.failed += 1
                report.messages.append("\(file.name): \(result.note ?? "failed")")
                report.results.append(result)
                receipt?.record(result)
                fileFinished?(index, result)
                continue
            }
            claimed[key] = file.path
            let temp = target.deletingLastPathComponent()
                .appendingPathComponent(".\(target.lastPathComponent).mcvault-part")
            let existingSize = localSize(target)

            var evidence = Evidence(expectedSize: file.size, pull: .skippedExisting)
            var localHash: String?
            var keepExisting = false

            // Copy trusts a same-size local file and skips it. Offload never does: a phone copy is only
            // deleted after a fresh pull of that very file has been verified.
            if !(mode == .copy && existingSize == file.size) {
                do {
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fm.removeItem(at: temp)
                    fileStarted?(index, temp)
                    try pull(file.path, to: temp, size: file.size, serial: serial)
                    evidence.pull = .pulled(localSize: localSize(temp) ?? 0)
                } catch {
                    evidence.pull = .failed("\(error)")
                }
                if case .pulled(let got) = evidence.pull, got == file.size {
                    if verifyHash {
                        (evidence.hash, localHash) = checkHash(remote: file, local: temp, serial: serial)
                    }
                    if let existingSize, existingSize == file.size {
                        // Same name, same size already on disk: identical bytes means the existing copy
                        // stands; anything else is a conflict and nothing is touched.
                        let a = localHash ?? md5(temp), b = md5(target)
                        if let a, let b, a == b { keepExisting = true } else { evidence.conflict = true }
                    }
                }
                // Store only what the table would accept, then ask it again with the real result.
                if decide(mode: mode, requireHash: verifyHash, evidence).outcome == .copied, !keepExisting {
                    do {
                        if existingSize != nil { try fm.removeItem(at: target) }   // a stale partial
                        try fm.moveItem(at: temp, to: target)
                    } catch {
                        evidence.stored = false
                    }
                }
                try? fm.removeItem(at: temp)
            }

            let verdict = decide(mode: mode, requireHash: verifyHash, evidence)
            var result = FileResult(remotePath: file.path, localPath: target.path, size: file.size,
                                    mtime: file.mtime, md5: localHash, outcome: verdict.outcome,
                                    note: keepExisting ? "already on disk; identical to the phone copy" : verdict.note,
                                    sourceRoot: root)
            if verdict.deletePhoneCopy {
                // Only reachable after a verified pull (see `decide`).
                do {
                    if iPhone, let serial { try removeFromIPhone(file, serial: serial) }
                    else { _ = try shell("rm -f \(shQuote(file.path))", serial: serial, timeout: 30) }
                    result.phoneDeleted = true
                } catch {
                    result.note = "copied and verified, but the phone copy could not be removed: \(error)"
                }
            }

            switch result.outcome {
            case .copied:
                report.copied += 1
                report.bytes += file.size
                done += file.size
                report.destinations.append(target)
            case .skipped:
                report.skipped += 1
                done += file.size
                report.destinations.append(target)
            case .failed:
                report.failed += 1
                report.messages.append("\(file.name): \(result.note ?? "failed")")
            }
            if result.phoneDeleted { report.deleted += 1 }
            report.results.append(result)
            receipt?.record(result)
            fileFinished?(index, result)
        }
        report.receiptURL = receipt?.finish(stopped: report.stopped)
        return report
    }

    static func checkHash(remote file: RemoteFile, local: URL, serial: String?) -> (HashCheck, String?) {
        // md5 of a multi-GB clip takes the phone a few seconds; allow ~20 MB/s before calling it hung.
        let timeout = max(60, Double(file.size) / 20_000_000)
        if let serial, IPhone.isIPhone(serial) { return readBack(file, local: local, serial: serial) }
        let remoteOut: String
        do { remoteOut = try shell("md5sum \(shQuote(file.path))", serial: serial, timeout: timeout) }
        catch { return (.unavailable("phone: \(error)"), md5(local)) }
        // `md5sum` prints "<hash>  <path>"; only a well-formed hash counts.
        let r = remoteOut.split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init)?.lowercased() ?? ""
        guard isMD5(r) else { return (.unavailable("phone printed no md5"), md5(local)) }
        guard let l = md5(local) else { return (.unavailable("could not hash the local copy"), nil) }
        return (r == l ? .matched(l) : .mismatched(remote: r, local: l), l)
    }

    /// An iPhone has no `md5sum`: the file is read from it a second time, beside the first copy, and the two compared.
    /// A copy that came over wrong would have to come over wrong in the same way twice.
    private static func readBack(_ file: RemoteFile, local: URL, serial: String) -> (HashCheck, String?) {
        let again = local.deletingPathExtension().appendingPathExtension("mcvault-check")
        defer { try? FileManager.default.removeItem(at: again) }
        do { try pull(file.path, to: again, size: file.size, serial: serial) }
        catch { return (.unavailable("the second reading failed: \(error)"), md5(local)) }
        guard let first = md5(local), let second = md5(again) else {
            return (.unavailable("could not hash the two readings"), nil)
        }
        return (first == second ? .matched(first) : .mismatched(remote: second, local: first), first)
    }

    /// Why a verified file was left on an iPhone.
    struct LeftOnPhone: Error, CustomStringConvertible { let description: String }

    /// The last step of an iPhone Offload. Returns only once the phone no longer lists the file.
    static func removeFromIPhone(_ file: RemoteFile, serial: String) throws {
        if case .kept(let why)? = deleteFromPhone([file], serial: serial).first { throw LeftOnPhone(description: why) }
    }

    static func isMD5(_ s: String) -> Bool {
        s.count == 32 && s.allSatisfy { $0.isHexDigit }
    }

    static func md5(_ url: URL) -> String? {
        guard let h = try? shellAndCapture("/sbin/md5", ["-q", url.path]).lowercased(), isMD5(h) else { return nil }
        return h
    }

    static func localSize(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int64
    }

    static func shellAndCapture(_ tool: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: free space

    /// Bytes free on the volume holding `url`, walking up to the nearest folder that exists (the
    /// destination is usually created by the batch). `MCVAULT_FREE_BYTES` overrides it, for tests.
    public static func availableBytes(at url: URL) -> Int64? {
        if let raw = getenv("MCVAULT_FREE_BYTES"), let v = Int64(String(cString: raw)) { return v }
        var probe = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: probe.path), probe.path != "/" {
            probe = probe.deletingLastPathComponent()
        }
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                         .volumeAvailableCapacityKey])
        // "Important usage" counts purgeable space on APFS; some external formats report 0 for it.
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    /// What the batch will actually write: files already present at full size cost nothing in Copy mode;
    /// Offload re-pulls them, but only one `.part` exists at a time, so the largest of them is enough.
    public static func bytesNeeded(_ files: [RemoteFile], source: String = defaultSource,
                                   sourceRoots: [String] = [],
                                   destination: URL, mode: Mode) -> Int64 {
        var needed: Int64 = 0, largestPresent: Int64 = 0
        for f in files {
            let rel = relativePath(f.path, roots: sourceRoots, fallback: source)
            if localSize(destination.appendingPathComponent(rel)) == f.size {
                largestPresent = max(largestPresent, f.size)
            } else {
                needed += f.size
            }
        }
        return needed + (mode == .offload ? largestPresent : 0)
    }

    /// nil when the batch fits; otherwise how many bytes are missing.
    public static func spaceShortfall(needed: Int64, available: Int64) -> Int64? {
        needed > available ? needed - available : nil
    }

    /// The drive a destination under `/Volumes/<name>` lives on, when that drive is not mounted. Without this
    /// an unplugged drive's folder resolves to `/Volumes` on the boot disk: the space check passes, and every
    /// file then fails with "permission denied" as the batch tries to make its day folder there.
    /// `MCVAULT_VOLUMES_ROOT` stands in for `/Volumes`, for tests.
    public static func missingDrive(for destination: URL) -> String? {
        let root = getenv("MCVAULT_VOLUMES_ROOT").map { String(cString: $0) } ?? "/Volumes"
        let parts = destination.standardizedFileURL.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let rootParts = root.split(separator: "/").map(String.init)
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return nil }
        let name = parts[rootParts.count]
        let mount = (root as NSString).appendingPathComponent(name)
        var drive = stat(), parent = stat()
        // Mounted means a different device from its parent; a stale empty folder of that name is not a drive.
        guard stat(mount, &drive) == 0, stat(root, &parent) == 0, drive.st_dev != parent.st_dev else { return name }
        return nil
    }

    /// Throws `insufficientSpace` rather than starting a batch that cannot finish.
    public static func checkSpace(_ files: [RemoteFile], source: String = defaultSource,
                                  sourceRoots: [String] = [],
                                  destination: URL, mode: Mode) throws {
        if let name = missingDrive(for: destination) { throw Failure.driveNotConnected(name) }
        let needed = bytesNeeded(files, source: source, sourceRoots: sourceRoots, destination: destination, mode: mode)
        guard let available = availableBytes(at: destination) else { return }
        if spaceShortfall(needed: needed, available: available) != nil {
            throw Failure.insufficientSpace(needed: needed, available: available, volume: volumeName(destination))
        }
    }

    static func volumeName(_ url: URL) -> String {
        var probe = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: probe.path), probe.path != "/" {
            probe = probe.deletingLastPathComponent()
        }
        return (try? probe.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? probe.path
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

private final class DataBox: @unchecked Sendable { var data = Data() }
