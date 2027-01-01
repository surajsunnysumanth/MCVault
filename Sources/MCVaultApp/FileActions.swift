import AppKit
import MCRAWCore
import SwiftUI

/// Delete, restore, and rename: the file-level operations a library needs once the arranging is done.
///
/// Trash is the default. Permanent deletion is a separate, typed-confirmation action, limited to explicit
/// files (or the exact destinations of the last trashed batch), never the entire system Trash. Rename ensures
/// the catalogue's paths are rewritten in the same breath as the folder moves, so a renamed folder does not
/// leave rows pointing at nothing.

// MARK: - State

/// A delete the person has asked for and not confirmed.
struct PendingDelete: Identifiable {
    let id = UUID()
    let ids: [Int64]
    let names: [String]
    let bytes: Int64
    /// Where the batch was drawn from, in words: the view, and the filters in force. A culling delete under a
    /// filter is the one that most needs to say what it is *not* touching.
    var view: String?
    var filters: String?
    var mode: Mode = .trash
    var urls: [URL] = []
    var identities: [URL: FileOps.Identity] = [:]
    enum Mode { case trash, permanent, purge }
    var permanent: Bool { mode != .trash }
    func canConfirm(_ text: String) -> Bool { !permanent || text == "DELETE" }
}

/// A folder about to go to the Trash. It takes whatever is inside it, so the sheet says how much that is and
/// which clips will leave the library with it.
struct PendingFolderDelete: Identifiable {
    let id = UUID()
    let path: String
    let name: String
    let clips: Int
    let bytes: Int64
}

/// A drive about to be forgotten by the library: the footage was moved off it, or the disk is gone, and the
/// row in Locations should not outlive it.
struct PendingVolumeRemoval: Identifiable {
    let id = UUID()
    let name: String
    /// What the sidebar calls it, which may be a name the owner gave it.
    let display: String
    let clips: Int
    let bytes: Int64
    let mounted: Bool
}

/// A folder about to be renamed, and the name it has now.
struct RenameTarget: Identifiable {
    let id = UUID()
    let path: String
    var name: String
}

/// The last folder rename, so it can be undone.
struct RenameChange: Equatable {
    let from: String
    let to: String
}

// MARK: - Model

extension LibraryModel {

    // MARK: delete to the Trash

    func requestDelete(_ ids: [Int64], permanently: Bool = false) {
        // A stale selection from before a filter change must never expand this batch.
        let chosen = clips.filter { ids.contains($0.id) }
        guard !chosen.isEmpty, moveProgress == nil, !offloadRunning else { return }
        pendingDelete = PendingDelete(ids: chosen.map(\.id),
                                      names: chosen.map { ($0.path as NSString).lastPathComponent },
                                      bytes: chosen.reduce(0) { $0 + $1.fileSize },
                                      view: viewName,
                                      filters: filterSummary,
                                      mode: permanently ? .permanent : .trash,
                                      urls: chosen.map { URL(fileURLWithPath: $0.path) },
                                      identities: FileOps.identities(for: chosen.map { URL(fileURLWithPath: $0.path) }))
    }

    /// Only this session's last tracked batch; never enumerate or empty the system Trash.
    func requestPurgeLastDelete() {
        guard !lastDelete.isEmpty, moveProgress == nil, !offloadRunning else { return }
        let urls = lastDelete.compactMap(\.destination)
        guard !urls.isEmpty else { return }
        let size = urls.reduce(Int64(0)) { total, url in
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            return total + ((attrs?[.size] as? NSNumber)?.int64Value ?? 0)
        }
        pendingDelete = PendingDelete(ids: [], names: urls.map(\.lastPathComponent), bytes: size,
                                      view: "the last trashed batch (this session)", filters: nil,
                                      mode: .purge, urls: urls, identities: FileOps.identities(for: urls))
    }

    // MARK: remove a drive from the library

