import Foundation
import MCRAWCore
import SwiftUI

// MARK: - Places
//
// Where footage lives: the colour each drive and phone was given, how full it is, and which clips are on one
// drive only.

/// The two rows under a chosen drive: what is nowhere else, and what another drive holds too.
enum CopyFilter: String, Codable { case only, also }

extension LibraryModel {
    private static let lineColoursKey = "lineColours"

    static func savedLineColours() -> [String: HW.Place] {
        (UserDefaults.standard.dictionary(forKey: lineColoursKey) as? [String: Int] ?? [:]).compactMapValues(HW.Place.init)
    }

    /// Gives every drive that has none the next free colour, this Mac first, and remembers it: a drive keeps
    /// its colour however often it is unplugged. Purple is the phones'.
    func assignLineColours() {
        let names = volumes.map(\.name) + uncataloguedVolumes
        var given = lineColours
        for name in names.sorted(by: { a, b in a == Sidebar.bootVolume && b != Sidebar.bootVolume }) where given[name] == nil {
            let palette = HW.Place.choices.filter { $0 != .purple }
            let used = given.filter { names.contains($0.key) }.values
            given[name] = palette.min { a, b in
                (used.filter { $0 == a }.count, a.rawValue) < (used.filter { $0 == b }.count, b.rawValue)
            }
        }
        if given != lineColours { saveLineColours(given) }
    }

    /// `place` is a volume's name, or a phone's serial.
    func setLineColour(_ colour: HW.Place, for place: String) {
        var given = lineColours
        given[place] = colour
        saveLineColours(given)
    }

    private func saveLineColours(_ given: [String: HW.Place]) {
        lineColours = given
        guard !AppSnapshot.active else { return }
        UserDefaults.standard.set(given.mapValues(\.rawValue), forKey: Self.lineColoursKey)
    }

    /// This Mac, then the drives that are connected, then those that are not.
    var drivesInOrder: [VolumeRow] {
        func rank(_ v: VolumeRow) -> Int { v.name == Sidebar.bootVolume ? 0 : isOffline(v.name) ? 2 : 1 }
        return volumes.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// "212 GB", "94 GB", "3.1 GB": a drive's space needs no decimals once it is past ten.
    func roundBytes(_ b: Int64) -> String {
        let gb = Double(b) / 1_000_000_000
        return gb < 10 ? bytes(b) : gb < 1000 ? "\(Int(gb.rounded())) GB" : String(format: "%.1f TB", gb / 1000)
    }

    /// A drive that is not connected reads grey, whatever its colour.
    func lineColour(_ volume: String) -> Color {
        HW.place(isOffline(volume) ? .offline : lineColours[volume] ?? .blue)
    }

    func phoneLineColour(_ serial: String) -> Color { HW.place(lineColours[phoneKey(serial)] ?? .purple) }

    /// What preferences and receipts call a phone: its own serial, the same on the cable and over Wi-Fi.
    func phoneKey(_ serial: String) -> String { offloadDevices.first { $0.serial == serial }?.key ?? serial }

    func refreshDriveSpace() {
        let names = volumes.map(\.name).filter { !isOffline($0) } + uncataloguedVolumes
        Task { @MainActor in
            let found = await Task.detached(priority: .utility) {
                names.reduce(into: [String: DriveSpace]()) { $0[$1] = DriveSpace.read(volume: $1) }
            }.value
            for (name, space) in found where driveSpace[name] != space { driveSpace[name] = space }
        }
    }

    /// What is on a phone, split into what the library lacks and what it already has.
    struct PhoneShares {
        var new = 0, known = 0
        /// The drive that holds most of what is already copied.
        var drive: String?
    }

    func phoneShares(_ serial: String) -> PhoneShares? {
        guard let files = phoneClipFiles[serial] else { return nil }
        var shares = PhoneShares(), ids: Set<Int64> = []
        for f in files {
            if let id = localByNameSize["\(f.name)|\(f.size)"] { shares.known += 1; ids.insert(id) } else { shares.new += 1 }
        }
        if !ids.isEmpty {
            let counts = Dictionary(grouping: allClips.lazy.filter { ids.contains($0.id) }, by: \.volume).mapValues(\.count)
            shares.drive = counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        }
        return shares
    }

    /// The drive phone footage is copied to, when its folder is on one the library knows.
    var destinationVolume: String? {
        volumeName(forFolder: offloadDestination) ?? Sidebar.bootVolume
    }

    func toggleCopies(_ filter: CopyFilter) {
        filterCopies = filterCopies == filter ? nil : filter
        applyFilters()
    }
}

// MARK: - Line dots

/// The drives a clip is on, as dots in their colours. Hollow: that drive is not connected.
struct LineDots: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    var size: CGFloat = 9

    var body: some View {
        HStack(spacing: 3) {
            ForEach([clip.volume] + model.places.others(clip.id), id: \.self) { volume in
                LineDot(colour: model.lineColour(volume), hollow: model.isOffline(volume), size: size)
            }
        }
        .accessibilityHidden(true)
    }
}

struct LineDot: View {
    let colour: Color
    var hollow = false
    var size: CGFloat = 9

