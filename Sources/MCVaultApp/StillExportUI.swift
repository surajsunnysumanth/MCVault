import AppKit
import MCRAWCore
import SwiftUI

extension StillExport.Choice {
    /// What the Still key will do, on its tooltip.
    var help: String {
        let kinds = [picture?.rawValue.uppercased(), dng ? "DNG" : nil].compactMap { $0 }.joined(separator: " and ")
        return "Save this frame as \(kinds), where Settings says"
    }
}

extension LibraryModel {
    /// Save a frame as the files chosen in Settings: the picture as it looks here, the raw frame, or both. `frame` counts
    /// from 0; the expanded player passes its own, otherwise the preview in the inspector supplies it.
    func saveStill(_ clip: Clip, frame: Int? = nil) {
        func say(_ message: String, _ detail: String, _ url: URL? = nil, problem: Bool) {
            notice = problem ? "\(message): \(detail)" : "\(message) · \(detail)"
            noticeIsProblem = problem
            dngNotice = DNGNotice(clipID: clip.id, message: message, detail: detail, url: url, isError: problem)
        }
        if clip.kind == .mlv {
            return say("Still not saved", "Mount the clip and take stills of it in Resolve", problem: true)
        }
        guard playable(clip), clip.canDevelop else { return }
        let index = max(0, frame ?? (previewClipId == clip.id ? (livePreview?.currentFrame ?? 0) : 0))
        // Develop's pending edit is saved first, so the file matches the screen.
        develop.flushSave()
        let stored = ((try? catalog?.grade(fingerprint: clip.gradeKey)) ?? nil) ?? Grade()
        let library = activeLook, catalog = self.catalog
        let grade = stored.resolved(library: library.userID)
        let look = grade.lookID.flatMap { $0 == library.userID ? library : ResolvedLook.resolve(.user($0), library: lookLibrary) }
        let table = look?.userID == nil ? nil : look?.cubeURL().flatMap { try? LookTableCache.table(for: $0) }
        guard grade.lookID == nil || table != nil else {
            return say("Still not saved", ExportLookGone().localizedDescription, problem: true)
        }
        Self.log("still: \(clip.path) frame \(index)")
        Task { @MainActor in
            let saved = await Task.detached(priority: .userInitiated) {
                let input = clip.logProfile
                let colour = input == nil ? CameraColour.load(url: URL(fileURLWithPath: clip.path)) : nil
                let render = GradeRender.make(grade: grade, colour: colour, look: table, size: GradeCube.finalSize, input: input)
                let request = GradedExport.Request(
                    path: clip.path, width: clip.width, height: clip.height, fps: clip.fps ?? 24, frameCount: clip.numFrames,
                    rotation: catalog?.playbackRotation(for: clip) ?? 0, cube: render.cube, local: render.local, preset: .share,
                    output: URL(fileURLWithPath: "/dev/null"), input: input, film: GradeRender.film(grade: grade, colour: colour, input: input))
                return StillExport.save(clipID: clip.id, path: clip.path, index: index, grade: stored, request: request, choice: .stored(), catalog: catalog)
            }.value
            let kinds = saved.files.map { $0.pathExtension.uppercased() }.joined(separator: " and ")
            guard let first = saved.files.first else {
                return say("Still not saved", saved.problems.joined(separator: ". "), problem: true)
            }
            if !saved.problems.isEmpty {
                return say("Only the \(kinds) was saved", saved.problems.joined(separator: ". "), first, problem: true)
            }
            let back = ExportLocations.directory(for: .still, clipPath: clip.path).fellBack
            say("Still saved as \(kinds)", first.lastPathComponent
                + (saved.filmOnlyInPicture ? " · the film is in the \(saved.files[0].pathExtension.uppercased()) only" : "")
                + (back ? " · the folder for stills is not available, so it is in Stills beside the clip" : ""), first, problem: false)
        }
    }
}
