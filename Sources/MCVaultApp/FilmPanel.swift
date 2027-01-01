import Combine
import MCRAWCore
import SwiftUI

/// The film plug-in as the screens see it, and the small pictures of a frame on each stock.
@MainActor
final class FilmShelf: ObservableObject {
    static let shared = FilmShelf()
    @Published private(set) var status = FilmPlugin.status
    @Published private(set) var checking = false
    /// By stock name.
    @Published private(set) var pictures: [String: NSImage] = [:]
    private var observer: NSObjectProtocol?
    private static let queue = DispatchQueue(label: "mcvault.film.swatches", qos: .utility)
    private var round = 0

    private init() {
        observer = NotificationCenter.default.addObserver(forName: FilmPlugin.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.status != FilmPlugin.status { self.status = FilmPlugin.status } }
        }
    }

    /// Asks the plug-in what it has, the first time somebody wants to know.
    func load() {
        guard status == .installed, !checking else { return }
        ask { FilmPlugin.load() }
    }

    /// Check again, or try again.
    func check() { ask { FilmPlugin.check() } }

    private func ask(_ work: @escaping @Sendable () -> FilmPlugin.Status) {
        checking = true
        Task { @MainActor in
            let new = await Task.detached(priority: .userInitiated) { work() }.value
            if status != new { status = new }
            checking = false
        }
    }

    /// What keeps `film` from being shown, if anything.
    var trouble: FilmTrouble? {
        switch status { case .missing: .missing; case .stopped: .stopped; case .installed, .ready: nil }
    }

    func trouble(with film: Film) -> FilmTrouble? {
        switch status {
        case .missing: .missing
        case .stopped: .stopped
        case .installed: nil
        case .ready(let c): c.missing(from: film).map(FilmTrouble.lacks)
        }
    }

    /// Draws the frame on screen on each of `films`, one after another. A newer request takes over from an older one.
    /// The frame may still be on its way when the picker opens, so it is asked for a few times.
    func draw(_ films: [Film], of develop: DevelopState, attempt: Int = 0) {
        guard case .ready = status else { return }
        round += 1
        let mine = round
        let again: @MainActor @Sendable () -> Void = { [weak self] in
            guard attempt < 20 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { if let self, self.round == mine { self.draw(films, of: develop, attempt: attempt + 1) } }
            }
        }
        guard let source = develop.frameSource else { return again() }
        Self.queue.async { [weak self] in
            guard let frame = source.tap.sample(frame: source.frame) ?? source.tap.sample() else {
                DispatchQueue.main.async { MainActor.assumeIsolated { again() } }
                return
            }
            let light = FilmSwatch.light(of: frame, grade: source.grade, colour: source.colour, input: source.input)
            for film in films {
                guard let image = try? FilmSwatch.draw(light, film: film) else { return }
                let going = DispatchQueue.main.sync {
                    MainActor.assumeIsolated { () -> Bool in
                        guard let self, self.round == mine else { return false }
                        self.pictures[film.stock] = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
                        return true
                    }
                }
                if !going { return }
            }
        }
    }

    func forget() { round += 1; pictures = [:] }
}

enum FilmTrouble: Equatable { case missing, stopped, lacks(String) }

/// A stock's picture, or the dark glass it will appear on.
private struct StockPicture: View {
    let stock: String
    @ObservedObject var shelf: FilmShelf
    var width: CGFloat = 48

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        ZStack {
            shape.fill(HW.screenRow)
            if let p = shelf.pictures[stock] { Image(nsImage: p).resizable().scaledToFill() }
        }
        .frame(width: width, height: (width / 1.5).rounded())
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

/// Where the plug-ins come from.
enum PlugInPages {
    static let spektrafilm = URL(string: "https://spektrafilm.114c.de")!
    /// An invite to MotionCam's Discord server, where the plug-in is shared. A channel link would only open for members.
    static let mcrawOFX = URL(string: "https://discord.gg/motioncam")!
}

/// Film stocks, sorted onto four shelves, under the Stock key in Develop.
struct FilmStocks: View {
    @ObservedObject var develop: DevelopState
    @ObservedObject var shelf: FilmShelf
    let catalogue: FilmCatalogue
    var onDone: () -> Void = {}
    @State private var on: FilmCatalogue.Shelf

