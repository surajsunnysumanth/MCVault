import MCRAWCore
import SwiftUI

/// Delete from Phone: drop footage while reviewing it on the phone page, without copying it first.

/// Files the person asked to delete and has not confirmed. Frozen when asked: nothing selected later joins it.
struct PendingPhoneDelete: Identifiable {
    let id = UUID()
    let serial: String
    let phone: String
    let entries: [AndroidOffload.RemoteEntry]
    /// How many of them the library already holds, by name and size.
    let inLibrary: Int
    var bytes: Int64 { entries.reduce(0) { $0 + $1.size } }
}

extension LibraryModel {
    var canDeleteFromPhone: Bool {
        !phoneSelectedEntries.isEmpty && !offloadRunning && !phoneDeleting && pendingPhoneDelete == nil
    }

    func requestPhoneDelete(_ entries: [AndroidOffload.RemoteEntry]) {
        let files = entries.filter { !$0.isDirectory }
        guard let serial = selectedPhone, !files.isEmpty, !offloadRunning, !phoneDeleting else { return }
        let device = offloadDevices.first { $0.serial == serial }
        pendingPhoneDelete = PendingPhoneDelete(serial: serial, phone: device.map(Self.phoneName) ?? "the phone",
                                                entries: files, inLibrary: files.filter { localClipId(for: $0) != nil }.count)
    }

    func confirmPhoneDelete(_ pending: PendingPhoneDelete) {
        pendingPhoneDelete = nil
        guard !offloadRunning, !phoneDeleting else { return }
        let paths = Set(pending.entries.map(\.path))
        // Reviewing carries on at the clip after the ones that go.
        let order = phoneVisibleClips
        let last = order.lastIndex { paths.contains($0.path) } ?? 0
        let next = order.dropFirst(last).first { !paths.contains($0.path) } ?? order.last { !paths.contains($0.path) }
        if let showing = phonePreviewPending?.path ?? phonePreviewRemote, paths.contains(showing) { closePhonePreview() }
        phoneDeleting = true
        Task { @MainActor in
            let files = pending.entries.map(\.remoteFile)
            let answers = await Task.detached(priority: .userInitiated) {
                AndroidOffload.deleteFromPhone(files, serial: pending.serial)
            }.value
            phoneDeleting = false
            let done = zip(pending.entries, answers).filter { $0.1.isOff }.map(\.0)
            let gone = Set(done.map(\.path))
            for e in done { phoneMarks.set(0, e.path, size: e.size, serial: pending.serial) }
            if !done.isEmpty { savePhoneMarks() }
            phoneClipFiles[pending.serial]?.removeAll { gone.contains($0.path) }
            phoneStockItems[pending.serial]?.removeAll { gone.contains($0.remotePath) }
            if selectedPhone == pending.serial, !gone.isEmpty {
                phoneEntries.removeAll { gone.contains($0.path) }
                if let next, gone == paths, phoneVisibleClips.contains(where: { $0.path == next.path }) {
                    phoneClick(next)
                    scrollRequest = phoneId(next.path)
                } else {
                    if let phoneFocus, gone.contains(phoneFocus) { self.phoneFocus = nil }
                    phoneSelection.reconcile(with: phoneVisibleClips.map { phoneId($0.path) }, autoSelectFirst: false)
                }
            }
            for (entry, answer) in zip(pending.entries, answers) {
                if case .kept(let why) = answer { problems.append("Could not delete \(entry.name) from the phone: \(why)") }
            }
            let kept = pending.entries.count - done.count
            notice = done.isEmpty ? "Nothing was deleted from \(pending.phone)."
                : "Deleted \(done.count) file\(done.count == 1 ? "" : "s") from \(pending.phone) · "
                    + bytes(done.reduce(0) { $0 + $1.size }) + (kept > 0 ? " · \(kept) could not be deleted" : "")
            discoverPhones(force: true)             // the free space, and the counts
        }
    }
}

/// Beside the batch's own button, in words: an icon alone would not say that it skips the copy.
struct PhoneDeleteButton: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let on = model.canDeleteFromPhone
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button { model.requestPhoneDelete(model.phoneSelectedEntries) } label: {
            HStack(spacing: InspectorMetrics.fillGap) {
                if model.phoneDeleting { Spinner(size: 10, line: 1.4) } else {
                    Image(systemName: "trash").font(.system(size: 12, weight: .medium))
                }
                Text(model.phoneDeleting ? "Deleting…" : "Delete…").lineLimit(1).fixedSize()
            }
            .font(Theme.Typography.system(12.5, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(on ? Theme.Status.error : Theme.Text.tertiary)
            .padding(.horizontal, 12)
            .frame(height: InspectorMetrics.fillHeight)
            .background(shape.fill(Theme.Surface.field))
            .overlay(shape.strokeBorder(on ? Theme.Status.error.opacity(0.5) : Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .hint("Delete the selected files from the phone without copying them (asks first) · ⌘⌫")
    }
}

struct PhoneDeleteSheet: View {
    let pending: PendingPhoneDelete
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let n = pending.entries.count, missing = n - pending.inLibrary
        let stock = pending.entries.contains(where: \.isStock)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                SheetGlyph(symbol: "trash", badge: "exclamationmark.triangle.fill")
                VStack(alignment: .leading, spacing: 6) {
                    Text("Delete \(n) file\(n == 1 ? "" : "s") from \(pending.phone)?")
                        .font(Theme.Typography.display(15))
                    line("\(model.bytes(pending.bytes)) · \(pending.entries.prefix(3).map(\.name).joined(separator: ", "))"
                         + (n > 3 ? ", and \(n - 3) more" : ""), Theme.Text.secondary)
                    if missing > 0 {
                        line(n == 1 ? "This file is not in your library, so the phone may hold the only copy."
                             : missing == n ? "None of these are in your library, so the phone may hold the only copies."
                             : "\(missing) of these \(missing == 1 ? "is" : "are") not in your library, so the phone may hold the only cop\(missing == 1 ? "y" : "ies").",
                             Theme.Status.warning)
                    } else {
                        line(n == 1 ? "Your library has a file with the same name and size."
                                    : "Your library has files with the same names and sizes.", Theme.Text.secondary)
                    }
                    line("This cannot be undone. Nothing is copied first, and the files do not go to any Trash."
                         + (stock ? " A phone gallery that syncs to the cloud may remove them there too." : "")
                         + (stock && IPhone.isIPhone(pending.serial) ? " Deleting a Live Photo also deletes its motion part." : ""), Theme.Text.tertiary)
                }
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(SheetButtonStyle(kind: .defaultWhite))
                    .keyboardShortcut(.defaultAction)
                Button("Delete from Phone", role: .destructive) {
                    let p = pending
                    dismiss()
                    model.confirmPhoneDelete(p)
                }
                .buttonStyle(SheetButtonStyle(kind: .destructive))
            }
        }
        .padding(22)
        .frame(width: 452)
        .onExitCommand { dismiss() }
    }

    private func line(_ text: String, _ ink: Color) -> some View {
        Text(text).font(Theme.Typography.system(Theme.Typography.caption)).foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}