    /// A drive the library should forget. Unlike a folder delete this never touches the disk: the case that
    /// prompted it is a card whose footage was moved elsewhere, leaving a row in Locations for a disk that no
    /// longer holds anything.
    func requestRemoveVolume(_ name: String) {
        guard moveProgress == nil, !offloadRunning, !refreshing else { return }
        let inside = allClips.filter { $0.volume == name }
        pendingVolumeRemoval = PendingVolumeRemoval(name: name,
                                                    display: displayVolume(name),
                                                    clips: inside.count,
                                                    bytes: inside.reduce(0) { $0 + $1.fileSize },
                                                    mounted: !isOffline(name))
    }

    func confirmRemoveVolume() {
        guard let pending = pendingVolumeRemoval else { return }
        pendingVolumeRemoval = nil
        if let playing = previewClipId,
           allClips.first(where: { $0.id == playing })?.volume == pending.name {
            stopPreview()
        }
        do {
            let removed = try catalog?.forget(volume: pending.name) ?? 0
            if selectedVolume == pending.name {
                // The rows behind this drive are gone, so the tree, the selection and the cursor have to go
                // with them; `reload()` rebuilds the tree from what is left.
                selectedVolume = nil
                selectedFolder = nil
                expandedFolders = []
            }
            clearSelection()
            notice = "Removed \(pending.display) from the library — \(removed) clip\(removed == 1 ? "" : "s"), "
                + "\(bytes(pending.bytes)). Nothing on the disk was touched"
                + (pending.mounted ? "; it is still listed under Locations, ready to scan again." : ".")
            reload()
        } catch {
            problems.append("Could not remove \(pending.display) from the library: \(error)")
        }
    }

    // MARK: delete a folder

    /// A whole folder, from the sidebar or the File menu. A mounted volume's root is refused: it is not a folder
    /// the app owns, and moving a disk into the Trash is not a library operation.
    func requestDeleteFolder(_ path: String? = nil) {
        guard let folder = path ?? selectedFolder, moveProgress == nil, !offloadRunning else { return }
        guard !Self.isVolumeRoot(folder) else { return }
        let inside = allClips.filter { $0.path.hasPrefix(folder + "/") }
        pendingFolderDelete = PendingFolderDelete(path: folder,
                                                  name: (folder as NSString).lastPathComponent,
                                                  clips: inside.count,
                                                  bytes: inside.reduce(0) { $0 + $1.fileSize })
    }

    /// The filesystem step first, the catalogue second — a catalogue that lists clips inside a folder that is
    /// gone is worse than a folder briefly missing from the sidebar.
    func confirmDeleteFolder() {
        guard let pending = pendingFolderDelete, moveProgress == nil else { return }
        pendingFolderDelete = nil
        if let playing = previewClipId, allClips.contains(where: {
            $0.id == playing && $0.path.hasPrefix(pending.path + "/")
        }) { stopPreview() }
        let moved = FileOps.trash([URL(fileURLWithPath: pending.path)])
        lastFolderDelete = moved
        guard moved.allSatisfy(\.ok) else {
            for result in moved where !result.ok {
                problems.append("Could not move “\(pending.name)” to the Trash: "
                                + (result.error ?? "unknown error"))
            }
            notice = "“\(pending.name)” was not moved."
            return
        }
        let prefix = pending.path + "/"
        for clip in allClips where clip.path.hasPrefix(prefix) {
            try? catalog?.forget(clipId: clip.id)
        }
        if let chosen = selectedFolder, chosen == pending.path || chosen.hasPrefix(prefix) {
            selectedFolder = nil
        }
        clearSelection()
        notice = "Moved “\(pending.name)” to the Trash — \(pending.clips) clip\(pending.clips == 1 ? "" : "s"), "
            + "\(bytes(pending.bytes)). Put it back from the Trash, or with Put Back Last Folder."
        reload()
    }