    init(develop: DevelopState, shelf: FilmShelf, catalogue: FilmCatalogue, onDone: @escaping () -> Void = {}) {
        self.develop = develop; self.shelf = shelf; self.catalogue = catalogue; self.onDone = onDone
        _on = State(initialValue: AppSnapshot.filmShelf ?? develop.grade.film.map(FilmCatalogue.shelf) ?? .cinema)
    }

    var body: some View {
        let films = catalogue.films(on: on)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Film stocks").font(Theme.Typography.system(13, weight: Theme.Typography.weightMedium)).foregroundStyle(HW.ink2)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Spektrafilm \(catalogue.version)").font(Theme.Typography.mono(11)).foregroundStyle(HW.ink2)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, -3)
            ApertureSegmented(options: FilmCatalogue.Shelf.allCases.map { ($0, $0.rawValue) }, selection: $on, height: 30,
                              segmentWidth: (LookPicker.width - 24 - 4 - 6) / 4)
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(films, id: \.stock) { film in
                        row(film)
                        if film != films.last { ScreenRule() }
                    }
                }
            }
            .frame(height: 5 * 45)
            .screen()
        }
        .onAppear { shelf.draw(films, of: develop) }
        .onChange(of: on) { _, new in shelf.draw(catalogue.films(on: new), of: develop) }
    }

    private func row(_ film: Film) -> some View {
        let lit = develop.grade.film?.stock == film.stock && develop.grade.film?.category == film.category
        return Button {
            develop.choose(film)
            onDone()
        } label: {
            HStack(spacing: 11) {
                StockPicture(stock: film.stock, shelf: shelf)
                Text(film.stock).font(Theme.Typography.system(13)).foregroundStyle(HW.lamp).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: 44)
            .litRow(lit, HW.lamp)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hint(film.stock)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

/// A key that shows a choice and opens the others.
private struct ChoiceKey: View {
    let title: String
    let name: String
    var picture: AnyView?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                picture
                Text(title).font(Theme.Typography.system(12.5)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium)).opacity(0.7)
            }
            .padding(.leading, picture == nil ? 11 : 6)
            .padding(.trailing, 9)
        }
        .buttonStyle(HWKeyStyle(height: 30))
        .frame(width: 186)
        .hint(title)
        .accessibilityLabel("\(name): \(title)")
    }
}

/// What gives this clip its colour, at the top of Develop: the standard look, one of the user's, or a film. Each keeps
/// its settings while another is on. The sliders below change the light before a film.
struct ColourGroup<Row: View>: View {
    let half: Bool
    @ObservedObject var model: LibraryModel
    @ObservedObject var develop: DevelopState
    @ObservedObject var shelf: FilmShelf
    /// `DevelopPanel.row`: label, value, range, resting value, step, text, set.
    let row: (String, Double, ClosedRange<Double>, Double, Double, @escaping (Double) -> String, @escaping (Double) -> Void) -> Row
    @State private var choosing = false
    @State private var managing = false

