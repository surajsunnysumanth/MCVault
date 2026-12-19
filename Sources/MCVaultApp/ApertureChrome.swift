import AppKit
import MCRAWCore
import SwiftUI

// MARK: - Aperture's shared instruments
//
// The pieces every Aperture screen is drawn with (`design/overhaul/aperture/aperture.css`): crop marks, the
// Smoke material, the OSD's mono buttons, the recessed readout well, the data list, the inspector's buttons
// and the orange Send, the mode dial, and the sheet buttons. Kept in one file so the screens read as one app.

// MARK: Crop marks

/// `.marks`: eight hairlines, one L in each corner. Selection draws them inside the orange frame; the
/// viewfinder carries the same brackets. You *frame* a clip; you don't highlight it.
struct CropMarks: Shape {
    var length: CGFloat = 16
    var weight: CGFloat = 1.5

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let l = min(length, rect.width / 2, rect.height / 2), w = weight
        for (x, y, dx, dy) in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1.0, 1.0),
                               (rect.minX, rect.maxY, 1.0, -1.0), (rect.maxX, rect.maxY, -1.0, -1.0)] {
            // horizontal arm
            p.addRect(CGRect(x: dx > 0 ? x : x - l, y: dy > 0 ? y : y - w, width: l, height: w))
            // vertical arm
            p.addRect(CGRect(x: dx > 0 ? x : x - w, y: dy > 0 ? y : y - l, width: w, height: l))
        }
        return p
    }
}

// MARK: Smoke

/// `.smoke`: the one material in the app, only where chrome floats over pictures. `solid` is its twin with
/// the same shape and place but no blur, for when nothing scrolls beneath (`.smoke.solid`).
struct Smoke: ViewModifier {
    var solid = false
    var radius: CGFloat = Theme.Radius.card

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if solid {
                    shape.fill(Theme.Glass.solidFill)
                } else {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(Theme.Glass.glassFill)
                    }
                    .environment(\.colorScheme, .dark)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
                }
            }
            .overlay(shape.strokeBorder(solid ? Theme.Surface.hairline : Theme.Glass.glassLine,
                                        lineWidth: Theme.Layout.stroke))
            .overlay(alignment: .top) {
                if !solid {
                    Rectangle().fill(Theme.Glass.glassHighlight)
                        .frame(height: Theme.Layout.stroke)
                        .padding(.horizontal, radius)
                        .padding(.top, Theme.Layout.stroke)
                }
            }
            .environment(\.colorScheme, .dark)
    }
}

extension View {
    func smoke(solid: Bool = false, radius: CGFloat = Theme.Radius.card) -> some View {
        modifier(Smoke(solid: solid, radius: radius))
    }
}

// MARK: Type helpers

/// `.sec h6`, `.blk h6`, `.readouts span`: a mono eyebrow, uppercase and tracked.
struct MonoLabel: View {
    let text: String
    var size: CGFloat = 9.5
    var tracking: CGFloat = 0.1
    var ink: Color = Theme.Text.tertiary
    var weight: CGFloat = Theme.Typography.weightMedium

    var body: some View {
        Text(text.uppercased())
            .font(Theme.Typography.mono(size, weight: weight))
            .tracking(Theme.Typography.tracking(tracking, size: size))
            .foregroundStyle(ink)
            .lineLimit(1)
    }
}

/// `.led`: a 6 pt square status light. Green = live, amber = not connected, grey = idle.
struct LED: View {
    enum State { case ok, warn, idle }
    let state: State
    var size: CGFloat = 6

    var body: some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(state == .ok ? Theme.Status.ok : state == .warn ? Theme.Status.warning : Theme.Control.ledIdle)
            .frame(width: size, height: size)
    }
}

/// `.btn kbd`: a shortcut on a recessed key.
struct Kbd: View {
    let keys: String

    var body: some View {
        Text(keys)
            .font(Theme.Typography.mono(10))
            .foregroundStyle(Theme.Text.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: 18, minHeight: 18)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.Surface.page))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
    }
}

// MARK: OSD

