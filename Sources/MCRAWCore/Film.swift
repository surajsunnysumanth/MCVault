import Foundation
import simd

/// A film stock on a clip, drawn by the Spektrafilm plug-in. Stock and print are kept by name: a plug-in update may
/// move them around its menus.
public struct Film: Codable, Equatable, Hashable, Sendable {
    /// The plug-in's own name for the menu the stock is in ("Motion Picture", "Still Film"…).
    public var category: String
    public var stock: String
    /// The paper or print film. Nil for slides, which are seen as they are.
    public var print: String?
    public var format = "35mm"
    /// Stops: how much light the film gets, and how much the print gets.
    public var exposure = 0.0
    public var printExposure = 0.0
    /// Stops of push (+) or pull (−) in the developer.
    public var push = 0.0
    public var halation = false
    public var halationAmount = 1.0
    public var grain = false
    public var grainAmount = 1.0
    public var diffusion = false
    public var diffusionAmount = 0.5

    public init(category: String, stock: String, print: String?) {
        self.category = category; self.stock = stock; self.print = print
    }

    public static let exposureRange = -3.0 ... 3.0
    public static let pushRange = -2.0 ... 2.0
    public static let halationRange = 0.0 ... 4.0
    public static let grainRange = 0.0 ... 2.0
    public static let diffusionRange = 0.0 ... 2.0

    /// Any of the three slow ones.
    public var hasEffects: Bool { halation || grain || diffusion }

    /// The stock without its maker, for a narrow key.
    public var shortName: String { Self.short(stock) }
    public static func short(_ name: String) -> String {
        for maker in ["Kodak Professional ", "Kodak ", "Fujifilm ", "Ilford "] where name.hasPrefix(maker) {
            return String(name.dropFirst(maker.count))
        }
        return name
    }

    /// This film's settings on another stock: a print only fits its own kind of film, so that starts afresh.
    public func changed(to other: Film) -> Film {
        var f = self
        f.stock = other.stock
        if f.category != other.category { f.category = other.category; f.print = other.print }
        return f
    }

    public func clamped() -> Film {
        func c(_ v: Double, _ r: ClosedRange<Double>, _ rest: Double) -> Double { v.isFinite ? min(r.upperBound, max(r.lowerBound, v)) : rest }
        var f = self
        f.exposure = c(exposure, Self.exposureRange, 0)
        f.printExposure = c(printExposure, Self.exposureRange, 0)
        f.push = c(push, Self.pushRange, 0)
        f.halationAmount = c(halationAmount, Self.halationRange, 1)
        f.grainAmount = c(grainAmount, Self.grainRange, 1)
        f.diffusionAmount = c(diffusionAmount, Self.diffusionRange, 0.5)
        return f
    }

    enum CodingKeys: String, CodingKey {
        case category, stock, print, format, exposure, printExposure, push
        case halation, halationAmount, grain, grainAmount, diffusion, diffusionAmount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(category: try c.decode(String.self, forKey: .category), stock: try c.decode(String.self, forKey: .stock),
                  print: try c.decodeIfPresent(String.self, forKey: .print))
        func n(_ k: CodingKeys, _ v: Double) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? v }
        func b(_ k: CodingKeys) throws -> Bool { try c.decodeIfPresent(Bool.self, forKey: k) ?? false }
        format = try c.decodeIfPresent(String.self, forKey: .format) ?? format
        exposure = try n(.exposure, 0); printExposure = try n(.printExposure, 0); push = try n(.push, 0)
        halation = try b(.halation); halationAmount = try n(.halationAmount, 1)
        grain = try b(.grain); grainAmount = try n(.grainAmount, 1)
        diffusion = try b(.diffusion); diffusionAmount = try n(.diffusionAmount, 0.5)
    }

    /// The plug-in's settings, in the order they have to be made: a category fills the menu its stock is picked from.
    /// `@` picks from a menu by name.
    var settings: [String] {
        func n(_ v: Double) -> String { String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), v) }
        var s = ["inputColorSpace=@\(Self.inputSpace)", "filmCategory=@\(category)", "film=@\(stock)"]
        if let print, let shelf = FilmCatalogue.printCategory(for: category) {
            s += ["process=0", "printCategory=@\(shelf)", "paper=@\(print)", "printExposureEv=\(n(printExposure))"]
        } else {
            s += ["process=1"]
        }
        s += ["filmFormat=@\(format)", "filmExposureEv=\(n(exposure))", "filmPushPullStops=\(n(push))",
              "quickHalationEnabled=\(halation ? 1 : 0)", "quickGrainEnabled=\(grain ? 1 : 0)", "quickCameraDiffusionEnabled=\(diffusion ? 1 : 0)"]
        if halation { s.append("halationAmount=\(n(halationAmount))") }
        if grain { s.append("grainAmount=\(n(grainAmount))") }
        if diffusion { s.append("cameraDiffusionStrength=\(n(diffusionAmount))") }
        return s
    }
    static let inputSpace = "Apple Log"
}

