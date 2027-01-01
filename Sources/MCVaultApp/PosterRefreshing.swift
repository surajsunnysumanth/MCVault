import Foundation
import MCRAWCore

extension LibraryModel {
    /// Anything that reads footage or shows it: poster work waits for it.
    private var postersShouldWait: Bool {
        posterBackfillRunning || gradedPosterRunning || exportRun != nil || autoRun != nil || expandedPlayer != nil
            || livePreview?.isPlaying == true || mountingCount > 0 || unmountingCount > 0 || resolveSending
            || moveProgress != nil || offloadRunning || proxyBusy || rotatingCount > 0
    }

    /// Makes the posters from before 0.9.0 again in Rec.709, one at a time in the background. Each old poster stays
    /// until its new one is ready; clips on a drive that is away wait for it.
    func refreshOldPosters() {
        guard let catalog, !posterRefreshRunning, !allClips.isEmpty, !AppSnapshot.active || AppSnapshot.refreshesPosters else { return }
        var refresh = PosterRefresh(posters: VaultPaths.posters, candidates: allClips.filter(\.canDevelop).map(\.id))
        var left = Dictionary(allClips.filter { refresh.pending.contains($0.id) && $0.present && !isOffline($0) }.map { ($0.id, $0) },
                              uniquingKeysWith: { a, _ in a })
        guard !left.isEmpty else { return }
        let total = left.count
        posterRefreshRunning = true
        Self.log("poster refresh: \(total) to make again")
        Task { @MainActor in
            defer { posterRefreshRunning = false }
            var made = 0
            while !left.isEmpty {
                while postersShouldWait { try? await Task.sleep(for: .seconds(2)) }
                // What the browser lists comes first, then the newest.
                guard let clip = (clips.first { left[$0.id] != nil } ?? allClips.first { left[$0.id] != nil }) else { break }
                left[clip.id] = nil
                let rotation = catalog.playbackRotation(for: clip)
                let request = PosterGenerator.Request(clip: clip, rotation: rotation)
                let target = VaultPaths.posterURL(clip.id)
                let fresh = VaultPaths.posters.appendingPathComponent(".\(clip.id)-new.jpg")
                let outcome = await Task.detached(priority: .utility) { PosterGenerator.render(request, to: fresh) }.value
                defer { try? FileManager.default.removeItem(at: fresh) }
                // Turned by hand meanwhile, or gone: the next start makes it.
                guard case .written = outcome, catalog.playbackRotation(for: clip) == rotation,
                      FileManager.default.fileExists(atPath: target.path),
                      (try? FileManager.default.replaceItemAt(target, withItemAt: fresh)) != nil else { continue }
                refresh.done(clip.id)
                made += 1
                NotificationCenter.default.post(name: .mcvaultPosterReady, object: clip.id)
            }
            Self.log("poster refresh: \(made) of \(total) made")
        }
    }
}
