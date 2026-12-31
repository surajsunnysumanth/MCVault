import MCRAWCore
import SwiftUI

// MARK: - The hardware look
//
// A charcoal body, raised keys and sunken screens. Four rules hold it together:
//
// - Colour marks a place. Every drive and phone has a line colour, used for its name, its row, its clips'
//   dots and the line that joins them.
// - A few colours always mean the same thing: orange is the screen's main job, light blue is time, green is a
//   pick, red is a reject or something being deleted, and white is what is selected or on.
// - A key's shape says what it does: round plays, a matte square adjusts, a lit tile on a screen makes or
//   moves files, and the wide tile lit all over in orange is the main one.
// - Keys are lit from behind. A legend that is dark belongs to a key that cannot be used now.
// - Dots sit on a screen (DotMatrix.swift).

enum HW {
    private static func c(_ css: String) -> Color { Color(nsColor: Theme.color(css)) }

    // Body
    static let body = LinearGradient(colors: [c("#222224"), c("#1c1c1e"), c("#19191b")],
                                     startPoint: .top, endPoint: .bottom)
    static let base = c("#1c1c1e")
    static let line = c("#141515")
    static let catchlight = c("#ffffff10")
    /// A line whose clips are not in view, and the dark round a station.
    static let lineOff = c("#4b5051"), lineRing = c("#17191a")
    static let ink = c("#ecedeb")
    static let ink2 = c("#a9adab")

    // Screen
    static let screen = c("#0b0c0d")
    static let screenEdge = c("#3a3d3e")
    static let screenRow = c("#26292a")
    static let lamp = c("#f6f7f4")
    static let lampDim = c("#878c89")
    static let lampTrack = c("#3b3f3f")
    static let lampOff = c("#202223")
    static let otherFiles = c("#7b817e")
    static let lowFree = c("#b9423d")

    // Fixed meanings
    static let main = c("#ff6a2b")
    static let time = c("#00c4ff")
    static let pick = c("#48d597")
    static let reject = c("#ff7b76")
    static let amber = c("#ffc46b")

    // Icon accents
    static let accent = c("#ff7a3d")
    static let add = c("#48d597")
    static let remove = c("#ff6b66")
    /// A plain key's light under the pointer.
    static let quietGlow = Color.white.opacity(0.6)
    static let still = c("#ffd84a")
    static let proxy = c("#a48cff")

    /// The line colours, in the order drives are given them. None of them is one of the fixed meanings.
    enum Place: Int, CaseIterable {
        case blue, yellow, pink, sand, lime, purple, offline

        var name: String {
            switch self {
            case .blue: "Blue"; case .yellow: "Yellow"; case .pink: "Pink"; case .sand: "Sand"
            case .lime: "Lime"; case .purple: "Purple"; case .offline: "Grey"
            }
        }
        /// What a person may choose. Grey is kept for what is not connected.
        static let choices: [Place] = [.blue, .yellow, .pink, .sand, .lime, .purple]
    }

    static func place(_ p: Place) -> Color {
        switch p {
        case .blue: c("#4d86ff"); case .yellow: c("#ffcb2e"); case .pink: c("#ff7fb6"); case .sand: c("#d0a27c")
        case .lime: c("#c3e05a"); case .purple: c("#b27bff"); case .offline: c("#9aa19e")
        }
    }
}

// MARK: - Screens

/// A sunken screen: dark glass with a fine edge and the shadow of the body above it.
private struct Screen: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(HW.screen.shadow(.inner(color: .black, radius: 2.5, y: 2))))
            .clipShape(shape)
            .overlay(shape.strokeBorder(HW.screenEdge, lineWidth: 1))
            .background(shape.fill(Color.white.opacity(0.11)).offset(y: 1))
    }
}

/// A chosen row of a screen: that part of it is lit in the line's colour.
private struct LitRow: ViewModifier {
    let on: Bool
    let colour: Color
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background {
                if on {
                    ZStack {
                        HW.screen
                        colour.opacity(0.24)
                        Canvas { context, size in
                            var board = DotBoard(pitch: 4)
                            board.fill(colour.opacity(0.16), radius: 0.25,
                                       (0 ..< Int(size.height / 4) + 1).lazy.flatMap { y in
                                           (0 ..< Int(size.width / 4) + 1).lazy.map { ($0, y) }
                                       })
                            board.draw(in: &context)
                        }
                    }
                } else if hover {
                    Color.white.opacity(0.04)
                }
            }
            .overlay { if on { Rectangle().strokeBorder(colour, lineWidth: 1.5) } }
            .onHover { hover = $0 }
    }
}

