import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The calendar: an index, not a heatmap
//
// Aperture's `03-calendar.html`: each shooting day shows its count as a 26 pt mono figure and the volume
// it lives on; days with nothing shot are flat. The picked day is framed in **white** with crop marks,
// because picking a day is navigation — orange is for the clip. A drawer under the month shows the picked
// day's clips at true aspect; the only orange on the screen is a selected clip among them. Nothing scrolls
// under the chrome here, so the OSD and the status capsule are the solid twin of the Smoke.
//
// The inspector's column stays the day's (as before): its figures, its ledger and the month's other
// shooting days, drawn as instruments.

/// The calendar's literals (`.cal`, `.days`, `.day`, `.drawer`, `.strip`).
enum CalendarMetrics {
    static let titleLine: CGFloat = 38
    /// `.cal{padding:54px 8px 0}`
    static let side: CGFloat = 8
    static let weekLead: CGFloat = 10
    /// `.days{grid-auto-rows:108px;gap:3px}`
    static let gap: CGFloat = 3
    static let cellHeight: CGFloat = 108
    static let padV: CGFloat = 9
    static let padH: CGFloat = 10
    /// `.drawer{bottom:58px;height:218px}`, `.strip{height:150px}`
    static let drawerHeight: CGFloat = 218
    static let drawerBottom: CGFloat = 58
    static let stripHeight: CGFloat = 150
    /// How many of the day's clips the drawer lays out before "+N · open in Grid".
    static let stripMax = 24
    /// The day detail column.
    static let detailSide: CGFloat = 20
    static let otherDaysMax = 12

    /// `.day` grounds, on the black browser.
    static let dayEmpty = Color(nsColor: Theme.color("#0b0b0c"))
    static let dayEmptyHover = Color(nsColor: Theme.color("#121316"))
    static let dayHas = Color(nsColor: Theme.color("#161719"))
    static let dayHasHover = Color(nsColor: Theme.color("#1e1f23"))
    static let dayPicked = Color(nsColor: Theme.color("#202125"))
    static let dayKeyEdge = Color(nsColor: Theme.color("#2c2e33"))
}

@MainActor
enum CalendarFormat {
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(pattern)
        return f
    }

    private static func fixed(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.dateFormat = pattern
        return f
    }

    /// "November 2026"
    static let month = formatter("MMMMyyyy")
    /// "November"
    static let monthName = fixed("MMMM")
    static let year = fixed("yyyy")
    /// "DEC 2025" in the OSD
    static let monthShort = fixed("MMM yyyy")
    /// "Saturday · 21 November 2026"
    static let heading = fixed("EEEE · d MMMM yyyy")
    /// "Saturday"
    static let weekday = fixed("EEEE")
    /// "21 November 2026"
    static let dayMonthYear = fixed("d MMMM yyyy")
    /// "Tue 17 Nov"
    static let short = fixed("EEE d MMM")
    /// "Dec 1", for the days of the next and previous month
    static let outside = fixed("MMM d")
    static let hm = fixed("HH:mm")
    static let hms = fixed("HH:mm:ss")
}

/// The clips grouped by the day they were shot, keyed by the start of that day.
struct ShootingDays {
    let byDay: [Date: [Clip]]

    init(_ clips: [Clip]) {
        let cal = Calendar.current
        var out: [Date: [Clip]] = [:]
        for clip in clips {
            guard let t = clip.shotAt else { continue }
            out[cal.startOfDay(for: Date(timeIntervalSince1970: t)), default: []].append(clip)
        }
        byDay = out.mapValues { $0.sorted { ($0.shotAt ?? 0) < ($1.shotAt ?? 0) } }
    }

    func clips(on day: Date) -> [Clip] { byDay[Calendar.current.startOfDay(for: day)] ?? [] }

    func inMonth(_ month: Date) -> [Date: [Clip]] {
        let cal = Calendar.current
        return byDay.filter { cal.isDate($0.key, equalTo: month, toGranularity: .month) }
    }

    /// The lenses a day was shot on: "23 · 117 mm".
    static func lenses(_ clips: [Clip]) -> String? {
        let mm = Array(Set(clips.compactMap(\.lensMM).map { Int($0.rounded()) })).sorted()
        guard !mm.isEmpty else { return nil }
        let shown = mm.prefix(3).map(String.init).joined(separator: " · ")
        return shown + (mm.count > 3 ? " +" : "") + " mm"
    }

