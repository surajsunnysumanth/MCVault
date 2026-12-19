import AppKit
import SwiftUI

// MARK: - Menus
//
// What a key opens when it has several answers: a small raised panel with a screen in it, hung under the key.
// The choice in force is lit. It behaves as a system menu does: the arrows, Return, Escape and typing a first
// letter work, and a click anywhere else only puts it away. With VoiceOver on, the system's own menu is used.

struct PopupItem {
    enum Mark { case none, icon(HWIcon, Color), stars(Int), dots([Color]) }

    var label: String
    var count: Int?
    var mark = Mark.none
    /// Lit or not, for one of a set of choices; nil for something to do.
    var on: Bool?
    let pick: () -> Void

    init(_ label: String, count: Int? = nil, mark: Mark = .none, on: Bool? = nil, pick: @escaping () -> Void) {
        self.label = label; self.count = count; self.mark = mark; self.on = on; self.pick = pick
    }
}

private final class PopupState: ObservableObject {
    @Published var highlight: Int?
}

/// The panel's face. Rows keep one height, so the panel's size is known before it is drawn.
struct PopupFace: View {
    let title: String
    let groups: [[PopupItem]]
    @ObservedObject fileprivate var state: PopupState
    let maxHeight: CGFloat
    var pick: (Int) -> Void = { _ in }
    fileprivate static let row: CGFloat = 30

    init(title: String, groups: [[PopupItem]], highlight: Int? = nil, maxHeight: CGFloat = 420,
         pick: @escaping (Int) -> Void = { _ in }) {
        self.init(title: title, groups: groups, state: PopupState(), maxHeight: maxHeight, pick: pick)
        state.highlight = highlight
    }

    fileprivate init(title: String, groups: [[PopupItem]], state: PopupState, maxHeight: CGFloat, pick: @escaping (Int) -> Void = { _ in }) {
        self.title = title; self.groups = groups; self.state = state; self.maxHeight = maxHeight; self.pick = pick
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let tall = CGFloat(groups.reduce(0) { $0 + $1.count }) * Self.row + CGFloat(max(0, groups.count - 1)) * 5
        VStack(alignment: .leading, spacing: 0) {
            if !title.isEmpty {
                DotText(text: title, pitch: 1.7, colour: HW.lampDim, ghosts: false)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                ScreenRule(colour: HW.screenEdge)
            }
            if tall > maxHeight {
                ScrollViewReader { reader in
                    ScrollView(.vertical) { rows }
                        .frame(height: maxHeight)
                        .onChange(of: state.highlight) { _, new in if let new { reader.scrollTo(new) } }
                }
            } else {
                rows
            }
        }
        .frame(minWidth: 172)
        .fixedSize(horizontal: true, vertical: false)
        .screen()
        .padding(6)
        .background(shape.fill(LinearGradient(colors: [Color(nsColor: Theme.color("#2d2d2f")), Color(nsColor: Theme.color("#202022"))],
                                              startPoint: .top, endPoint: .bottom)))
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.32), .white.opacity(0.07)],
                                                   startPoint: .top, endPoint: .center), lineWidth: 1))
        .background(shape.fill(Color(nsColor: Theme.color("#080909"))).padding(-1.5))
        .padding(2)
        .environment(\.colorScheme, .dark)
    }

    private var rows: some View {
        var starts: [Int] = [], n = 0
        for group in groups { starts.append(n); n += group.count }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(groups.indices, id: \.self) { g in
                if g > 0 { ScreenRule(colour: HW.screenEdge).padding(.vertical, 2) }
                ForEach(groups[g].indices, id: \.self) { i in row(groups[g][i], starts[g] + i).id(starts[g] + i) }
            }
        }
    }

    private func row(_ item: PopupItem, _ index: Int) -> some View {
        let on = item.on == true, over = state.highlight == index
        return HStack(spacing: 9) {
            if let on = item.on { GraphiteRadio(on: on, size: 12) }
            switch item.mark {
            case .none: EmptyView()
            case let .icon(icon, colour):
                HWIconView(icon: icon, size: 14, plain: true).foregroundStyle(colour)
            case let .stars(n):
                HStack(spacing: 3) {
                    ForEach(0 ..< 5, id: \.self) { s in
                        Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(s < n ? HW.lamp : HW.lampTrack)
                    }
                }
            case let .dots(colours):
                HStack(spacing: 3) { ForEach(colours.indices, id: \.self) { LineDot(colour: colours[$0]) } }
            }
            Text(item.label)
                .font(Theme.Typography.system(13))
                .foregroundStyle(on || over ? HW.lamp : HW.ink)
                .lineLimit(1)
            Spacer(minLength: 14)
            if let count = item.count { DotText(text: "\(count)", pitch: 1.6, colour: on || over ? HW.lamp : HW.lampDim, ghosts: false) }
        }
        .padding(.horizontal, 12)
        .frame(height: Self.row)
        .background(over ? Color.white.opacity(0.11) : .clear)
        .litRow(on, HW.lamp)
        .overlay(RowSense(over: { state.highlight = $0 ? index : (state.highlight == index ? nil : state.highlight) }, press: { pick(index) }))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { pick(index) }
    }
}

