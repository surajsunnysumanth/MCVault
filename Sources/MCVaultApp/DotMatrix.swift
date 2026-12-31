import MCRAWCore
import SwiftUI

// MARK: - Dot matrix
//
// Lettering and meters made of round lamps. The rule: dots sit on a screen, a dark sunken panel
// (`View.screen()`), where the lamps that are off still show faintly. Never on metal, never on a key.

/// Five-by-seven capitals and figures (columns, lowest bit at the top), and a five-row set for small places.
enum DotFont {
    private static let wide: [Character: [UInt8]] = {
        let table = """
        0:3E5149453E 1:00427F4000 2:4261514946 3:2141454B31 4:1814127F10 5:2745454539 6:3C4A494930 7:0171090503 \
        8:3649494936 9:064949291E A:7E1111117E B:7F49494936 C:3E41414122 D:7F4141221C E:7F49494941 F:7F09090901 \
        G:3E4149497A H:7F0808087F I:00417F4100 J:2040413F01 K:7F08142241 L:7F40404040 M:7F020C027F N:7F0408107F \
        O:3E4141413E P:7F09090906 Q:3E4151215E R:7F09192946 S:4649494931 T:01017F0101 U:3F4040403F V:1F2040201F \
        W:3F4038403F X:6314081463 Y:0708700807 Z:6151494543 %:2313086462 /:2010080402 +:08083E0808 -:0808080808 \
        _:4040404040 &:3649552250 #:147F147F14 ?:0201510906
        """
        var out: [Character: [UInt8]] = [:]
        for entry in table.split(separator: " ") where entry.count == 12 {
            let hex = Array(entry.dropFirst(2))
            out[entry.first!] = stride(from: 0, to: 10, by: 2).map { UInt8(String(hex[$0 ... $0 + 1]), radix: 16)! }
        }
        // Punctuation takes only the columns it needs, so a timecode does not fall apart at its colons.
        out[":"] = [0x36]; out["."] = [0x40]; out[","] = [0x80 >> 1, 0x20]; out["'"] = [0x07]; out["!"] = [0x5F]
        out["("] = [0x1C, 0x22, 0x41]; out[")"] = [0x41, 0x22, 0x1C]
        out["×"] = [0x22, 0x14, 0x08, 0x14, 0x22]; out["·"] = [0x08]
        out["–"] = out["-"]; out["—"] = out["-"]; out["’"] = out["'"]
        out[" "] = [0, 0]
        return out
    }()

    private static let small: [Character: [String]] = {
        let table = """
        G:0111,1000,1011,1001,0111 R:1110,1001,1110,1010,1001 I:111,010,010,010,111 D:1110,1001,1001,1001,1110 \
        L:1000,1000,1000,1000,1111 S:0111,1000,0110,0001,1110 T:11111,00100,00100,00100,00100 \
        C:0111,1000,1000,1000,0111 A:0110,1001,1111,1001,1001 0:111,101,101,101,111 1:010,110,010,010,111 \
        2:111,001,111,100,111 3:111,001,111,001,111 4:101,101,111,001,001 5:111,100,111,001,111 \
        6:111,100,111,101,111 7:111,001,001,001,001 8:111,101,111,101,111 9:111,101,111,001,111
        """
        return Dictionary(uniqueKeysWithValues: table.split(separator: " ").map {
            ($0.first!, $0.dropFirst(2).split(separator: ",").map(String.init))
        })
    }()

    /// Capitals, without accents: the form the lamps can show.
    static func plain(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).uppercased()
    }

    /// False for a name in letters the lamps do not have (Japanese, say); it is then set in type instead.
    static func canShow(_ text: String) -> Bool { plain(text).allSatisfy { wide[$0] != nil } }

    static func glyphs(_ text: String) -> [[UInt8]] { plain(text).map { wide[$0] ?? [0x7F, 0x41, 0x7F] } }
    static func width(_ text: String) -> Int { max(0, glyphs(text).reduce(-1) { $0 + $1.count + 1 }) }

    static func smallGlyphs(_ text: String) -> [[String]] { text.map { small[$0] ?? ["0"] } }
    static func smallWidth(_ text: String) -> Int { max(0, smallGlyphs(text).reduce(-1) { $0 + $1[0].count + 1 }) }

    /// Cuts `text` so it fits `room` lamps, ending it in two dots.
    static func fitted(_ text: String, room: Int) -> String {
        guard width(text) > room else { return text }
        var cut = plain(text)
        while !cut.isEmpty, width(cut + "..") > room { cut.removeLast() }
        return cut.trimmingCharacters(in: .whitespaces) + ".."
    }
}

