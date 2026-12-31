import CryptoKit
import Foundation

// MARK: - What a look is built for

/// The log encoding a LUT expects as input. A 3D LUT is an opaque R'G'B' → R'G'B' map, so this can only be
/// guessed from names and confirmed by the person; the data cannot tell Apple Log from LogC3 once a creative
/// exposure offset is baked in. MCVault's decoder delivers Apple Log, so in v1 only `.appleLog` plays.
public enum LogSpace: String, Codable, CaseIterable, Sendable {
    case appleLog, arriLogC3, sLog3, vLog, canonLog2, fLog2, redLog3G10, bmdFilmGen5, unknown

    public var displayName: String {
        switch self {
        case .appleLog: return "Apple Log"
        case .arriLogC3: return "ARRI LogC3"
        case .sLog3: return "S-Log3"
        case .vLog: return "V-Log"
        case .canonLog2: return "Canon Log 2"
        case .fLog2: return "F-Log2"
        case .redLog3G10: return "RED Log3G10"
        case .bmdFilmGen5: return "BMD Film Gen5"
        case .unknown: return "Unknown"
        }
    }

    public var badge: String { self == .unknown ? "INPUT ?" : displayName.uppercased() }

    /// Case-insensitive token rules over the file name, then its folder, then its TITLE; first match wins.
    /// Words are compared whole (`red` must not match "reduced"), with punctuation read as a space so
    /// `S-Log3`, `S_LOG3` and `slog3` all land on the same rule.
    public static func guess(_ texts: [String]) -> (space: LogSpace, token: String?) {
        let rules: [(LogSpace, [String])] = [
            (.appleLog, ["apple log", "applelog"]),
            // LogC4 and ALEXA 35 are a different encoding: they must not fall through to LogC3's "alexa".
            (.unknown, ["logc4", "log c4", "alexa 35", "alexa35"]),
            (.arriLogC3, ["logc3", "log c3", "logc", "alexa", "arri"]),
            (.sLog3, ["s log3", "slog3", "s log 3", "sony"]),
            (.vLog, ["v log", "vlog", "panasonic", "lumix"]),
            (.canonLog2, ["canon log 2", "canon log2", "clog2", "c log2", "canon"]),
            (.fLog2, ["f log2", "flog2", "f log 2", "fuji", "fujifilm"]),
            (.redLog3G10, ["ipp2", "log3g10", "red", "komodo"]),
            (.bmdFilmGen5, ["gen5", "gen 5", "bmd", "blackmagic"]),
        ]
        for text in texts {
            let words = " " + text.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined()
                .split(separator: " ").joined(separator: " ") + " "
            for (space, tokens) in rules {
                if let hit = tokens.first(where: { words.contains(" \($0) ") }) { return (space, hit) }
            }
        }
        return (.unknown, nil)
    }
}

/// How a look's output is encoded, which decides the re-encode baked into its preview cube. The app's
/// surface is Rec.709-A (1.961, ColorSync's Mac display gamma), the standard look's convention.
public enum DisplayEncoding: String, Codable, CaseIterable, Sendable {
    /// BT.1886 / 2.4, what on-set monitoring LUTs target. Re-encoded `x^(2.4/1.961)`. The default.
    case rec709Gamma24
    /// Already Rec.709-A: passed through.
    case rec709A
    /// Shown exactly as the file says.
    case asIs

    public var displayName: String {
        switch self {
        case .rec709Gamma24: return "Rec.709 Gamma 2.4"
        case .rec709A: return "Rec.709-A"
        case .asIs: return "As is"
        }
    }

    public var badge: String {
        switch self {
        case .rec709Gamma24: return "709 · 2.4"
        case .rec709A: return "709-A"
        case .asIs: return "AS IS"
        }
    }

    /// The derived cube's variant key. Rec.709-A and As is bake the same nodes.
    var variant: String { self == .rec709Gamma24 ? "g24a" : "pass" }