    var body: some View {
        Group {
            if hollow { Circle().strokeBorder(colour, lineWidth: 2) } else { Circle().fill(colour) }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - The line map

/// Where the lines start and end: each row of Locations, the sidebar's scrolling part and the inspector.
struct LinePins: PreferenceKey {
    static let viewport = "#viewport", inspector = "#inspector"
    static let look = "#look"
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    func linePin(_ key: String) -> some View {
        transformAnchorPreference(key: LinePins.self, value: .bounds) { $0[key] = $1 }
    }
}

/// The coloured lines: from each place, up the left edge and along under the title, to the clips. A line is
/// lit when its clips are in the view; the selected clip's runs on to the panel that shows it.
struct LineMap: View {
    @ObservedObject var model: LibraryModel
    let pins: [String: CGRect]

    private struct Line {
        let key: String
        let colour: Color
        var lit = false, offline = false, carries = false
        /// A card or a phone that has no clips in the library has a ring in its own colour, and no line.
        var runs = true
    }

    private var lines: [Line] {
        let phone = model.selectedPhone
        var shown: Set<String> = []
        if phone == nil, model.pendingDrive == nil, model.mode != .calendar {
            shown = Set(model.selectedClips.map(\.volume))
            if shown.isEmpty, let one = model.selectedClip { shown = [one.volume] }
        }
        return model.drivesInOrder.map { v in
            Line(key: v.name, colour: model.lineColour(v.name),
                 lit: phone == nil && model.pendingDrive == nil && model.drivesInView.contains(v.name),
                 offline: model.isOffline(v.name), carries: shown.contains(v.name), runs: phone == nil)
        } + model.usablePhones.map { d in
            Line(key: d.serial, colour: model.phoneLineColour(d.serial), lit: true, runs: phone == d.serial)
        } + model.uncataloguedVolumes.map { Line(key: $0, colour: model.lineColour($0), runs: false) }
    }

    var body: some View {
        Canvas { context, size in
            guard let view = pins[LinePins.viewport], let right = pins[LinePins.inspector]?.minX else { return }
            let all = lines
            // Five lanes fit the edge: the ones in use first. The rest keep their station.
            let running = all.indices.filter { all[$0].runs && pins[all[$0].key] != nil }
            let chosen = running.sorted { (all[$0].lit ? 0 : 1, $0) < (all[$1].lit ? 0 : 1, $1) }.prefix(5).sorted()
            let step: CGFloat = chosen.count > 4 ? 5 : 7
            let base = Theme.Layout.toolbarHeight - 5
            for (lane, i) in chosen.enumerated() {
                let line = all[i]
                guard let row = pins[line.key] else { continue }
                let y = row.minY + 17, x = 27 - CGFloat(lane) * step, top = base - CGFloat(lane) * step
                let end = line.carries ? size.width : right - 12
                var path = Path()
                if y > view.maxY - 4 || y < view.minY + 4 {
                    // Its row is scrolled away: the line comes from that edge.
                    path.move(to: CGPoint(x: x, y: min(max(y, view.minY), view.maxY)))
                } else {
                    path.move(to: CGPoint(x: row.minX, y: y))
                    path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x, y: y - 10), radius: 6)
                }
                path.addArc(tangent1End: CGPoint(x: x, y: top), tangent2End: CGPoint(x: x + 10, y: top), radius: 6)
                path.addLine(to: CGPoint(x: end, y: top))
                let colour = line.lit ? line.colour : HW.lineOff
                context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: 4, dash: line.offline ? [7, 4] : []))
                if line.carries { station(&context, right + 17, top, radius: 4) } else if model.selectedPhone == nil {
                    context.fill(Path(ellipseIn: CGRect(x: end - 2, y: top - 2, width: 4, height: 4)), with: .color(colour))
                }
                if model.selectedPhone != nil {
                    // The phone's line meets the line of the drive its footage goes to.
                    var on = Path()
                    on.move(to: CGPoint(x: end, y: top)); on.addLine(to: CGPoint(x: right, y: top))
                    context.stroke(on, with: .color(colour), lineWidth: 4)
                    on = Path()
                    on.move(to: CGPoint(x: right, y: top)); on.addLine(to: CGPoint(x: size.width, y: top))
                    context.stroke(on, with: .color(model.destinationVolume.map(model.lineColour) ?? HW.lineOff), lineWidth: 4)
                    station(&context, right, top, radius: 5)
                }
            }
            for line in all {
                guard let row = pins[line.key], row.minY + 17 > view.minY + 4, row.minY + 17 < view.maxY - 4 else { continue }
                let at = CGPoint(x: row.minX, y: row.minY + 17)
                let solid = line.runs && !line.offline
                let dot = Path(ellipseIn: CGRect(x: at.x - 4.2, y: at.y - 4.2, width: 8.4, height: 8.4))
                context.fill(dot, with: .color(solid ? .white : HW.lineRing))
                context.stroke(dot, with: .color(solid ? HW.lineRing : line.colour), lineWidth: 2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func station(_ context: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, radius: CGFloat) {
        let dot = Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        context.fill(dot, with: .color(.white))
        context.stroke(dot, with: .color(HW.lineRing), lineWidth: 2)
    }
}