/// Lamps gathered by colour and size, then drawn in one go. Later lamps cover earlier ones.
struct DotBoard {
    let pitch: CGFloat
    private var groups: [(colour: Color, path: Path)] = []

    init(pitch: CGFloat) { self.pitch = pitch }

    /// `radius` is a share of the pitch: .46 lit, about .3 off.
    mutating func fill(_ colour: Color, radius: CGFloat = 0.46, _ lamps: some Sequence<(Int, Int)>) {
        var path = Path()
        let r = pitch * radius
        for (x, y) in lamps {
            path.addEllipse(in: CGRect(x: (CGFloat(x) + 0.5) * pitch - r, y: (CGFloat(y) + 0.5) * pitch - r,
                                       width: 2 * r, height: 2 * r))
        }
        groups.append((colour, path))
    }

    /// The whole field, unlit.
    mutating func field(_ columns: Int, _ rows: Int, _ colour: Color = HW.lampOff, radius: CGFloat = 0.32) {
        guard columns > 0, rows > 0 else { return }
        fill(colour, radius: radius, (0 ..< rows).lazy.flatMap { y in (0 ..< columns).lazy.map { ($0, y) } })
    }

    mutating func text(_ text: String, x: Int, y: Int = 0, _ colour: Color) {
        var at = x, lamps: [(Int, Int)] = []
        for glyph in DotFont.glyphs(text) {
            for (i, bits) in glyph.enumerated() { for row in 0 ..< 7 where bits >> row & 1 == 1 { lamps.append((at + i, y + row)) } }
            at += glyph.count + 1
        }
        fill(colour, lamps)
    }

    mutating func small(_ text: String, x: Int, y: Int, _ colour: Color) {
        var at = x
        for glyph in DotFont.smallGlyphs(text) { picture(glyph, x: at, y: y, colour); at += glyph[0].count + 1 }
    }

    /// Rows of "0110".
    mutating func picture(_ rows: [String], x: Int, y: Int, _ colour: Color) {
        fill(colour, rows.enumerated().flatMap { j, row in row.enumerated().compactMap { $1 == "1" ? (x + $0, y + j) : nil } })
    }

    func draw(in context: inout GraphicsContext) {
        for g in groups { context.fill(g.path, with: .color(g.colour)) }
    }
}

/// A lit word or number.
struct DotText: View {
    let text: String
    var pitch: CGFloat = 2
    var colour: Color = HW.lamp
    /// The lamps behind it that are off.
    var ghosts = true

    var body: some View {
        let columns = DotFont.width(text)
        Canvas { context, _ in
            var board = DotBoard(pitch: pitch)
            if ghosts { board.field(columns, 7) }
            board.text(text, x: 0, colour)
            board.draw(in: &context)
        }
        .frame(width: CGFloat(columns) * pitch, height: 7 * pitch)
        .accessibilityLabel(text)
    }
}

/// The title screen: what is on show, in the colour of where it is, and how much of it.
struct DotTitle: View {
    let name: String
    var colour: Color = HW.lamp
    /// "18", then "/24" quieter.
    var count = ""
    var of = ""
    /// The whole name, for the tooltip, when `name` is only its last part.
    var full: String?
    private static let pitch: CGFloat = 2.6

