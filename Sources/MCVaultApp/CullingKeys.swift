import AppKit
import SwiftUI
import MCRAWCore

/// The keys for in and out points, as editors know them.
enum MarkKey {
    case markIn, markOut, goIn, goOut, clear

    /// `I` and `O` mark, with ⇧ they go there, and `⌥X` clears.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch (event.keyCode, flags) {
        case (7, .option): self = .clear
        case (_, []), (_, .shift):
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "i": self = flags.isEmpty ? .markIn : .goIn
            case "o": self = flags.isEmpty ? .markOut : .goOut
            default: return nil
            }
        default: return nil
        }
    }
}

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
        // A ⌘, ⌃ or ⌥ chord belongs to the menus, whatever letter it carries; ⌥X is the one that does not.
        let markKey = MarkKey(event)
        guard !PopupMenu.isOpen, markKey == .clear || event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if model.selectedPhone != nil { return handlePhone(event) }
        // Nothing may be up that expects its own keyboard: sheets, a batch in flight.
        guard model.pendingDelete == nil, model.renameTarget == nil, model.moveSummary == nil,
              !model.showSettings, !model.showSetup, !model.showProxy, !model.showLookLibrary, !model.showLookPicker,
              // A drive page has no grid under it; X, P and U would flag clips the person cannot see.
              model.pendingDrive == nil,
              model.moveProgress == nil, !model.offloadRunning else { return false }
        // A sheet (Send to Resolve, an alert) owns the keyboard while it is up.
        if let window = NSApp.keyWindow, window.sheetParent != nil || window.attachedSheet != nil {
            return false
        }
        // The field editor is an NSTextView: typing is typing.
        if let responder = NSApp.keyWindow?.firstResponder,
           responder is NSText || responder is NSTextView {
            return false
        }
        if let markKey { return model.markKey(markKey) }
        // The arrows move the cursor: through the contact sheet's justified rows (up and down land on the
        // nearest centre in the next row), or a row at a time in the list. ⇧ extends the selection.
        if let direction = Self.direction(event.keyCode) {
            // Only from the main window: a popover (the colour panel) keeps its own arrows.
            guard let key = NSApp.keyWindow, key === NSApp.mainWindow else { return false }
            return moveCursor(direction, extend: event.modifierFlags.contains(.shift))
        }
        guard let characters = event.charactersIgnoringModifiers?.lowercased(),
              let action = Culling.action(for: characters) else { return false }
        // ⇧X is pick. Culling by hand alternates keep/drop, so both letters sit under different fingers.
        let resolved: Culling.Action = (action == .reject && event.modifierFlags.contains(.shift)) ? .pick : action
        model.flagAndAdvance(resolved)
        return true
    }

    /// On the phone page the arrows and the culling letters work as they do in the library.
    private func handlePhone(_ event: NSEvent) -> Bool {
        guard model.pendingDelete == nil, model.renameTarget == nil, model.moveSummary == nil,
              !model.showSettings, !model.showSetup, !model.showProxy, !model.showLookLibrary, !model.showLookPicker,
              let key = NSApp.keyWindow, key === NSApp.mainWindow, key.sheetParent == nil, key.attachedSheet == nil,
              !(key.firstResponder is NSText) else { return false }
        let shift = event.modifierFlags.contains(.shift)
        if let direction = Self.direction(event.keyCode) { return model.movePhoneCursor(direction, extend: shift) }
        guard let letter = event.charactersIgnoringModifiers?.lowercased(), let action = Culling.action(for: letter) else { return false }
        model.flagPhoneAndAdvance(action == .reject && shift ? .pick : action)
        return true
    }

    /// ← → ↓ ↑ by key code, so a keyboard layout cannot remap them.
    private static func direction(_ keyCode: UInt16) -> JustifiedRows.Direction? {
        switch keyCode {
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        default: nil
        }
    }

    /// One arrow keystroke. The grid steps through the rows it last drew (`GridGeometry`), so the cursor
    /// goes where the eye expects in a sheet with no fixed column; the list moves a row up or down and
    /// leaves ← → to the sideways scroller. True when the keystroke was used.
    private func moveCursor(_ direction: JustifiedRows.Direction, extend: Bool) -> Bool {
        let clips = model.clips
        guard !clips.isEmpty, model.mode != .calendar else { return false }
        if model.mode == .list, direction == .left || direction == .right { return false }
        let current = model.selection.flatMap { id in clips.firstIndex { $0.id == id } }
        let next: Int
        if let current {
            switch model.mode {
            case .grid:
                let g = GridGeometry.shared
                // The sheet redraws whenever the clips change; a mismatch means it has not yet.
                guard g.ids.count == clips.count else { return false }
                next = JustifiedRows.step(from: current, direction, rows: g.rows, aspects: g.aspects, gap: g.gap)
            default:
                next = max(0, min(clips.count - 1, current + (direction == .down ? 1 : -1)))
            }
        } else {
            next = 0
        }
        model.click(clips[next], shift: extend)
        model.scrollRequest = clips[next].id
        return true
    }
}