    /// Bring the folder back and index what is inside it: the rows were forgotten, so they have to be read
    /// again rather than restored, and each arrives with a new id and a new poster.
    func restoreLastFolderDelete() {
        guard !lastFolderDelete.isEmpty else { return }
        let back = FileOps.restore(lastFolderDelete)
        lastFolderDelete = []
        guard let restored = back.first(where: \.ok)?.destination else {
            for result in back where !result.ok {
                problems.append("Could not put the folder back: \(result.error ?? "unknown error")")
            }
            notice = "The folder did not come back from the Trash."
            return
        }
        let url = VaultPaths.catalogue
        notice = "Put “\(restored.lastPathComponent)” back — indexing it…"
        Task.detached(priority: .utility) {
            guard let catalog = try? Catalog(url: url) else { return }
            let scan = Scanner.scan(roots: [restored], catalog: catalog)
            await MainActor.run {
                self.notice = "Put “\(restored.lastPathComponent)” back — \(scan.ok) clip(s) indexed."
                self.generateMissingPosters()
                self.reload()
            }
        }
    }

    /// Is this path a mount point (or `/`)? Compares file-system identity with the parent, which is what
    /// "a different disk starts here" actually means — a `/Volumes/…` name is only one of the ways to get one.
    static func isVolumeRoot(_ path: String) -> Bool {
        let folder = (path as NSString).standardizingPath
        guard folder != "/", !folder.isEmpty else { return true }
        let parent = (folder as NSString).deletingLastPathComponent
        guard let here = try? FileManager.default.attributesOfFileSystem(forPath: folder)[.systemNumber] as? NSNumber,
              let above = try? FileManager.default.attributesOfFileSystem(forPath: parent)[.systemNumber] as? NSNumber
        else { return false }
        return here != above
    }

    /// The rejects in the view on screen — what a culling pass ends on.
    var rejectedInView: [Clip] { clips.filter { $0.flag == -1 } }

    /// One step from the reject flag to the Trash: the filter says which clips, this says "those".
    func requestDeleteRejected() {
        requestDelete(rejectedInView.map(\.id))
    }

    /// The place the browser is showing, for a sentence about what a batch is drawn from.
    var viewName: String {
        if let folder = selectedFolder { return (folder as NSString).lastPathComponent }
        if let volume = selectedVolume { return displayVolume(volume) }
        if filterFlag == 1 { return "Picks" }
        return "the library"
    }