    var body: some View {
        Group {
            if DotFont.canShow(name) {
                Canvas { context, size in
                    let n = Int(size.width / Self.pitch)
                    var board = DotBoard(pitch: Self.pitch)
                    board.field(n, 7)
                    let total = DotFont.width(of), shown = DotFont.width(count)
                    let totalX = n - total - 1, shownX = totalX - (total > 0 ? 1 : 0) - shown
                    board.text(DotFont.fitted(name, room: shownX - 5), x: 1, colour)
                    board.text(count, x: shownX, HW.lamp)
                    board.text(of, x: totalX, HW.lampDim)
                    board.draw(in: &context)
                }
            } else {
                HStack(spacing: 8) {
                    Text(name).font(Theme.Typography.mono(14, weight: 600)).foregroundStyle(colour).lineLimit(1)
                    Spacer(minLength: 8)
                    DotText(text: count + of, pitch: 2, colour: HW.lampDim)
                }
            }
        }
        .frame(height: 7 * Self.pitch)
        .padding(.horizontal, 9)
        .frame(height: 37)
        .screen(radius: 7)
        .hint(full ?? name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count.isEmpty ? name : "\(name), \(count)\(of.replacingOccurrences(of: "/", with: " of ")) clips")
        .accessibilityAddTraits(.isHeader)
    }
}

/// Small lamp pictures of the places footage lives.
enum DotDevice {
    case mac, drive, card, phone

    var rows: [String] {
        switch self {
        case .mac: ["011111110", "010000010", "010000010", "010000010", "011111110", "111111111"]
        case .drive: ["111111111", "100000001", "100000001", "100000101", "111111111"]
        case .card: ["0011111", "0110101", "1110101", "1000001", "1000001", "1111111"]
        case .phone: ["11111", "10001", "10001", "10001", "10001", "10101", "11111"]
        }
    }
}

struct DotPicture: View {
    let rows: [String]
    var pitch: CGFloat = 2.2
    let colour: Color

    var body: some View {
        Canvas { context, _ in
            var board = DotBoard(pitch: pitch)
            board.picture(rows, x: 0, y: 0, colour)
            board.draw(in: &context)
        }
        .frame(width: CGFloat(rows[0].count) * pitch, height: CGFloat(rows.count) * pitch)
        .accessibilityHidden(true)
    }
}

/// What fills a drive. Its own colour: footage only there. Beside another drive's colour: on both.
/// Grey: other files. Dark: free, or red when little is left.
struct UsageDots: View {
    let own: Double
    var shared: Double = 0
    var other: Double = 0
    let colour: Color
    var partner: Color = HW.place(.offline)
    var low = false
    /// Nil fills the width on offer.
    var columns: Int?
    /// A black slot round a whole bar, so its colours read on a row that is lit itself.
    private var slot: Bool { columns == nil }
    private var inset: CGFloat { slot ? 3 : 0 }
    private static let pitch: CGFloat = 3.6

    var body: some View {
        Canvas { context, size in
            let n = columns ?? Int((size.width - 2 * inset) / Self.pitch)
            let parts = DriveSpace.lamps([own, shared, other], columns: n, minimum: 2)
            let a = parts[0], b = a + parts[1], c = b + parts[2]
            if slot { context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(.black)) }
            context.translateBy(x: inset, y: inset)
            func lamps(_ xs: Range<Int>, _ rows: Range<Int> = 0 ..< 3) -> [(Int, Int)] { xs.flatMap { x in rows.map { (x, $0) } } }
            var board = DotBoard(pitch: Self.pitch)
            board.fill(low ? HW.lowFree : HW.lampTrack, radius: 0.3, lamps(c ..< max(c, n)))
            board.fill(HW.otherFiles, radius: 0.3, lamps(b ..< c))
            board.fill(colour, lamps(0 ..< a))
            // On both: the two lines run side by side, as they do on the map, after a dark column.
            let start = a > 0 && b - a > 1 ? a + 1 : a
            board.fill(colour, lamps(start ..< b, 0 ..< 1))
            board.fill(partner, lamps(start ..< b, 1 ..< 3))
            board.draw(in: &context)
        }
        .frame(width: columns.map { CGFloat($0) * Self.pitch }, height: 3 * Self.pitch + 2 * inset)
        .accessibilityHidden(true)
    }
}

/// How far a scan has got.
struct DotMeter: View {
    let value: Double
    let colour: Color

    var body: some View {
        Canvas { context, _ in
            let on = Int((min(1, max(0, value)) * 34).rounded())
            var board = DotBoard(pitch: 4)
            board.fill(HW.lampTrack, radius: 0.36, (on ..< 34).lazy.map { ($0 / 2, $0 % 2) })
            board.fill(colour, radius: 0.36, (0 ..< on).lazy.map { ($0 / 2, $0 % 2) })
            board.draw(in: &context)
        }
        .frame(width: 68, height: 8)
        .accessibilityLabel("\(Int(value * 100)) percent")
    }
}