/// A sunken field, for what you type or read as text.
private struct Well: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        content
            .background(shape.fill(Theme.Surface.page.shadow(.inner(color: .black, radius: 2.5, y: 2))))
            .background(shape.fill(Color.white.opacity(0.11)).offset(y: 1))
    }
}

/// Glass over keys that are part of a screen: a faint reflection, cut on the diagonal.
private struct Glass: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { g in
                Path { p in
                    p.move(to: .zero)
                    p.addLine(to: CGPoint(x: g.size.width * 0.56, y: 0))
                    p.addLine(to: CGPoint(x: g.size.width * 0.56 - g.size.height * 0.7, y: g.size.height))
                    p.addLine(to: CGPoint(x: 0, y: g.size.height))
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .allowsHitTesting(false)
        }
    }
}

extension View {
    func glass() -> some View { modifier(Glass()) }
    func well() -> some View { modifier(Well()) }
    func screen(radius: CGFloat = 8) -> some View { modifier(Screen(radius: radius)) }
    func litRow(_ on: Bool, _ colour: Color = HW.lamp) -> some View { modifier(LitRow(on: on, colour: colour)) }
}

// MARK: - Icons

/// The outline of an SVG path: enough of the format for the icons (M L H V C Q A Z, absolute or relative).
enum SVGPath {
    static func parse(_ d: String) -> Path {
        var path = Path(), point = CGPoint.zero, start = CGPoint.zero
        let chars = Array(d)
        var i = 0, command: Character = "M"

        func skip() { while i < chars.count, chars[i] == " " || chars[i] == "," { i += 1 } }
        func more() -> Bool { skip(); return i < chars.count && !chars[i].isLetter }
        func number() -> CGFloat {
            skip()
            var text = "", dot = false
            while i < chars.count {
                let ch = chars[i]
                if ch == "-", text.isEmpty { text.append(ch) }
                else if ch == ".", !dot { dot = true; text.append(ch) }
                else if ch.isNumber { text.append(ch) }
                else { break }
                i += 1
            }
            return CGFloat(Double(text) ?? 0)
        }
        /// An arc's flags may be written with nothing between them.
        func flag() -> Bool { skip(); defer { i += 1 }; return i < chars.count && chars[i] == "1" }

        while i < chars.count {
            skip()
            guard i < chars.count else { break }
            if chars[i].isLetter { command = chars[i]; i += 1 }
            let relative = command.isLowercase
            func pair() -> CGPoint {
                let x = number(), y = number()
                return relative ? CGPoint(x: point.x + x, y: point.y + y) : CGPoint(x: x, y: y)
            }
            switch command.uppercased() {
            case "M":
                point = pair(); start = point; path.move(to: point)
                command = relative ? "l" : "L"
            case "L": point = pair(); path.addLine(to: point)
            case "H": let x = number(); point.x = relative ? point.x + x : x; path.addLine(to: point)
            case "V": let y = number(); point.y = relative ? point.y + y : y; path.addLine(to: point)
            case "C": let a = pair(), b = pair(), end = pair(); path.addCurve(to: end, control1: a, control2: b); point = end
            case "Q": let a = pair(), end = pair(); path.addQuadCurve(to: end, control: a); point = end
            case "A":
                let rx = number(), _ = number(), _ = number(), large = flag(), sweep = flag(), end = pair()
                arc(&path, from: point, to: end, radius: rx, large: large, sweep: sweep); point = end
            case "Z": path.closeSubpath(); point = start; if more() { return path }
            default: return path
            }
        }
        return path
    }