/// What the installed plug-in offers.
public struct FilmCatalogue: Equatable, Sendable {
    public let version: String
    /// By the plug-in's own menu names.
    let stocks: [String: [String]]
    let prints: [String: [String]]
    public let formats: [String]

    /// How the picker sorts the stocks.
    public enum Shelf: String, CaseIterable, Sendable {
        case cinema = "Cinema", still = "Still", slide = "Slide", blackAndWhite = "B&W"
        var categories: [String] {
            switch self {
            case .cinema: ["Motion Picture"]
            case .still: ["Still Film"]
            case .slide: [FilmCatalogue.slides]
            case .blackAndWhite: ["B&W Motion Picture", "B&W Still Film"]
            }
        }
    }
    static let slides = "Positive/Slide Film"

    public init(version: String, stocks: [String: [String]], prints: [String: [String]], formats: [String]) {
        self.version = version; self.stocks = stocks; self.prints = prints; self.formats = formats
    }

    init?(version: String, json: String) {
        guard let o = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let stocks = o["stocks"] as? [String: [String]], let prints = o["prints"] as? [String: [String]],
              let formats = o["formats"] as? [String], !stocks.isEmpty else { return nil }
        self.init(version: version, stocks: stocks, prints: prints, formats: formats)
    }

    public static func shelf(of film: Film) -> Shelf { Shelf.allCases.first { $0.categories.contains(film.category) } ?? .still }

    public func films(on shelf: Shelf) -> [Film] {
        shelf.categories.flatMap { c in (stocks[c] ?? []).map { Film(category: c, stock: $0, print: usualPrint(for: c)) } }
    }

    static func printCategory(for category: String) -> String? { category == slides ? nil : category }

    public func prints(for film: Film) -> [String] { Self.printCategory(for: film.category).flatMap { prints[$0] } ?? [] }

    private func usualPrint(for category: String) -> String? {
        let all = Self.printCategory(for: category).flatMap { prints[$0] } ?? []
        return all.first { ["Kodak Vision 2383", "Kodak Professional Portra Endura"].contains($0) } ?? all.first
    }

    /// What `film` asks for that this version of the plug-in does not have.
    public func missing(from film: Film) -> String? {
        if stocks[film.category]?.contains(film.stock) != true { return film.stock }
        if let p = film.print, !prints(for: film).contains(p) { return p }
        return formats.contains(film.format) ? nil : film.format
    }
}

/// The film half of a look: what goes to the plug-in, and the table that makes graded Apple Log for it. The light
/// controls come before the film, as on a set. There is no shoulder: the film has its own.
public struct FilmPass: Equatable, Sendable {
    public let film: Film
    public let table: CubeFile
    public let local: LocalTone?
    private let id = UUID()

    public static func == (a: FilmPass, b: FilmPass) -> Bool { a.id == b.id }
}

extension GradeRender {
    /// Nil without a film.
    public static func film(grade: Grade, colour: CameraColour?, size: Int = GradeCube.finalSize,
                            input: DirectLogCST.Profile? = nil) -> FilmPass? {
        guard let film = grade.activeFilm?.clamped() else { return nil }
        let pipeline = GradePipeline(grade: grade, colour: colour, stage: .afterLocal, input: input, forFilm: true)
        let n = size, d = Double(size - 1)
        // The renderer looks the table up at 255/256 of the decoder's value (swscale's gain, part of the standard
        // look). The film is to get the value itself.
        let gain = input == nil ? 256.0 / 255 : 1
        var values = [Float](repeating: 0, count: n * n * n * 4)
        values.withUnsafeMutableBufferPointer { buf in
            let p = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for g in 0 ..< n {
                    for r in 0 ..< n {
                        let node = SIMD3(Double(r) / d, Double(g) / d, Double(b) / d) * gain
                        let out: SIMD3<Double>
                        if let input {
                            let lin = pipeline.evaluate(linear: input.sceneLinear(node))
                            out = SIMD3(AppleLog.fromLinear(lin.x), AppleLog.fromLinear(lin.y), AppleLog.fromLinear(lin.z))
                        } else {
                            out = pipeline.evaluate(node)
                        }
                        let i = ((b * n + g) * n + r) * 4
                        for c in 0 ..< 3 { p[i + c] = Float(max(0, out[c])) }
                    }
                }
            }
        }
        return FilmPass(film: film, table: CubeFile(title: "mcvault film", size: n, values: values),
                        local: pipeline.localTone(colour: colour, input: input))
    }
}