/// `.osd button`: a mono filter or setting, `KEY value`. An active filter reads white on a faint white
/// well with a clear ×, never orange.
struct OSDButton: View {
    let key: String
    var value: String? = nil
    var active = false
    var help: String = ""
    let action: () -> Void
    var clear: (() -> Void)? = nil
    @State private var hover = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 6) {
                    Text(key.uppercased())
                        .foregroundStyle(active ? Theme.Text.secondary : (hover ? Theme.Text.secondary : Theme.Text.tertiary))
                    if let value {
                        Text(value.uppercased())
                            .fontWeight(.medium)
                            .foregroundStyle(active ? Color.white : Theme.Text.primary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help)
            if active, let clear {
                Button(action: clear) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.Text.tertiary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 5)
                .padding(.trailing, -3)
                .help("Clear the \(key.lowercased()) filter")
            }
        }
        .font(Theme.Typography.mono(10.5))
        .tracking(Theme.Typography.tracking(Theme.Typography.osdTracking, size: 10.5))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(active ? Color.white.opacity(0.11) : (hover ? Color.white.opacity(0.07) : .clear)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(active ? Color.white.opacity(0.10) : .clear, lineWidth: Theme.Layout.stroke))
        .onHover { hover = $0 }
    }
}

/// A tick box in the strip: one of the phone's cameras, listed or not. The box is the state, so it never reads
/// as a tab. ⌥-click or the right-click menu shows that one alone.
struct OSDCheck: View {
    let name: String
    let on: Bool
    var count: Int?
    var loading = false
    var failed = false
    var help = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 11.5))
                    .foregroundStyle(on ? Theme.Text.primary : Theme.Text.tertiary)
                Text(name.uppercased())
                    .foregroundStyle(on ? Theme.Text.primary : Theme.Text.tertiary)
                if loading {
                    Spinner(size: 8, line: 1.2)
                } else if failed {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.Status.warning)
                } else if let count {
                    Text(count.formatted()).foregroundStyle(Theme.Text.tertiary)
                }
            }
            .font(Theme.Typography.mono(10.5))
            .tracking(Theme.Typography.tracking(Theme.Typography.osdTracking, size: 10.5))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hover ? Color.white.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel("Show \(name)")
        .accessibilityValue(on ? "on" : "off")
    }
}

/// `.osd .div`, `.status .div`
struct OSDDivider: View {
    var height: CGFloat = 16
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.12)).frame(width: Theme.Layout.stroke, height: height)
    }
}

// MARK: Inspector instruments

/// `.readouts`: four (or three) recessed mono figures with their labels.
struct Readouts: View {
    struct Item: Hashable {
        let value: String
        let label: String
        var tone: Tone = .normal
        enum Tone: Hashable { case normal, warn, mute }
    }
    let items: [Item]
    var valueSize: CGFloat = 19

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.value)
                        .font(Theme.Typography.mono(valueSize, weight: Theme.Typography.weightMedium))
                        .tracking(Theme.Typography.tracking(-0.02, size: valueSize))
                        .foregroundStyle(item.tone == .warn ? Theme.Status.warning
                                         : item.tone == .mute ? Theme.Text.tertiary : Theme.Text.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    MonoLabel(text: item.label, size: 9, tracking: 0.12)
                }
                .padding(.leading, 12)
                .padding(.top, 10)
                .padding(.bottom, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    if i > 0 { Rectangle().fill(Theme.Surface.hairline).frame(width: Theme.Layout.stroke) }
                }
            }
        }
        .background(shape.fill(Theme.Surface.page))
        .overlay(shape.strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
        .clipShape(shape)
    }
}

/// `.data div`: a mono key column and its value.
struct DataRow: View {
    let key: String
    let value: String
    var aside: String? = nil
    var tone: Color? = nil
    var keyWidth: CGFloat = 104

    var body: some View {
        HStack(spacing: 0) {
            MonoLabel(text: key)
                .frame(width: keyWidth, alignment: .leading)
            (Text(value).foregroundStyle(value == "—" ? Theme.Text.tertiary : (tone ?? Theme.Text.primary))
             + Text(aside.map { "  " + $0 } ?? "").foregroundStyle(Theme.Text.tertiary))
                .font(Theme.Typography.mono(11.5))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .frame(height: 22)
    }
}

/// `.blk h6`: a block's mono heading with a note at the trailing end.
struct BlockHead: View {
    let title: String
    var note: String? = nil
    var noteTone: Color = Theme.Text.tertiary

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            MonoLabel(text: title, tracking: 0.12)
            Spacer(minLength: Theme.Space.s)
            if let note { MonoLabel(text: note, tracking: 0.12, ink: noteTone) }
        }
        .padding(.bottom, 10)
    }
}

