import Foundation
import MCRAWCore

/// Copy and paste of Develop grades: from one clip, onto one clip or a library selection, with one level of undo.
extension LibraryModel {
    /// The stored grade of a clip, or as shot. Develop's pending edit is saved first.
    func storedGrade(_ clip: Clip) -> Grade {
        if develop.clipId == clip.id { develop.flushSave() }
        return ((try? catalog?.grade(fingerprint: clip.gradeKey)) ?? nil) ?? Grade()
    }

    /// Whether the right-clicked clip (or the open one) has a grade worth copying.
    func hasGrade(_ clip: Clip) -> Bool {
        clip.canDevelop && !storedGrade(clip).isDefault
    }

    func copyGrade(from clip: Clip) {
        guard clip.canDevelop else { return }
        let g = storedGrade(clip)
        develop.copy(g, from: clip.label)
        notice = g.isDefault ? "Copied \(clip.label): as shot (pasting it clears a grade)" : "Copied the grade of \(clip.label)"
    }

    /// The clips Copy and Paste act on: the expanded player's clip when it is open, else the selection.
    func gradeTargets(for clip: Clip? = nil) -> [Int64] {
        if clip == nil, let open = develop.sheetClip { return [open] }
        return actionIds(for: clip)
    }

    /// Pastes the copied grade onto `ids`. MotionCam raw and DirectLog clips only; others are counted and left alone.
    func pasteGrade(to ids: [Int64]) {
        guard let source = develop.clipboard, let catalog, autoRun == nil else { return }
        develop.flushSave()
        let byId = Dictionary(allClips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let chosen = ids.compactMap { byId[$0] }
        let raw = chosen.filter { $0.canDevelop && !$0.gradeKey.isEmpty }
        // Copies of one recording share a fingerprint, and so a grade: write each once.
        var seen = Set<String>()
        var before: [(String, Grade?)] = []
        for clip in raw where seen.insert(clip.gradeKey).inserted {
            let old = (try? catalog.grade(fingerprint: clip.gradeKey)) ?? nil
            let new = source.pasted(onto: old ?? Grade(), whiteBalance: develop.pasteWhiteBalance)
            guard (try? catalog.setGrade(new, fingerprint: clip.gradeKey)) != nil else { continue }
            before.append((clip.gradeKey, old))
        }
        gradeUndo = before
        develop.reloadIfShowing(fingerprints: seen)
        refreshGraded()
        refreshGradedPosters(only: seen)
        let skipped = chosen.count - raw.count
        let wb = develop.pasteWhiteBalance ? "" : ", white balance kept"
        notice = raw.isEmpty
            ? "Grades apply to MotionCam raw clips and to log movies only"
            : "Pasted the grade onto \(raw.count == 1 ? raw[0].label : "\(raw.count) clips")\(wb)"
              + (skipped > 0 ? " · \(skipped) other clip\(skipped == 1 ? "" : "s") left alone" : "")
        Self.log("pasteGrade: \(raw.count) clips, skipped \(skipped), wb \(develop.pasteWhiteBalance)")
    }

    /// Whether any of `ids` has a grade to reset.
    func canResetGrades(_ ids: [Int64]) -> Bool {
        guard autoRun == nil else { return false }
        let wanted = Set(ids)
        // The open clip's edit may not be stored yet.
        if let id = develop.clipId, wanted.contains(id), !develop.grade.isDefault { return true }
        return allClips.contains { wanted.contains($0.id) && isGraded($0) }
    }

    /// Puts `ids` back to as shot, as Develop's Reset does. One Undo brings every grade back.
    func resetGrades(_ ids: [Int64]) {
        guard let catalog, autoRun == nil else { return }
        develop.flushSave()
        let wanted = Set(ids)
        let keys = Set(allClips.filter { wanted.contains($0.id) && $0.canDevelop && !$0.gradeKey.isEmpty }.map(\.gradeKey))
        let graded = ((try? catalog.grades(fingerprints: Array(keys))) ?? [:]).filter { !$0.value.isDefault }
        guard !graded.isEmpty else { return }
        // Standard, also while the library plays a look.
        var fresh = Grade()
        if activeLook.userID != nil { fresh.finish = .standard }
        var before: [(String, Grade?)] = []
        for (key, old) in graded where (try? catalog.setGrade(fresh, fingerprint: key)) != nil { before.append((key, old)) }
        let failed = graded.count - before.count
        if !before.isEmpty { gradeUndo = before }
        let done = Set(before.map(\.0))
        develop.reloadIfShowing(fingerprints: done)
        refreshGraded()
        refreshGradedPosters(only: done)
        notice = "Reset the grade\(before.count == 1 ? "" : "s") of \(before.count) clip\(before.count == 1 ? "" : "s"). Undo Grade Change puts \(before.count == 1 ? "it" : "them") back"
            + (failed > 0 ? " · \(failed) could not be saved" : "")
        noticeIsProblem = failed > 0
        Self.log("resetGrades: \(before.count) of \(ids.count) clips, failed \(failed)")
    }

    var canUndoPasteGrade: Bool { !gradeUndo.isEmpty && autoRun == nil }

    func undoPasteGrade() {
        guard let catalog, !gradeUndo.isEmpty else { return }
        for (fp, old) in gradeUndo { try? catalog.setGrade(old, fingerprint: fp) }
        let undone = Set(gradeUndo.map(\.0))
        develop.reloadIfShowing(fingerprints: undone)
        refreshGraded()
        refreshGradedPosters(only: undone)
        notice = "Put back the grade\(gradeUndo.count == 1 ? "" : "s") of \(gradeUndo.count) clip\(gradeUndo.count == 1 ? "" : "s")"
        gradeUndo = []
    }
}

private extension Clip {
    /// The file name, as the expanded player's title shows it.
    var label: String { (path as NSString).lastPathComponent }
}