    /// Output node → what the app displays.
    func reencode(_ v: Float) -> Float {
        let c = min(1, max(0, v))
        return self == .rec709Gamma24 ? Float(pow(Double(c), StandardLook.displayGamma / StandardLook.appleGamma)) : c
    }
}

// MARK: - A look in the library

public struct UserLook: Codable, Identifiable, Equatable, Hashable, Sendable {
    /// sha256 of the file bytes, lowercase hex: the dedupe key and the copy's file name.
    public let id: String
    public var name: String
    public var family: String?
    public var sourcePath: String
    /// The path under Resolve's LUT folder, when it was imported from there.
    public var resolveRelativePath: String?
    public var inputSpace: LogSpace
    /// The name token the space was guessed from; nil once the person has chosen it.
    public var inputSpaceGuess: String?
    public var outputEncoding: DisplayEncoding
    public var size: Int
    public var title: String?
    public var bytes: Int64
    public var importedAt: Date

    public init(id: String, name: String, family: String?, sourcePath: String, resolveRelativePath: String?,
                inputSpace: LogSpace, inputSpaceGuess: String?, outputEncoding: DisplayEncoding = .rec709Gamma24,
                size: Int, title: String?, bytes: Int64, importedAt: Date) {
        self.id = id
        self.name = name
        self.family = family
        self.sourcePath = sourcePath
        self.resolveRelativePath = resolveRelativePath
        self.inputSpace = inputSpace
        self.inputSpaceGuess = inputSpaceGuess
        self.outputEncoding = outputEncoding
        self.size = size
        self.title = title
        self.bytes = bytes
        self.importedAt = importedAt
    }

    /// v1 plays Apple Log looks only; there are no input adapters yet.
    public var isSelectable: Bool { inputSpace == .appleLog }

    /// Why a row is dimmed, in the words its tooltip and the import review use.
    public var disabledReason: String? {
        switch inputSpace {
        case .appleLog: return nil
        case .unknown:
            return "Input space unknown. MCVault plays Apple Log; mark it Apple Log if it was built for Apple Log."
        default:
            return "Built for \(inputSpace.displayName). MCVault plays Apple Log, so this LUT would show the wrong colours."
        }
    }

    /// The name without a leading "Apple Log": the toolbar has room for "250D OSM", and every selectable
    /// look is Apple Log anyway.
    public var shortName: String {
        let lower = name.lowercased()
        for prefix in ["apple log", "applelog"] where lower.hasPrefix(prefix) {
            let rest = name.dropFirst(prefix.count).drop { " -_·".contains($0) }
            if !rest.isEmpty { return String(rest) }
        }
        return name
    }

    /// `33³`
    public var sizeBadge: String { "\(size)³" }

