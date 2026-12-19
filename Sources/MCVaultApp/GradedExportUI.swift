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
    func exportGraded(_ ids: [Int64]) {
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
            exportQueue.append(QueuedExport(clip: clip, preset: preset, size: size, look: lookCube, lookID: look.userID))
        }
        let skipped = chosen.count - raw.count
        if skipped > 0 { notice = "\(skipped) clip\(skipped == 1 ? "" : "s") left out: offline, or not in a format that can be graded" }
        runExportQueue()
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
        exportRun = ExportRun(name: (clip.path as NSString).lastPathComponent, done: 0, total: clip.numFrames,
                              queued: exportQueue.count)
        var grade = ((try? catalog?.grade(fingerprint: clip.gradeKey)) ?? nil) ?? Grade()
        grade.lookID = job.lookID
        let catalog = self.catalog
        let stop = exportStop
        Self.log("export: \(clip.path) \(job.preset.rawValue) \(job.size.rawValue)")
        Task { @MainActor in
            let outcome: Result<GradedExport.Result, Error> = await Task.detached(priority: .userInitiated) {
                let input = clip.logProfile
                let colour = input == nil ? CameraColour.load(url: URL(fileURLWithPath: clip.path)) : nil
                let rotation = catalog?.playbackRotation(for: clip) ?? 0
                let render = GradeRender.make(grade: grade, colour: colour, look: job.look, size: GradeCube.finalSize,
                                               input: input)
                let request = GradedExport.Request(
                    path: clip.path, width: clip.width, height: clip.height, fps: clip.fps ?? 24,
                    frameCount: clip.numFrames, rotation: rotation, cube: render.cube, local: render.local,
                    preset: job.preset, size: job.size,
                    output: GradedExport.outputURL(forClip: clip.path), input: input)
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

struct QueuedExport {
    let clip: Clip
    let preset: GradedExport.Preset
    let size: GradedExport.Size
    let look: CubeFile?
    let lookID: String?
}

/// Preset and size, then Export. In a popover from the expanded player, in a sheet from the library.
struct ExportOptionsView: View {
    let count: Int
    let onExport: () -> Void
    let onCancel: () -> Void
    @AppStorage(LibraryModel.exportPresetKey) private var preset = GradedExport.Preset.share.rawValue
    @AppStorage(LibraryModel.exportSizeKey) private var size = GradedExport.Size.original.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MonoLabel(text: count > 1 ? "Export \(count) graded movies" : "Export graded movie",
                      size: 10, tracking: 0.12, ink: Theme.Text.secondary)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(GradedExport.Preset.allCases) { p in
                    Button { preset = p.rawValue } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: preset == p.rawValue ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(preset == p.rawValue ? Theme.Text.primary : Theme.Text.tertiary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.title).font(Theme.Typography.system(Theme.Typography.body, weight: Theme.Typography.weightSemibold))
                                    .foregroundStyle(Theme.Text.primary)
                                Text(p.detail).font(Theme.Typography.system(Theme.Typography.caption))
                                    .foregroundStyle(Theme.Text.tertiary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 6) {
                Text("Size").font(Theme.Typography.system(Theme.Typography.caption)).foregroundStyle(Theme.Text.secondary)
                Picker("", selection: $size) {
                    ForEach(GradedExport.Size.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }
            Text((ExportLocations.folder(for: .movie).map { "Saved to \($0.lastPathComponent)" } ?? "Saved beside each clip")
                 + " as <name>_graded.mov, Rec.709. An existing file is never replaced. Change where in Settings (⌘,).")
                .font(Theme.Typography.system(10.5)).foregroundStyle(Theme.Text.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).buttonStyle(SheetButtonStyle(kind: .plain)).keyboardShortcut(.cancelAction)
                Button("Export", action: onExport).buttonStyle(SheetButtonStyle(kind: .defaultWhite)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 340)
    }
}