    /// Where a day's clips live: "VAULT", or "2 VOLUMES".
    @MainActor static func source(_ clips: [Clip], model: LibraryModel) -> String {
        let volumes = Array(Set(clips.map(\.volume))).sorted()
        return volumes.count == 1 ? model.displayVolume(volumes[0]) : "\(volumes.count) volumes"
    }
}

// MARK: - Month

struct CalendarView: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.chromeInsets) private var insets

    private var calendar: Calendar { Calendar.current }

    /// The weeks that hold the month: from the week of its first day to the week of its last, in the
    /// calendar's own first weekday, so the header cannot disagree with the offsets.
    private var cells: [(date: Date, inMonth: Bool)] {
        let first = model.calendarMonth
        guard let length = calendar.range(of: .day, in: .month, for: first)?.count else { return [] }
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let count = Int((Double(lead + length) / 7).rounded(.up)) * 7
        return (0 ..< count).compactMap { i in
            calendar.date(byAdding: .day, value: i - lead, to: first).map { ($0, i >= lead && i < lead + length) }
        }
    }

    private var weekdays: [String] {
        let symbols = calendar.shortWeekdaySymbols
        let start = calendar.firstWeekday - 1
        return (0 ..< 7).map { symbols[(start + $0) % 7].uppercased() }
    }

    var body: some View {
        let days = ShootingDays(model.dayScope)
        let monthDays = days.inMonth(model.calendarMonth)
        let cells = cells
        let rows = max(1, cells.count / 7)
        let picked = model.filterDay.map { calendar.startOfDay(for: $0) }
        VStack(spacing: 0) {
            head(monthDays)

            // `.wk`
            HStack(spacing: CalendarMetrics.gap) {
                ForEach(weekdays, id: \.self) { d in
                    MonoLabel(text: d, size: 9.5, tracking: 0.12)
                        .padding(.leading, CalendarMetrics.weekLead)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 22)

            // `.days`: 108 pt rows when they fit; a six-week month or a short window shares the height.
            GeometryReader { g in
                let height = min(CalendarMetrics.cellHeight,
                                 (g.size.height - CalendarMetrics.gap * CGFloat(rows - 1)) / CGFloat(rows))
                VStack(spacing: CalendarMetrics.gap) {
                    ForEach(0 ..< rows, id: \.self) { r in
                        HStack(spacing: CalendarMetrics.gap) {
                            ForEach(0 ..< 7, id: \.self) { c in
                                let cell = cells[r * 7 + c]
                                DayCell(date: cell.date, inMonth: cell.inMonth,
                                        clips: cell.inMonth ? days.clips(on: cell.date) : [],
                                        picked: cell.inMonth && picked == calendar.startOfDay(for: cell.date),
                                        model: model)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: max(0, height))
                            }
                        }
                    }
                }
            }

            DayDrawer(model: model, day: picked, clips: picked.map { days.clips(on: $0) } ?? [],
                      month: monthDays)
                .frame(height: CalendarMetrics.drawerHeight)
                .padding(.top, 10)
        }
        .padding(.horizontal, CalendarMetrics.side)
        .padding(.top, insets.top)
        .padding(.bottom, CalendarMetrics.drawerBottom)
        .background(Theme.Surface.matte)
        .onAppear {
            // A day picked elsewhere (a saved view) opens its month.
            if let day = model.filterDay, !calendar.isDate(day, equalTo: model.calendarMonth, toGranularity: .month) {
                model.calendarMonth = LibraryModel.monthStart(day)
            }
        }
    }

    /// `.cal-head`: the month in SF Pro Display, its sums in mono, and the key.
    private func head(_ monthDays: [Date: [Clip]]) -> some View {
        let n = monthDays.values.reduce(0) { $0 + $1.count }
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            (Text(CalendarFormat.monthName.string(from: model.calendarMonth) + " ")
             + Text(CalendarFormat.year.string(from: model.calendarMonth)).foregroundStyle(Theme.Text.tertiary).fontWeight(.medium))
                .font(Theme.Typography.display(20))
                .tracking(Theme.Typography.tracking(-0.015, size: 20))
                .foregroundStyle(Theme.Text.primary)
            (Text("\(monthDays.count)").foregroundStyle(Theme.Text.primary)
             + Text(" SHOOTING DAY\(monthDays.count == 1 ? "" : "S") · ")
             + Text(n.formatted()).foregroundStyle(Theme.Text.primary)
             + Text(" CLIP\(n == 1 ? "" : "S")"))
                .font(Theme.Typography.mono(10.5))
                .tracking(Theme.Typography.tracking(0.08, size: 10.5))
                .foregroundStyle(Theme.Text.tertiary)
            Spacer(minLength: 8)
            HStack(spacing: 14) {
                key(CalendarMetrics.dayHas, "SHOT")
                key(CalendarMetrics.dayEmpty, "NOTHING SHOT")
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .frame(height: CalendarMetrics.titleLine)
    }

    private func key(_ fill: Color, _ label: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(fill)
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(CalendarMetrics.dayKeyEdge, lineWidth: 1))
                .frame(width: 10, height: 10)
            MonoLabel(text: label, size: 9.5, tracking: 0.1)
        }
    }
}

