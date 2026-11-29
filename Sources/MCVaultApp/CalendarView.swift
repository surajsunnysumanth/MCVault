import AppKit
import MCRAWCore
import SwiftUI

// MARK: - The calendar: month and day detail
//
// Drawn from `design/mockup.html` screen 4 (`.wk`, `.month`, `.day`, `.day.out`, `.day.today`, `.day.has`,
// `.mos`, `.shade`, `.cnt`, `.lens`, `.offb`, `.day.pick`, `.big`, `.strip`) in `Theme` tokens. The month
// is a 7-column grid of `--field` days; a shooting day becomes art — up to three posters side by side
// under an `--artScrim` shade, with the count, the lenses and, when its disk is unplugged, an amber
// badge. Clicking a day sets the Day filter, rings it, and turns the inspector's column into the day
// detail (design/NOTES.md): the one 88 pt figure in the app, the day's ledger and its clips.

/// The mockup's calendar literals: the CSS writes these as px, not as tokens.
enum CalendarMetrics {
    /// The month title: `font-size:var(--type-display);line-height:40px`
    static let titleLine: CGFloat = 40
    /// `.wk{gap:8px;margin:16px 24px 0}`, `.wk div{padding-left:4px}`
    static let weekTop: CGFloat = 16
    static let side: CGFloat = 24
    static let weekLead: CGFloat = 4
    /// `.month{grid-auto-rows:136px;gap:8px;margin:8px 24px 0}`
    static let monthTop: CGFloat = 8
    static let gap: CGFloat = 8
    static let cellHeight: CGFloat = 136
    static let bottom: CGFloat = 24
    /// `.day{padding:10px 12px}`
    static let padV: CGFloat = 10
    static let padH: CGFloat = 12
    /// `.day.today .tdot{right:12px;top:12px;gap:4px}`, `i{6px}`
    static let todayInset: CGFloat = 12
    static let todayDot: CGFloat = 6
    /// `.day.has .cnt b{line-height:26px}`
    static let countLine: CGFloat = 26
    /// `.day.has .lens{right:10px;bottom:12px}`, `.offb{right:10px;top:9px}`
    static let lensRight: CGFloat = 10
    static let lensBottom: CGFloat = 12
    static let badgeTop: CGFloat = 9
    /// Below this a shooting day drops to its compact labels: the corners would otherwise collide.
    static let compactWidth: CGFloat = 100
    static let compactHeight: CGFloat = 96
    static let compactInset: CGFloat = 6
    /// The shade: `linear-gradient(180deg,--artScrim,transparent 40%,--artScrim 70%)`
    static let shadeClear: CGFloat = 0.40
    static let shadeDark: CGFloat = 0.70
    /// Posters in a shooting day's mosaic.
    static let mosaic = 3
    /// The day detail: `.ic{padding:18px 18px 16px}`, the figure row `margin-top:6px;gap:12px`, its
    /// side text `padding-bottom:14px`, the ledger `margin-top:10px`, `.hr{margin:12px 0}`
    static let detailTop: CGFloat = 18
    static let detailSide: CGFloat = 18
    static let detailBottom: CGFloat = 16
    static let figureTop: CGFloat = 6
    static let figureGap: CGFloat = 12
    static let figureDrop: CGFloat = 14
    static let ledgerTop: CGFloat = 10
    static let rule: CGFloat = 12
    /// `.strip{grid-template-columns:repeat(7,1fr);gap:4px}`, `.strip img{border-radius:5px}`
    static let stripColumns = 7
    static let stripGap: CGFloat = 4
    static let stripRadius: CGFloat = 5
    /// Four rows of the strip; a longer day ends in a "+N" cell.
    static let stripMax = 28
    /// The buttons: `margin-top:14px`, In Grid `width:110px`
    static let buttonsTop: CGFloat = 14
    static let gridButton: CGFloat = 110
    /// "Also this month" lists this many days, then says how many more.
    static let otherDaysMax = 12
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
    /// "Saturday · 21 November 2026"
    static let heading = fixed("EEEE · d MMMM yyyy")
    /// "Tue 17 Nov"
    static let short = fixed("EEE d MMM")
    /// "Dec 1", for the days of the next and previous month
    static let outside = fixed("MMM d")
    static let hm = fixed("HH:mm")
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

