import Foundation

/// MotionCam's own files for a clip, which the person may take along when the clip is moved or copied. MCRAW OFX and
/// MCVault both look for them beside the `.mcraw`, so a link left behind by a move stops working.
public struct ClipCompanions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// Small movies that name the `.mcraw` they stand for.
    public static let links = ClipCompanions(rawValue: 1)
    /// Self-contained movies with the whole recording inside.
    public static let movies = ClipCompanions(rawValue: 2)

    func wants(_ kind: MotionCamMovie.Kind) -> Bool { contains(kind == .link ? .links : .movies) }

    /// What a selection has, for the question in the folder window.
    public struct Tally: Sendable, Equatable {
        public var links = 0, movies = 0
        public var linkBytes: Int64 = 0, movieBytes: Int64 = 0
        public var isEmpty: Bool { links + movies == 0 }

        public init(ofRaw paths: [String]) {
            for movie in MotionCamMovie.all(besideRaw: paths).values.joined() {
                let size = FileStamp.of(movie.path)?.size ?? 0
                if movie.kind == .link { links += 1; linkBytes += size } else { movies += 1; movieBytes += size }
            }
        }
    }
}

extension ClipMover {
    /// The chosen companions of a batch, by the clip's path.
    struct Companions {
        private let files: [String: [(url: URL, size: Int64)]]

        init(_ along: ClipCompanions, of planned: [Planned]) {
            let paths = along.isEmpty ? [] : planned.filter {
                switch $0.decision { case .move, .keepDestination: true; default: false }
            }.map(\.source.path)
            files = MotionCamMovie.all(besideRaw: paths).mapValues { found in
                found.filter { along.wants($0.kind) }.map { (URL(fileURLWithPath: $0.path), FileStamp.of($0.path)?.size ?? 0) }
            }
        }

        var bytes: Int64 { files.values.joined().reduce(0) { $0 + $1.size } }

        /// Takes the files of `p` into the folder of `target`; nil when the clip itself did not go, so they stay. One that
        /// cannot go is reported and stays where it is: the clip is not held back for it.
        func carry(_ p: Planned, beside target: URL?, copying: Bool, index: Int, env: Environment, tally: inout ByteTally,
                   landed: inout Int64, journal: inout MoveJournal, report: inout Report, progress: ((Progress) -> Void)?) {
            for (url, size) in files[p.source.path] ?? [] {
                let name = url.lastPathComponent, streamed = StreamCounter()
                defer {
                    tally.finish(size: size, streamed: streamed.bytes)
                    progress?(tally.finished(index, name, fileTotal: size))
                }
                guard let folder = target?.deletingLastPathComponent() else { continue }
                let to = folder.appendingPathComponent(name), t = tally
                let tick: (Int64, Int64) -> Void = { done, total in
                    streamed.bytes = done
                    progress?(t.progress(index, name, fileBytes: done, fileTotal: max(total, size), streamed: done))
                }
                do {
                    if env.isDataless(url.path) { throw MoveError.io("cloud placeholder with no local data; left where it is") }
                    if copying {
                        try SafeFile.copyVerified(url, to: to, hashLimit: env.hashLimit, progress: tick)
                    } else {
                        let way = MoveStrategy.decide(source: url, destinationFolder: folder, sameVolume: env.sameVolume)
                        try SafeFile.move(url, to: to, strategy: way, hashLimit: env.hashLimit, progress: tick)
                    }
                    guard let stamp = FileStamp.of(to.path) else { throw MoveError.io("not found at \(to.path) afterwards") }
                    landed += size
                    journal.entries.append(.init(clipId: 0, from: url.path, to: to.path, stamp: stamp,
                                                 kind: copying ? "copy" : nil, companion: true))
                    try? journal.save(to: env.journalURL)
                    report.along.append(Outcome(clipId: p.clipId, name: name, kind: .moved(to: to.path)))
                } catch MoveError.collision(let why) {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: name, kind: .skipped(why)))
                } catch {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: name, kind: .failed("\(error)")))
                }
            }
        }
    }
}