/// `.day`: flat when nothing was shot; raised, with its count and its volume, when something was. The
/// picked day takes a white frame and crop marks.
private struct DayCell: View {
    let date: Date
    let inMonth: Bool
    let clips: [Clip]
    let picked: Bool
    @ObservedObject var model: LibraryModel
    @State private var hover = false

    private var number: String { "\(Calendar.current.component(.day, from: date))" }
    private var today: Bool { Calendar.current.isDateInToday(date) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        let has = !clips.isEmpty
        let offline = clips.first { model.isOffline($0) }?.volume
        ZStack(alignment: .topLeading) {
            shape.fill(!inMonth ? .clear
                       : picked ? CalendarMetrics.dayPicked
                       : has ? (hover ? CalendarMetrics.dayHasHover : CalendarMetrics.dayHas)
                       : (hover ? CalendarMetrics.dayEmptyHover : CalendarMetrics.dayEmpty))
            if !inMonth {
                Text(CalendarFormat.outside.string(from: date))
                    .font(Theme.Typography.mono(11))
                    .foregroundStyle(Theme.Text.tertiary.opacity(0.45))
                    .padding(.vertical, CalendarMetrics.padV).padding(.horizontal, CalendarMetrics.padH)
            } else {
                HStack(spacing: 6) {
                    Text(number)
                        .font(Theme.Typography.mono(22, weight: Theme.Typography.weightMedium))
                        .tracking(Theme.Typography.tracking(-0.02, size: 22))
                        .foregroundStyle(has || today ? Theme.Text.primary : Theme.Text.tertiary)
                    if today {
                        MonoLabel(text: "Today", size: 9, tracking: 0.1, ink: Theme.Text.secondary)
                    }
                }
                .padding(.vertical, CalendarMetrics.padV).padding(.horizontal, CalendarMetrics.padH)
                if has {
                    GeometryReader { g in
                        let compact = g.size.width < 100 || g.size.height < 70
                        // `.src`: where the day lives; amber when its disk is unplugged.
                        if !compact {
                            HStack(spacing: 5) {
                                LED(state: offline != nil ? .warn : .ok, size: 6)
                                MonoLabel(text: offline ?? ShootingDays.source(clips, model: model), size: 9,
                                          tracking: 0.1, ink: offline != nil ? Theme.Status.warning : Theme.Text.tertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.top, 10).padding(.trailing, 10)
                            .padding(.leading, 28)
                        }
                        // `.ct`: the count supports the date; the date is the larger figure.
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text("\(clips.count)")
                                .font(Theme.Typography.mono(compact ? 12 : 14, weight: Theme.Typography.weightMedium))
                                .tracking(Theme.Typography.tracking(-0.01, size: compact ? 12 : 14))
                                .foregroundStyle(Theme.Text.secondary)
                            if !compact {
                                MonoLabel(text: clips.count == 1 ? "clip" : "clips", size: 9, tracking: 0.12)
                            }
                        }
                        .padding(.leading, 10).padding(.bottom, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    }
                }
            }
            if picked {
                shape.strokeBorder(Color.white.opacity(0.55), lineWidth: 1)
                CropMarks(length: 10, weight: 1.5).fill(Color.white).padding(4)
            }
        }
        .contentShape(shape)
        .onHover { hover = $0 && inMonth }
        .highPriorityGesture(TapGesture(count: 2).onEnded {
            guard !clips.isEmpty else { return }
            model.pickDay(date)
            model.mode = .grid
        })
        .onTapGesture {
            // A shooting day toggles the Day filter. A picked day that the other filters have since
            // emptied can still be clicked off.
            guard inMonth else { return }
            if picked { model.pickDay(nil) } else if !clips.isEmpty { model.pickDay(date) }
        }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(inMonth ? "\(CalendarFormat.dayMonthYear.string(from: date)), "
                            + (clips.isEmpty ? "nothing shot" : "\(clips.count) clips") : "")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private var help: String {
        guard inMonth, !clips.isEmpty else { return "" }
        var n = "\(clips.count) clip\(clips.count == 1 ? "" : "s")"
        // The lenses and which disk is unplugged are in the tooltip and in the day panel.
        if let lenses = ShootingDays.lenses(clips) { n += " · \(lenses)" }
        if let offline = clips.first(where: { model.isOffline($0) })?.volume { n += " · \(offline) not connected" }
        return picked ? "\(n) · click to clear the day" : "\(n) · click to filter to this day, double-click to open it in Grid"
    }
}

/// `.drawer`: the picked day — its name, its count and where it lives, the way into Grid or List, and its
/// clips at true aspect. With no day picked, how to pick one.
private struct DayDrawer: View {
    @ObservedObject var model: LibraryModel
    let day: Date?
    let clips: [Clip]
    let month: [Date: [Clip]]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let day {
                if clips.isEmpty {
                    Text("No clips on \(CalendarFormat.short.string(from: day)) pass the other filters. Days with footage are the raised squares.")
                        .font(Theme.Typography.system(12.5))
                        .foregroundStyle(Theme.Text.tertiary)
                        .frame(maxHeight: .infinity, alignment: .center)
                } else {
                    strip
                }
            } else {
                let n = month.values.reduce(0) { $0 + $1.count }
                Text(month.isEmpty
                     ? "Nothing in view was shot this month. Step to another month with ‹ › in the strip above."
                     : "\(n) clip\(n == 1 ? "" : "s") on \(month.count) day\(month.count == 1 ? "" : "s"). Click a day to filter to it; double-click opens it in Grid.")
                    .font(Theme.Typography.system(12.5))
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Glass.solidFill))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
    }

