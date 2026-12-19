import Foundation
import MCRAWCore

/// Auto white balance and exposure on a library selection, one clip after another (one decoder, never two).
struct AutoRun: Equatable {
    var name: String
    var done: Int
    var total: Int
    var stopping = false
}

extension LibraryModel {
    /// Auto can start: something is selected that can be graded, and no other job holds the decoder.
    func canAutoGrade(_ ids: [Int64]) -> Bool {
        guard autoRun == nil, exportRun == nil, develop.sheetClip == nil else { return false }
        let wanted = Set(ids)
        return allClips.contains { wanted.contains($0.id) && $0.canDevelop }
    }

    /// Gives each clip its own white balance and exposure. Its other sliders stay as they are, and one Undo puts every
    /// clip back.
    func autoGrade(_ ids: [Int64]) {
        guard canAutoGrade(ids), let catalog else { return }
        develop.flushSave()
        let byId = Dictionary(allClips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let chosen = ids.compactMap { byId[$0] }
        var seen = Set<String>()
        let clips = chosen.filter { $0.canDevelop && !$0.gradeKey.isEmpty && !isOffline($0) && seen.insert($0.gradeKey).inserted }
        guard !clips.isEmpty else {
            notice = "Auto needs the clips’ files, and their drive is not connected"
            noticeIsProblem = true
            return
        }
        if livePreview?.isPlaying == true { livePreview?.pause() }
        let skipped = chosen.filter { !$0.canDevelop || isOffline($0) }.count
        let stop = exportStop
        stop.set(false)
        autoRun = AutoRun(name: clips[0].fileName, done: 0, total: clips.count)
        Self.log("auto: \(clips.count) clips, skipped \(skipped)")
        Task { @MainActor in
            // A thumbnail being rendered has the decoder; let it finish. The rest of its queue waits for us.
            while gradedPosterRunning { try? await Task.sleep(nanoseconds: 100_000_000) }
            var changed = Set<String>(), undo: [(String, Grade?)] = [], exposureOnly = 0, unread = 0
            for (i, clip) in clips.enumerated() {
                if stop.requested { break }
                autoRun?.name = clip.fileName
                autoRun?.done = i
                let read = await Task.detached(priority: .userInitiated) { () -> (FrameSample, CameraColour?)? in
                    let request = PosterGenerator.Request(clipId: clip.id, path: clip.path, width: clip.width, height: clip.height,
                                                          fps: clip.fps ?? 24, rotation: catalog.playbackRotation(for: clip),
                                                          frameCount: clip.numFrames, kind: clip.kind, input: clip.logProfile)
                    guard let frame = AutoGrade.frame(of: request, isCancelled: { stop.requested }) else { return nil }
                    return (frame, clip.kind == .mcraw ? CameraColour.load(url: URL(fileURLWithPath: clip.path)) : nil)
                }.value
                if stop.requested { break }
                // The stored grade is read now, not at the start: it may have been edited while others were judged.
                if develop.clipId == clip.id { develop.flushSave() }
                let old = (try? catalog.grade(fingerprint: clip.gradeKey)) ?? nil
                guard let (frame, colour) = read,
                      let new = try? AutoGrade.apply(to: old ?? Grade(), frame: frame, colour: colour, input: clip.logProfile),
                      (try? catalog.setGrade(new.grade, fingerprint: clip.gradeKey)) != nil else { unread += 1; continue }
                if !new.balanced { exposureOnly += 1 }
                undo.append((clip.gradeKey, old))
                changed.insert(clip.gradeKey)
                develop.reloadIfShowing(fingerprints: [clip.gradeKey])
            }
            let stopped = stop.requested
            autoRun = nil
            if !undo.isEmpty { gradeUndo = undo }
            refreshGraded()
            refreshGradedPosters(only: changed)
            let n = changed.count
            var text = n == 0 ? "Auto changed nothing" : "Auto set white balance and exposure on \(n) clip\(n == 1 ? "" : "s")"
            if exposureOnly > 0 { text += " · \(exposureOnly) had nothing grey to judge by, so exposure only" }
            if unread > 0 { text += " · \(unread) too dark or unreadable, left alone" }
            if skipped > 0 { text += " · \(skipped) offline or not gradable, left alone" }
            notice = text + (stopped ? " · stopped" : "")
            noticeIsProblem = n == 0 && !stopped
            Self.log("auto done: \(n) changed, \(exposureOnly) exposure only, \(unread) unread, stopped \(stopped)")
        }
    }

    func stopAutoGrade() {
        exportStop.set(true)
        autoRun?.stopping = true
    }
}

private extension Clip {
    var fileName: String { (path as NSString).lastPathComponent }
}
