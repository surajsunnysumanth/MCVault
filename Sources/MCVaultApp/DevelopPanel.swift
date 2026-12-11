import AppKit
import MCRAWCore
import SwiftUI

/// Develop, test build: the selected clip's grade, edited in the inspector and played live.
///
/// The grade compiles to one cube (`GradeCube`) that the preview plays as its look, so what the sliders show
/// is what an export will render. A playing Metal preview swaps the table on the next frame; a paused one
/// re-renders the frame on screen, so changes are applied at most every `pausedInterval` while dragging.
@MainActor
final class DevelopState: ObservableObject {
    @Published private(set) var clipId: Int64?
    @Published private(set) var grade = Grade()
    @Published private(set) var colour: CameraColour?
    /// Holding Before shows the clip without its grade.
    @Published var showBefore = false {
        didSet { if showBefore != oldValue { push() } }
    }

    private var fingerprint = ""
    private weak var model: LibraryModel?
    private var cubeURL: URL?
    private var counter = 0
    private var saveWork: DispatchWorkItem?
    private var pushWork: DispatchWorkItem?
    private var lastPush = Date.distantPast
    static let pausedInterval = 0.25

    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-develop", isDirectory: true)

    func attach(_ model: LibraryModel) { self.model = model }

    /// Loads the clip's stored grade and camera profile. Cheap: one catalogue row and the container header.
    func load(_ clip: Clip) {
        guard clip.id != clipId else { return }
        flushSave()
        clipId = clip.id
        fingerprint = clip.fingerprint
        showBefore = false
        grade = ((try? model?.catalog?.grade(fingerprint: clip.fingerprint)) ?? nil) ?? Grade()
        colour = clip.kind == .mcraw ? CameraColour.load(url: URL(fileURLWithPath: clip.path)) : nil
    }

    /// The look a preview of `clip` should start with: its grade when it has one, else the app's look.
    func look(for clip: Clip, fallback: ResolvedLook) -> ResolvedLook {
        guard clip.kind == .mcraw else { return fallback }
        if clip.id != clipId { load(clip) }
        guard !grade.isDefault, !showBefore else { return fallback }
        return makeLook(fallback: fallback) ?? fallback
    }

    func update(_ change: (inout Grade) -> Void) {
        var g = grade
        change(&g)
        g = g.clamped()
        guard g != grade else { return }
        grade = g
        scheduleSave()
        pushThrottled()
    }

    func reset() {
        update { $0 = Grade() }
    }

    /// The look changed in the Look Library: rebuild with the new one.
    func lookChanged() { push() }

    // MARK: applying

    private func pushThrottled() {
        let playing = model?.livePreview?.isPlaying ?? false
        if playing { push(); return }
        pushWork?.cancel()
        let wait = max(0, Self.pausedInterval - Date().timeIntervalSince(lastPush))
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.push() } }
        pushWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func push() {
        guard let model, let id = clipId, model.previewClipId == id, let live = model.livePreview else { return }
        lastPush = Date()
        let fallback = model.activeLook
        live.look = (grade.isDefault || showBefore) ? fallback : (makeLook(fallback: fallback) ?? fallback)
    }

    /// Builds the 33³ table and writes it under a fresh name: the renderers cache tables by path.
    private func makeLook(fallback: ResolvedLook) -> ResolvedLook? {
        var lookCube: CubeFile?
        var g = grade
        if fallback.userID != nil, let url = fallback.cubeURL() {
            lookCube = try? LookTableCache.table(for: url)
            g.lookID = fallback.userID
        } else {
            g.lookID = nil
        }
        let cube = GradeCube.build(grade: g, colour: colour, look: lookCube, size: GradeCube.draftSize)
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        counter += 1
        let url = Self.directory.appendingPathComponent("grade-\(ProcessInfo.processInfo.processIdentifier)-\(counter).cube")
        guard (try? cube.text().write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        if let old = cubeURL {
            // Kept one step behind: a paused preview may still be reading the previous file.
            let stale = old
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                LookTableCache.evict(stale)
                try? fm.removeItem(at: stale)
            }
        }
        cubeURL = url
        return ResolvedLook(source: .user(id: "grade-\(counter)", cube: url), name: "Grade")
    }

    // MARK: storing

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.flushSave() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func flushSave() {
        saveWork?.cancel()
        saveWork = nil
        guard !fingerprint.isEmpty, let catalog = model?.catalog else { return }
        try? catalog.setGrade(grade, fingerprint: fingerprint)
    }
}

// MARK: - The panel