// MARK: - The readout panel

/// Figures in lamps with their names engraved under them, and the timecode large across the top when the
/// clip has one. The lamps draw a little finer when the figures would not fit.
struct DotReadouts: View {
    let items: [Readouts.Item]
    /// Drawn above the figures: "00:00:01:22".
    var timecode: String?

    var body: some View {
        VStack(spacing: 0) {
            if let timecode {
                Canvas { context, size in
                    let columns = DotFont.width("00:00:00:00")
                    let pitch = min(4.8, size.width / CGFloat(columns)), n = Int(size.width / pitch)
                    var board = DotBoard(pitch: pitch)
                    context.translateBy(x: 0, y: (size.height - 7 * pitch) / 2)
                    board.field(n, 7)
                    board.text(timecode, x: 0, HW.lamp)
                    board.draw(in: &context)
                }
                .frame(height: 34)
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
                .accessibilityLabel("Timecode \(timecode)")
                Rectangle().fill(HW.screenEdge).frame(height: 1)
            }
            Canvas { context, size in figures(&context, size) }
                .frame(height: 51)
                .accessibilityElement()
                .accessibilityLabel(items.map { "\($0.label) \($0.value)" }.joined(separator: ", "))
        }
        .screen(radius: 8)
    }

    private func figures(_ context: inout GraphicsContext, _ size: CGSize) {
        let inset: CGFloat = 8, width = size.width - 2 * inset
        func label(_ item: Readouts.Item) -> GraphicsContext.ResolvedText {
            context.resolve(Text(item.label.uppercased()).font(Theme.Typography.mono(9.5)).tracking(0.95)
                .foregroundStyle(HW.ink2))
        }
        let labels = items.map(label)
        // The coarsest lamps at which every figure, and the name under it, has its own room.
        var pitch: CGFloat = 2.2, need: [Int] = [], columns = 0
        while true {
            columns = Int(width / pitch)
            need = zip(items, labels).map { item, text in
                max(DotFont.width(item.value), Int((text.measure(in: size).width / pitch).rounded(.up)))
            }
            if need.reduce(0, +) + 3 * need.count <= columns || pitch <= 1.5 { break }
            pitch -= 0.1
        }
        let gap = max(3, CGFloat(columns - need.reduce(0, +)) / CGFloat(max(1, items.count)))
        var board = DotBoard(pitch: pitch)
        board.field(columns, 7)
        var x: CGFloat = 0
        for (i, item) in items.enumerated() {
            let at = Int(x.rounded()), left = inset + CGFloat(at) * pitch
            board.text(item.value, x: at, item.tone == .warn ? HW.amber : item.tone == .mute ? HW.lampDim : HW.lamp)
            context.draw(labels[i], at: CGPoint(x: left, y: 37), anchor: .leading)
            if i > 0 {
                context.fill(Path(CGRect(x: left - gap / 2 * pitch, y: 0, width: 1, height: size.height)),
                             with: .color(HW.screenEdge))
            }
            x += CGFloat(need[i]) + gap
        }
        context.translateBy(x: inset, y: 10)
        board.draw(in: &context)
    }
}

// MARK: - The time ruler

/// Time in lamps: the baseline fills as the clip plays, the light-blue column is the playhead. Dragging
/// scrubs a loaded clip: `scrub` hears every frame passed, `seek` the one it is let go on.
struct DotRuler: View {
    let frames: Int
    let fps: Double
    let position: Int
    /// Nil when nothing is loaded: the ruler is then a readout, not a control.
    var scrub: ((Int) -> Void)?
    var seek: ((Int) -> Void)?
    /// The marked part, between two brackets, and what a dragged bracket sets (frame, and whether it is the in point).
    var part: ClosedRange<Int>?
    var mark: ((Int, Bool) -> Void)?
    @State private var drag: Int?
    private enum Hold { case head, start, end }
    @State private var hold: Hold?
    private static let pitch: CGFloat = 2.4