    /// `.dh`
    private var header: some View {
        HStack(spacing: 12) {
            if let day {
                (Text(CalendarFormat.weekday.string(from: day) + " ")
                 + Text(CalendarFormat.dayMonthYear.string(from: day)).foregroundStyle(Theme.Text.tertiary).fontWeight(.medium))
                    .font(Theme.Typography.display(15))
                    .foregroundStyle(Theme.Text.primary)
                    .lineLimit(1)
                if clips.isEmpty {
                    MonoLabel(text: "Nothing shot", size: 10.5, tracking: 0.06)
                } else {
                    (Text("\(clips.count)").foregroundStyle(Theme.Text.primary)
                     + Text(" CLIP\(clips.count == 1 ? "" : "S") · \(location.uppercased())"))
                        .font(Theme.Typography.mono(10.5))
                        .tracking(Theme.Typography.tracking(0.06, size: 10.5))
                        .foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if !clips.isEmpty {
                    ApertureButton(title: "Show \(clips.count) in Grid", glyph: "square.grid.2x2", height: 28,
                                   help: "Show this day’s clips as a contact sheet") { model.mode = .grid }
                        .fixedSize()
                    ApertureButton(title: "List", glyph: "list.bullet", height: 28,
                                   help: "Show this day’s clips in the list") { model.mode = .list }
                        .fixedSize()
                } else {
                    ApertureButton(title: "Clear the day", glyph: "xmark", height: 28,
                                   help: "Clear the Day filter") { model.pickDay(nil) }
                        .fixedSize()
                }
            } else {
                Text("Pick a shooting day")
                    .font(Theme.Typography.display(15))
                    .foregroundStyle(Theme.Text.primary)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 30)
    }

    /// "VAULT › 20251213" when the day is one folder; otherwise how many folders and volumes.
    private var location: String {
        let folders = Set(clips.map { ($0.path as NSString).deletingLastPathComponent })
        let volumes = Set(clips.map(\.volume))
        if folders.count == 1, let folder = folders.first, let volume = volumes.first {
            return "\(model.displayVolume(volume)) › \((folder as NSString).lastPathComponent)"
        }
        if volumes.count == 1, let volume = volumes.first {
            return "\(model.displayVolume(volume)) · \(folders.count) folders"
        }
        return "\(volumes.count) volumes · \(folders.count) folders"
    }

    /// `.strip`: the day's clips at true aspect, 150 pt tall, shot times as their index. Clicking one
    /// opens it in Grid, as the day's strip always has; a day with more than fits ends in "+N".
    private var strip: some View {
        let shown = Array(clips.prefix(CalendarMetrics.stripMax))
        let rest = clips.count - shown.count
        let h = CalendarMetrics.stripHeight
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: GridMetrics.gutter) {
                ForEach(shown, id: \.id) { clip in
                    DrawerFrame(clip: clip, model: model, height: h)
                }
                if rest > 0 {
                    Button { model.mode = .grid } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("+\(rest)")
                                .font(Theme.Typography.mono(26, weight: Theme.Typography.weightMedium))
                                .tracking(Theme.Typography.tracking(-0.03, size: 26))
                                .foregroundStyle(Theme.Text.primary)
                            MonoLabel(text: "More on this day", size: 9.5, tracking: 0.1)
                            MonoLabel(text: "Open in Grid", size: 9.5, tracking: 0.1)
                        }
                        .padding(12)
                        .frame(width: h, height: h, alignment: .bottomLeading)
                        .background(RoundedRectangle(cornerRadius: 2).fill(CalendarMetrics.dayEmpty))
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.Surface.hairline, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open all \(clips.count) of this day’s clips in Grid")
                }
            }
        }
        .frame(height: h)
    }
}

