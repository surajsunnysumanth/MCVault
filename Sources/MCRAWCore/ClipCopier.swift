import Foundation

extension ClipMover {
    /// Copy the selected clips into `folder` — verified, no clobber — and index the copies.
    ///
    /// This is the sibling of `move`: the source stays where it is, the copy is a new file with its own
    /// catalogue row, and the annotations of the original travel with it. A batch is journalled like a move
    /// so it can be undone; undoing a copy deletes the files it created, which is why the entry records the
    /// stamp each file was left at and undo refuses one that has changed since.
    public static func copy(clipIds: [Int64], to folder: URL, catalog: Catalog,
                            organiseByDate: Bool = true, env: Environment = Environment(),
                            progress: ((Progress) -> Void)? = nil) -> Report {
        var report = Report(title: "Copy to \(folder.lastPathComponent)")
        report.verb = "copied"
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            report.refused = true
            report.outcomes = [Outcome(clipId: 0, name: folder.path, kind: .refused("destination is not a folder"))]
            return report
        }
        let clips = clipIds.compactMap { try? catalog.clip(id: $0) }
        let planned = plan(clips, to: folder, organiseByDate: organiseByDate, env: env, forCopy: true)

        // A refusal blocks the batch before anything is written; there is no "half copied" state to repair.
        if planned.contains(where: { if case .refuse = $0.decision { true } else { false } }) {
            report.refused = true
            report.outcomes = planned.compactMap { p in
                if case .refuse(let why) = p.decision { return Outcome(clipId: p.clipId, name: p.name, kind: .refused(why)) }
                return nil
            }
            return report
        }

        var journal = MoveJournal(destination: folder.path)
        for (i, p) in planned.enumerated() {
            progress?(Progress(index: i + 1, total: planned.count, name: p.name, fileFraction: 0))
            guard case .move(let target, _) = p.decision else {
                if case .skip(let why) = p.decision {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .skipped(why)))
                }
                continue
            }
            do {
                try SafeFile.copyVerified(p.source, to: target, hashLimit: env.hashLimit) { done, total in
                    progress?(Progress(index: i + 1, total: planned.count, name: p.name,
                                       fileFraction: Double(done) / Double(max(1, total))))
                }
                // The copy is verified; its stamp is what undo compares against before deleting it.
                guard let stamp = FileStamp.of(target.path) else {
                    throw MoveError.io("copied to \(target.path) but it could not be read back")
                }
                do {
                    let copyId = try catalog.upsert(try env.index(target))
                    try? catalog.copyAnnotations(from: p.clipId, to: copyId)
                    // Journalled after the copy exists, so undo always has a row to delete with the file.
                    journal.entries.append(.init(clipId: copyId, from: p.source.path, to: target.path,
                                                 stamp: stamp, kind: "copy"))
                    try? journal.save(to: env.journalURL)
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .moved(to: target.path)))
                } catch {
                    // The bytes are there; only the catalogue failed. Leaving the file is the safe half:
                    // a scan picks it up, and nothing has been deleted.
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name,
                        kind: .failed("copied to \(target.path) but could not index it (\(error)); a scan will pick it up")))
                }
            } catch let e as MoveError {
                if case .collision(let why) = e {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .skipped(why)))
                } else {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .failed(e.description)))
                }
            } catch {
                report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .failed("\(error)")))
            }
        }
        return report
    }
}