    /// The lenses a day was shot on, as the day's pill reads them: "23 · 117 mm".
    static func lenses(_ clips: [Clip]) -> String? {
        let mm = Array(Set(clips.compactMap(\.lensMM).map { Int($0.rounded()) })).sorted()
        guard !mm.isEmpty else { return nil }
        let shown = mm.prefix(3).map(String.init).joined(separator: " · ")
        return shown + (mm.count > 3 ? " +" : "") + " mm"
    }
}

// MARK: - Month

struct CalendarView: View {
    @ObservedObject var model: LibraryModel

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
        return (0 ..< 7).map { symbols[(start + $0) % 7] }
    }

    var body: some View {
        let days = ShootingDays(model.dayScope)
        let cells = cells
        let rows = max(1, cells.count / 7)
        let picked = model.filterDay.map { calendar.startOfDay(for: $0) }
        VStack(spacing: 0) {
            // `.wk`
            HStack(spacing: CalendarMetrics.gap) {
                ForEach(weekdays, id: \.self) { d in
                    Text(d)
                        .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
                        .tracking(Theme.Typography.tracking(Theme.Typography.columnTracking, size: Theme.Typography.micro))
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.Text.tertiary)
                        .padding(.leading, CalendarMetrics.weekLead)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, CalendarMetrics.side)
            .padding(.top, CalendarMetrics.weekTop)

            // `.month`: 136 pt rows when they fit (five weeks do); a six-week month shares the height.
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
            .padding(.horizontal, CalendarMetrics.side)
            .padding(.top, CalendarMetrics.monthTop)
            .padding(.bottom, CalendarMetrics.bottom)
        }
        .onAppear {
            // A day picked elsewhere (a saved view) opens its month.
            if let day = model.filterDay, !calendar.isDate(day, equalTo: model.calendarMonth, toGranularity: .month) {
                model.calendarMonth = LibraryModel.monthStart(day)
            }
        }
    }
}

/// `.day`: a plain `--field` day, a dashed day of the next or previous month, today with its dot, or a
/// shooting day drawn as art. A picked day takes the tile's ring.
private struct DayCell: View {
    let date: Date
    let inMonth: Bool
    let clips: [Clip]
    let picked: Bool
    @ObservedObject var model: LibraryModel

    private var number: String { "\(Calendar.current.component(.day, from: date))" }
    private var today: Bool { Calendar.current.isDateInToday(date) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
        Group {
            if !inMonth {
                // `.day.out`
                Text(CalendarFormat.outside.string(from: date))
                    .font(Theme.Typography.system(Theme.Typography.callout))
                    .foregroundStyle(Theme.Text.tertiary)
                    .padding(.vertical, CalendarMetrics.padV).padding(.horizontal, CalendarMetrics.padH)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .overlay(shape.strokeBorder(Theme.Surface.hairline,
                                                style: StrokeStyle(lineWidth: Theme.Layout.stroke, dash: [3, 3])))
            } else if clips.isEmpty {
                plain(shape)
            } else {
                art(shape)
            }
        }
        .background {
            if picked {
                let gap = GridMetrics.ringGap, ring = GridMetrics.ring
                RoundedRectangle(cornerRadius: Theme.Radius.panel + gap + ring, style: .continuous)
                    .fill(Theme.Accent.brandLine).padding(-(gap + ring))
                RoundedRectangle(cornerRadius: Theme.Radius.panel + gap, style: .continuous)
                    .fill(Theme.Surface.card).padding(-gap)
            }
        }
        .contentShape(shape)
        .highPriorityGesture(TapGesture(count: 2).onEnded {
            guard !clips.isEmpty else { return }
            model.pickDay(date)
            model.mode = .grid
        })
        .onTapGesture {
            // A shooting day toggles the Day filter. A picked day that the other filters have since
            // emptied can still be clicked off.
            if picked { model.pickDay(nil) } else if !clips.isEmpty { model.pickDay(date) }
        }
        .help(help)
    }