/// `.btn`: graphite, 32 pt, an icon, a label, an optional key. `on` is the latched state (a held pick);
/// `dim` is legible but plainly not available right now (it still answers with its tooltip).
struct ApertureButton: View {
    var title: String? = nil
    var glyph: String? = nil
    var keys: String? = nil
    var on = false
    var dim = false
    var tint: Color? = nil
    var height: CGFloat = 32
    let help: String
    let action: () -> Void
    @State private var hover = false

    /// `.btn{box-shadow:0 0 0 1px rgba(0,0,0,.6)}` in the dark appearance; a hairline in the light one.
    private static let edge = Theme.dynamic(light: "#0c0d0e1f", dark: "#00000099")

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button {
            LibraryModel.log("click: \(title ?? glyph ?? "?") — \(help)")
            action()
        } label: {
            HStack(spacing: 8) {
                if let glyph {
                    Image(systemName: glyph)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(tint ?? (on || hover ? Theme.Text.primary : Theme.Text.secondary))
                }
                if let title {
                    Text(title)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if let keys { Kbd(keys: keys) }
            }
            .font(Theme.Typography.system(12.5))
            .foregroundStyle(on || hover ? Theme.Text.primary : Theme.Text.secondary)
            .padding(.horizontal, title == nil ? 0 : 10)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(shape.fill(on || hover ? Theme.Surface.hover : Theme.Surface.field))
            .overlay(shape.strokeBorder(on ? Theme.Control.tick : Self.edge, lineWidth: Theme.Layout.stroke))
            .overlay(alignment: .top) {
                Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1).padding(.horizontal, 6).padding(.top, 1)
            }
            .opacity(dim ? 0.4 : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 && !dim }
        .help(help)
    }
}