struct DevelopBlock: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    @ObservedObject var develop: DevelopState

    var body: some View {
        let g = develop.grade
        let asShotK = develop.colour?.asShot.temperature ?? 6500
        let asShotTint = develop.colour?.asShot.tint ?? 0
        let playing = model.previewClipId == clip.id
        VStack(alignment: .leading, spacing: 0) {
            BlockHead(title: "Develop · test", note: g.isDefault ? "As shot" : "Edited",
                      noteTone: g.isDefault ? Theme.Text.tertiary : Theme.Text.primary)

            group("White balance")
            row("Temp", value: g.temperature ?? asShotK, range: 2500 ... 10000, step: 50,
                text: { String(format: "%.0f K", $0) }, isDefault: g.temperature == nil,
                reset: { develop.update { $0.temperature = nil } }) { v in develop.update { $0.temperature = v } }
            row("Tint", value: g.tint ?? asShotTint, range: -100 ... 100, step: 1,
                text: { String(format: "%+.0f", $0) }, isDefault: g.tint == nil,
                reset: { develop.update { $0.tint = nil } }) { v in develop.update { $0.tint = v } }
            if develop.colour != nil {
                Text(String(format: "As shot %.0f K, tint %+.0f", asShotK, asShotTint))
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
                    .padding(.bottom, 6)
            }

            group("Tone")
            row("Exposure", value: g.exposure, range: Grade.exposureRange, step: 0.05,
                text: { String(format: "%+.2f EV", $0) }, isDefault: g.exposure == 0,
                reset: { develop.update { $0.exposure = 0 } }) { v in develop.update { $0.exposure = v } }
            row("Contrast", value: g.contrast, range: Grade.toneRange, step: 1,
                text: { String(format: "%+.0f", $0) }, isDefault: g.contrast == 0,
                reset: { develop.update { $0.contrast = 0 } }) { v in develop.update { $0.contrast = v } }
            row("Highlights", value: g.highlights, range: Grade.toneRange, step: 1,
                text: { String(format: "%+.0f", $0) }, isDefault: g.highlights == 0,
                reset: { develop.update { $0.highlights = 0 } }) { v in develop.update { $0.highlights = v } }
            row("Shadows", value: g.shadows, range: Grade.toneRange, step: 1,
                text: { String(format: "%+.0f", $0) }, isDefault: g.shadows == 0,
                reset: { develop.update { $0.shadows = 0 } }) { v in develop.update { $0.shadows = v } }

            Toggle(isOn: Binding(get: { g.neutraliseClipped > 0 },
                                 set: { on in develop.update { $0.neutraliseClipped = on ? 1 : 0 } })) {
                Text("Neutralise clipped highlights")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(develop.colour == nil ? Theme.Text.tertiary : Theme.Text.secondary)
            }
            .toggleStyle(.checkbox)
            .disabled(develop.colour == nil)
            .help("Takes the purple cast out of clipped skies and lamps while Exposure or Highlights pull them down")
            .padding(.top, 4)

            if let name = model.activeLook.userID.flatMap({ model.lookLibrary.look(id: $0)?.shortName }) {
                group("Look · \(name)")
                row("Strength", value: g.lookStrength * 100, range: 0 ... 100, step: 1,
                    text: { String(format: "%.0f%%", $0) }, isDefault: g.lookStrength == 1,
                    reset: { develop.update { $0.lookStrength = 1 } }) { v in develop.update { $0.lookStrength = v / 100 } }
            }

            HStack(spacing: InspectorMetrics.rowGap) {
                ApertureButton(title: "Before", glyph: develop.showBefore ? "eye.slash" : "eye",
                               on: develop.showBefore, dim: g.isDefault,
                               help: "Show the clip without its grade (click again to return)") {
                    develop.showBefore.toggle()
                }
                ApertureButton(title: "Reset", glyph: "arrow.counterclockwise", dim: g.isDefault,
                               help: "Back to as shot") { develop.reset() }
            }
            .padding(.top, 12)

            if !playing {
                Text("Press Play (or ⌘Y) to see the grade on the picture.")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
                    .padding(.top, 8)
            }
        }
        .onAppear { develop.load(clip) }
        .onChange(of: clip.id) { _ in develop.load(clip) }
    }

    private func group(_ title: String) -> some View {
        MonoLabel(text: title, size: 9, tracking: 0.12, ink: Theme.Text.tertiary)
            .padding(.top, 8)
            .padding(.bottom, 4)
    }

    private func row(_ label: String, value: Double, range: ClosedRange<Double>, step: Double,
                     text: @escaping (Double) -> String, isDefault: Bool, reset: @escaping () -> Void,
                     set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label)
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.secondary)
                Spacer()
                Text(text(value))
                    .font(Theme.Typography.mono(11))
                    .foregroundStyle(isDefault ? Theme.Text.tertiary : Theme.Text.primary)
                    .onTapGesture(count: 2, perform: reset)
                    .help("Double-click to reset")
            }
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) },
                                  set: { set(($0 / step).rounded() * step) }),
                   in: range)
                .controlSize(.small)
        }
        .padding(.vertical, 2)
    }
}