    private var help: String {
        guard inMonth, !clips.isEmpty else { return "" }
        var n = "\(clips.count) clip\(clips.count == 1 ? "" : "s")"
        // A compact day drops its lens pill and offline badge; the tooltip still says both.
        if let lenses = ShootingDays.lenses(clips) { n += " · \(lenses)" }
        if let offline = clips.first(where: { model.isOffline($0) })?.volume { n += " · \(offline) not connected" }
        return picked ? "\(n) · click to clear the day" : "\(n) · click to filter to this day, double-click to open it in Grid"
    }

    /// `.day`, `.day.today`
    private func plain(_ shape: RoundedRectangle) -> some View {
        Text(number)
            .font(Theme.Typography.system(Theme.Typography.callout, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(today ? Theme.Accent.text : Theme.Text.secondary)
            .padding(.vertical, CalendarMetrics.padV).padding(.horizontal, CalendarMetrics.padH)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .topTrailing) {
                if today { TodayMark(ink: Theme.Accent.text).padding(CalendarMetrics.todayInset) }
            }
            .background(shape.fill(Theme.Surface.field))
            .overlay(shape.strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
    }

    /// `.day.has`: the mosaic under the shade, the date, the count, the lenses, and an offline badge.
    private func art(_ shape: RoundedRectangle) -> some View {
        let offline = clips.first { model.isOffline($0) }?.volume
        return ZStack {
            // `.mos`: equal slices, each poster cropped to fill its slice. The posters sit in overlays so
            // their fill size cannot push the day out of its row.
            Theme.Surface.art.overlay {
                HStack(spacing: 0) {
                    ForEach(Self.mosaic(clips), id: \.id) { clip in
                        Color.clear
                            .overlay { Poster(id: clip.id, version: model.posterVersion, matte: Theme.Surface.art) }
                            .clipped()
                    }
                }
            }
            LinearGradient(stops: [.init(color: Theme.Surface.artScrim, location: 0),
                                   .init(color: .clear, location: CalendarMetrics.shadeClear),
                                   .init(color: Theme.Surface.artScrim, location: CalendarMetrics.shadeDark)],
                           startPoint: .top, endPoint: .bottom)
        }
        .overlay {
            GeometryReader { cell in
                if cell.size.width < CalendarMetrics.compactWidth || cell.size.height < CalendarMetrics.compactHeight {
                    compactLabels(offline: offline)
                } else {
                    labels(offline: offline)
                }
            }
        }
        .clipShape(shape)
    }

    private var dateLabel: some View {
        Text(number)
            .font(Theme.Typography.system(Theme.Typography.callout, weight: Theme.Typography.weightSemibold))
            .foregroundStyle(Theme.Surface.artInk)
            .padding(.top, CalendarMetrics.padV).padding(.leading, CalendarMetrics.padH)
    }

    /// The design's day: the date, the count over "clips", the lenses, and the offline badge or Today.
    private func labels(offline: String?) -> some View {
        ZStack {
            dateLabel
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Group {
                if let offline {
                    OfflineBadge(text: offline)
                        .help("\(offline) is not connected: these clips are readable, not playable")
                        .padding(.top, CalendarMetrics.badgeTop).padding(.trailing, CalendarMetrics.lensRight)
                } else if today {
                    TodayMark(ink: Theme.Surface.artInk).padding(CalendarMetrics.todayInset)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(clips.count)")
                    .font(Theme.Typography.system(Theme.Typography.title, weight: BrowserMetrics.titleWeight))
                    .tracking(Theme.Typography.tracking(Theme.Typography.tileTracking, size: Theme.Typography.title))
                    .foregroundStyle(Theme.Surface.artInk)
                    .frame(height: CalendarMetrics.countLine)
                Text(clips.count == 1 ? "clip" : "clips")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Surface.artMeta)
            }
            .padding(.bottom, CalendarMetrics.padV).padding(.leading, CalendarMetrics.padH)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            Group {
                if let lenses = ShootingDays.lenses(clips) {
                    ArtPill(text: lenses)
                        .padding(.bottom, CalendarMetrics.lensBottom).padding(.trailing, CalendarMetrics.lensRight)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }

    /// A day too small for the design's four corners (a narrow or short window): the date at top left,
    /// and at bottom right the count, with the offline glyph before it. The lenses, and which disk is
    /// unplugged, are in the day's tooltip and in the day detail.
    private func compactLabels(offline: String?) -> some View {
        ZStack {
            HStack(spacing: Theme.Space.xxs) {
                dateLabel
                if today && offline == nil {
                    Circle().fill(Theme.Accent.brandLine)
                        .frame(width: CalendarMetrics.todayDot, height: CalendarMetrics.todayDot)
                        .padding(.top, CalendarMetrics.padV)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: Theme.Space.xxs) {
                if offline != nil { OfflineBadge(text: nil) }
                Text("\(clips.count)")
                    .font(Theme.Typography.system(Theme.Typography.body, weight: BrowserMetrics.titleWeight))
                    .foregroundStyle(Theme.Surface.artInk)
            }
            .padding(.bottom, CalendarMetrics.compactInset).padding(.trailing, CalendarMetrics.compactInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }

    /// Up to three posters spread across the day: its first clip, its middle one and its last.
    static func mosaic(_ clips: [Clip]) -> [Clip] {
        guard clips.count > CalendarMetrics.mosaic else { return clips }
        let last = clips.count - 1
        return [0, last / 2, last].map { clips[$0] }
    }
}

/// `.tdot`: "• Today", the dot in `--brandLine`.
private struct TodayMark: View {
    let ink: Color

    var body: some View {
        HStack(spacing: Theme.Space.xxs) {
            Circle().fill(Theme.Accent.brandLine)
                .frame(width: CalendarMetrics.todayDot, height: CalendarMetrics.todayDot)
            Text("Today")
        }
        .font(Theme.Typography.system(Theme.Typography.micro, weight: Theme.Typography.weightSemibold))
        .foregroundStyle(ink)
    }
}

// MARK: - Day detail

/// The inspector's column in Calendar: the picked day, then the month's other shooting days. With no
/// day picked, the month's shooting days alone and how to pick one.
struct DayDetailColumn: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let days = ShootingDays(model.dayScope)
        let day = model.filterDay.map { Calendar.current.startOfDay(for: $0) }
        let month = day.map(LibraryModel.monthStart) ?? model.calendarMonth
        ScrollView(.vertical) {
            VStack(spacing: InspectorMetrics.gap) {
                if let day {
                    DayCard(day: day, clips: days.clips(on: day), model: model)
                    OtherDaysCard(title: "Also this month", note: nil,
                                  days: days.inMonth(month).filter { $0.key != day }, model: model)
                } else {
                    PickDayCard(month: month, days: days.inMonth(month))
                    OtherDaysCard(title: "Shooting days", note: CalendarFormat.month.string(from: month),
                                  days: days.inMonth(month), model: model)
                }
            }
        }
        .scrollIndicators(.never)
    }
}

/// The day's card: the date, the count at 88 pt with where the clips are, the ledger, the clips as a
/// strip of letterboxed posters, and the way into List or Grid.
private struct DayCard: View {
    let day: Date
    let clips: [Clip]
    @ObservedObject var model: LibraryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: CalendarFormat.heading.string(from: day))

            // `.big`: `--type-display88`, weight 650, -0.04em, on a 1.05 line. The day's clip count, as
            // the mockup's "21 clips" reads (design/PORT-NOTES.md).
            HStack(alignment: .bottom, spacing: CalendarMetrics.figureGap) {
                Text("\(clips.count)")
                    .font(Theme.Typography.system(Theme.Typography.display88, weight: Theme.Typography.weightDisplay))
                    .tracking(Theme.Typography.tracking(Theme.Typography.heroTracking, size: Theme.Typography.display88))
                    .foregroundStyle(Theme.Text.primary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(height: Theme.Typography.display88 * Theme.Typography.lineHero)
                VStack(alignment: .leading, spacing: 0) {
                    Text(clips.count == 1 ? "clip" : "clips")
                        .font(Theme.Typography.system(Theme.Typography.section, weight: Theme.Typography.weightSemibold))
                        .foregroundStyle(Theme.Text.primary)
                    Text(location)
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .padding(.bottom, CalendarMetrics.figureDrop)
            }
            .padding(.top, CalendarMetrics.figureTop)

            if clips.isEmpty {
                Text("Nothing on this day passes the other filters.")
                    .font(Theme.Typography.system(Theme.Typography.callout))
                    .foregroundStyle(Theme.Text.secondary)
                    .padding(.top, CalendarMetrics.ledgerTop)
                InspectorButton(title: "Clear the day", glyph: "xmark", help: "Clear the Day filter") {
                    model.pickDay(nil)
                }
                .padding(.top, CalendarMetrics.buttonsTop)
            } else {
                ledger.padding(.top, CalendarMetrics.ledgerTop)

                Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
                    .padding(.vertical, CalendarMetrics.rule)

                CardHead(title: "The day’s clips") { HeadNote(text: span) }
                strip

                HStack(spacing: InspectorMetrics.rowGap) {
                    FillButton(title: "Show \(clips.count) in List", glyph: "list.bullet",
                               help: "Show this day’s clips in the list") { model.mode = .list }
                    InspectorButton(title: "In Grid", glyph: "square.grid.2x2",
                                    help: "Show this day’s clips as tiles") { model.mode = .grid }
                        .frame(width: CalendarMetrics.gridButton)
                }
                .padding(.top, CalendarMetrics.buttonsTop)
            }
        }
        .padding(.top, CalendarMetrics.detailTop + Theme.Layout.stroke)
        .padding(.horizontal, CalendarMetrics.detailSide + Theme.Layout.stroke)
        .padding(.bottom, CalendarMetrics.detailBottom + Theme.Layout.stroke)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
    }

    /// "STUDIO › 20261121" when the day is one folder; otherwise how many folders and volumes.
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

    private var times: [Date] { clips.compactMap(\.shotAt).map { Date(timeIntervalSince1970: $0) } }

    /// "13:40 → 15:22"
    private var span: String {
        guard let a = times.first, let b = times.last else { return "" }
        return a == b ? CalendarFormat.hm.string(from: a) : "\(CalendarFormat.hm.string(from: a)) → \(CalendarFormat.hm.string(from: b))"
    }

    private var ledger: some View {
        let t = InspectorFormat.time
        let range = times.first.map { a in
            let b = times.last ?? a
            return a == b ? t.string(from: a) : "\(t.string(from: a)) – \(t.string(from: b))"
        } ?? "—"
        let frames = NumberFormatter.localizedString(from: NSNumber(value: clips.reduce(0) { $0 + $1.numFrames }),
                                                     number: .decimal)
        let fps = InspectorFormat.distinct(clips.compactMap(\.fps).map { String(format: "%.2f", $0) })
        return VStack(alignment: .leading, spacing: 0) {
            LedgerRow(key: "Time range", value: range)
            LedgerRow(key: "Total size", value: model.bytes(clips.reduce(0) { $0 + $1.fileSize }))
            LedgerRow(key: "Frames", value: frames)
            LedgerRow(key: "Devices", value: InspectorFormat.distinct(clips.map { $0.deviceModel ?? "—" }))
            LedgerRow(key: "Lenses", value: InspectorFormat.distinct(clips.compactMap(\.lensMM).map(InspectorFormat.lens),
                                                                     counted: true))
            LedgerRow(key: "Frame rate", value: fps == "—" ? fps : fps + " fps")
            LedgerRow(key: "Ratings", value: ratings)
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

    /// `.strip`: seven across, each poster letterboxed in 3:4 on `--art`. Clicking one opens it in Grid.
    private var strip: some View {
        let overflow = clips.count > CalendarMetrics.stripMax
        let shown = overflow ? Array(clips.prefix(CalendarMetrics.stripMax - 1)) : clips
        let thumb = RoundedRectangle(cornerRadius: CalendarMetrics.stripRadius, style: .continuous)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: CalendarMetrics.stripGap),
                                        count: CalendarMetrics.stripColumns),
                         spacing: CalendarMetrics.stripGap) {
            ForEach(shown, id: \.id) { clip in
                Poster(id: clip.id, version: model.posterVersion, fit: true, matte: Theme.Surface.art)
                    .aspectRatio(GridMetrics.aspect, contentMode: .fit)
                    .clipShape(thumb)
                    .contentShape(thumb)
                    .onTapGesture {
                        model.mode = .grid
                        model.click(clip)
                    }
                    .help("\((clip.path as NSString).lastPathComponent) · open in Grid")
            }
            if overflow {
                Text("+\(clips.count - shown.count)")
                    .font(Theme.Typography.system(Theme.Typography.caption, weight: Theme.Typography.weightSemibold))
                    .foregroundStyle(Theme.Surface.artMeta)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .aspectRatio(GridMetrics.aspect, contentMode: .fit)
                    .background(thumb.fill(Theme.Surface.art))
            }
        }
    }
}

/// With no day picked: the month, and how to pick a day.
private struct PickDayCard: View {
    let month: Date
    let days: [Date: [Clip]]

    var body: some View {
        let n = days.values.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Eyebrow(text: CalendarFormat.month.string(from: month))
            Text(days.isEmpty ? "No shooting days" : "Pick a shooting day")
                .font(Theme.Typography.system(Theme.Typography.section, weight: Theme.Typography.weightSemibold))
                .foregroundStyle(Theme.Text.primary)
            Text(days.isEmpty
                 ? "Nothing in view was shot this month. Step to another month with ‹ ›."
                 : "\(n) clip\(n == 1 ? "" : "s") on \(days.count) day\(days.count == 1 ? "" : "s"). Click a day to filter to it; double-click opens it in Grid.")
                .font(Theme.Typography.system(Theme.Typography.callout))
                .foregroundStyle(Theme.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, CalendarMetrics.detailTop + Theme.Layout.stroke)
        .padding(.horizontal, CalendarMetrics.detailSide + Theme.Layout.stroke)
        .padding(.bottom, CalendarMetrics.detailBottom + Theme.Layout.stroke)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
    }
}

/// "Also this month": one ledger row per shooting day, newest first, with its lenses or, when its
/// disk is unplugged, that in `--warning`. Clicking a row picks the day.
private struct OtherDaysCard: View {
    let title: String
    let note: String?
    let days: [Date: [Clip]]
    @ObservedObject var model: LibraryModel

    var body: some View {
        let ordered = days.keys.sorted(by: >)
        let shown = ordered.prefix(CalendarMetrics.otherDaysMax)
        VStack(alignment: .leading, spacing: 0) {
            CardHead(title: title) { if let note { HeadNote(text: note) } }
            if ordered.isEmpty {
                Text("No other shooting days this month.")
                    .font(Theme.Typography.system(Theme.Typography.caption))
                    .foregroundStyle(Theme.Text.tertiary)
            } else {
                // `.ledger{grid-template-columns:96px 1fr auto}`
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    ForEach(Array(shown), id: \.self) { day in
                        row(day, clips: days[day] ?? [])
                    }
                }
                .font(Theme.Typography.system(Theme.Typography.callout).monospacedDigit())
                if ordered.count > shown.count {
                    Text("and \(ordered.count - shown.count) more")
                        .font(Theme.Typography.system(Theme.Typography.caption))
                        .foregroundStyle(Theme.Text.tertiary)
                        .padding(.top, Theme.Space.xxs)
                }
            }
        }
        .inspectorCard()
    }

    private func row(_ day: Date, clips: [Clip]) -> some View {
        let offline = clips.first { model.isOffline($0) }?.volume
        let n = clips.count
        let pick = { model.pickDay(day) }
        let help = "Pick \(CalendarFormat.short.string(from: day))"
        return GridRow {
            Text(CalendarFormat.short.string(from: day))
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: InspectorMetrics.ledgerKey, alignment: .leading)
                .ledgerCell(help: help, action: pick)
            Text("\(n) clip\(n == 1 ? "" : "s") · \(model.bytes(clips.reduce(0) { $0 + $1.fileSize }))")
                .foregroundStyle(Theme.Text.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .ledgerCell(help: help, action: pick)
            Group {
                if let offline {
                    Text("\(offline) offline").foregroundStyle(Theme.Status.warning)
                } else {
                    Text(ShootingDays.lenses(clips) ?? "").foregroundStyle(Theme.Text.tertiary)
                }
            }
            .padding(.leading, Theme.Space.s)
            .ledgerCell(help: help, action: pick)
        }
    }
}

private extension View {
    /// A cell of the "Also this month" ledger: one line, 19 pt, and a click picks its day.
    func ledgerCell(help: String, action: @escaping () -> Void) -> some View {
        self
            .lineLimit(1)
            .frame(height: InspectorMetrics.ledgerRow)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .help(help)
    }
}