/// Follows the pointer and the press over one row. SwiftUI's own hover and buttons wait for a key window, which the
/// menu never is: the window it belongs to stays in charge.
private struct RowSense: NSViewRepresentable {
    let over: (Bool) -> Void
    let press: () -> Void

    func makeNSView(context: Context) -> Sense { Sense() }
    func updateNSView(_ view: Sense, context: Context) { view.over = over; view.press = press }

    final class Sense: NSView {
        var over: (Bool) -> Void = { _ in }
        var press: () -> Void = {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { over(true) }
        override func mouseMoved(with event: NSEvent) { over(true) }
        override func mouseExited(with event: NSEvent) { over(false) }
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { press() } }
    }
}

@MainActor
enum PopupMenu {
    private static var panel: NSPanel?
    private static var monitor: Any?
    private static var observers: [NSObjectProtocol] = []
    private static var items: [PopupItem] = []
    private static var state = PopupState()
    private static var anchor: NSRect = .zero
    /// Set while a choice runs, so a menu it opens hangs from the same key.
    private static var following = false
    private static var hintsWereCovered = false

    static var isOpen: Bool { panel != nil }

    static func show(_ title: String = "", _ items: [PopupItem]) { show(title, groups: [items]) }

    /// `groups` are divided by a rule; empty ones are left out.
    static func show(_ title: String = "", groups all: [[PopupItem]]) {
        close()
        let groups = all.filter { !$0.isEmpty }
        guard !groups.isEmpty else { return }
        if NSWorkspace.shared.isVoiceOverEnabled { return showSystem(groups) }
        if !following {
            anchor = HintCenter.shared.under?.onScreen ?? NSRect(origin: NSEvent.mouseLocation, size: .zero).insetBy(dx: -1, dy: -1)
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? .main else { return }
        items = groups.flatMap { $0 }
        state = PopupState()
        let room = screen.visibleFrame.insetBy(dx: 6, dy: 6), gap: CGFloat = 9
        let below = anchor.minY - gap - room.minY, above = room.maxY - anchor.maxY - gap
        let host = PopupHost(rootView: PopupFace(title: title, groups: groups, state: state,
                                                 maxHeight: min(480, max(below, above) - 60), pick: { choose($0) }))
        let size = host.fittingSize
        let drop = below >= size.height || below >= above
        let p = NSPanel(contentRect: NSRect(x: min(max(anchor.minX - 12, room.minX), room.maxX - size.width),
                                            y: drop ? anchor.minY - gap - size.height : anchor.maxY + gap,
                                            width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.hidesOnDeactivate = true
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.acceptsMouseMovedEvents = true
        p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        p.contentView = host
        p.orderFront(nil)
        p.invalidateShadow()
        panel = p
        hintsWereCovered = HintCenter.shared.covered
        HintCenter.shared.covered = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { event in
            MainActor.assumeIsolated { handle(event) } ? nil : event
        }
        let centre = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
            observers.append(centre.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { if (note.object as? NSWindow) == nil || (note.object as? NSWindow) !== panel { close() } }
            })
        }
    }

    static func close() {
        guard let p = panel else { return }
        panel = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        items = []
        p.orderOut(nil)
        HintCenter.shared.covered = hintsWereCovered
    }

    private static func choose(_ index: Int) {
        guard items.indices.contains(index) else { return }
        let item = items[index]
        close()
        following = true
        item.pick()
        following = false
    }

    /// True when the menu used the event up.
    private static func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .scrollWheel:
            if event.window !== panel { close() }
            return false
        case .keyDown:
            if event.modifierFlags.contains(.command) { close(); return false }
            switch event.keyCode {
            case 53, 48: close()
            case 36, 76, 49: if let h = state.highlight { choose(h) }
            case 125: step(1)
            case 126: step(-1)
            default:
                if let letter = event.charactersIgnoringModifiers?.lowercased(), !letter.isEmpty {
                    let n = items.count, from = (state.highlight ?? -1) + 1
                    if let hit = (0 ..< n).map({ (from + $0) % n }).first(where: { items[$0].label.lowercased().hasPrefix(letter) }) { state.highlight = hit }
                }
            }
            return true
        default:
            if event.window === panel { return false }
            close()
            return true
        }
    }

    private static func step(_ by: Int) {
        let start = state.highlight ?? items.firstIndex { $0.on == true }.map { $0 - by } ?? (by > 0 ? -1 : items.count)
        state.highlight = min(items.count - 1, max(0, start + by))
    }

    private final class PopupHost: NSHostingView<PopupFace> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    // MARK: the system's

    private static func showSystem(_ groups: [[PopupItem]]) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (i, group) in groups.enumerated() {
            if i > 0 { menu.addItem(.separator()) }
            for entry in group {
                let item = ClosureMenuItem(entry.label + (entry.count.map { "  \($0)" } ?? ""), entry.pick)
                item.state = entry.on == true ? .on : .off
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private final class ClosureMenuItem: NSMenuItem {
        private let handler: () -> Void

        init(_ title: String, _ handler: @escaping () -> Void) {
            self.handler = handler
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError("not used") }

        @objc private func fire() { handler() }
    }
}