    /// "FROM RESOLVE LUT › OSM - APPLE LOG", or the folder it came from.
    public var sourceLine: String {
        if let rel = resolveRelativePath {
            let folder = (rel as NSString).deletingLastPathComponent
            return folder.isEmpty ? "From Resolve LUT" : "From Resolve LUT › " + folder.replacingOccurrences(of: "/", with: " › ")
        }
        let folder = ((sourcePath as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return folder.isEmpty ? "Imported" : "From " + folder
    }
}

// MARK: - The library on disk

/// User looks, copied into `~/.mcvault/looks/` (under `MCVAULT_HOME` when set):
///
///     looks.json                          manifest, rewritten atomically
///     <sha256>.cube                       byte-exact copy of the imported file
///     derived/<sha256>-<variant>-v1.cube  the preview cube both renderers load (output re-encode baked in)
///
/// A copy rather than a reference: Resolve's LUT folder is reorganised and wiped on reinstall, the hash name
/// can never break an ffmpeg filtergraph the way a path with `:` or `,` does, and removal can delete exactly
/// what was made here and nothing else. The original file is never touched.
public final class LookLibrary {
    public let root: URL
    public private(set) var looks: [UserLook] = []

    public static var defaultRoot: URL { VaultPaths.dataRoot.appendingPathComponent("looks") }
    /// Resolve's own LUT folder, where an imported path is recorded relative to (and where Add starts).
    public static let resolveLUTFolder = URL(fileURLWithPath:
        "/Library/Application Support/Blackmagic Design/DaVinci Resolve/LUT")

    /// Bumped whenever the derived-cube maths changes: an existing derived file is trusted.
    static let derivedVersion = "v1"
    /// A folder import stops here, so pointing at a whole disk cannot copy thousands of files.
    public static let importLimit = 500

    public var manifestURL: URL { root.appendingPathComponent("looks.json") }
    public var derivedDirectory: URL { root.appendingPathComponent("derived") }

    public init(root: URL = LookLibrary.defaultRoot) {
        self.root = root
        reload()
    }

    private struct Manifest: Codable {
        var version = 1
        var looks: [UserLook]
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public func reload() {
        guard let data = try? Data(contentsOf: manifestURL) else { looks = []; return }
        if let manifest = try? Self.decoder.decode(Manifest.self, from: data) {
            looks = manifest.looks
        } else {
            // Unreadable: kept aside rather than overwritten by the next save, so nothing is silently lost.
            let aside = root.appendingPathComponent("looks.json.unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: manifestURL, to: aside)
            looks = []
        }
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(Manifest(looks: looks))
        try data.write(to: manifestURL, options: .atomic)
    }

    public func look(id: String) -> UserLook? { looks.first { $0.id == id } }

    /// The byte-exact copy.
    public func cubeURL(for look: UserLook) -> URL { root.appendingPathComponent("\(look.id).cube") }

    public func derivedURL(for look: UserLook) -> URL {
        derivedDirectory.appendingPathComponent("\(look.id)-\(look.outputEncoding.variant)-\(Self.derivedVersion).cube")
    }

    /// True when the copy is on disk; false is the library's MISSING row.
    public func isPresent(_ look: UserLook) -> Bool {
        FileManager.default.fileExists(atPath: cubeURL(for: look).path)
    }

    // MARK: import

    public struct ImportOutcome: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case added(UserLook)
            /// Stored, but not selectable until adapters exist: its guessed input is not Apple Log.
            case notAppleLog(UserLook)
            case duplicate(existing: UserLook)
            case rejected(String)
        }
        public let source: URL
        public let kind: Kind

        public var fileName: String { source.lastPathComponent }
    }

    public enum Failure: Error, CustomStringConvertible, Equatable {
        case missing(String)
        case changed(String)
        case invalid(String, CubeFile.Problem)
        case write(String)

        public var description: String {
            switch self {
            case .missing(let n): return "“\(n)” is missing from ~/.mcvault/looks"
            case .changed(let n): return "“\(n)” changed on disk since it was imported"
            case .invalid(let n, let p): return "“\(n)” can't be read: \(p.description)"
            case .write(let m): return "could not write the preview cube (\(m))"
            }
        }
    }

    /// `.cube` files from the picked files and folders (folders recursively, hidden files skipped), in path
    /// order, at most `importLimit`.
    public static func expand(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { out.append(url); continue }
            if !isDir.boolValue { out.append(url); continue }
            guard let walk = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                           options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            var found: [URL] = []
            for case let file as URL in walk where file.pathExtension.lowercased() == "cube" { found.append(file) }
            out += found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        return Array(out.prefix(importLimit))
    }

    /// Copies each `.cube` in, deduplicated by content. Files and folders may be mixed.
    @discardableResult
    public func importFiles(_ urls: [URL], now: Date = Date()) -> [ImportOutcome] {
        var outcomes: [ImportOutcome] = []
        var changed = false
        for url in Self.expand(urls) {
            let kind = importOne(url, now: now)
            if case .added = kind { changed = true }
            if case .notAppleLog = kind { changed = true }
            outcomes.append(ImportOutcome(source: url, kind: kind))
        }
        if changed {
            do { try save() } catch {
                // The copies landed but the manifest did not: say so on every row that thought it was added.
                outcomes = outcomes.map { o in
                    switch o.kind {
                    case .added, .notAppleLog:
                        return ImportOutcome(source: o.source, kind: .rejected("could not save the list of looks"))
                    default: return o
                    }
                }
                reload()
            }
        }
        return outcomes
    }

    private func importOne(_ url: URL, now: Date) -> ImportOutcome.Kind {
        guard url.pathExtension.lowercased() == "cube" else { return .rejected("not a .cube file") }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { return .rejected("could not be read") }
        let cube: CubeFile
        do { cube = try CubeFile.parse(data) } catch let p as CubeFile.Problem { return .rejected(p.short) }
        catch { return .rejected("could not be read") }

        let id = Self.sha256(data)
        if let existing = look(id: id) { return .duplicate(existing: existing) }

        let stem = url.deletingPathExtension().lastPathComponent
        let folder = url.deletingLastPathComponent().lastPathComponent
        let guess = LogSpace.guess([stem, folder, cube.title ?? ""])
        var name = stem
        var n = 2
        while looks.contains(where: { $0.name == name }) { name = "\(stem) \(n)"; n += 1 }

        let resolveRoot = Self.resolveLUTFolder.standardizedFileURL.path + "/"
        let source = url.standardizedFileURL.path
        let relative = source.hasPrefix(resolveRoot) ? String(source.dropFirst(resolveRoot.count)) : nil

        let look = UserLook(id: id, name: name, family: Self.family(folder: folder), sourcePath: source,
                            resolveRelativePath: relative, inputSpace: guess.space, inputSpaceGuess: guess.token,
                            size: cube.size, title: cube.title, bytes: Int64(data.count), importedAt: now)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: cubeURL(for: look), options: .atomic)
        } catch {
            return .rejected("could not be copied into Looks")
        }
        looks.append(look)
        return look.isSelectable ? .added(look) : .notAppleLog(look)
    }

