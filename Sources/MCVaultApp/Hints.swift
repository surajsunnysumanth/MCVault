import AppKit
import SwiftUI

// MARK: - Hover labels
//
// The app's own tooltips: what a key is called, its shortcut, and what it does or why it cannot. They come
// sooner than the system's, and once one is up the next key answers at once, so a row of icons can be read by
// moving along it. The label is a small window of its own that takes no clicks and no focus, so nothing
// clips it: not a scrolling column, a sheet or the window's edge.

struct Hint: Equatable {
    var title: String?
    var keys: String?
    var detail: String?

    init(title: String, keys: String? = nil, detail: String? = nil) {
        self.title = title
        self.keys = keys
        // "Pick: keep this clip" under the title "Pick" says it twice.
        var rest = detail ?? ""
        for lead in [title + ": ", title + " — "] where rest.hasPrefix(lead) { rest.removeFirst(lead.count) }
        self.detail = rest.isEmpty || rest == title ? nil : rest.prefix(1).uppercased() + rest.dropFirst()
    }

    /// A plain tip, with the shortcut it ends in, if it has one, drawn as keys.
    init(_ text: String) {
        var text = text
        if let r = text.range(of: #" \((?:[⌃⌥⇧⌘]+.{1,3}|[A-Z0-9]|Esc)\)$"#, options: .regularExpression) {
            keys = String(text[r].dropFirst(2).dropLast())
            text.removeSubrange(r)
        }
        if text.count <= 42 { title = text.isEmpty ? nil : text } else { detail = text }
    }

    var isEmpty: Bool { title == nil && detail == nil }

    /// "⇧⌘M" is three keys.
    var caps: [String] {
        guard let keys else { return [] }
        return keys.contains(where: "⌃⌥⇧⌘".contains) ? keys.map(String.init) : [keys]
    }
}

struct HintBubble: View {
    let hint: Hint

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        VStack(alignment: .leading, spacing: 4) {
            if hint.title != nil || !hint.caps.isEmpty {
                HStack(spacing: 10) {
                    if let title = hint.title {
                        Text(title).font(Theme.Typography.system(12.5, weight: Theme.Typography.weightMedium)).foregroundStyle(HW.lamp)
                    }
                    HStack(spacing: 3) {
                        ForEach(Array(hint.caps.enumerated()), id: \.offset) { _, cap in
                            Text(cap)
                                .font(Theme.Typography.system(11))
                                .foregroundStyle(HW.ink)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 17, minHeight: 17)
                                .background(KeyFace(radius: 4).padding(1))
                        }
                    }
                }
                .lineLimit(1)
            }
            if let detail = hint.detail {
                Text(detail)
                    .font(Theme.Typography.system(11.5))
                    .foregroundStyle(HW.ink2)
                    .frame(maxWidth: 240, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(shape.fill(HW.screen))
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.1)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .overlay(shape.stroke(.black, lineWidth: 1).padding(-0.5))
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}

/// Shows one label at a time.
@MainActor
final class HintCenter {
    static let shared = HintCenter()
    private static let delay = 0.45, warm = 0.8, gap: CGFloat = 5

    /// Something lies over the window: only its own keys answer.
    var covered = false { didSet { hide() } }
    /// The key the pointer is on, label or no label: what a menu hangs from.
    private(set) weak var under: HintAnchorView?
    private weak var over: HintAnchorView?
    private var pending: DispatchWorkItem?
    private var lastSeen = Date.distantPast
    private var monitor: Any?

    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = .popUpMenu
        p.hidesOnDeactivate = true
        p.animationBehavior = .none
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        p.setAccessibilityElement(false)
        return p
    }()

    func entered(_ view: HintAnchorView) {
        under = view
        hide()
        over = view
        let wait = Date().timeIntervalSince(lastSeen) < Self.warm ? 0.05 : Self.delay
        let work = DispatchWorkItem { [weak self, weak view] in
            MainActor.assumeIsolated { if let self, let view, self.over === view { self.show(view) } }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    func left(_ view: HintAnchorView) {
        if under === view { under = nil }
        if over === view { hide() }
    }

    func changed(_ view: HintAnchorView) {
        if over === view, panel.isVisible { show(view) }
    }

    func hide() {
        pending?.cancel()
        pending = nil
        over = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard panel.isVisible else { return }
        lastSeen = Date()
        panel.orderOut(nil)
    }

    private func show(_ view: HintAnchorView) {
        // Not while something else covers the key, or a button is down on it.
        guard !covered || view.inFront, NSApp.isActive, NSEvent.pressedMouseButtons == 0, !view.hint.isEmpty,
              let window = view.window, window.attachedSheet == nil,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber,
              let screen = window.screen else { return }
        let key = window.convertToScreen(view.convert(view.bounds, to: nil))
        let host = NSHostingView(rootView: HintBubble(hint: view.hint).fixedSize().padding(1))
        let size = host.fittingSize
        let room = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        var at = NSPoint(x: key.midX - size.width / 2, y: key.minY - Self.gap - size.height)
        // Under the key; over it where the window or the screen ends first.
        if at.y < max(room.minY, window.frame.minY) { at.y = key.maxY + Self.gap }
        at.x = min(max(at.x, room.minX), room.maxX - size.width)
        panel.contentView = host
        panel.setFrame(NSRect(origin: at, size: size), display: true)
        panel.alphaValue = 1
        panel.orderFront(nil)
        panel.invalidateShadow()
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { event in
                MainActor.assumeIsolated { HintCenter.shared.hide() }
                return event
            }
        }
    }
}

/// Lies under a key and only watches the pointer. It works for a key that is switched off, which is when a
/// reason is wanted most.
final class HintAnchorView: NSView {
    var hint = Hint("") { didSet { if hint != oldValue { HintCenter.shared.changed(self) } } }

    var inFront = false
    var onScreen: NSRect? { window.map { $0.convertToScreen(convert(bounds, to: nil)) } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { HintCenter.shared.entered(self) }
    override func mouseExited(with event: NSEvent) { HintCenter.shared.left(self) }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { HintCenter.shared.left(self) }
    }
}

private struct HintAnchor: NSViewRepresentable {
    let hint: Hint
    @Environment(\.hintsInFront) private var inFront
    func makeNSView(context: Context) -> HintAnchorView { HintAnchorView() }
    func updateNSView(_ view: HintAnchorView, context: Context) {
        view.inFront = inFront
        view.hint = hint
    }
}

private struct HintsInFrontKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var hintsInFront: Bool {
        get { self[HintsInFrontKey.self] }
        set { self[HintsInFrontKey.self] = newValue }
    }
}

extension View {
    func hint(_ hint: Hint) -> some View {
        background(HintAnchor(hint: hint).accessibilityHidden(true))
            .accessibilityHint(hint.detail ?? hint.title ?? "")
    }
    func hint(_ text: String) -> some View { hint(Hint(text)) }
}