extension View {
    /// Installs the culling keys for as long as this view is on screen.
    func cullingKeys(for model: LibraryModel) -> some View {
        modifier(CullingKeyMonitor(model: model))
    }
}

/// The keys inside the expanded viewer, a sheet, where the library's monitor stands aside: the culling letters
/// (`P`, `X`, `⇧X`, `U`), ← → to step, and `Z` to zoom.
///
/// Not key equivalents on purpose, for the reason the library's are not: an equivalent fires before the field
/// editor sees the keystroke, so a `z` or an arrow typed into the note would zoom or step instead. Typing in a
/// field (a note, a new tag) is typing.
struct ViewerKeys: ViewModifier {
    enum Key { case cull(Culling.Action), previous, next, zoom, mark(MarkKey) }
    let onKey: (Key) -> Void
    @State private var monitors: [Any] = []
    @State private var window: NSWindow?
    /// Set by the first click or key in the sheet: from then on, focus is the person's to place.
    @State private var touched = false

    func body(content: Content) -> some View {
        content
            .background(WindowProbe { found in
                guard window !== found else { return }
                window = found
                releaseInitialFocus()
            })
            .onAppear {
                guard monitors.isEmpty else { return }
                if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
                    handle(event) ? nil : event
                }) { monitors.append(m) }
                if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { event in
                    if event.window === window { touched = true }
                    return event
                }) { monitors.append(m) }
            }
            .onDisappear {
                monitors.forEach(NSEvent.removeMonitor)
                monitors = []
            }
    }

    /// A sheet hands the keyboard to its first text field, the note, as it opens, and the arrows and P / X
    /// would then type into it. The viewer opens with nothing focused instead. AppKit and SwiftUI both place
    /// that focus a beat after the window appears, so it is released again shortly after, unless the person
    /// has clicked or typed by then.
    private func releaseInitialFocus() {
        for delay in [0.0, 0.15, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard !touched, let window, Self.isTyping(in: window) else { return }
                window.makeFirstResponder(nil)
            }
        }
    }

    private static func isTyping(in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return false }
        return responder is NSText || responder is NSTextView
    }

    private func handle(_ event: NSEvent) -> Bool {
        let markKey = MarkKey(event)
        guard !PopupMenu.isOpen, markKey == .clear || event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        // Only the viewer's own sheet, and only while nothing is attached to it (an alert, the New tag prompt).
        guard let key = NSApp.keyWindow, key === window, key.attachedSheet == nil else { return false }
        touched = true
        if Self.isTyping(in: key) {
            // Return or Esc in the note ends the typing and gives the keys back (Esc does not close the sheet).
            if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 53 {
                key.makeFirstResponder(nil)
                return true
            }
            return false
        }
        if let markKey { onKey(.mark(markKey)); return true }
        switch event.keyCode {
        case 123: onKey(.previous); return true
        case 124: onKey(.next); return true
        default: break
        }
        guard let characters = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if characters == "z", !event.modifierFlags.contains(.shift) { onKey(.zoom); return true }
        guard let action = Culling.action(for: characters) else { return false }
        onKey(.cull((action == .reject && event.modifierFlags.contains(.shift)) ? .pick : action))
        return true
    }
}

/// Reports the window a SwiftUI view ends up in.
private struct WindowProbe: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { Probe(found: found) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        let found: (NSWindow) -> Void
        init(found: @escaping (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { DispatchQueue.main.async { self.found(window) } }
        }
    }
}
