import AppKit
import SwiftUI

/// MCVault's palette and scale: all 158 tokens of `design/TOKENS.css`, both appearances. TOKENS.css is
/// extracted mechanically from the token block at the top of `design/mockup.html` (the spec), so the
/// three agree; that includes the round-3 additions in `design/NOTES.md` (`--brandLine`, `--artScrim`,
/// `--fillHighlight`, `--artLine`, `--pageGutter`, `--dockHeight`, `--rowHeight`, `--phoneRow`,
/// `--tableHead`) and the re-set pane widths (`--sidebar-width` 232, `--inspector-width` 348).
/// Three CSS tokens have no constant here because SwiftUI has no slot for them as values:
/// `--font-system` and `--font-mono` are `Typography.system(_:)`/`mono(_:)`, and `--motion-spring`
/// is `Motion.spring(_:)`.
///
/// Names are the CSS custom properties with the group prefix dropped (`--type-body` → `Typography.body`,
/// `--Layout-navHeight` → `Layout.navHeight`), so this file and the CSS read side by side. Colours are
/// written as the CSS literals and resolved per appearance at draw time by `dynamic(light:dark:)`, so
/// no view branches on `colorScheme`.
///
/// Grouped like Kista's `AppTheme`. `Typography` stands where the port brief says `Type`: a nested type
/// cannot be called `Type` in Swift without colliding with the `Theme.Type` metatype.
///
enum Theme {

    // MARK: - Accent

    enum Accent {
        /// Large shapes only. Rules, edges, rings and fills use `brandLine`.
        static let brand = dynamic(light: "#00c4ff", dark: "#00c4ff")
        /// Filled controls that carry white text.
        static let fill = dynamic(light: "#006684", dark: "#006684")
        static let pressed = dynamic(light: "#004f69", dark: "#004f69")
        /// Accent-coloured text: selected labels, the sorted column, links.
        static let text = dynamic(light: "#005d78", dark: "#72deff")
        static let wash = dynamic(light: "#e5f4fa", dark: "#0c3447")
        /// The selected row, nav item and pill.
        static let selection = dynamic(light: "#dcf1f8", dark: "#123d50")
        static let onFill = dynamic(light: "#ffffff", dark: "#ffffff")
        static let focusHalo = dynamic(light: "#00c4ff38", dark: "#00c4ff38")
        /// The boundary colour: rules, selection edges, focus rings, progress fills.
        /// Light measures 4.16:1 on card, 3.59 on selection, 3.64 on field (NOTES.md).
        static let brandLine = dynamic(light: "#0085b3", dark: "#00c4ff")
        /// The 1 px light catch on a filled button, and a kbd edge on fill.
        static let fillHighlight = dynamic(light: "#ffffff29", dark: "#ffffff29")
    }

    // MARK: - Surface

    enum Surface {
        static let page = dynamic(light: "#f7f6f2", dark: "#061320")
        /// Cards: the browser, every inspector card.
        static let card = dynamic(light: "#fffefa", dark: "#0b1e30")
        /// Translucent, over the field.
        static let sidebar = dynamic(light: "#f7f6f2cc", dark: "#061320cc")
        /// Inputs, wells, minis.
        static let field = dynamic(light: "#eaf0f2", dark: "#132b40")
        static let hover = dynamic(light: "#e0eaf0", dark: "#17364b")
        /// Separators between rows and columns. Not a boundary.
        static let hairline = dynamic(light: "#d6e0e5", dark: "#244155")
        /// A card's own edge.
        static let edge = dynamic(light: "#c6d4dd", dark: "#29485d")
        static let cardHighlight = dynamic(light: "#ffffff", dark: "#ffffff12")
        static let heroWash = dynamic(light: "#ecf3f6", dark: "#102b40")
        /// Card shadow: `0 1px 2px`.
        static let shadow = dynamic(light: "#0b223712", dark: "#00000040")
        /// Behind posters and the preview, in both appearances.
        static let art = dynamic(light: "#030b13", dark: "#030b13")
        static let artInk = dynamic(light: "#ffffff", dark: "#ffffff")
        static let artMeta = dynamic(light: "#c1d3e2", dark: "#c1d3e2")
        static let artScrim = dynamic(light: "#030b13c7", dark: "#030b13c7")
        static let artLine = dynamic(light: "#ffffff1f", dark: "#ffffff1f")
        /// The plate the MotionCam lockup sits on.
        static let attributionField = dynamic(light: "#061320", dark: "#061320")
    }