/// A clip in the day's strip: the contact sheet's frame at a fixed height, its shot time as the index.
private struct DrawerFrame: View {
    let clip: Clip
    @ObservedObject var model: LibraryModel
    let height: CGFloat
    @ObservedObject private var aspects = PosterAspects.shared
    @State private var hover = false

    var body: some View {
        let selected = model.selectedIds.contains(clip.id)
        let anchor = model.selection == clip.id
        let width = max(40, aspects.aspect(for: clip) * height)
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        ZStack {
            Theme.Surface.art
                .overlay { Poster(id: clip.id, version: model.posterVersion, matte: Theme.Surface.art) }
                .clipped()
            HStack(spacing: 8) {
                Text(InspectorFormat.timeOfDay(clip) ?? "—").fontWeight(.medium)
                Text(ClipFormat.tile(clip)).foregroundStyle(Color.white.opacity(0.78))
                if clip.isStock { Text("STOCK").foregroundStyle(Color.white.opacity(0.78)) }
                Spacer(minLength: 0)
                if let d = clip.durationS { Text(String(format: "%.1f s", d)) }
            }
            .font(Theme.Typography.mono(10))
            .tracking(Theme.Typography.tracking(0.08, size: 10))
            .foregroundStyle(Color.white)
            .shadow(color: .black.opacity(0.7), radius: 1, y: 1)
            .lineLimit(1)
            .padding(.horizontal, 10).padding(.top, 9)
            .frame(maxHeight: .infinity, alignment: .top)
            if hover || anchor {
                Text((clip.path as NSString).lastPathComponent)
                    .font(Theme.Typography.mono(11))
                    .foregroundStyle(Color.white)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 10).padding(.bottom, 9).padding(.top, 22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            if anchor { CropMarks(length: 14, weight: 1.5).fill(Color.white).padding(GridMetrics.marksInset) }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay { if selected { shape.strokeBorder(Theme.Signal.fill, lineWidth: 2) } }
        .contentShape(shape)
        .onHover { hover = $0 }
        .onTapGesture {
            model.mode = .grid
            model.click(clip)
        }
        .help("\((clip.path as NSString).lastPathComponent) · open in Grid")
    }
}

// MARK: - Day detail

/// The inspector's column in Calendar: the picked day as instruments, then the month's other shooting
/// days. With no day picked, the month's shooting days alone and how to pick one.
struct DayDetailColumn: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let days = ShootingDays(model.dayScope)
        let day = model.filterDay.map { Calendar.current.startOfDay(for: $0) }
        let month = day.map(LibraryModel.monthStart) ?? model.calendarMonth
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                if let day {
                    DayPanel(day: day, clips: days.clips(on: day), model: model)
                    OtherDays(title: "Also this month", note: nil,
                              days: days.inMonth(month).filter { $0.key != day }, model: model)
                } else {
                    PickDayPanel(month: month, days: days.inMonth(month))
                    OtherDays(title: "Shooting days", note: CalendarFormat.monthShort.string(from: month),
                              days: days.inMonth(month), model: model)
                }
            }
            .padding(.bottom, 18)
        }
        .scrollIndicators(.never)
    }
}

