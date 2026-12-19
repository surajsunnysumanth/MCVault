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
// - A key's shape says what it does: round plays, a dark square adjusts, a pale key makes or moves files, the
//   wide orange key is the main one.
// - Dots sit on a screen (DotMatrix.swift).

enum HW {
    private static func c(_ css: String) -> Color { Color(nsColor: Theme.color(css)) }

    // Body
    static let body = LinearGradient(colors: [c("#2e3031"), c("#262728"), c("#222324")],
                                     startPoint: .top, endPoint: .bottom)
    static let base = c("#262728")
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
    static let main = c("#ff6a2b"), mainHigh = c("#ff8a56"), mainLow = c("#d94d12"), mainInk = c("#1d0a02")
    static let time = c("#00c4ff")
    static let pick = c("#48d597")
    static let reject = c("#ff7b76")
    static let amber = c("#ffc46b")

    // Icon accents, on a dark key and on a pale one
    static let accent = c("#ff7a3d"), accentPale = c("#ea5a00")
    static let add = c("#48d597"), addPale = c("#0a8a4c")
    static let remove = c("#ff6b66"), removePale = c("#cf1233")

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

extension View {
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
    var pale = false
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
        case .accent: .color(pale ? HW.accentPale : HW.accent)
        case .add: .color(pale ? HW.addPale : HW.add)
        case .remove: .color(pale ? HW.removePale : HW.remove)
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

/// A raised key on its base. Pressed, or latched on, it sits two points lower.
struct HWKeyStyle: ButtonStyle {
    enum Tone { case dark, pale, main, time, light, pick, reject }
    enum Cap { case square, round }
    var tone: Tone = .dark
    var cap: Cap = .square
    var on = false
    var height: CGFloat = 34
    @Environment(\.isEnabled) private var enabled

    private static func c(_ css: String) -> Color { Color(nsColor: Theme.color(css)) }
    /// The face from top to bottom, the side of the key under it, and the ink.
    private var finish: (face: [Color], side: Color, ink: Color) {
        switch tone {
        case .pick where on: ([Self.c("#2fb97c"), Self.c("#48d597")], Self.c("#1c7a50"), Self.c("#04130b"))
        case .reject where on: ([Self.c("#e0554f"), Self.c("#ff7b76")], Self.c("#8f2f2b"), Self.c("#240403"))
        case .dark, .pick, .reject:
            (on ? [Self.c("#2b2d2e"), Self.c("#2b2d2e")] : [Self.c("#4c4f50"), Self.c("#3b3d3e"), Self.c("#3b3d3e"), Self.c("#2a2c2d")],
             Self.c("#1c1d1e"), tone == .pick ? HW.pick : tone == .reject ? HW.reject : HW.ink)
        case .pale: ([Self.c("#fffdf6"), Self.c("#efebdf"), Self.c("#e9e4d6"), Self.c("#d3cdbd")], Self.c("#a39d8d"), Self.c("#191a19"))
        case .main: ([Self.c("#ff8a56"), HW.main, HW.main, Self.c("#d94d12")], Self.c("#a63a0d"), Self.c("#1d0a02"))
        case .time: ([Self.c("#5fdaff"), HW.time, HW.time, Self.c("#00b2e8")], Self.c("#00749a"), Self.c("#03202b"))
        case .light: ([Self.c("#ffffff"), Self.c("#f1f2f0"), Self.c("#f1f2f0"), Self.c("#dcdedc")], Self.c("#9a9e9b"), Self.c("#111111"))
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let down = enabled && (configuration.isPressed || on)
        let radius = cap == .round ? height / 2 : 6
        let shape = RoundedRectangle(cornerRadius: radius, style: cap == .round ? .circular : .continuous)
        let f = finish
        configuration.label
            .foregroundStyle(f.ink)
            .frame(height: height)
            .background {
                shape.fill(f.face.count == 4
                           ? LinearGradient(stops: [.init(color: f.face[0], location: 0), .init(color: f.face[1], location: 0.18),
                                                    .init(color: f.face[2], location: 0.8), .init(color: f.face[3], location: 1)],
                                            startPoint: .top, endPoint: .bottom)
                           : LinearGradient(colors: f.face, startPoint: .top, endPoint: .bottom))
                // The light that catches the top edge.
                shape.stroke(Color.white.opacity(tone == .dark ? 0.14 : 0.4), lineWidth: 1)
                    .mask(alignment: .top) { Rectangle().frame(height: 2) }
                    .padding(0.5)
            }
            .overlay(shape.stroke(HW.line, lineWidth: 1))
            .offset(y: down ? 2 : 0)
            .background {
                shape.fill(HW.line).padding(-0.5).offset(y: 4)
                shape.fill(f.side).offset(y: 3)
            }
            .padding(.bottom, 4)
            .opacity(enabled ? 1 : 0.42)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.05), value: down)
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
    /// The shortcut beside the icon, for keys pressed all day.
    var showsKeys = false
    let action: () -> Void
    @AppStorage(HWKey.namesKey) private var names = false

