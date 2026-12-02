import AppKit
import SwiftUI
import MCRAWCore

/// Bare-letter culling keys for the library: `X` reject, `P` pick, `U` clear — and `⇧X` as a second way to
/// pick, because that is the pair people's hands already know.
///
/// These are **not** menu key equivalents on purpose. An `NSMenu` item whose equivalent is a plain `x` is
/// matched before the field editor sees the keystroke, so it would fire while somebody types "x" into the
/// search box or a tag and silently reject the clip they were describing — the same reason the delete command
/// is ⌘⌫ rather than a bare ⌫. A local monitor can ask who the first responder is and bow out.
struct CullingKeyMonitor: ViewModifier {
    @ObservedObject var model: LibraryModel
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    handle(event) ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    /// True when the keystroke was consumed by the culling pass.
    private func handle(_ event: NSEvent) -> Bool {
        // A ⌘, ⌃ or ⌥ chord belongs to the menus, whatever letter it carries.
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        // Nothing may be up that expects its own keyboard: sheets, the phone page, a batch in flight.
        guard model.pendingDelete == nil, model.renameTarget == nil, model.moveSummary == nil,
              !model.showCache, !model.showProxy, model.selectedPhone == nil,
              // A drive page has no grid under it; X, P and U would flag clips the person cannot see.
              model.pendingDrive == nil,
              model.moveProgress == nil, !model.offloadRunning else { return false }
        // The field editor is an NSTextView: typing is typing.
        if let responder = NSApp.keyWindow?.firstResponder,
           responder is NSText || responder is NSTextView {
            return false
        }
        guard let characters = event.charactersIgnoringModifiers?.lowercased(),
              let action = Culling.action(for: characters) else { return false }
        // ⇧X is pick. Culling by hand alternates keep/drop, so both letters sit under different fingers.
        let resolved: Culling.Action = (action == .reject && event.modifierFlags.contains(.shift)) ? .pick : action
        model.flagAndAdvance(resolved)
        return true
    }
}

extension View {
    /// Installs the culling keys for as long as this view is on screen.
    func cullingKeys(for model: LibraryModel) -> some View {
        modifier(CullingKeyMonitor(model: model))
    }
}