    /// The filters in force, in words. Nil when there are none, which is what lets a sheet say "everything in
    /// this view" honestly.
    var filterSummary: String? {
        var parts: [String] = []
        if !search.isEmpty { parts.append("“\(search)”") }
        if let flag = filterFlag { parts.append(flag == 1 ? "Picks" : "Rejects") }
        if filterMinRating > 0 { parts.append("\(filterMinRating)★ and up") }
        if let tag = filterTag { parts.append("#\(tag)") }
        if let device = filterDevice { parts.append(device) }
        if let lens = filterLens { parts.append("\(Int(lens.rounded())) mm") }
        if let fps = filterFPS { parts.append(String(format: "%.2f fps", fps)) }
        if let resolution = filterResolution { parts.append(resolution) }
        if let proxy = filterProxy { parts.append(proxy ? "with proxy" : "without proxy") }
        if let format = filterFormat { parts.append(ClipFormat.facet(format)) }
        if filterMountedOnly { parts.append("mounted") }
        if let day = filterDay {
            parts.append(Self.dayFmt.string(from: day))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    /// Execute the frozen batch: Trash by default, or irreversible removal after exact typed confirmation.
    func confirmDelete(confirmation: String = "") {
        guard let pending = pendingDelete, pending.canConfirm(confirmation),
              moveProgress == nil, !offloadRunning else { return }
        pendingDelete = nil
        if pending.permanent {
            permanentlyDelete(pending)
            return
        }
        let clips = allClips.filter { pending.ids.contains($0.id) }
        guard !clips.isEmpty else { return }
        if let playing = previewClipId, pending.ids.contains(playing) { stopPreview() }
        if let playing = movieClip?.id, pending.ids.contains(playing) { stopPreview() }

        let moved = FileOps.trash(clips.map { URL(fileURLWithPath: $0.path) })
        var trashed: [FileOps.Moved] = []
        for (index, result) in moved.enumerated() where index < clips.count {
            if result.ok {
                try? catalog?.forget(clipId: clips[index].id)
                trashed.append(result)
            } else {
                problems.append("Could not delete \(result.source.lastPathComponent): "
                                + (result.error ?? "unknown error"))
            }
        }
        lastDelete = trashed
        clearSelection()
        if trashed.isEmpty {
            notice = "Nothing was deleted."
        } else {
            notice = "Moved \(trashed.count) clip\(trashed.count == 1 ? "" : "s") to the Trash — "
                + "“Put Back Last Deletion” restores \(trashed.count == 1 ? "it" : "them")."
        }
        reload()
    }

    private func permanentlyDelete(_ pending: PendingDelete) {
        if let playing = previewClipId, pending.ids.contains(playing) { stopPreview() }
        if let playing = movieClip?.id, pending.ids.contains(playing) { stopPreview() }
        let results = FileOps.deletePermanently(pending.urls, expected: pending.identities)
        let removed = results.filter(\.ok)
        let removedPaths = Set(removed.map { $0.source.path })
        if pending.mode == .purge {
            lastDelete.removeAll { $0.destination.map { removedPaths.contains($0.path) } ?? false }
        } else {
            // Forget only rows whose exact confirmed path was successfully removed.
            for clip in allClips where pending.ids.contains(clip.id) && removedPaths.contains(clip.path) {
                do { try catalog?.forget(clipId: clip.id) }
                catch { problems.append("File deleted, but catalogue update failed: \(error)") }
            }
            clearSelection()
        }
        for result in results where !result.ok {
            problems.append("Could not permanently delete \(result.source.lastPathComponent): "
                            + (result.error ?? "unknown error"))
        }
        notice = "Permanently deleted \(removed.count) of \(results.count) files · "
            + "\(bytes(removed.reduce(0) { $0 + $1.bytes })) removed. This cannot be undone."
            + (removed.count < results.count ? " Some files could not be deleted; see Problems." : "")
        reload()
    }

    /// Put the last batch back and re-index it. The poster is regenerated: the row that owned it was removed
    /// with the clip, and a restored file gets a new id.
    func restoreLastDelete() {
        guard !lastDelete.isEmpty else { return }
        let back = FileOps.restore(lastDelete)
        var restored = 0
        for result in back where result.ok {
            guard let url = result.destination, let catalog else { continue }
            do { try catalog.takeBack(url); restored += 1 } catch {
                problems.append("\(url.lastPathComponent) is back, but could not be read into the library: \(error.localizedDescription)")
            }
        }
        let failed = back.filter { !$0.ok }
        for result in failed {
            problems.append("Could not restore \(result.source.lastPathComponent): "
                            + (result.error ?? "unknown error"))
        }
        lastDelete = []
        notice = restored == 0 ? "Nothing came back from the Trash."
                               : "Put \(restored) file\(restored == 1 ? "" : "s") back."
        if restored > 0 { generateMissingPosters() }
        reload()
    }

    /// Reveal whatever is selected, or a folder, in the Finder: the escape hatch for everything not here yet.
    func revealInFinder(_ paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    // MARK: rename a folder

    func requestRenameFolder(_ path: String? = nil) {
        guard let target = path ?? selectedFolder else { return }
        renameTarget = RenameTarget(path: target, name: (target as NSString).lastPathComponent)
    }

    /// Rename the folder on disk, then move every row under it. The order matters: the file system goes first,
    /// because a catalogue that lies about where a file is worse than a folder that briefly is not indexed.
    func renameFolder(_ path: String, to name: String) {
        renameTarget = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != (path as NSString).lastPathComponent else { return }
        let newURL: URL
        do {
            newURL = try FileOps.rename(URL(fileURLWithPath: path), to: trimmed)
        } catch {
            notice = "Could not rename “\((path as NSString).lastPathComponent)”: \(error)"
            return
        }
        let map = FileOps.rewrittenPaths(afterRenaming: path, to: newURL.path, among: allClips.map(\.path))
        for (old, new) in map {
            guard let clip = allClips.first(where: { $0.path == old }) else { continue }
            try? catalog?.relocate(clipId: clip.id, to: new, volume: clip.volume,
                                   fileSize: clip.fileSize, mtime: clip.mtime)
        }
        lastRename = RenameChange(from: path, to: newURL.path)
        if selectedFolder == path { selectedFolder = newURL.path }
        if expandedFolders.contains(path) {
            expandedFolders.remove(path)
            expandedFolders.insert(newURL.path)
        }
        notice = map.isEmpty ? "Renamed “\(newURL.lastPathComponent)”."
                             : "Renamed “\(newURL.lastPathComponent)” — \(map.count) clip\(map.count == 1 ? "" : "s") moved with it."
        reload()
    }

    func undoFolderRename() {
        guard let change = lastRename else { return }
        lastRename = nil
        renameFolder(change.to, to: (change.from as NSString).lastPathComponent)
    }
}

// MARK: - Sheets

/// The only door to deleting anything. Cancel is the default button, the destructive one says what it does and
/// where the files go, and the batch is spelled out: a count and a name, not "some clips".
struct DeleteConfirmSheet: View {
    let pending: PendingDelete
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation = ""

    var body: some View {
        let n = pending.names.count
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                SheetGlyph(symbol: "trash", badge: pending.permanent ? "exclamationmark.triangle.fill" : nil)
                VStack(alignment: .leading, spacing: 6) {
                    Text(pending.permanent ? "Permanently delete \(n) file\(n == 1 ? "" : "s")?"
                         : "Move \(n) clip\(n == 1 ? "" : "s") to the Trash?")
                        .font(Theme.Typography.display(15))
                    if let view = pending.view {
                        Text(("From \(view)" + (pending.filters.map { " — filtered to \($0)" } ?? "")
                             + (pending.mode == .purge ? "" : " · \(model.clips.count) in view")).uppercased())
                            .font(Theme.Typography.mono(10))
                            .tracking(Theme.Typography.tracking(0.06, size: 10))
                            .foregroundStyle(Theme.Text.primary)
                            .lineLimit(2)
                    }
                    Text("\(model.bytes(pending.bytes)) · \(pending.names.prefix(3).joined(separator: ", "))"
                         + (n > 3 ? ", and \(n - 3) more" : ""))
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.secondary)
                        .lineLimit(3)
                    if pending.filters != nil {
                        Text("Clips this filter hides are not touched.")
                            .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightMedium))
                            .foregroundStyle(Theme.Text.secondary)
                    }
                    if pending.mode != .purge, pending.ids.contains(where: { !model.places.copies($0).isEmpty }) {
                        Text("Copies on other drives are kept.")
                            .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightMedium))
                            .foregroundStyle(Theme.Text.secondary)
                    }
                    Text(pending.permanent
                         ? "These files will be removed from disk, not kept in the Trash. This cannot be undone."
                         : "The files go to the Trash. “Put Back Last Deletion” restores this batch during this session.")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if pending.permanent {
                Text(pending.mode == .purge
                     ? "Only this batch is deleted. Other items in the Mac’s Trash are untouched."
                     : "Only the listed original files are deleted; separate proxies and exports are untouched.")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("File size: \(model.bytes(pending.bytes)). Space recovered may be lower if snapshots or clones retain data.")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Type DELETE to confirm", text: $confirmation)
                    .textFieldStyle(.plain)
                .font(Theme.Typography.system(13))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .well()
            }
            HStack(spacing: 10) {
                Spacer()
                // Cancel stays the default: the safe answer is the one Return gives.
                Button("Cancel", role: .cancel) { model.pendingDelete = nil; dismiss() }
                    .buttonStyle(SheetButtonStyle(kind: .defaultWhite))
                    .keyboardShortcut(.defaultAction)
                Button(pending.permanent ? "Delete Permanently" : "Move to Trash", role: .destructive) {
                    model.confirmDelete(confirmation: confirmation)
                    dismiss()
                }
                .buttonStyle(SheetButtonStyle(kind: .destructive))
                .disabled(!pending.canConfirm(confirmation))
            }
        }
        .padding(22)
        .frame(width: 452)
    }
}