    var body: some View {
        let last = max(1, frames - 1)
        let shown = min(drag ?? position, last)
        GeometryReader { g in
            Canvas { context, size in draw(&context, size, at: Double(shown) / Double(last), part: held(shown)) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { d in
                        guard seek != nil else { return }
                        let frame = Int((min(max(d.location.x / g.size.width, 0), 1) * CGFloat(last)).rounded())
                        let held = hold ?? grab(d.startLocation.x, width: g.size.width, shown: position)
                        hold = held
                        let to = switch held {
                        case .head: frame
                        case .start: min(frame, max(0, (part?.upperBound ?? last) - 1))
                        case .end: max(frame, min(last, (part?.lowerBound ?? 0) + 1))
                        }
                        drag = to
                        scrub?(to)
                    }
                    .onEnded { _ in
                        if let target = drag {
                            if let hold, hold != .head { mark?(target, hold == .start) }
                            seek?(target)
                        }
                        drag = nil
                        hold = nil
                    })
        }
        .frame(height: 34)
        .padding(.horizontal, 9)
        .padding(.top, 6)
        .frame(height: 46, alignment: .top)
        .screen(radius: 7)
        .hint(seek == nil ? "Press play to load the clip and scrub" : part == nil ? "Drag to scrub. I and O mark an in and an out point" : "Drag to scrub, or drag a bracket to change where the clip starts or ends")
        .accessibilityElement()
        .accessibilityLabel("Position in clip")
        .accessibilityValue(InspectorFormat.timecode(frame: shown, fps: fps)
                            + (part.map { ", marked from \(InspectorFormat.timecode(frame: $0.lowerBound, fps: fps)) to \(InspectorFormat.timecode(frame: $0.upperBound, fps: fps))" } ?? ""))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1 : -1
            seek?(min(max(position + step, 0), last))
        }
    }

    /// A press on a bracket takes it, unless the playhead is nearer.
    private func grab(_ x: CGFloat, width: CGFloat, shown: Int) -> Hold {
        guard let part, mark != nil else { return .head }
        func away(_ f: Int) -> CGFloat { abs(CGFloat(f) / CGFloat(max(1, frames - 1)) * width - x) }
        let a = away(part.lowerBound), b = away(part.upperBound), near = min(a, b)
        return near <= 9 && near < away(shown) ? (a < b ? .start : .end) : .head
    }

    /// The part as it will be when a bracket being dragged is let go.
    private func held(_ frame: Int) -> ClosedRange<Int>? {
        guard let part else { return nil }
        switch hold {
        case .start: return min(frame, part.upperBound) ... part.upperBound
        case .end: return part.lowerBound ... max(frame, part.lowerBound)
        default: return part
        }
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, at fraction: Double, part: ClosedRange<Int>?) {
        let n = Int(size.width / Self.pitch)
        let seconds = Double(max(1, frames)) / max(1, fps)
        guard n > 20 else { return }
        let head = Int((fraction * Double(n - 1)).rounded()), per = Double(n - 1) / seconds
        func column(_ f: Int) -> Int { Int((Double(f) / Double(max(1, frames - 1)) * Double(n - 1)).rounded()) }
        let inside = part.map { column($0.lowerBound) ... max(column($0.lowerBound), column($0.upperBound)) } ?? 0 ... (n - 1)
        // Ticks inside a second only while there is room for them, labels never closer than 13 lamps.
        let sub = [4.0, 2, 1].first { per / $0 >= 3 } ?? 1
        var every = 1.0
        for step in [1.0, 2, 5, 10, 20, 30, 60, 120, 300, 600, 1200, 3600] { every = step; if step * per >= 13 { break } }
        var board = DotBoard(pitch: Self.pitch)
        board.field(n, 8)
        board.fill(HW.lampTrack, radius: 0.42, (0 ..< n).lazy.map { ($0, 7) })
        if part != nil { board.fill(HW.lampDim, radius: 0.42, inside.lazy.map { ($0, 7) }) }
        if head >= inside.lowerBound {
            board.fill(HW.lamp, radius: 0.42, (inside.lowerBound ... min(head, inside.upperBound)).lazy.map { ($0, 7) })
        }
        var done: [(Int, Int)] = [], ahead: [(Int, Int)] = [], outside: [(Int, Int)] = []
        var tick = 0, lastColumn = -3
        while Double(tick) / sub <= seconds + 0.001 {
            let t = Double(tick) / sub, column = min(n - 1, Int((t * per).rounded()))
            let whole = tick % Int(sub) == 0, major = whole && t.truncatingRemainder(dividingBy: every) == 0
            if major || column - lastColumn >= 2 {
                let height = major ? 5 : whole || tick % Int(sub) * 2 == Int(sub) ? 3 : 2
                for y in 1 ..< height { if !inside.contains(column) { outside.append((column, 7 - y)) } else if column <= head { done.append((column, 7 - y)) } else { ahead.append((column, 7 - y)) } }
                lastColumn = column
            }
            if major {
                let text = String(Int(t)), w = DotFont.smallWidth(text)
                board.small(text, x: max(0, min(n - w, column - w / 2)), y: 9, HW.lampDim)
            }
            tick += 1
        }
        board.fill(HW.lampDim, ahead)
        board.fill(HW.lamp, done)
        if part != nil {
            board.fill(HW.lampTrack, outside)
            let (a, b) = (inside.lowerBound, inside.upperBound)
            board.fill(HW.lamp, (0 ..< 8).flatMap { [(a, $0), (b, $0)] } + (1 ..< 4).flatMap { [(a + $0, 0), (b - $0, 0), (a + $0, 7), (b - $0, 7)] }
                .filter { (0 ..< n).contains($0.0) })
        }
        board.fill(HW.time, (0 ..< 8).map { (head, $0) } + [(-2, 0), (-1, 0), (1, 0), (2, 0), (-1, 1), (1, 1)]
            .map { (head + $0.0, $0.1) }.filter { (0 ..< n).contains($0.0) })
        board.draw(in: &context)
    }
}