    var body: some View {
        let finish = develop.finish, film = develop.grade.activeFilm
        let trouble = finish == .film ? film.map { shelf.trouble(with: $0) } ?? shelf.trouble : nil
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Colour").font(Theme.Typography.system(13, weight: Theme.Typography.weightMedium)).foregroundStyle(HW.ink2)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if finish == .film, trouble == nil, let c = shelf.status.catalogue {
                    Text("Spektrafilm \(c.version)").font(Theme.Typography.mono(11)).foregroundStyle(HW.ink2)
                }
            }
            .padding(.horizontal, 4)
            ApertureSegmented(options: [(Grade.Finish.standard, "Standard"), (.film, "Film"), (.look, "LUT")],
                              selection: Binding(get: { finish }, set: { develop.choose($0) }), height: 32, segmentWidth: (280 - 8) / 3)
            switch finish {
            case .standard: note("The normal picture, with no film and no LUT. For this clip only.")
            case .look: look
            case .film:
                if let trouble { card(trouble) } else if let film { controls(film) } else { note("Asking Spektrafilm for its film stocks…") }
            }
        }
        .onAppear { refresh() }
        .onChange(of: shelf.status) { _, _ in refresh() }
        .onChange(of: develop.clipId) { _, _ in refresh() }
        .onChange(of: develop.grade.activeFilm?.stock) { _, new in if let new, shelf.pictures[new] == nil { refresh() } }
        .sheet(isPresented: $managing) { LookLibrarySheet(model: model).apertureSheet() }
    }

    private func refresh() {
        guard develop.finish == .film else { return }
        shelf.load()
        develop.fillFilm()
        if let film = develop.grade.activeFilm { shelf.draw([film], of: develop) }
    }

    private func note(_ text: String, _ colour: Color = HW.ink2) -> some View {
        Text(text).font(Theme.Typography.system(11.5)).foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    // MARK: a look

    @ViewBuilder private var look: some View {
        let id = develop.lookID, entry = id.flatMap { id in model.userLooks.first { $0.id == id } }
        let usable = entry.map { $0.isSelectable && model.lookLibrary.isPresent($0) } ?? false
        VStack(spacing: 6) {
            choice("LUT") {
                ChoiceKey(title: entry?.shortName ?? (id == nil ? "Choose a LUT" : "Missing LUT"), name: "LUT",
                          picture: entry.map { AnyView(LookSwatchView(look: $0, model: model, width: 30)) }) { choosing = true }
                    .popover(isPresented: $choosing, arrowEdge: .trailing) {
                        ClipLooks(model: model, develop: develop, manage: { choosing = false; DispatchQueue.main.async { managing = true } }) { choosing = false }
                            .hwPopover()
                    }
            }
            if usable {
                row("Strength", develop.grade.lookStrength * 100, 0 ... 100, 100, 1, { String(format: "%.0f%%", $0) }) { develop.setLookStrength($0 / 100) }
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .screen()
        if id != nil, !usable {
            note("This LUT is no longer in the library, so the clip plays in Standard. Add it again, or choose another.", HW.amber)
        } else {
            note("For this clip only.")
        }
    }

    // MARK: a film

    private func card(_ trouble: FilmTrouble) -> some View {
        let old = trouble == .missing ? FilmPlugin.outdated : nil
        let (title, text): (String, String) = switch trouble {
        case .missing where old != nil:
            ("Spektrafilm \(old ?? "") is too old",
             "Film stocks need version \(FilmPlugin.minimumVersion) or later. This clip plays in Standard until it is updated, and its film settings are kept.")
        case .missing: ("Spektrafilm is not installed",
                        "Film stocks need this plug-in. This clip plays in Standard until it is installed, and its film settings are kept.")
        case .stopped: ("Spektrafilm stopped working",
                        "It closed while drawing this clip, so MCVault turned it off and is showing Standard. Its film settings are kept.")
        case .lacks(let what): ("\(what) is not in this Spektrafilm",
                                "This clip uses it. It plays in Standard until the plug-in has it. Its film settings are kept.")
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.Typography.system(13.5, weight: Theme.Typography.weightMedium)).foregroundStyle(HW.amber)
            Text(text).font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if trouble == .missing { HWWordKey(title: "Get Spektrafilm", height: 30) { NSWorkspace.shared.open(PlugInPages.spektrafilm) } }
                HWWordKey(title: trouble == .stopped ? "Try again" : "Check again", height: 30) { shelf.check() }.disabled(shelf.checking)
            }
            .padding(.top, 2)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .screen()
    }

    private func change(_ edit: @escaping (inout Film) -> Void) { develop.update { g in if var f = g.film { edit(&f); g.film = f } } }

    @ViewBuilder private func controls(_ film: Film) -> some View {
        let ev: (Double) -> String = { abs($0) < 0.005 ? "0" : String(format: "%+.2f EV", $0) }
        let prints = shelf.status.catalogue?.prints(for: film) ?? []
        VStack(spacing: 6) {
            choice("Stock") {
                ChoiceKey(title: film.shortName, name: "Stock", picture: AnyView(StockPicture(stock: film.stock, shelf: shelf, width: 30))) { choosing = shelf.status.catalogue != nil }
                    .popover(isPresented: $choosing, arrowEdge: .trailing) {
                        if let c = shelf.status.catalogue {
                            FilmStocks(develop: develop, shelf: shelf, catalogue: c) { choosing = false }
                                .padding(12).frame(width: LookPicker.width).hwPopover()
                        }
                    }
            }
            if let p = film.print {
                choice("Print") {
                    ChoiceKey(title: Film.short(p), name: "Print") {
                        PopupMenu.show("Print", prints.map { n in PopupItem(n, on: n == p) { change { $0.print = n } } })
                    }
                }
            }
            choice("Format") {
                ChoiceKey(title: film.format, name: "Format") {
                    PopupMenu.show("Format", (shelf.status.catalogue?.formats ?? []).map { n in PopupItem(n, on: n == film.format) { change { $0.format = n } } })
                }
            }
            row("Film exposure", film.exposure, Film.exposureRange, 0, 0.05, ev) { v in change { $0.exposure = v } }
            if film.print != nil { row("Print exposure", film.printExposure, Film.exposureRange, 0, 0.05, ev) { v in change { $0.printExposure = v } } }
            row("Push or pull", film.push, Film.pushRange, 0, 0.1, { abs($0) < 0.05 ? "0" : String(format: "%+.1f", $0) }) { v in change { $0.push = v } }
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .screen()
        VStack(spacing: 6) {
            effect(film, "Halation", \.halation, \.halationAmount, Film.halationRange, 1)
            effect(film, "Grain", \.grain, \.grainAmount, Film.grainRange, 1)
            effect(film, "Diffusion", \.diffusion, \.diffusionAmount, Film.diffusionRange, 0.5)
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .screen()
        note((film.print == nil ? "Slide film is seen as it is, so there is no print. " : "")
             + (half ? "Plays at half size. Paused frames and exports are full size."
                : film.hasEffects ? "Halation, grain and diffusion are too slow at full size. Choose Half for smooth playback."
                : "If this film stutters at full size, choose Half."))
    }

    private func choice(_ label: String, @ViewBuilder key: () -> some View) -> some View {
        HStack {
            Text(label).font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink).accessibilityHidden(true)
            Spacer(minLength: 6)
            key()
        }
    }

    @ViewBuilder private func effect(_ film: Film, _ name: String, _ on: WritableKeyPath<Film, Bool>, _ amount: WritableKeyPath<Film, Double>,
                                     _ range: ClosedRange<Double>, _ rest: Double) -> some View {
        HStack {
            Text(name).font(Theme.Typography.system(12.5)).foregroundStyle(HW.ink).accessibilityHidden(true)
            Spacer(minLength: 6)
            Toggle("", isOn: Binding(get: { film[keyPath: on] }, set: { v in change { $0[keyPath: on] = v } }))
                .toggleStyle(HWSwitchStyle()).accessibilityLabel(name)
        }
        .frame(minHeight: 24)
        if film[keyPath: on] {
            row("Amount", film[keyPath: amount] * 100, range.lowerBound * 100 ... range.upperBound * 100, rest * 100, 1,
                { String(format: "%.0f%%", $0) }) { v in change { $0[keyPath: amount] = v / 100 } }
        }
    }
}
