import Foundation
import MCRAWCore

/// Graded thumbnails (decision D1): a graded clip's poster (raw or DirectLog) rendered through its grade, kept in
/// `posters/graded/` beside the original, which is never touched. Every `Poster` view asks here first, so
/// the grid, the list, the calendar and the inspector all show the grade; View ▸ Show Grades in Thumbnails
/// turns it off. Renders run one at a time in the background: one decoder, never two.
@MainActor
enum GradedPosters {
    static let enabledKey = "gradedThumbnails"
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }
    /// Clip id → its graded poster, for clips whose grade has one on disk.
    private(set) static var ready: [Int64: URL] = [:]
    static var readyCount: Int { ready.count }

    static var directory: URL { VaultPaths.posters.appendingPathComponent("graded", isDirectory: true) }

    /// The poster a `Poster` view should load for `id`.
    static func url(for id: Int64) -> URL {
        if enabled, let u = ready[id] { return u }
        return VaultPaths.posterURL(id)
    }

    static func set(_ id: Int64, _ url: URL?) {
        if let url { ready[id] = url } else { ready[id] = nil }
    }

    /// The file a grade's poster lives in: the grade, look and rotation in its name, so a change is a new
    /// file and a stale one is never shown.
    static func file(for clip: Clip, grade: Grade, rotation: Int) -> URL {
        let grade = grade.active
        var key = ((try? grade.payload()) ?? "") + "|\(rotation)|v1"
        // A film is drawn by the plug-in, and a new version of that may draw it differently.
        if grade.film != nil { key += DevelopState.canDraw(FilmPlugin.status) ? "|film \(FilmPlugin.installedVersion ?? "")" : "|no film" }
        var h: UInt64 = 0xcbf29ce484222325
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return directory.appendingPathComponent("\(clip.id)-\(String(h, radix: 16)).jpg")
    }
}

extension LibraryModel {
    /// Bring the graded posters in line with the stored grades: point at the ones on disk, render the
    /// missing ones, drop the ones whose clip is no longer graded. `only` limits it to some recordings.
    func refreshGradedPosters(only fingerprints: Set<String>? = nil) {
        guard let catalog else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: GradedPosters.directory, withIntermediateDirectories: true)
        let clips = allClips.filter { $0.canDevelop && !$0.gradeKey.isEmpty
            && (fingerprints?.contains($0.gradeKey) ?? true) }
        let grades = (try? catalog.grades(fingerprints: clips.map(\.gradeKey))) ?? [:]
        var changed: [Int64] = []
        for clip in clips {
            guard let grade = grades[clip.gradeKey], !grade.isDefault else {
                if GradedPosters.ready[clip.id] != nil { GradedPosters.set(clip.id, nil); changed.append(clip.id) }
                removeGradedPosters(of: clip.id, keeping: nil)
                continue
            }
            let rotation = (try? catalog.appliedRotation(for: clip.id)) ?? 0
            let file = GradedPosters.file(for: clip, grade: grade, rotation: rotation)
            if fm.fileExists(atPath: file.path) {
                if GradedPosters.ready[clip.id] != file { GradedPosters.set(clip.id, file); changed.append(clip.id) }
            } else if fm.fileExists(atPath: clip.path), !gradedPosterQueue.contains(where: { $0.file == file }) {
                gradedPosterQueue.append(GradedPosterJob(clip: clip, grade: grade, rotation: rotation, file: file))
            }
        }
        for id in changed { NotificationCenter.default.post(name: .mcvaultPosterReady, object: id) }
        runGradedPosterQueue()
    }

    private func removeGradedPosters(of id: Int64, keeping: URL?) {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: GradedPosters.directory.path)) ?? []
        for name in names where name.hasPrefix("\(id)-") {
            let url = GradedPosters.directory.appendingPathComponent(name)
            if url != keeping { try? fm.removeItem(at: url) }
        }
    }

    private func runGradedPosterQueue() {
        guard !gradedPosterRunning, !gradedPosterQueue.isEmpty else { return }
        if AppSnapshot.active && !AppSnapshot.renderGradedPosters { return }
        // A graded export or Auto owns the decoder while it runs; posters wait for it.
        guard exportRun == nil, autoRun == nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.runGradedPosterQueue() }
            return
        }
        gradedPosterRunning = true
        let job = gradedPosterQueue.removeFirst()
        let lookCube = job.grade.active.lookID.flatMap { lookLibrary.look(id: $0) }
            .flatMap { ResolvedLook.resolve(.user($0.id), library: lookLibrary).cubeURL() }
            .flatMap { try? LookTableCache.table(for: $0) }
        let catalog = self.catalog, filmed = DevelopState.canDraw(FilmPlugin.status)
        Task { @MainActor in
            let ok = await Task.detached(priority: .utility) { () -> Bool in
                let colour = job.clip.kind == .mcraw ? CameraColour.load(url: URL(fileURLWithPath: job.clip.path)) : nil
                let (cube, local) = GradeRender.make(grade: job.grade, colour: colour, look: lookCube, size: GradeCube.draftSize,
                                                    input: job.clip.logProfile)
                let film = filmed ? GradeRender.film(grade: job.grade, colour: colour, size: GradeCube.draftSize, input: job.clip.logProfile) : nil
                let work = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mcvault-gradedposter-\(UUID().uuidString).cube")
                defer { try? FileManager.default.removeItem(at: work); LookTableCache.evict(work) }
                guard (try? cube.text().write(to: work, atomically: true, encoding: .utf8)) != nil else { return false }
                let c = job.clip
                let request = PosterGenerator.Request(clipId: c.id, path: c.path, width: c.width, height: c.height,
                                                      fps: c.fps ?? 24,
                                                      rotation: catalog?.playbackRotation(for: c) ?? job.rotation,
                                                      frameCount: c.numFrames, kind: c.kind, input: c.logProfile)
                let tmp = job.file.deletingLastPathComponent().appendingPathComponent(".\(job.file.lastPathComponent)")
                guard case .written = PosterGenerator.render(request, to: tmp,
                                                             look: ResolvedLook(source: .user(id: "graded-poster", cube: work),
                                                                                name: "Grade", local: local, film: film)) else { return false }
                try? FileManager.default.removeItem(at: job.file)
                return (try? FileManager.default.moveItem(at: tmp, to: job.file)) != nil
            }.value
            if ok {
                removeGradedPosters(of: job.clip.id, keeping: job.file)
                GradedPosters.set(job.clip.id, job.file)
                NotificationCenter.default.post(name: .mcvaultPosterReady, object: job.clip.id)
            }
            Self.log("graded poster \(job.clip.id): \(ok ? "written" : "failed")")
            gradedPosterRunning = false
            runGradedPosterQueue()
        }
    }
}

struct GradedPosterJob {
    let clip: Clip
    let grade: Grade
    let rotation: Int
    let file: URL
}