// MARK: - Sliders

/// A value as a bar of lamps, lit from where it rests to where it is set, with a white handle. Press or drag
/// anywhere along it; a double-click puts it back.
struct LampSlider: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    /// Where the value rests: the bar is lit from here.
    let origin: Double
    let step: Double
    /// What the value reads, for VoiceOver.
    let text: String
    /// What each end does to the picture, where that is a colour.
    var ends: (Color, Color)?
    let reset: () -> Void
    let set: (Double) -> Void
    @State private var ignoring = false
    @State private var dragging = false
    @State private var lastPress = (at: Date.distantPast, x: CGFloat.zero)
    @Environment(\.isEnabled) private var enabled
    private static let pitch: CGFloat = 3.2, handle: CGFloat = 5

    private func share(_ v: Double) -> Double {
        min(1, max(0, (v - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }

    var body: some View {
        GeometryReader { g in
            Canvas { context, size in draw(&context, size) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { d in
                        if !dragging {
                            dragging = true
                            let x = d.startLocation.x
                            if Date().timeIntervalSince(lastPress.at) < NSEvent.doubleClickInterval, abs(x - lastPress.x) < 5 {
                                ignoring = true
                                reset()
                            }
                            lastPress = (Date(), x)
                        }
                        guard !ignoring else { return }
                        let at = min(1, max(0, (d.location.x - Self.handle / 2) / max(1, g.size.width - Self.handle)))
                        let v = range.lowerBound + at * (range.upperBound - range.lowerBound)
                        set(min(range.upperBound, max(range.lowerBound, (v / step).rounded() * step)))
                    }
                    .onEnded { _ in dragging = false; ignoring = false })
        }
        .frame(height: 20)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { direction in
            let by = max(step, (range.upperBound - range.lowerBound) / 100)
            set(min(range.upperBound, max(range.lowerBound, value + (direction == .increment ? by : -by))))
        }
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let n = Int(size.width / Self.pitch)
        guard n > 2 else { return }
        let head = share(value) * Double(n - 1), rest = share(origin) * Double(n - 1)
        let lit = Int(min(head, rest).rounded()) ... Int(max(head, rest).rounded())
        let moved = abs(value - origin) > step / 2
        func column(_ x: Int) -> [(Int, Int)] { (0 ..< 2).map { (x, $0) } }
        var board = DotBoard(pitch: Self.pitch)
        if let ends {
            for x in 0 ..< n {
                let f = Double(x) / Double(n - 1) * 2 - 1
                board.fill((f < 0 ? ends.0 : ends.1).opacity((moved && lit.contains(x) ? 0.5 : 0.14) + 0.5 * abs(f)),
                           radius: 0.38, column(x))
            }
        } else {
            board.fill(HW.lampTrack, radius: 0.34, (0 ..< n).flatMap(column))
            if moved { board.fill(HW.lamp, radius: 0.42, lit.flatMap(column)) }
        }
        // A mark over the resting place, so "nothing done" can be found again by eye.
        let restX = CGFloat(share(origin)) * (size.width - Self.handle) + Self.handle / 2
        context.fill(Path(CGRect(x: restX - 0.5, y: 1, width: 1, height: 4)), with: .color(HW.lampDim))
        context.drawLayer { layer in
            layer.translateBy(x: 0, y: size.height / 2 - Self.pitch)
            board.draw(in: &layer)
        }
        let x = CGFloat(share(value)) * (size.width - Self.handle)
        let bar = Path(roundedRect: CGRect(x: x, y: 2, width: Self.handle, height: size.height - 4), cornerRadius: 2)
        context.fill(Path(CGRect(x: x - 2, y: 2, width: Self.handle + 4, height: size.height - 4)), with: .color(HW.screen))
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .white.opacity(dragging ? 0.8 : 0.35), radius: dragging ? 5 : 3))
            layer.fill(bar, with: .color(HW.lamp))
        }
    }
}