/// `.tbtn`: an outlined text button, quieter than `.btn` ("Add tag…", "Add a note…").
struct OutlineButton: View {
    let title: String
    let glyph: String
    var help: String = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: glyph).font(.system(size: 11.5))
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(Theme.Typography.system(12))
            .foregroundStyle(hover ? Theme.Text.primary : Theme.Text.tertiary)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .overlay(shape.strokeBorder(hover ? Theme.Control.scale : Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// `.primary`: Send to Resolve — the one orange button. Labelled with *how* it will send. With nothing to
/// send, or while busy, it goes graphite: never a dim orange.
struct SendButton: View {
    let title: String
    let routing: String
    var enabled = true
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button {
            LibraryModel.log("click: send — \(help)")
            action()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(Theme.Typography.system(13.5, weight: Theme.Typography.weightSemibold))
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 8)
                // A three-route mix ("1 DNG · 1 MOVIE · 2 STILLS") is the longest routing; it closes up its
                // separators before it truncates, so every route stays named at the inspector's width.
                ViewThatFits(in: .horizontal) {
                    routingText(routing)
                    routingText(routing.replacingOccurrences(of: " · ", with: "·"))
                        .minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(enabled ? Theme.Signal.ink : Theme.Text.tertiary)
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background {
                if enabled {
                    shape.fill(hover ? Theme.Signal.text : Theme.Signal.fill)
                        .shadow(color: Theme.Signal.glow, radius: 14, y: 10)
                } else {
                    shape.fill(Theme.Surface.field)
                }
            }
            .overlay(shape.strokeBorder(enabled ? Color.white.opacity(0.18) : Theme.Surface.hairline,
                                        lineWidth: Theme.Layout.stroke))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(enabled)
        .onHover { hover = $0 && enabled }
        .help(help)
    }

    private func routingText(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Theme.Typography.mono(10, weight: Theme.Typography.weightMedium))
            .tracking(Theme.Typography.tracking(0.08, size: 10))
            .opacity(0.7)
            .lineLimit(1)
    }
}

// MARK: Mode dial

/// `.dial`: GRID · LIST · CAL engraved on a tick scale, with a white notch that slides under the live one.
struct ModeDial: View {
    @Binding var mode: ViewMode
    /// The phone page has no calendar: the dial loses that stop there, and reads List, which is what it shows.
    var calendar = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var order: [ViewMode] { calendar ? [.grid, .list, .calendar] : [.grid, .list] }
    private static func label(_ m: ViewMode) -> String {
        switch m { case .grid: "GRID"; case .list: "LIST"; case .calendar: "CAL" }
    }

    var body: some View {
        let slot: CGFloat = 60
        let mode = !calendar && self.mode == .calendar ? ViewMode.list : self.mode
        let index = CGFloat(order.firstIndex(of: mode) ?? 0)
        HStack(spacing: 10) {
            MonoLabel(text: "View", size: 9.5, tracking: 0.1)
            ZStack(alignment: .topLeading) {
                // `.scale`: a tick every 8 pt on a hairline.
                Canvas { ctx, size in
                    let y = size.height - 9
                    var x: CGFloat = 4
                    while x <= size.width - 4 {
                        ctx.fill(Path(CGRect(x: x, y: y - 5, width: 1, height: 5)), with: .color(Theme.Control.scale))
                        x += 8
                    }
                    ctx.fill(Path(CGRect(x: 4, y: y, width: size.width - 8, height: 1)), with: .color(Theme.Control.scale))
                }
                HStack(spacing: 0) {
                    ForEach(order, id: \.self) { m in
                        Button { self.mode = m } label: {
                            Text(Self.label(m))
                                .font(Theme.Typography.mono(10.5))
                                .tracking(Theme.Typography.tracking(0.1, size: 10.5))
                                .foregroundStyle(m == mode ? Theme.Text.primary : Theme.Text.tertiary)
                                .frame(width: slot, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(m.rawValue)
                        .accessibilityAddTraits(m == mode ? .isSelected : [])
                    }
                }
                .padding(.top, 3)
                // `.notch`: a white triangle under the live position.
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 7)); p.addLine(to: CGPoint(x: 5, y: 0)); p.addLine(to: CGPoint(x: 10, y: 7))
                    p.closeSubpath()
                }
                .fill(Theme.Text.primary)
                .frame(width: 10, height: 7)
                .offset(x: index * slot + slot / 2 - 5, y: 28)
                .animation(reduceMotion ? nil : .timingCurve(0.3, 0.7, 0.2, 1, duration: 0.22), value: mode)
            }
            .frame(width: slot * CGFloat(order.count), height: 36)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Browser view")
    }
}

// MARK: Status-capsule size slider

/// `.size input`: the row-height slider in the status capsule: a 2 pt track and a white 10 pt thumb.
struct SizeSlider: View {
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    var width: CGFloat = Theme.Layout.sliderWidth

    var body: some View {
        let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        HStack(spacing: 8) {
            Text("SIZE")
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2)).frame(height: 2)
                Circle().fill(Color.white)
                    .frame(width: 10, height: 10)
                    .offset(x: fraction * (width - 10))
            }
            .frame(width: width, height: 14)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let t = min(max((drag.location.x - 5) / (width - 10), 0), 1)
                value = (range.lowerBound + t * (range.upperBound - range.lowerBound)).rounded()
            })
            .help("Row height: \(Int(value)) pt")
            .accessibilityElement()
            .accessibilityLabel("Row height")
            .accessibilityValue("\(Int(value)) points")
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = 10
                value = min(range.upperBound, max(range.lowerBound, value + (direction == .increment ? step : -step)))
            }
        }
        .foregroundStyle(Theme.Text.tertiary)
    }
}

// MARK: Sheets

/// `.msheet`: the sheet surface. Native `.sheet` chrome, Aperture inside it.
struct ApertureSheetSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.Surface.sheet)
            .environment(\.colorScheme, .dark)
            .tint(Theme.Accent.brandLine)
    }
}

extension View {
    func apertureSheet() -> some View { modifier(ApertureSheetSurface()) }
}

/// A two- or three-way switch drawn like the sheet's own buttons: a graphite track, the chosen segment lit.
/// Used where AppKit's segmented control reads ambiguously in the dark theme (which half is on?).
struct ApertureSegmented<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var height: CGFloat = 30
    var segmentWidth: CGFloat = 52

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                let on = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(Theme.Typography.system(height < 28 ? 11.5 : 12.5,
                                                      weight: on ? Theme.Typography.weightSemibold : Theme.Typography.weightRegular))
                        .foregroundStyle(on ? Theme.Text.primary : Theme.Text.tertiary)
                        .frame(width: segmentWidth, height: height - 4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(on ? Color(nsColor: Theme.color("#4a4d54")) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.Surface.field))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.black.opacity(0.6), lineWidth: 0.5))
    }
}