    // MARK: - Text

    enum Text {
        static let primary = dynamic(light: "#0b2237", dark: "#f4f8fc")
        static let secondary = dynamic(light: "#42586b", dark: "#b3c5d5")
        /// Worst case 5.02:1 (light, on selection).
        static let tertiary = dynamic(light: "#52677a", dark: "#9db2c5")
    }

    // MARK: - Status

    enum Status {
        static let warning = dynamic(light: "#715300", dark: "#f2b30e")
        static let warningWash = dynamic(light: "#fff4c2", dark: "#1b2b38")
        static let warningEdge = dynamic(light: "#71530055", dark: "#f2b30e55")
        static let error = dynamic(light: "#ad1535", dark: "#ff7385")
        static let errorWash = dynamic(light: "#fbecef", dark: "#301525")
        static let errorEdge = dynamic(light: "#ad153540", dark: "#ff738540")
        static let ok = dynamic(light: "#176446", dark: "#7cddb8")
        static let okWash = dynamic(light: "#e4f4ec", dark: "#0f302e")
        static let okEdge = dynamic(light: "#17644640", dark: "#7cddb840")
        /// The amber badge ("Filed by shooting day"); the same in both appearances.
        static let badgeInk = dynamic(light: "#f2b30e", dark: "#f2b30e")
        static let badgeWash = dynamic(light: "#102538", dark: "#102538")
        static let badgeEdge = dynamic(light: "#f2b30e55", dark: "#f2b30e55")
        /// The six review labels, red to purple.
        static let labelRed = dynamic(light: "#ad1535", dark: "#ff7385")
        static let labelOrange = dynamic(light: "#715300", dark: "#f2b30e")
        static let labelYellow = dynamic(light: "#715300", dark: "#f2d86a")
        static let labelGreen = dynamic(light: "#176446", dark: "#7cddb8")
        static let labelBlue = dynamic(light: "#005d78", dark: "#00c4ff")
        static let labelPurple = dynamic(light: "#5e5595", dark: "#b6b4f4")
    }

    // MARK: - Field (one light source behind the whole window)

    /// `radial-gradient(glowWidth glowHeight at 14% -6%, glow, transparent 70%)` over
    /// `linear-gradient(180deg, fieldTop, fieldBottom)`.
    enum Field {
        static let fieldTop = dynamic(light: "#faf9f5", dark: "#0a2134")
        static let fieldBottom = dynamic(light: "#edf1f3", dark: "#030b13")
        static let glow = dynamic(light: "#00c4ff0c", dark: "#00c4ff20")
        static let glowWidth: CGFloat = 900
        static let glowHeight: CGFloat = 620

        /// The field, drawn in the coordinates of a view whose origin is the window's and whose height
        /// is the window's. The glow's 14% is taken of the 1600 pt design width, not the live window's,
        /// which a view cannot see.
        struct Backdrop: View {
            var body: some View {
                Canvas { ctx, size in
                    ctx.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(Gradient(colors: [fieldTop, fieldBottom]),
                                                   startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    // An ellipse of glowWidth × glowHeight radii is a circle of glowHeight, stretched.
                    var glowCtx = ctx
                    glowCtx.translateBy(x: 0.14 * Layout.screenWidth, y: -0.06 * size.height)
                    glowCtx.scaleBy(x: glowWidth / glowHeight, y: 1)
                    let r = glowHeight
                    glowCtx.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
                                 with: .radialGradient(Gradient(stops: [.init(color: glow, location: 0),
                                                                        .init(color: glow.opacity(0), location: 0.7),
                                                                        .init(color: glow.opacity(0), location: 1)]),
                                                       center: .zero, startRadius: 0, endRadius: r))
                }
            }
        }
    }

    // MARK: - Glass (the activity dock)

    enum Glass {
        static let glassFill = dynamic(light: "#fffefaed", dark: "#0b1e30ed")
        static let glassLine = dynamic(light: "#0b223718", dark: "#ffffff14")
        static let glassHighlight = dynamic(light: "#ffffff", dark: "#ffffff16")
    }

    // MARK: - Module (marks)