// MARK: - The view picker

/// GRID, LIST, CAL: the word, a divider and a picture of the view. The lit part of the divider slides.
struct DotViewPicker: View {
    @Binding var mode: ViewMode
    /// A phone has no calendar: that stop is gone there, and Calendar reads as List, which is what shows.
    var calendar = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let slot = 26
    private static let pitch: CGFloat = 2.2
    private static let pictures: [String: [String]] = [
        "GRID": ["110110110", "110110110", "000000000", "110110110", "110110110"],
        "LIST": ["101111111", "000000000", "101111111", "000000000", "101111111"],
        "CAL": ["111111111", "100000001", "101010101", "100010101", "111111111"],
    ]

    private var order: [ViewMode] { calendar ? [.grid, .list, .calendar] : [.grid, .list] }
    private static func word(_ m: ViewMode) -> String { m == .calendar ? "CAL" : m.rawValue.uppercased() }

    var body: some View {
        let current = !calendar && mode == .calendar ? ViewMode.list : mode
        let index = order.firstIndex(of: current) ?? 0
        let width = CGFloat(Self.slot) * Self.pitch
        Face(position: Double(index), words: order.map(Self.word))
            .animation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.24), value: index)
            .frame(width: width * CGFloat(order.count), height: 14 * Self.pitch)
            .overlay {
                HStack(spacing: 0) {
                    ForEach(order, id: \.self) { m in
                        Button { mode = m } label: { Color.clear.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .frame(width: width)
                            .hint(m.rawValue)
                            .accessibilityLabel(m.rawValue)
                            .accessibilityAddTraits(m == current ? .isSelected : [])
                    }
                }
                .padding(.vertical, -6)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .screen(radius: 7)
            .fixedSize()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("View")
    }

    private struct Face: View, Animatable {
        var position: Double
        let words: [String]
        var animatableData: Double {
            get { position }
            set { position = newValue }
        }

        var body: some View {
            Canvas { context, _ in
                let n = words.count * slot, lit = Int(position.rounded()), bar = Int((position * Double(slot)).rounded())
                var board = DotBoard(pitch: pitch)
                board.field(n, 14, radius: 0.3)
                for (i, word) in words.enumerated() {
                    let ink = i == lit ? HW.lamp : HW.lampDim
                    board.small(word, x: i * slot + (slot - DotFont.smallWidth(word) + 1) / 2, y: 0, ink)
                    board.picture(pictures[word] ?? [], x: i * slot + (slot - 9) / 2, y: 9, ink)
                }
                board.fill(HW.lampTrack, radius: 0.4, (2 ..< n - 2).lazy.map { ($0, 7) })
                board.fill(HW.lamp, (3 ..< slot - 3).lazy.map { (bar + $0, 7) })
                board.draw(in: &context)
            }
        }
    }
}