    /// The folder a look came from, as a group heading; nil for folders that say nothing about the look.
    static func family(folder: String) -> String? {
        let generic: Set<String> = ["lut", "luts", "downloads", "desktop", "documents", "looks", "cube", "cubes", ""]
        return generic.contains(folder.lowercased()) ? nil : folder
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: edits

    /// What a removal took away, so the sheet can put it back within its undo window.
    public struct Removed: Equatable, Sendable {
        public let look: UserLook
        public let data: Data?
        let index: Int
    }

    /// Deletes the manifest entry, the copy and its derived cubes. The original file is untouched.
    @discardableResult
    public func remove(id: String) throws -> Removed? {
        guard let index = looks.firstIndex(where: { $0.id == id }) else { return nil }
        let look = looks[index]
        let data = try? Data(contentsOf: cubeURL(for: look))
        looks.remove(at: index)
        try save()
        try? FileManager.default.removeItem(at: cubeURL(for: look))
        removeDerived(id: id)
        return Removed(look: look, data: data, index: index)
    }

    /// Undo for `remove`: the copy and the entry come back where they were.
    public func restore(_ removed: Removed) throws {
        guard look(id: removed.look.id) == nil else { return }
        if let data = removed.data {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: cubeURL(for: removed.look), options: .atomic)
        }
        looks.insert(removed.look, at: min(removed.index, looks.count))
        try save()
    }