/// Deleting a folder is the one file operation that takes more than it names, so the sheet counts it out.
/// Shown before a drive leaves the library. It states the one thing that matters: the files stay, the rows go.
struct RemoveVolumeSheet: View {
    let pending: PendingVolumeRemoval
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "externaldrive.badge.minus")
                    .font(.system(size: 24)).foregroundStyle(Theme.Status.warning)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Remove “\(pending.display)” from the library?")
                        .font(.system(size: 13, weight: .semibold))
                    Text(pending.clips == 0
                         ? "It holds no clips in the library. Only the row in Locations goes."
                         : "\(pending.clips) clip\(pending.clips == 1 ? "" : "s") · \(model.bytes(pending.bytes)) "
                           + "leave the library, with their ratings, tags and notes.")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(pending.mounted
                         ? "Nothing on the drive is touched. It stays listed under Locations as a drive to "
                           + "scan, so bringing it back is one click."
                         : "The drive is not connected, so nothing on it can be touched from here. "
                           + "Connecting it again offers it under Locations, ready to scan.")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.pendingVolumeRemoval = nil; dismiss() }
                    .keyboardShortcut(.defaultAction)
                Button("Remove from Library", role: .destructive) {
                    model.confirmRemoveVolume()
                    dismiss()
                }
            }
        }
        .padding(20)
        .frame(width: 450)
    }
}