/// `.mbtn`: a sheet's push button. `.plain` is graphite, `.defaultWhite` is the graphite accent's default
/// (white), `.send` is the orange Send — the only orange in any sheet.
struct SheetButtonStyle: ButtonStyle {
    enum Kind { case plain, defaultWhite, send, destructive }
    var kind: Kind = .plain
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let pressed = configuration.isPressed
        let fill: Color = {
            guard enabled else { return Theme.Surface.field }
            switch kind {
            case .plain: return pressed ? Theme.Surface.hover : Color(nsColor: Theme.color("#34363b"))
            case .defaultWhite: return pressed ? Color(nsColor: Theme.color("#d9dbdf")) : Color(nsColor: Theme.color("#f3f4f6"))
            case .send: return pressed ? Theme.Signal.pressed : Theme.Signal.fill
            case .destructive: return pressed ? Color(nsColor: Theme.color("#c0263f")) : Theme.Status.error
            }
        }()
        let ink: Color = {
            guard enabled else { return Theme.Text.tertiary }
            switch kind {
            case .plain: return Theme.Text.primary
            case .defaultWhite: return Color(nsColor: Theme.color("#0c0d0e"))
            case .send: return Theme.Signal.ink
            case .destructive: return .white
            }
        }()
        return configuration.label
            .font(Theme.Typography.system(13, weight: kind == .plain ? Theme.Typography.weightRegular
                                                                      : Theme.Typography.weightSemibold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minWidth: 92)
            .frame(height: 30)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(Color.black.opacity(0.6), lineWidth: 0.5))
            .overlay(alignment: .top) {
                Rectangle().fill(Color.white.opacity(kind == .plain ? 0.08 : 0.25)).frame(height: 1)
                    .padding(.horizontal, 6).padding(.top, 1)
            }
            .shadow(color: kind == .send && enabled ? Theme.Signal.glow.opacity(0.7) : .clear, radius: 10, y: 8)
            .contentShape(shape)
    }
}

/// `.appglyph`: the sheet's app-style glyph, with an optional warning badge (the lock on a held mount).
struct SheetGlyph: View {
    let symbol: String
    var badge: String? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .light))
            .foregroundStyle(Theme.Text.primary)
            .frame(width: 44, height: 44)
            .background(shape.fill(LinearGradient(colors: [Color(nsColor: Theme.color("#2e3034")),
                                                           Color(nsColor: Theme.color("#1a1b1e"))],
                                                  startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: Theme.Layout.stroke))
            .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.Status.warning)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Theme.Surface.sheet))
                        .offset(x: 5, y: 5)
                }
            }
    }
}

/// `.notice`: a quiet amber note (a fact that needs checking, not an error).
struct ApertureNotice: View {
    let text: Text
    var glyph = "exclamationmark.triangle"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: glyph)
                .font(.system(size: 12))
                .foregroundStyle(Theme.Status.warning)
                .padding(.top, 1)
            text
                .font(Theme.Typography.system(12))
                .lineSpacing(2)
                .foregroundStyle(Theme.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 12)
        .background(shape.fill(Theme.Status.warningWash))
        .overlay(shape.strokeBorder(Theme.Status.warningEdge, lineWidth: Theme.Layout.stroke))
    }
}

// MARK: Clip vocabulary

