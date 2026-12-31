import MCRAWCore
import SwiftUI

/// Graded movie export: a queue run one clip at a time (one decoder, never two), shown in the activity dock
/// with Stop. Each clip exports with its own stored grade and the look chosen when it was queued.
struct ExportRun: Equatable {
    var name: String
    var done: Int
    var total: Int
    var queued: Int
    var stopping = false
}

struct ExportRequest: Identifiable {
    let id = UUID()
    let ids: [Int64]
}

/// Set from the main actor, read by the export thread between frames.
final class ExportStop: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var requested: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func set(_ v: Bool) { lock.lock(); flag = v; lock.unlock() }
}

extension LibraryModel {
    static let exportPresetKey = "gradedExportPreset"
    static let exportSizeKey = "gradedExportSize"

    /// Queues graded movies of `ids` (MotionCam raw and DirectLog clips) with the remembered preset and size.
    /// `markedOnly`: a clip with in and out points exports just that part.
    func exportGraded(_ ids: [Int64], markedOnly: Bool = true) {
        let defaults = UserDefaults.standard
        let preset = GradedExport.Preset(rawValue: defaults.string(forKey: Self.exportPresetKey) ?? "") ?? .share
        let size = GradedExport.Size(rawValue: defaults.string(forKey: Self.exportSizeKey) ?? "") ?? .original
        develop.flushSave()
        let byId = Dictionary(allClips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let chosen = ids.compactMap { byId[$0] }
        let raw = chosen.filter { $0.canDevelop && !isOffline($0) }
        guard !raw.isEmpty else {
            notice = "Graded export makes movies of online MotionCam raw clips, and of DirectLog and Blackmagic Camera clips in a log it knows"
            noticeIsProblem = true
            return
        }
        // One decoder at a time: a playing inline preview pauses (the expanded player pauses its own).
        if livePreview?.isPlaying == true { livePreview?.pause() }
        // The look is resolved now: changing it while a long queue runs does not change what was asked for.
        let look = activeLook
        let lookCube = look.userID != nil ? look.cubeURL().flatMap { try? LookTableCache.table(for: $0) } : nil
        for clip in raw {
            exportQueue.append(QueuedExport(clip: clip, preset: preset, size: size, look: lookCube, lookID: look.userID,
                                            range: markedOnly ? part(of: clip) : nil))
        }
        let skipped = chosen.count - raw.count
        if skipped > 0 { notice = "\(skipped) clip\(skipped == 1 ? "" : "s") left out: offline, or not in a format that can be graded" }
        runExportQueue()
    }

    /// The export window's line for the marked clips in `ids`; nil when none is.
    func markedSummary(_ ids: [Int64]) -> String? {
        let clips = allClips.filter { ids.contains($0.id) && part(of: $0) != nil }
        guard let clip = clips.first else { return nil }
        if ids.count > 1 { return "\(clips.count) of \(ids.count) clips \(clips.count == 1 ? "has" : "have") in and out points" }
        return String(format: "%.1f s of %.1f s, between the in and out points", usedSeconds(clip) ?? 0, clip.durationS ?? 0)
    }

    func stopExports() {
        exportStop.set(true)
        exportQueue.removeAll()
        exportRun?.stopping = true
    }

    private func runExportQueue() {
        guard exportRun == nil, !exportQueue.isEmpty else { return }
        // Auto has the decoder: the queue starts when it is done.
        guard autoRun == nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.runExportQueue() }
            return
        }
        let job = exportQueue.removeFirst()
        let clip = job.clip
        exportStop.set(false)
        exportRun = ExportRun(name: (clip.path as NSString).lastPathComponent, done: 0, total: job.range?.count ?? clip.numFrames,
                              queued: exportQueue.count)
        var grade = ((try? catalog?.grade(fingerprint: clip.gradeKey)) ?? nil) ?? Grade()
        // The clip's own look, or the one the library had when the export was asked for.
        grade = grade.resolved(library: job.lookID)
        let ownLook = grade.lookID.flatMap { $0 == job.lookID ? nil : $0 }
        let own = ownLook.map { ResolvedLook.resolve(.user($0), library: lookLibrary) }
        let lookCube = ownLook == nil ? (grade.lookID == nil ? nil : job.look)
            : own?.userID == nil ? nil : own?.cubeURL().flatMap { try? LookTableCache.table(for: $0) }
        let lookGone = ownLook != nil && lookCube == nil
        let catalog = self.catalog
        let stop = exportStop
        Self.log("export: \(clip.path) \(job.preset.rawValue) \(job.size.rawValue)")
        Task { @MainActor in
            let outcome: Result<GradedExport.Result, Error> = await Task.detached(priority: .userInitiated) {
                if lookGone { return .failure(ExportLookGone()) }
                let input = clip.logProfile
                let colour = input == nil ? CameraColour.load(url: URL(fileURLWithPath: clip.path)) : nil
                let rotation = catalog?.playbackRotation(for: clip) ?? 0
                let render = GradeRender.make(grade: grade, colour: colour, look: lookCube, size: GradeCube.finalSize,
                                               input: input)
                let request = GradedExport.Request(
                    path: clip.path, width: clip.width, height: clip.height, fps: clip.fps ?? 24,
                    frameCount: clip.numFrames, rotation: rotation, cube: render.cube, local: render.local,
                    preset: job.preset, size: job.size,
                    output: GradedExport.outputURL(forClip: clip.path), input: input,
                    film: GradeRender.film(grade: grade, colour: colour, input: input), range: job.range)
                var last = Date.distantPast
                do {
                    return .success(try GradedExport.run(request, progress: { n in
                        guard Date().timeIntervalSince(last) > 0.25 else { return }
                        last = Date()
                        Task { @MainActor [weak self] in self?.exportRun?.done = n }
                    }, isCancelled: { stop.requested }))
                } catch { return .failure(error) }
            }.value
            exportRun = nil
            switch outcome {
            case .success(let r):
                notice = "Exported \(r.url.lastPathComponent) · \(job.preset.title), \(r.width)×\(r.height)"
                    + (job.range == nil ? "" : " · marked part only")
                    + (r.hasAudio ? "" : " · no sound in the clip")
                    + (ExportLocations.directory(for: .movie, clipPath: clip.path).fellBack
                       ? " · export folder not available, saved next to the clip" : "")
                noticeIsProblem = false
                Self.log("export done: \(r.url.path) \(r.frames) frames in \(String(format: "%.1f", r.seconds)) s")
            case .failure(let e):
                let stopped = (e as? GradedExport.Failure).map { if case .cancelled = $0 { return true } else { return false } } ?? false
                notice = stopped ? "Export stopped; nothing was left behind"
                                 : "Export of \((clip.path as NSString).lastPathComponent) failed: \(e.localizedDescription)"
                noticeIsProblem = !stopped
                Self.log("export failed: \(e)")
            }
            runExportQueue()
        }
    }
}

