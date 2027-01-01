import Foundation

extension ClipMover {
    /// Copy the selected clips into `folder` — verified, no clobber — and index the copies.
    ///
    /// This is the sibling of `move`: the source stays where it is, the copy is a new file with its own
    /// catalogue row, and the annotations of the original travel with it. A batch is journalled like a move
    /// so it can be undone; undoing a copy deletes the files it created, which is why the entry records the
    /// stamp each file was left at and undo refuses one that has changed since.
    public static func copy(clipIds: [Int64], to folder: URL, catalog: Catalog,
                            organiseByDate: Bool = true, along: ClipCompanions = [], env: Environment = Environment(),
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
        let sizes = planned.map(plannedSize), companions = Companions(along, of: planned)
        var tally = ByteTally(total: planned.count, totalBytes: sizes.reduce(0, +) + companions.bytes)
        var landed: Int64 = 0
        for (i, p) in planned.enumerated() {
            let size = sizes[i], before = journal.entries.count
            defer {
                companions.carry(p, beside: journal.entries.count > before ? URL(fileURLWithPath: journal.entries[before].to) : nil,
                                 copying: true, index: i + 1, env: env, tally: &tally, landed: &landed,
                                 journal: &journal, report: &report, progress: progress)
            }
            progress?(tally.progress(i + 1, p.name, fileBytes: 0, fileTotal: size))
            guard case .move(let target, _) = p.decision else {
                if case .skip(let why) = p.decision {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .skipped(why)))
                }
                continue
            }
            let streamed = StreamCounter()
            defer {
                tally.finish(size: size, streamed: streamed.bytes)
                progress?(tally.finished(i + 1, p.name, fileTotal: size))
            }
            do {
                let t = tally
                try SafeFile.copyVerified(p.source, to: target, hashLimit: env.hashLimit) { done, total in
                    streamed.bytes = done
                    progress?(t.progress(i + 1, p.name, fileBytes: done, fileTotal: max(total, size), streamed: done))
                }
                landed += size
                // The copy is verified; its stamp is what undo compares against before deleting it.
                guard let stamp = FileStamp.of(target.path) else {
                    throw MoveError.io("copied to \(target.path) but it could not be read back")
                }
                do {
                    // A stock row's copy can land where no stock marker lists it, and nothing in the file says
                    // what it is; the source row does, so the copy inherits its origin rather than being rescanned.
                    let source = clips.first { $0.id == p.clipId }
                    let indexed: Catalog.IndexResult
                    if let source, source.isStock {
                        indexed = try StockCamera.indexCopy(of: source, at: target)
                    } else {
                        indexed = try env.index(target)
                    }
                    let copyId = try catalog.upsert(indexed)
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
        report.record(tally, landed: landed)
        return report
    }
}