/// Removing the rows a drive no longer has files for.
struct MissingRemoval: Identifiable, Equatable {
    let id = UUID()
    /// The drive, or nil for every drive at once.
    let volume: String?
    let clips: Int
}

/// Shown before rows leave the library because their files are gone. The files are already gone; what
/// leaves is the record of them, with its ratings, tags and notes.
struct MissingRemovalSheet: View {
    let pending: MissingRemoval
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "questionmark.folder")
                    .font(.system(size: 24)).foregroundStyle(Theme.Status.warning)
                VStack(alignment: .leading, spacing: 6) {
                    Text(pending.clips == 1
                         ? "Remove 1 clip that is no longer on the disk?"
                         : "Remove \(pending.clips) clips that are no longer on the disk?")
                        .font(.system(size: 13, weight: .semibold))
                    Text(pending.volume.map { "\($0) does not have these files any more." }
                         ?? "Their files are not where the library expected them.")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Their ratings, tags and notes go with them. Nothing on the disk is touched — these "
                         + "rows can come back by scanning the drive again if the files do.")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.missingRemoval = nil; dismiss() }
                    .keyboardShortcut(.defaultAction)
                Button("Remove from Library", role: .destructive) {
                    model.removeMissing(volume: pending.volume)
                    model.missingRemoval = nil
                    dismiss()
                }
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

/// An unmount that macOS refused. It is a sheet rather than a status-line notice because the strip already
/// carries the "volumes not connected" warning, which would have hidden it — and because the fix is an action
/// the person has to take in another app.
struct UnmountProblem: Identifiable, Equatable {
    let id = UUID()
    let count: Int
    let holders: [String]
}

