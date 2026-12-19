import MCRAWCore
import SwiftUI

/// Picks and rejects on the phone page. A file the library already holds shows and takes the library's own flag;
/// any other waits in `PhoneMarks` and passes its mark on when it is copied.
extension LibraryModel {
    /// Flagged entries only, by phone path.
    func phoneFlags(_ entries: [AndroidOffload.RemoteEntry]) -> [String: Int] {
        guard let serial = selectedPhone else { return [:] }
        var out: [String: Int] = [:], local: [Int64: [String]] = [:]
        for e in entries where e.isClip {
            if let id = localClipId(for: e) { local[id, default: []].append(e.path) }
            else if case let flag = phoneMarks.flag(e.path, size: e.size, serial: serial), flag != 0 { out[e.path] = flag }
        }
        if !local.isEmpty {
            for clip in allClips where clip.flag != 0 { for path in local[clip.id] ?? [] { out[path] = clip.flag } }
        }
        return out
    }

    func setPhoneFlag(_ flag: Int, on entries: [AndroidOffload.RemoteEntry]) {
        guard let serial = selectedPhone else { return }
        var inLibrary: [Int64] = []
        for e in entries where e.isClip {
            if let id = localClipId(for: e) { inLibrary.append(id) }
            else { phoneMarks.set(flag, e.path, size: e.size, serial: serial) }
        }
        if !inLibrary.isEmpty { setFlag(flag, on: inLibrary) }
        savePhoneMarks()
        if phoneFlagFilter != nil { phoneFiltersChanged() }
    }

    func savePhoneMarks() {
        do { try phoneMarks.save() } catch { problems.append("Could not save the marks on phone files: \(error)") }
    }

    /// The library just re-read its catalogue: clips copied from a phone take the marks they had there. One the
    /// library has flagged itself keeps its own.
    func handOverPhoneMarks() {
        guard !phoneMarks.isEmpty else { return }
        let carried = phoneMarks.handOver { localByNameSize[$0] }
        guard !carried.isEmpty else { return }
        let unflagged = Set(allClips.filter { $0.flag == 0 }.map(\.id))
        for flag in [1, -1] {
            let ids = carried.filter { $0.flag == flag && unflagged.contains($0.id) }.map(\.id)
            if !ids.isEmpty { setFlag(flag, on: ids) }
        }
        savePhoneMarks()
    }

    /// One keystroke of a culling pass, as `flagAndAdvance` does it in the library. A preview that was open moves on
    /// to the next clip.
    func flagPhoneAndAdvance(_ action: Culling.Action) {
        let chosen = phoneSelectedEntries, before = phoneVisibleClips
        guard !offloadRunning, !phoneDeleting, !chosen.isEmpty,
              let index = before.firstIndex(where: { $0.path == phoneFocus }) ?? before.firstIndex(where: { $0.path == chosen[0].path })
        else { return }
        let watching = (phonePreviewPending?.path ?? phonePreviewRemote) != nil
        let here = before[index].path
        setPhoneFlag(action.flag, on: chosen)
        guard action.advances else { return }
        let clips = phoneVisibleClips
        guard let next = Culling.nextIndex(after: index, count: clips.count, stayed: clips.contains { $0.path == here }) else {
            clearSelection()
            return
        }
        guard clips[next].path != here else { return }
        phoneClick(clips[next])
        scrollRequest = phoneId(clips[next].path)
        if watching, (phonePreviewPending?.path ?? phonePreviewRemote) != clips[next].path { previewPhone(clips[next]) }
    }

    func setPhoneFlagFilter(_ flag: Int?) {
        phoneFlagFilter = flag
        phoneFiltersChanged()
    }

    /// Select every pick, or every reject, that the page's other filters list: ready to copy, or to delete.
    func selectPhoneFlagged(_ flag: Int) {
        if phoneFlagFilter != nil, phoneFlagFilter != flag { setPhoneFlagFilter(nil) }
        let clips = phoneVisibleClips, flags = phoneFlags(clips)
        phoneSelection.selectAll(clips.filter { flags[$0.path] == flag }.map { phoneId($0.path) })
    }

    /// Picks and rejects the page would list with the Flag filter off.
    var phoneFlagTally: (picks: Int, rejects: Int) {
        let flags = phoneFlags(phoneRows(media: phoneMedia, flag: nil)).values
        return (flags.filter { $0 == 1 }.count, flags.filter { $0 == -1 }.count)
    }
}

/// Above the batch's button once anything is marked: the two things marks are for, one click each.
struct PhoneMarksRow: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let tally = model.phoneFlagTally
        if tally.picks + tally.rejects > 0 {
            HStack(spacing: PhoneMetrics.modeGap) {
                if tally.picks > 0 {
                    GhostButton(title: "Select \(tally.picks) pick\(tally.picks == 1 ? "" : "s")", glyph: "flag",
                                help: "Select every pick listed, ready to copy") { model.selectPhoneFlagged(1) }
                }
                if tally.rejects > 0 {
                    GhostButton(title: "Select \(tally.rejects) reject\(tally.rejects == 1 ? "" : "s")", glyph: "xmark",
                                help: "Select every reject listed, ready to delete") { model.selectPhoneFlagged(-1) }
                }
                Spacer(minLength: 0)
            }
            .disabled(model.offloadRunning || model.phoneDeleting)
            .padding(.top, InspectorMetrics.rowTop)
        }
    }
}