    private func removeDerived(id: String) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: derivedDirectory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent.hasPrefix(id + "-") {
            LookTableCache.evict(file)
            try? fm.removeItem(at: file)
        }
    }

    public func rename(id: String, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = looks.firstIndex(where: { $0.id == id }) else { return }
        looks[i].name = trimmed
        try save()
    }

    public func setOutput(id: String, _ encoding: DisplayEncoding) throws {
        guard let i = looks.firstIndex(where: { $0.id == id }) else { return }
        looks[i].outputEncoding = encoding
        try save()
    }

    /// The person's word on what the look was built for; replaces the guess.
    public func setInputSpace(id: String, _ space: LogSpace) throws {
        guard let i = looks.firstIndex(where: { $0.id == id }) else { return }
        looks[i].inputSpace = space
        looks[i].inputSpaceGuess = nil
        try save()
    }

    // MARK: preview cubes

    /// The cube both renderers load for `look`, written on first use. The copy is checked against its hash
    /// when the derived file has to be (re)built, and a derived file that no longer parses is rebuilt.
    /// `validate: false` trusts an existing derived file without parsing it (the swatches read it themselves
    /// and must not churn `LookTableCache`); the play path always validates, so a renderer never gets a cube
    /// it cannot read.
    public func preparedCube(for look: UserLook, validate: Bool = true) throws -> URL {
        let fm = FileManager.default
        let source = cubeURL(for: look)
        guard fm.fileExists(atPath: source.path) else { throw Failure.missing(look.name) }
        let derived = derivedURL(for: look)
        if fm.fileExists(atPath: derived.path) {
            if !validate || (try? LookTableCache.table(for: derived)) != nil { return derived }
            LookTableCache.evict(derived)
            try? fm.removeItem(at: derived)
        }
        guard let data = try? Data(contentsOf: source) else { throw Failure.missing(look.name) }
        guard Self.sha256(data) == look.id else { throw Failure.changed(look.name) }
        let cube: CubeFile
        do { cube = try CubeFile.parse(data) } catch let p as CubeFile.Problem { throw Failure.invalid(look.name, p) }
        let text = Self.derivedCube(cube, encoding: look.outputEncoding, name: look.name)
        do {
            try fm.createDirectory(at: derivedDirectory, withIntermediateDirectories: true)
            try text.write(to: derived, atomically: true, encoding: .utf8)
        } catch {
            throw Failure.write(error.localizedDescription)
        }
        LookTableCache.evict(derived)
        return derived
    }

    /// The derived cube's text. Node values are clamped and re-encoded before interpolation; doing it after
    /// differs by well under 1/255 at 33³, and both renderers read the same nodes, so parity is exact.
    public static func derivedCube(_ cube: CubeFile, encoding: DisplayEncoding, name: String) -> String {
        var out = cube.mapped(encoding.reencode)
        out.title = "mcvault look: \(name)"
        return out.text(clamp: true, comments: ["output \(encoding.displayName) -> Rec.709-A, derived \(derivedVersion)"])
    }
}

// MARK: - The app-wide selection

/// What plays in the preview. One app-wide choice, persisted; posters, DNG stills, proxies and Resolve sends
/// never read it.
public enum PreviewLook: Equatable, Hashable, Sendable {
    /// The Resolve CST, Apple Log → Rec.709-A (`StandardLook`).
    case standard
    /// The LOG setting as it has always played: the still pipeline's cube (`StillLook`).
    case log
    /// A user look, by hash.
    case user(String)

    public var storageValue: String {
        switch self {
        case .standard: return "standard"
        case .log: return "log"
        case .user(let id): return "user:\(id)"
        }
    }

    public init?(storageValue: String) {
        switch storageValue {
        case "standard": self = .standard
        case "log": self = .log
        default:
            guard storageValue.hasPrefix("user:"), storageValue.count > 5 else { return nil }
            self = .user(String(storageValue.dropFirst(5)))
        }
    }

    public var userID: String? { if case .user(let id) = self { return id } else { return nil } }
}