/// The picked day: its name, four readouts, its ledger, and the way into List or Grid.
private struct DayPanel: View {
    let day: Date
    let clips: [Clip]
    @ObservedObject var model: LibraryModel

    var body: some View {
        let frames = clips.reduce(0) { $0 + $1.videoFrames }
        let fpsSet = Set(clips.compactMap(\.fps).map { String(format: "%.2f", $0) })
        VStack(alignment: .leading, spacing: 0) {
            MonoLabel(text: CalendarFormat.heading.string(from: day), size: 10, tracking: 0.1)
                .padding(.bottom, 8)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(clips.count)")
                    .font(Theme.Typography.display(24))
                    .foregroundStyle(Theme.Text.primary)
                Text(clips.count == 1 ? "clip" : "clips")
                    .font(Theme.Typography.display(24, weight: Theme.Typography.weightMedium))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            MonoLabel(text: location, size: 10, tracking: 0.1)
                .truncationMode(.middle)
                .padding(.top, 7)

            if clips.isEmpty {
                Text("Nothing on this day passes the other filters.")
                    .font(Theme.Typography.system(12.5))
                    .foregroundStyle(Theme.Text.secondary)
                    .padding(.top, 14)
                ApertureButton(title: "Clear the day", glyph: "xmark", help: "Clear the Day filter") {
                    model.pickDay(nil)
                }
                .padding(.top, 14)
            } else {
                Readouts(items: [
                    .init(value: "\(clips.count)", label: "Clips"),
                    .init(value: frames.formatted(), label: "Frames"),
                    .init(value: String(format: "%.1f s", clips.reduce(0.0) { $0 + ($1.durationS ?? 0) }), label: "Duration"),
                    .init(value: fpsSet.count > 1 ? "MIXED" : (fpsSet.first ?? "—"), label: "FPS",
                          tone: fpsSet.count > 1 ? .warn : .normal),
                ])
                .padding(.top, 16)
                ledger.padding(.top, 14)
                HStack(spacing: 8) {
                    ApertureButton(title: "Show \(clips.count) in List", glyph: "list.bullet",
                                   help: "Show this day’s clips in the list") { model.mode = .list }
                    ApertureButton(title: "In Grid", glyph: "square.grid.2x2",
                                   help: "Show this day’s clips as a contact sheet") { model.mode = .grid }
                }
                .padding(.top, 14)
            }
        }
        .padding(.horizontal, CalendarMetrics.detailSide)
        .padding(.top, 18)
        .padding(.bottom, 18)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
    }

    /// "VAULT › 20261121" when the day is one folder; otherwise how many folders and volumes.
    private var location: String {
        let folders = Set(clips.map { ($0.path as NSString).deletingLastPathComponent })
        let volumes = Set(clips.map(\.volume))
        if clips.isEmpty { return "Nothing shot" }
        if folders.count == 1, let folder = folders.first, let volume = volumes.first {
            return "\(model.displayVolume(volume)) › \((folder as NSString).lastPathComponent)"
        }
        if volumes.count == 1, let volume = volumes.first {
            return "\(model.displayVolume(volume)) · \(folders.count) folders"
        }
        return "\(volumes.count) volumes · \(folders.count) folders"
    }

    private var times: [Date] { clips.compactMap(\.shotAt).map { Date(timeIntervalSince1970: $0) } }