struct UnmountBlockedSheet: View {
    let problem: UnmountProblem
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    /// `06-mount`: Finder's "in use by …" alert, in Aperture. An app glyph with a lock badge, the same copy
    /// as before, a recessed row naming what is held and by whom, and one white default button — white,
    /// not orange, because it is not Send.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                SheetGlyph(symbol: "square.stack.3d.up", badge: "lock.fill")
                VStack(alignment: .leading, spacing: 5) {
                    Text(problem.count == 1
                         ? "That DNG sequence is still mounted"
                         : "\(problem.count) DNG sequences are still mounted")
                        .font(Theme.Typography.display(15))
                        .foregroundStyle(Theme.Text.primary)
                    Text(problem.holders.isEmpty
                         ? "macOS would not remove the disk."
                         : "\(problem.holders.joined(separator: ", ")) still has the frames open. "
                           + "macOS will not remove a disk another app is using.")
                        .font(Theme.Typography.system(12.5))
                        .lineSpacing(2)
                        .foregroundStyle(Theme.Text.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Remove those clips from its media pool, or quit it, then unmount again. "
                         + "The clips themselves are untouched.")
                        .font(Theme.Typography.system(12.5))
                        .lineSpacing(2)
                        .foregroundStyle(Theme.Text.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // `.held`: what stayed mounted, and who holds it.
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(problem.count == 1 ? "1 DNG SEQUENCE" : "\(problem.count) DNG SEQUENCES")
                        .font(Theme.Typography.mono(11.5))
                        .foregroundStyle(Theme.Text.primary)
                    MonoLabel(text: "Still mounted", size: 9.5, tracking: 0.08)
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    LED(state: .warn)
                    MonoLabel(text: problem.holders.isEmpty ? "Holder unknown" : problem.holders.joined(separator: ", "),
                              size: 9.5, tracking: 0.08, ink: Theme.Status.warning)
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: Theme.color("#141517"))))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
            .padding(.leading, 60)
            .padding(.top, 16)
            HStack {
                Spacer()
                Button("OK") { model.unmountProblem = nil; dismiss() }
                    .buttonStyle(SheetButtonStyle(kind: .defaultWhite))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 18)
        }
        .padding(.top, 22)
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .frame(width: 452)
    }
}

struct DeleteFolderSheet: View {
    let pending: PendingFolderDelete
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "folder.badge.minus")
                    .font(.system(size: 24)).foregroundStyle(Theme.Status.warning)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Move the folder “\(pending.name)” to the Trash?")
                        .font(.system(size: 13, weight: .semibold))
                    Text(pending.clips == 0
                         ? "\(model.bytes(pending.bytes)) of files the library does not index."
                         : "\(pending.clips) clip\(pending.clips == 1 ? "" : "s") inside it leave the library, "
                           + "\(model.bytes(pending.bytes)).")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("The folder and everything in it go to the Trash together. Put Back Last Folder moves "
                         + "the folder back and re-indexes it.")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.pendingFolderDelete = nil; dismiss() }
                    .keyboardShortcut(.defaultAction)
                Button("Move Folder to Trash", role: .destructive) {
                    model.confirmDeleteFolder()
                    dismiss()
                }
            }
        }
        .padding(20)
        .frame(width: 430)
    }
}

/// Rename a folder: one field, the old name in the message, and the catalogue's paths follow the file system.
struct RenameSheet: View {
    let target: RenameTarget
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(target: RenameTarget, model: LibraryModel) {
        self.target = target
        self.model = model
        _name = State(initialValue: target.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename folder")
                .font(.system(size: 13, weight: .semibold))
            Text((target.path as NSString).deletingLastPathComponent)
                .font(Theme.Typography.mono(Theme.Typography.micro))
                .foregroundStyle(Theme.Text.tertiary)
                .lineLimit(1).truncationMode(.middle)
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .font(Theme.Typography.system(13))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .well()
                .onSubmit { commit() }
            Text("Every clip inside moves with it, and the catalogue's paths are rewritten.")
                .font(Theme.Typography.system(Theme.Typography.caption))
                .foregroundStyle(Theme.Text.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Rename") { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!FileOps.isValidName(name) || name == target.name)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func commit() {
        guard FileOps.isValidName(name) else { return }
        dismiss()
        model.renameFolder(target.path, to: name)
    }
}