/// How Aperture names a clip's format on the picture and in the ledger, and how it travels to Resolve.
///
/// Keyed by `MediaFormat` (kind and origin together), never by kind alone: a stock-camera movie and a DirectLog
/// recording are both `.movie`, and only one of them is DirectLog.
enum ClipFormat {
    /// The tile label: short, because a portrait DirectLog frame can be 160 pt wide. A stock item's type
    /// (`MOVIE`, `STILL`); its origin is the separate `STOCK` tag.
    static func tile(_ clip: Clip) -> String { short(clip.format) }
    /// The list's FORMAT column and the bulk table.
    static func short(_ format: MediaFormat) -> String {
        switch format {
        case .mcraw: "MCRAW"; case .directLog: "DLOG"; case .blackmagic: "BMD"; case .mlv: "MLV"
        case .stockMovie: "MOVIE"; case .still: "STILL"
        }
    }
    static func short(_ clip: Clip) -> String { short(clip.format) }
    /// "DIRECTLOG" in a count ("2 DIRECTLOG", "3 STOCK VIDEO").
    static func plural(_ format: MediaFormat) -> String {
        switch format {
        case .mcraw: "MCRAW"; case .directLog: "DIRECTLOG"; case .blackmagic: "BLACKMAGIC"; case .mlv: "MLV"
        case .stockMovie: "STOCK VIDEO"; case .still: "STILL"
        }
    }
    /// The Media facet's words for it.
    static func facet(_ format: MediaFormat) -> String {
        switch format {
        case .mcraw: "RAW (mcraw)"; case .directLog: "DirectLog"; case .blackmagic: "Blackmagic Camera"; case .mlv: "MLV"
        case .stockMovie: "Stock video"; case .still: "Stills"
        }
    }
    /// The order Aperture lists formats in: MotionCam's first (MLV, DirectLog, MCRAW), then the stock camera's.
    static let order: [MediaFormat] = [.mlv, .directLog, .mcraw, .blackmagic, .stockMovie, .still]
    /// How a clip travels to Resolve — the app's side of `ResolveSend.Item.Route`.
    enum SendRoute: CaseIterable {
        /// Raw (MCRAW, MLV): mounted, then imported as a DNG sequence.
        case dng
        /// DirectLog or stock video: the file as it is.
        case movie
        /// A stock photo: imported as a still, never as a DNG sequence or a raw frame.
        case still
    }
    static func sendRoute(_ clip: Clip) -> SendRoute {
        switch clip.format {
        case .mcraw, .mlv: .dng
        case .directLog, .blackmagic, .stockMovie: .movie
        case .still: .still
        }
    }
    /// What Send does with it: DNG sequences for raw, the movie as it is for DirectLog and stock video.
    static func sendsAsDNG(_ clip: Clip) -> Bool { sendRoute(clip) == .dng }
    /// Every format has a route to Resolve. Spelled out so a new format has to decide.
    static func sendable(_ clip: Clip) -> Bool {
        switch clip.format {
        case .mcraw, .mlv, .directLog, .blackmagic, .stockMovie, .still: true
        }
    }
    /// How many of each route a set of clips holds.
    static func sendCounts(_ clips: [Clip]) -> (dng: Int, movie: Int, still: Int) {
        var dng = 0, movie = 0, still = 0
        for clip in clips where sendable(clip) {
            switch sendRoute(clip) {
            case .dng: dng += 1
            case .movie: movie += 1
            case .still: still += 1
            }
        }
        return (dng, movie, still)
    }
    /// The routes as counts, each named: "2 DNG · 1 movie · 3 stills". Zero counts are left out.
    static func sendSummary(_ clips: [Clip]) -> String {
        let n = sendCounts(clips)
        return [n.dng > 0 ? "\(n.dng) DNG" : nil,
                n.movie > 0 ? "\(n.movie) movie\(n.movie == 1 ? "" : "s")" : nil,
                n.still > 0 ? "\(n.still) still\(n.still == 1 ? "" : "s")" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
    /// What the Send button says beside its title. One route reads as "As …" (plural in bulk); a mix names
    /// every route with its count.
    static func sendRouting(_ clips: [Clip], bulk: Bool) -> String {
        let n = sendCounts(clips)
        let kinds = [n.dng, n.movie, n.still].filter { $0 > 0 }.count
        guard kinds == 1 else { return sendSummary(clips) }
        let plural = bulk && clips.count > 1
        if n.dng > 0 { return plural ? "As DNG sequences" : "As DNG sequence" }
        if n.movie > 0 { return plural ? "As movies" : "As movie" }
        return plural ? "As stills" : "As still"
    }
    /// The noun for a send: "clip" for footage, "still" when every item is a photo, "item" for a mix.
    static func sendNoun(_ clips: [Clip], count: Int) -> String {
        let n = sendCounts(clips)
        let word = n.still == 0 ? "clip" : (n.dng + n.movie == 0 ? "still" : "item")
        return count == 1 ? word : word + "s"
    }
    /// The per-format "Sends as" cell.
    static func sendLabel(_ format: MediaFormat) -> String {
        switch format {
        case .mcraw, .mlv: "DNG SEQ"
        case .directLog, .blackmagic, .stockMovie: "MOVIE"
        case .still: "STILL"
        }
    }
}

/// `STOCK`: the origin of a stock-camera item, quiet — a hairline capsule in the metadata's mono, never orange.
/// Beside a name in the inspector and the list; on a tile it is a `FrameTag`.
struct StockTag: View {
    var size: CGFloat = 9
    var body: some View {
        Text("STOCK")
            .font(Theme.Typography.mono(size, weight: Theme.Typography.weightMedium))
            .tracking(Theme.Typography.tracking(0.1, size: size))
            .foregroundStyle(Theme.Text.secondary)
            .padding(.horizontal, 5)
            .frame(height: size + 7)
            .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
            .fixedSize()
            .help("Stock camera: copied from the phone's own camera app, not a MotionCam recording")
    }
}