    private var ledger: some View {
        let t = CalendarFormat.hms
        let range = times.first.map { a in
            let b = times.last ?? a
            return a == b ? t.string(from: a) : "\(t.string(from: a)) – \(t.string(from: b))"
        } ?? "—"
        let fps = InspectorFormat.distinct(clips.compactMap(\.fps).map { String(format: "%.2f", $0) })
        return VStack(alignment: .leading, spacing: 0) {
            DataRow(key: "Time range", value: range)
            DataRow(key: "Total size", value: model.bytes(clips.reduce(0) { $0 + $1.fileSize }))
            DataRow(key: "Devices", value: InspectorFormat.distinct(clips.map { $0.deviceModel ?? "—" }))
            DataRow(key: "Lenses", value: InspectorFormat.distinct(clips.compactMap(\.lensMM).map(InspectorFormat.lens),
                                                                    counted: true))
            DataRow(key: "Frame rate", value: fps == "—" ? fps : fps + " fps")
            DataRow(key: "Review", value: ratings)
        }
    }

    /// "None set", or "3 rated · 2 picks · 1 reject".
    private var ratings: String {
        let rated = clips.filter { $0.rating > 0 }.count
        let picks = clips.filter { $0.flag == 1 }.count
        let rejects = clips.filter { $0.flag == -1 }.count
        var parts: [String] = []
        if rated > 0 { parts.append("\(rated) rated") }
        if picks > 0 { parts.append("\(picks) pick\(picks == 1 ? "" : "s")") }
        if rejects > 0 { parts.append("\(rejects) reject\(rejects == 1 ? "" : "s")") }
        return parts.isEmpty ? "None set" : parts.joined(separator: " · ")
    }
}

/// With no day picked: the month, and how to pick a day.
private struct PickDayPanel: View {
    let month: Date
    let days: [Date: [Clip]]

    var body: some View {
        let n = days.values.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: 8) {
            MonoLabel(text: CalendarFormat.month.string(from: month), size: 10, tracking: 0.1)
            Text(days.isEmpty ? "No shooting days" : "Pick a shooting day")
                .font(Theme.Typography.display(24))
                .tracking(Theme.Typography.tracking(-0.02, size: 24))
                .foregroundStyle(Theme.Text.primary)
            Text(days.isEmpty
                 ? "Nothing in view was shot this month. Step to another month with ‹ ›."
                 : "\(n) clip\(n == 1 ? "" : "s") on \(days.count) day\(days.count == 1 ? "" : "s"). Click a day to filter to it; double-click opens it in Grid.")
                .font(Theme.Typography.system(12.5))
                .foregroundStyle(Theme.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, CalendarMetrics.detailSide)
        .padding(.vertical, 18)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
    }
}

/// The month's shooting days, newest first, one mono row each. Clicking a row picks the day.
private struct OtherDays: View {
    let title: String
    let note: String?
    let days: [Date: [Clip]]
    @ObservedObject var model: LibraryModel

    var body: some View {
        let ordered = days.keys.sorted(by: >)
        let shown = ordered.prefix(CalendarMetrics.otherDaysMax)
        VStack(alignment: .leading, spacing: 0) {
            BlockHead(title: title, note: note?.uppercased())
            if ordered.isEmpty {
                SidebarNote(text: "No other shooting days this month")
                    .padding(.horizontal, -10)
            } else {
                ForEach(Array(shown), id: \.self) { day in
                    row(day, clips: days[day] ?? [])
                }
                if ordered.count > shown.count {
                    MonoLabel(text: "and \(ordered.count - shown.count) more", size: 10, tracking: 0.06)
                        .padding(.top, 4)
                }
            }
        }
        .padding(.horizontal, CalendarMetrics.detailSide)
        .padding(.top, 16)
    }

    private func row(_ day: Date, clips: [Clip]) -> some View {
        let offline = clips.first { model.isOffline($0) }?.volume
        let n = clips.count
        return Button { model.pickDay(day) } label: {
            HStack(spacing: 0) {
                MonoLabel(text: CalendarFormat.short.string(from: day))
                    .frame(width: 104, alignment: .leading)
                Text("\(n) clip\(n == 1 ? "" : "s") · \(model.bytes(clips.reduce(0) { $0 + $1.fileSize }))")
                    .foregroundStyle(Theme.Text.primary)
                Spacer(minLength: 8)
                if let offline {
                    Text("\(offline) offline").foregroundStyle(Theme.Status.warning)
                } else {
                    Text(ShootingDays.lenses(clips) ?? "").foregroundStyle(Theme.Text.tertiary)
                }
            }
            .font(Theme.Typography.mono(11.5))
            .lineLimit(1)
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Pick \(CalendarFormat.short.string(from: day))")
    }
}