/// A `PreviewLook` turned into the one cube the chain applies. A user look replaces the standard cube; it is
/// never stacked on it, and it always sits on the decoder's Apple Log (never after the LOG still cube).
public struct ResolvedLook: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case standard
        case log
        case user(id: String, cube: URL)
    }

    public let source: Source
    public let name: String
    /// Set when a user look was asked for and Standard is playing instead, with the reason.
    public let notice: String?
    /// A grade's regional stage, run on the GPU ahead of the cube (`LocalTone`). The ffmpeg chain cannot
    /// run it; a grade played there shows the cube alone.
    public let local: LocalTone?
    /// The film this is seen through. The rest is the same grade without it, which plays where the film cannot:
    /// no plug-in, or no GPU stage.
    public let film: FilmPass?

    public init(source: Source, name: String, notice: String? = nil, local: LocalTone? = nil, film: FilmPass? = nil) {
        self.film = film
        self.source = source
        self.name = name
        self.notice = notice
        self.local = local
    }

    public static let standard = ResolvedLook(source: .standard, name: "Standard")
    public static let log = ResolvedLook(source: .log, name: "Log")

    /// Only the standard look has an analytic twin (highlight recovery, the shader's second branch).
    public var analytic: Bool { source == .standard }

    public var userID: String? { if case .user(let id, _) = source { return id } else { return nil } }

    /// The file the chain loads. `recovery` picks the standard cube's highlight variant (ffmpeg only).
    public func cubeURL(recovery: Double = 0) -> URL? {
        switch source {
        case .standard: return ColourLUT.standardURL(recovery: recovery)
        case .log: return ColourLUT.stillURL()
        case .user(_, let cube): return cube
        }
    }

    /// Resolves a selection against the library. Never fails: a missing, changed, unreadable or
    /// not-Apple-Log look falls back to Standard and says why in `notice`.
    public static func resolve(_ look: PreviewLook, library: LookLibrary?) -> ResolvedLook {
        switch look {
        case .standard: return .standard
        case .log: return .log
        case .user(let id):
            guard let library, let entry = library.look(id: id) else {
                return ResolvedLook(source: .standard, name: "Standard",
                                    notice: "The selected LUT is no longer in the library. Showing Standard.")
            }
            guard entry.isSelectable else {
                return ResolvedLook(source: .standard, name: "Standard",
                                    notice: "“\(entry.name)” isn't built for Apple Log. Showing Standard.")
            }
            do {
                let url = try library.preparedCube(for: entry)
                return ResolvedLook(source: .user(id: id, cube: url), name: entry.name)
            } catch {
                return ResolvedLook(source: .standard, name: "Standard", notice: "LUT \(error). Showing Standard.")
            }
        }
    }
}

// MARK: - Swatches

/// The library's swatch for a look: a neutral ramp and six hue patches pushed through the cube. Honest
/// about what the LUT does without needing any footage.
public enum LookSwatch {
    /// Scene-linear exposures for the ramp: black, then 18% grey from -5 to +4 stops.
    static let ramp: [Double] = [0] + (-5 ... 4).map { 0.18 * pow(2, Double($0)) }
    /// Saturated BT.2020-linear patches one stop over grey: R Y G C B M.
    static let hues: [[Double]] = [[1, 0.12, 0.12], [1, 1, 0.12], [0.12, 1, 0.12],
                                   [0.12, 1, 1], [0.12, 0.12, 1], [1, 0.12, 1]].map { $0.map { $0 * 0.36 } }

    /// Display R'G'B' (Rec.709-A, 0...1) for the ramp and the hues.
    public static func colours(_ cube: CubeFile) -> (ramp: [[Double]], hues: [[Double]]) {
        func through(_ lin: [Double]) -> [Double] {
            cube.sample(AppleLog.fromLinear(lin[0]), AppleLog.fromLinear(lin[1]), AppleLog.fromLinear(lin[2]))
                .map { min(1, max(0, $0)) }
        }
        return (ramp.map { through([$0, $0, $0]) }, hues.map(through))
    }
}

extension AppleLog {
    /// Scene linear → Apple Log, the inverse of `toLinear`.
    public static func fromLinear(_ x: Double) -> Double {
        if x >= rT { return gamma * log2(x + beta) + delta }
        if x >= r0 { return c * (x - r0) * (x - r0) }
        return 0
    }
}