    enum Module {
        static let moduleStart = dynamic(light: "#12435f", dark: "#12435f")
        static let moduleEnd = dynamic(light: "#061320", dark: "#061320")
        static let moduleGlyph = dynamic(light: "#00c4ff", dark: "#00c4ff")
        static let gradient = LinearGradient(colors: [moduleStart, moduleEnd],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - Control

    enum Control {
        /// Checkboxes, switches, the add-filter dashes. Dark 4.77:1 on card, light 4.39.
        static let controlEdge = dynamic(light: "#617b8f", dark: "#6e8ca1")
        static let trafficClose = dynamic(light: "#788a96", dark: "#60798d")
        static let trafficMin = dynamic(light: "#788a96", dark: "#60798d")
        static let trafficMax = dynamic(light: "#788a96", dark: "#60798d")
    }

    // MARK: - Radius

    enum Radius {
        static let card: CGFloat = 20
        static let panel: CGFloat = 16
        static let input: CGFloat = 14
        static let control: CGFloat = 8
        static let pill: CGFloat = 999
        static let icon: CGFloat = 10
        static let thumb: CGFloat = 4
    }

    // MARK: - Typography (`--type-*`, `--tracking-*`, `--font-*`, `--Typography-*`)

    enum Typography {
        static let display: CGFloat = 34
        static let title: CGFloat = 25
        static let section: CGFloat = 15
        static let body: CGFloat = 13
        static let callout: CGFloat = 12
        static let caption: CGFloat = 11
        static let micro: CGFloat = 10
        /// The calendar's day number in the day detail, used once.
        static let display88: CGFloat = 88

        /// Tracking in em, as in the CSS; `tracking(_:size:)` turns it into points for SwiftUI.
        static let trackingDisplay: CGFloat = -0.02
        static let trackingEyebrow: CGFloat = 0.12
        static let heroTracking: CGFloat = -0.04
        static let tileTracking: CGFloat = -0.03
        static let fileTracking: CGFloat = -0.025
        static let columnTracking: CGFloat = 0.08

        /// CSS weights. 650 sits between SwiftUI's `.semibold` (600) and `.bold` (700); `weight(_:)`
        /// reaches it through the variable system font.
        static let weightRegular: CGFloat = 400
        static let weightMedium: CGFloat = 500
        static let weightSemibold: CGFloat = 600
        static let weightDisplay: CGFloat = 650

        /// Line-height multipliers, as in the CSS; `lineSpacing(_:size:)` turns one into SwiftUI's
        /// extra leading.
        static let lineBody: CGFloat = 1.4
        static let lineTitle: CGFloat = 1.15
        static let lineLoose: CGFloat = 1.65
        static let lineEditorial: CGFloat = 1.7
        static let lineHero: CGFloat = 1.05

        /// `--font-system`.
        static func system(_ size: CGFloat, weight cssWeight: CGFloat = weightRegular) -> Font {
            Font(NSFont.systemFont(ofSize: size, weight: weight(cssWeight)))
        }
        /// `--font-mono`.
        static func mono(_ size: CGFloat, weight cssWeight: CGFloat = weightRegular) -> Font {
            Font(NSFont.monospacedSystemFont(ofSize: size, weight: weight(cssWeight)))
        }
        static func tracking(_ em: CGFloat, size: CGFloat) -> CGFloat { em * size }
        static func lineSpacing(_ multiplier: CGFloat, size: CGFloat) -> CGFloat { (multiplier - 1) * size }

        /// CSS 100…900 onto AppKit's −1…1 scale, interpolated between the named stops.
        static func weight(_ css: CGFloat) -> NSFont.Weight {
            let stops: [(CGFloat, NSFont.Weight)] = [
                (100, .ultraLight), (200, .thin), (300, .light), (400, .regular), (500, .medium),
                (600, .semibold), (700, .bold), (800, .heavy), (900, .black),
            ]
            guard css > stops[0].0 else { return stops[0].1 }
            for (lo, hi) in zip(stops, stops.dropFirst()) where css <= hi.0 {
                let t = (css - lo.0) / (hi.0 - lo.0)
                return NSFont.Weight(lo.1.rawValue + t * (hi.1.rawValue - lo.1.rawValue))
            }
            return stops[stops.count - 1].1
        }
    }

    // MARK: - Space

    enum Space {
        static let hair: CGFloat = 2
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 6
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        /// Also `--Space-xl`, which the CSS repeats with the same value.
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
        static let xxxl: CGFloat = 32
    }

    // MARK: - Motion

    enum Motion {
        static let quick: Double = 0.18
        static let standard: Double = 0.22
        static let open: Double = 0.28
        static let gentle: Double = 0.36
        static let crossfade: Double = 0.16

        /// `--motion-spring: cubic-bezier(.2,.85,.3,1.08)`.
        static func spring(_ duration: Double = standard) -> Animation {
            .timingCurve(0.2, 0.85, 0.3, 1.08, duration: duration)
        }
        /// Reduce Motion swaps every movement for the crossfade, decided in one place.
        static func animation(_ base: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? .easeInOut(duration: crossfade) : base
        }
    }

    // MARK: - Layout (`--sidebar-width`, `--inspector-width`, `--stroke*`, the round-3 additions, `--Layout-*`)

    enum Layout {
        static let sidebarWidth: CGFloat = 232
        static let inspectorWidth: CGFloat = 348
        static let stroke: CGFloat = 1
        static let strokeActive: CGFloat = 2

        static let pageGutter: CGFloat = 12
        static let dockHeight: CGFloat = 40
        static let rowHeight: CGFloat = 42
        static let phoneRow: CGFloat = 30
        static let tableHead: CGFloat = 30

        static let popoverArrowOffset: CGFloat = -5
        static let statusDot: CGFloat = 3
        static let stackNearOffset: CGFloat = 14
        static let treeInset: CGFloat = 21
        static let folderRow: CGFloat = 23
        static let rowPosterWidth: CGFloat = 27
        static let miniHeight: CGFloat = 28
        static let smallControlHeight: CGFloat = 30
        static let stackFarOffset: CGFloat = 34
        static let navHeight: CGFloat = 36
        static let toolbarHeight: CGFloat = 38
        static let largeMark: CGFloat = 40
        static let searchHeight: CGFloat = 42
        static let statusHeight: CGFloat = 44
        static let dayComfortable: CGFloat = 45
        static let rowComfortable: CGFloat = 46
        static let footerInset: CGFloat = 48
        static let headerTop: CGFloat = 49
        static let tableTitleHeight: CGFloat = 52
        static let batchPosterHeight: CGFloat = 64
        static let batchPosterWidth: CGFloat = 66
        static let contentBottom: CGFloat = 76
        static let batchPosterLarge: CGFloat = 88
        static let dayBarMax: CGFloat = 90
        static let batchStageLarge: CGFloat = 92
        static let sliderWidth: CGFloat = 100
        static let contentTop: CGFloat = 160
        static let previewHeight: CGFloat = 165
        static let previewComfortable: CGFloat = 185
        static let calendarInspectorTop: CGFloat = 218
        static let contentLeading: CGFloat = 248
        static let screenHeight: CGFloat = 1000
        static let popoverOffset: CGFloat = 1024
        static let screenWidth: CGFloat = 1600
        static let brandWidth: CGFloat = 92
        static let ringSize: CGFloat = 28
        static let attributionHeight: CGFloat = 34
        static let previewAttributed: CGFloat = 157
        static let emptyWidth: CGFloat = 360
    }

    // MARK: - Helpers

    /// A light/dark pair written as CSS hex literals (`#rrggbb` or `#rrggbbaa`), resolved at draw time.
    static func dynamic(light: String, dark: String) -> Color {
        let l = color(light), d = color(dark)
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l
        })
    }

    /// `#rrggbb` or `#rrggbbaa` in sRGB. A malformed literal is a programming error in this file.
    static func color(_ css: String) -> NSColor {
        let hex = css.hasPrefix("#") ? String(css.dropFirst()) : css
        guard hex.count == 6 || hex.count == 8, let v = UInt32(hex, radix: 16) else {
            preconditionFailure("Theme: bad colour literal \(css)")
        }
        let rgba = hex.count == 6 ? (v << 8) | 0xFF : v
        return NSColor(srgbRed: CGFloat((rgba >> 24) & 0xFF) / 255,
                       green: CGFloat((rgba >> 16) & 0xFF) / 255,
                       blue: CGFloat((rgba >> 8) & 0xFF) / 255,
                       alpha: CGFloat(rgba & 0xFF) / 255)
    }
}