    var body: some View {
        VStack(spacing: 2) {
            Button {
                LibraryModel.log("click: \(name)")
                action()
            } label: {
                HStack(spacing: 7) {
                    HWIconView(icon: icon, size: iconSize, pale: tone == .pale,
                               plain: tone != .pale && tone != .dark)
                        .offset(x: icon == .play ? 1 : 0)
                    if showsKeys, let keys {
                        Text(keys).font(Theme.Typography.system(11)).opacity(0.8)
                    }
                }
                .frame(width: cap == .round ? height : width)
                .frame(maxWidth: cap == .round || width != nil ? nil : .infinity)
            }
            .buttonStyle(HWKeyStyle(tone: tone, cap: cap, on: on == true, height: height))
            .help((help ?? name) + (keys.map { " (\($0))" } ?? ""))
            .accessibilityLabel(name)
            .accessibilityAddTraits(on == true ? .isSelected : [])
            if names, let short {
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
    var height: CGFloat = 30
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { HWIconView(icon: icon, size: 17, pale: tone == .pale) }
                Text(title).font(Theme.Typography.system(13)).lineLimit(1)
            }
            .padding(.horizontal, 11)
        }
        .buttonStyle(HWKeyStyle(tone: tone, height: height))
        .help(help.isEmpty ? title : help)
    }
}

// MARK: - The main key

/// The wide orange key as a picture: the frame leaves here and lands on the disc. The disc holds Resolve's
/// own icon when Resolve is installed on this Mac, and a plain mark when it is not.
struct SendKey: View {
    /// How many clips go; above one it is shown on a small screen.
    let count: Int
    var sending = false
    var enabled = true
    let help: String
    let action: () -> Void

    private static let resolveIcon: NSImage? = {
        let path = "/Applications/DaVinci Resolve/DaVinci Resolve.app"
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return NSWorkspace.shared.icon(forFile: path)
    }()

    var body: some View {
        Button {
            LibraryModel.log("click: send — \(help)")
            action()
        } label: {
            HStack(spacing: 11) {
                Canvas { context, _ in
                    let style = StrokeStyle(lineWidth: 2.6)
                    context.stroke(SVGPath.parse("M20 9V4H3v22h17v-5"), with: .foreground, style: style)
                    context.stroke(SVGPath.parse("M11 15h27M32 9l6 6-6 6"), with: .foreground, style: style)
                }
                .frame(width: 40, height: 30)
                if sending {
                    Spinner(size: 22, line: 2)
                } else if let icon = Self.resolveIcon {
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: 32, height: 32)
                } else {
                    Canvas { context, _ in
                        context.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: 29, height: 29)), with: .foreground)
                        context.translateBy(x: 14.5, y: 14.5)
                        context.scaleBy(x: 1.1, y: 1.1)
                        for _ in 0 ..< 3 {
                            context.fill(SVGPath.parse("M0 -0.7C-3.5 -2.5 -3.7 -8 0 -8C3.7 -8 3.5 -2.5 0 -0.7z"),
                                         with: .color(Color(nsColor: Theme.color("#fff4ea"))))
                            context.rotate(by: .degrees(120))
                        }
                    }
                    .frame(width: 29, height: 29)
                }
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
        .help(help)
        .accessibilityLabel(sending ? "Sending to Resolve" : count > 1 ? "Send \(count) clips to Resolve" : "Send to Resolve")
    }
}