    /// A circular arc through two points, the way SVG describes one.
    private static func arc(_ path: inout Path, from a: CGPoint, to b: CGPoint, radius: CGFloat, large: Bool, sweep: Bool) {
        let dx = b.x - a.x, dy = b.y - a.y, chord = hypot(dx, dy)
        guard chord > 0 else { return }
        let r = max(radius, chord / 2), h = sqrt(max(0, r * r - chord * chord / 4))
        let side: CGFloat = large == sweep ? -1 : 1
        let centre = CGPoint(x: (a.x + b.x) / 2 - side * h * dy / chord,
                             y: (a.y + b.y) / 2 + side * h * dx / chord)
        path.addArc(center: centre, radius: r, startAngle: .radians(atan2(a.y - centre.y, a.x - centre.x)),
                    endAngle: .radians(atan2(b.y - centre.y, b.x - centre.x)), clockwise: !sweep)
    }
}

/// One icon of the set. `plain` draws its accent in the key's own ink, where a colour would say too much.
struct HWIconView: View {
    let icon: HWIcon
    var size: CGFloat = 18
    var plain = false

    private static let shapes: [HWIcon: [(HWIcon.Layer, Path)]] = Dictionary(uniqueKeysWithValues: HWIcon.allCases.map { icon in
        (icon, icon.layers.map { layer in
            switch layer.geometry {
            case let .path(d):
                let p = SVGPath.parse(d)
                return (layer, layer.shrunk ? p.applying(.init(a: 0.96, b: 0, c: 0, d: 0.96, tx: 0.4, ty: -0.9)) : p)
            case let .circle(x, y, r): return (layer, Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)))
            }
        })
    })

    private func ink(_ ink: HWIcon.Ink) -> GraphicsContext.Shading {
        switch ink {
        case _ where plain, .main: .foreground
        case .accent: .color(HW.accent)
        case .add: .color(HW.add)
        case .remove: .color(HW.remove)
        case .still: .color(HW.still)
        case .proxy: .color(HW.proxy)
        }
    }

    var body: some View {
        Canvas { context, canvas in
            context.scaleBy(x: canvas.width / 20, y: canvas.height / 20)
            for (layer, path) in Self.shapes[icon] ?? [] {
                if layer.filled { context.fill(path, with: ink(layer.ink)) }
                else { context.stroke(path, with: ink(layer.ink), style: StrokeStyle(lineWidth: layer.width, dash: layer.dashed ? [3, 2.2] : [])) }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Keys

/// The face of a key in its gap. The body's own matte plastic, almost flush with it: what shows it is a key is
/// the black gap round it and the light on its top edge. A tile is glass instead, lit along its top and bottom
/// edges, and all over when it is on.
struct KeyFace: View {
    enum Finish { case cap, tile(Color), lit(Color) }
    var finish: Finish = .cap
    var radius: CGFloat = 6
    var circle = false
    var down = false
    var enabled = true
    /// The light a key gives off under the pointer.
    var glow: Color?
    static let gap: CGFloat = 2

    private static func c(_ css: String) -> Color { Color(nsColor: Theme.color(css)) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: circle ? .circular : .continuous)
        let hole = RoundedRectangle(cornerRadius: radius + Self.gap, style: circle ? .circular : .continuous)
        ZStack {
            // The gap, and the body's edge catching light below it.
            if case .tile = finish {} else { hole.fill(Color.white.opacity(0.09)).padding(-Self.gap).offset(y: 1) }
            hole.fill(Self.c("#080909")).padding(-Self.gap)
            switch finish {
            case .cap:
                shape.fill(LinearGradient(colors: down ? [Self.c("#1d1d1f"), Self.c("#212123")]
                                                       : [Self.c("#2d2d2f"), Self.c("#272729"), Self.c("#212123")],
                                          startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(LinearGradient(stops: [
                    .init(color: .white.opacity(down ? 0.06 : 0.22), location: 0),
                    .init(color: .white.opacity(down ? 0.03 : 0.07), location: 0.2),
                    .init(color: .white.opacity(0.03), location: 0.75),
                    .init(color: .black.opacity(0.28), location: 1),
                ], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            case let .tile(colour):
                shape.fill(Self.c("#101112"))
                shape.fill(LinearGradient(colors: [colour.opacity(0.26), colour.opacity(0.13), colour.opacity(0.26)],
                                          startPoint: .top, endPoint: .bottom))
                    .opacity(enabled ? (down ? 2 : 1) : 0.4)
                edges(shape, colour)
            case let .lit(colour):
                shape.fill(colour)
                    .shadow(color: enabled ? colour.opacity(0.35) : .clear, radius: 6)
                shape.fill(LinearGradient(colors: [.black.opacity(0.22), .black.opacity(0.36), .black.opacity(0.22)],
                                          startPoint: .top, endPoint: .bottom))
                if down { shape.fill(Color.black.opacity(0.14)) }
                edges(shape, colour)
                if !enabled { shape.fill(Color.black.opacity(0.62)) }
            }
            if enabled, let glow {
                shape.fill(LinearGradient(colors: [glow.opacity(0.05), glow.opacity(0.17)], startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(glow.opacity(0.6), lineWidth: 1)
                    .shadow(color: glow.opacity(0.6), radius: 4)
            }
        }
    }

    /// Light along the top and bottom edges, turning the corners and fading down the sides.
    private func edges(_ shape: RoundedRectangle, _ colour: Color) -> some View {
        shape.strokeBorder(colour, lineWidth: 1.8)
            .brightness(0.08)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 5)
                    Spacer(minLength: 0)
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 5)
                }
            }
            .shadow(color: enabled ? colour.opacity(0.7) : .clear, radius: 3)
            .opacity(enabled ? 1 : 0.3)
    }
}

/// Tells its content whether the pointer is on it.
struct Hovering<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var hover = AppSnapshot.hovering

    var body: some View { content(hover).onHover { hover = $0 || AppSnapshot.hovering } }
}

/// A key: its face, and a legend lit from behind.
struct HWKeyStyle: ButtonStyle {
    enum Tone { case dark, main, time, pick, reject, tile, tileAdd, tileRemove, tileStill, tileProxy }
    enum Cap { case square, round }
    var tone: Tone = .dark
    var cap: Cap = .square
    var on = false
    var height: CGFloat = 34
    @Environment(\.isEnabled) private var enabled

    private var finish: KeyFace.Finish {
        switch tone {
        case .main: .lit(HW.main)
        case .tile: .tile(HW.accent)
        case .tileAdd: .tile(HW.add)
        case .tileRemove: .tile(HW.remove)
        case .tileStill: .tile(HW.still)
        case .tileProxy: .tile(HW.proxy)
        case .pick where on: .lit(HW.pick)
        case .reject where on: .lit(HW.reject)
        case .time where on: .lit(HW.time)
        case .dark where on: .tile(HW.lamp)
        case .dark, .pick, .reject, .time: .cap
        }
    }

    private var legend: Color {
        switch tone {
        case .pick where !on: HW.pick
        case .reject where !on: HW.reject
        case .time where !on: HW.time
        case .dark, .main, .tile, .tileAdd, .tileRemove, .tileStill, .tileProxy, .pick, .reject, .time: .white
        }
    }

    /// Under the pointer a key glows in the colour of what it does.
    private var glow: Color {
        switch tone {
        case .dark: HW.quietGlow
        case .main, .tile: HW.accent
        case .time: HW.time
        case .pick, .tileAdd: HW.add
        case .reject, .tileRemove: HW.remove
        case .tileStill: HW.still
        case .tileProxy: HW.proxy
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        Hovering { hover in key(configuration, lit: hover && enabled) }
    }

    private func key(_ configuration: Configuration, lit: Bool) -> some View {
        let down = enabled && configuration.isPressed
        return configuration.label
            .foregroundStyle(legend)
            .opacity(enabled ? 1 : 0.28)
            // The light behind the legend, and more of it under a finger.
            .shadow(color: enabled ? legend.opacity(down || lit ? 0.9 : tone == .dark ? 0.1 : 0.5) : .clear, radius: down ? 5 : 4)
            .frame(height: height)
            .scaleEffect(down ? 0.97 : 1)
            .background {
                KeyFace(finish: finish, radius: cap == .round ? height / 2 : min(6, height / 4), circle: cap == .round,
                        down: down || (on && tone == .dark), enabled: enabled, glow: lit ? glow : nil)
            }
            .padding(KeyFace.gap)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.08), value: down)
            .animation(.easeOut(duration: 0.12), value: lit)
    }
}

/// An icon key. Its name is on the tooltip, read by VoiceOver, and printed under it when "Names Under Keys"
/// is on.
struct HWKey: View {
    static let namesKey = "keyNames"

    let icon: HWIcon
    /// The whole name: "Move to a folder".
    let name: String
    /// The short one printed under the key.
    var short: String?
    var keys: String?
    /// Why it does what it does, or why it cannot: replaces the name on the tooltip.
    var help: String?
    var tone: HWKeyStyle.Tone = .dark
    var cap: HWKeyStyle.Cap = .square
    var on: Bool?
    var iconSize: CGFloat = 18
    var width: CGFloat?
    var height: CGFloat = 34
    /// A word beside the icon, for keys pressed all day. Not the shortcut: a cross beside an X reads as two crosses.
    var word: String?
    /// Its short name printed under it whatever the setting, where the icon alone would be a guess.
    var named = false
    /// A line through the icon: what it stands for is off.
    var struck = false
    let action: () -> Void
    @AppStorage(HWKey.namesKey) private var names = false

    var body: some View {
        VStack(spacing: 2) {
            Button {
                LibraryModel.log("click: \(name)")
                action()
            } label: {
                HStack(spacing: 7) {
                    HWIconView(icon: icon, size: iconSize, plain: [.main, .time, .pick, .reject].contains(tone) || struck)
                        .opacity(struck ? 0.55 : 1)
                        .overlay { if struck { Capsule().frame(width: 1.6, height: iconSize + 3).rotationEffect(.degrees(-45)) } }
                        .offset(x: icon == .play ? 1 : 0)
                    if let word {
                        Text(word).font(Theme.Typography.system(13)).lineLimit(1).fixedSize()
                    }
                }
                .frame(width: cap == .round ? height : width)
                .frame(maxWidth: cap == .round || width != nil ? nil : .infinity)
            }
            .buttonStyle(HWKeyStyle(tone: tone, cap: cap, on: on == true, height: height))
            .hint(Hint(title: name, keys: keys, detail: help))
            .accessibilityLabel(name)
            .accessibilityAddTraits(on == true ? .isSelected : [])
            if names || named, let short {
                Text(short)
                    .font(Theme.Typography.system(11))
                    .foregroundStyle(HW.ink2)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A key with a word on it, for actions an icon cannot say.
struct HWWordKey: View {
    let title: String
    var icon: HWIcon?
    var tone: HWKeyStyle.Tone = .dark
    var help = ""
    var on = false
    var height: CGFloat = 30
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { HWIconView(icon: icon, size: 17, plain: [.pick, .reject].contains(tone)) }
                Text(title).font(Theme.Typography.system(13)).lineLimit(1)
            }
            .padding(.horizontal, 11)
        }
        .buttonStyle(HWKeyStyle(tone: tone, on: on, height: height))
        .hint(help.isEmpty ? title : help)
    }
}

// MARK: - The main key

/// The main key, lit all over: out of the frame, to Resolve. One line weight for the picture and one word beside it,
/// so it reads as a single legend like every other key's.
struct SendKey: View {
    /// How many clips go; above one it is shown on a small screen.
    let count: Int
    var sending = false
    var enabled = true
    let help: String
    let action: () -> Void

    var body: some View {
        Button {
            LibraryModel.log("click: send — \(help)")
            action()
        } label: {
            HStack(spacing: 11) {
                if sending {
                    Spinner(size: 18, line: 2)
                } else {
                    Canvas { context, _ in
                        let style = StrokeStyle(lineWidth: 2)
                        context.stroke(SVGPath.parse("M14 6V2H2v16h12v-4"), with: .foreground, style: style)
                        context.stroke(SVGPath.parse("M8 10h16M19.5 5.5L24 10l-4.5 4.5"), with: .foreground, style: style)
                    }
                    .frame(width: 26, height: 20)
                }
                Text("Resolve").font(Theme.Typography.system(16, weight: Theme.Typography.weightMedium))
                if count > 1 {
                    DotText(text: "×\(count)", pitch: 2.2, colour: Color(nsColor: Theme.color("#ff9a68")), ghosts: false)
                        .padding(.horizontal, 7).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color(nsColor: Theme.color("#1a0a04")).shadow(.inner(color: .black, radius: 2, y: 2))))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(HWKeyStyle(tone: .main, height: 44))
        .disabled(!enabled)
        .hint(help)
        .accessibilityLabel(sending ? "Sending to Resolve" : count > 1 ? "Send \(count) clips to Resolve" : "Send to Resolve")
    }
}