/// An export never leaves a clip's look out without saying so.
struct ExportLookGone: LocalizedError {
    var errorDescription: String? { "its LUT is no longer in the library. Add it again, or choose another in Develop" }
}

struct QueuedExport {
    let clip: Clip
    let preset: GradedExport.Preset
    let size: GradedExport.Size
    let look: CubeFile?
    let lookID: String?
    var range: ClosedRange<Int>?
}

/// Preset and size, then Export. In a popover from the expanded player, in a sheet from the library.
struct ExportOptionsView: View {
    let count: Int
    /// What the marked part comes to, when a clip going has in and out points.
    var marked: String?
    /// Whether only the marked part goes.
    let onExport: (Bool) -> Void
    @State private var markedOnly = true
    let onCancel: () -> Void
    @AppStorage(LibraryModel.exportPresetKey) private var preset = GradedExport.Preset.share.rawValue
    @AppStorage(LibraryModel.exportSizeKey) private var size = GradedExport.Size.original.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTitle(icon: .film, title: "Export", note: count > 1 ? "\(count) graded movies" : "Graded movie")
            VStack(spacing: 0) {
                ForEach(GradedExport.Preset.allCases) { p in
                    BoardChoice(title: p.title, detail: p.detail, on: preset == p.rawValue,
                                first: p == GradedExport.Preset.allCases.first) { preset = p.rawValue }
                }
            }
            .screen()
            ApertureSegmented(options: GradedExport.Size.allCases.map { ($0.rawValue, $0.title) }, selection: $size,
                              height: 28, segmentWidth: (348 - 4 - 2 * CGFloat(GradedExport.Size.allCases.count - 1)) / CGFloat(GradedExport.Size.allCases.count))
            if let marked {
                Toggle(isOn: $markedOnly) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Marked part only").font(Theme.Typography.system(13))
                        Text(markedOnly ? marked : "The whole clip goes").font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                    }
                }
                .toggleStyle(HWSwitchStyle())
            }
            Text((ExportLocations.folder(for: .movie).map { "Saved to \($0.lastPathComponent)" } ?? "Saved beside each clip")
                 + " as <name>_graded.mov, Rec.709. An existing file is never replaced. Change where in Settings (⌘,).")
                .font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).buttonStyle(SheetButtonStyle(kind: .plain)).keyboardShortcut(.cancelAction)
                Button("Export") { onExport(markedOnly) }.buttonStyle(SheetButtonStyle(kind: .defaultWhite)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 380)
        .hwPopover()
    }
}
