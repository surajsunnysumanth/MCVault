import AppKit
import SwiftUI

/// MCVault's palette and scale in the **Aperture** direction (`design/overhaul/aperture/aperture.css`,
/// `design/overhaul/RATIONALE.md` §4): graphite chrome that gets out of the way, and one signal colour,
/// MotionCam blue, that only ever means "this clip".
///
/// Aperture is the dark appearance. The light appearance keeps the same structure (graphite on paper, the
/// same single signal) so a Mac set to Light still gets a coherent window, but every value below was chosen
/// against the dark one first.
///
/// The token *names* are the ones every view already reads (`Surface.card`, `Accent.text`, …), so a view
/// that has not been restructured (the phone pages, the cache and proxy sheets) still lands in the Aperture
/// palette. What changed is what the names mean:
///
/// - `Accent` is no longer a hue. It is the **graphite accent**: white text, white focus, white rings,
///   graphite fills. Selected navigation, the sorted column, links, focus and progress all read white.
/// - `Signal` is the blue, and the only place the signal colour lives. Use it for exactly three things: the
///   selected clip (frame, list wash, anchor numeral), the playhead, and Send to Resolve. A second blue
///   element on a screen is a bug.
///
/// Colours are written as CSS literals and resolved per appearance at draw time by `dynamic(light:dark:)`,
/// so no view branches on `colorScheme`. `Typography` stands where a port brief would say `Type`: a nested
/// type cannot be called `Type` in Swift without colliding with the `Theme.Type` metatype.
enum Theme {

    // MARK: - Signal (MotionCam blue)

    enum Signal {
        /// `--signal`: the selected clip's frame, the playhead, Send to Resolve.
        static let fill = dynamic(light: "#006b91", dark: "#00c4ff")
        /// `--signal-hi`: hover on Send, and blue *text* (the selected row's name, the anchor numeral).
        static let text = dynamic(light: "#005d78", dark: "#00c4ff")
        /// Pressed Send.
        static let pressed = dynamic(light: "#00536f", dark: "#00abe9")
        /// `--signal-ink`: text on the blue fill.
        static let ink = dynamic(light: "#ffffff", dark: "#04222e")
        /// `--signal-wash`: the selected list row.
        static let wash = dynamic(light: "#006b911f", dark: "#00c4ff21")
        /// The soft glow under Send.
        static let glow = dynamic(light: "#006b9140", dark: "#00c4ff80")
    }

    // MARK: - Accent (graphite: white, never a hue)

    enum Accent {
        /// Large shapes that used to carry the brand hue. Now white: Aperture has no brand colour.
        static let brand = dynamic(light: "#0c0d0e", dark: "#ecedeb")
        /// Filled controls (a push button, a switch that is on): graphite, with `onFill` ink.
        static let fill = dynamic(light: "#2a2c30", dark: "#4c4f50")
        static let pressed = dynamic(light: "#17181b", dark: "#2a2c2d")
        /// What used to be accent-coloured text: selected labels, the sorted column, links. White.
        static let text = dynamic(light: "#0c0d0e", dark: "#ecedeb")
        /// A faint white wash: an active chip, a job pill.
        static let wash = dynamic(light: "#0c0d0e0f", dark: "#ffffff12")
        /// The selected nav item and pill: neutral grey (`--g3`). Orange is reserved for the clip.
        static let selection = dynamic(light: "#e1e2e5", dark: "#3b3d3e")
        static let onFill = dynamic(light: "#ffffff", dark: "#ecedeb")
        /// Focus is white, never orange.
        static let focusHalo = dynamic(light: "#0c0d0e2e", dark: "#ffffff2e")
        /// Rules, rings, focus rings and progress fills: white.
        static let brandLine = dynamic(light: "#0c0d0e", dark: "#ecedeb")
        /// The 1 px light catch on a filled button.
        static let fillHighlight = dynamic(light: "#ffffff29", dark: "#ffffff14")
    }

    // MARK: - Surface

    enum Surface {
        /// `--g0`: the window ground and the recessed wells.
        static let page = dynamic(light: "#f4f4f5", dark: "#0d0e0e")
        /// `--g2`: the inspector, and anything that used to be a card.
        static let card = dynamic(light: "#ffffff", dark: "#262728")
        /// `--g1`: sidebar and toolbar, flat graphite.
        static let sidebar = dynamic(light: "#ececee", dark: "#262728")
        /// `--g3`: fields, selected nav, elevated controls.
        static let field = dynamic(light: "#e4e5e8", dark: "#3b3d3e")
        /// `--g4`: hover and pressed.
        static let hover = dynamic(light: "#d9dadf", dark: "#4c4f50")
        /// `--hair`.
        static let hairline = dynamic(light: "#d4d5da", dark: "#3a3d3e")
        /// What used to be a card's own edge. Aperture has no cards, so it sits just above the hairline.
        static let edge = dynamic(light: "#c9cbd0", dark: "#45484a")
        static let cardHighlight = dynamic(light: "#ffffff00", dark: "#ffffff0a")
        static let heroWash = dynamic(light: "#f4f4f5", dark: "#262728")
        static let shadow = dynamic(light: "#0c0d0e1a", dark: "#00000059")
        /// The poster matte: black in both appearances.
        static let art = dynamic(light: "#000000", dark: "#000000")
        static let artInk = dynamic(light: "#ffffff", dark: "#ffffff")
        static let artMeta = dynamic(light: "#ffffffb3", dark: "#ffffffb3")
        static let artScrim = dynamic(light: "#000000c7", dark: "#000000c7")
        static let artLine = dynamic(light: "#ffffff17", dark: "#ffffff17")
        /// The plate the MotionCam lockup sits on.
        static let attributionField = dynamic(light: "#0c0d0e", dark: "#0d0e0e")
        /// `--matte`: the full-bleed browser behind the pictures.
        static let matte = dynamic(light: "#1b1c1f", dark: "#0d0e0e")
        /// `.lrow:hover`: one step up from the ground.
        static let rowHover = dynamic(light: "#ebebee", dark: "#1b1d1e")
        /// The sheet surface (`.msheet`).
        static let sheet = dynamic(light: "#fbfbfc", dark: "#2a2c2d")
    }

    // MARK: - Text

    enum Text {
        static let primary = dynamic(light: "#0c0d0e", dark: "#ecedeb")
        static let secondary = dynamic(light: "#4a4e55", dark: "#b0b4b2")
        /// 4.8:1 on `#0C0D0E`.
        static let tertiary = dynamic(light: "#686c75", dark: "#8f9491")
    }

    // MARK: - Status

    enum Status {
        /// Sodium.
        static let warning = dynamic(light: "#8a6400", dark: "#f2c94c")
        static let warningWash = dynamic(light: "#f2c94c1f", dark: "#f2c94c12")
        static let warningEdge = dynamic(light: "#8a640055", dark: "#f2c94c33")
        static let error = dynamic(light: "#c0263f", dark: "#ef4f67")
        static let errorWash = dynamic(light: "#ef4f671a", dark: "#ef4f671a")
        static let errorEdge = dynamic(light: "#c0263f55", dark: "#ef4f6755")
        static let ok = dynamic(light: "#13804f", dark: "#48d597")
        static let okWash = dynamic(light: "#48d5971f", dark: "#48d59714")
        static let okEdge = dynamic(light: "#13804f55", dark: "#48d59755")
        /// A tag on the picture (`.frame .tag`): on black in both appearances, amber ink when it warns.
        static let badgeInk = dynamic(light: "#f2c94c", dark: "#f2c94c")
        static let badgeWash = dynamic(light: "#0000008c", dark: "#0000008c")
        static let badgeEdge = dynamic(light: "#f2c94c47", dark: "#f2c94c47")
        /// The six review labels, red to purple (35% at rest, full when set).
        static let labelRed = dynamic(light: "#e5484d", dark: "#ff6b6b")
        static let labelOrange = dynamic(light: "#e8870e", dark: "#ff9f43")
        static let labelYellow = dynamic(light: "#c99a06", dark: "#f2c94c")
        static let labelGreen = dynamic(light: "#13804f", dark: "#48d597")
        static let labelBlue = dynamic(light: "#2f7bd9", dark: "#4fa3ff")
        static let labelPurple = dynamic(light: "#7c5cd6", dark: "#a78bfa")
    }

    // MARK: - Field (the window ground)

    /// Aperture has no lit field behind floating cards: the ground is flat `--g0`. The names stay so the
    /// views that paint "the field" keep compiling; they now paint graphite.
    enum Field {
        static let fieldTop = dynamic(light: "#f4f4f5", dark: "#262728")
        static let fieldBottom = dynamic(light: "#f4f4f5", dark: "#262728")
        static let glow = dynamic(light: "#00000000", dark: "#00000000")
        static let glowWidth: CGFloat = 900
        static let glowHeight: CGFloat = 620

        struct Backdrop: View {
            var body: some View { Rectangle().fill(fieldTop) }
        }
    }

    // MARK: - Glass ("Smoke": the one material, only over pictures)

    enum Glass {
        /// `--smoke`: `#121315` at 66% over a 22 pt blur.
        static let glassFill = dynamic(light: "#121315a8", dark: "#17191ad1")
        /// `--smoke-line`.
        static let glassLine = dynamic(light: "#ffffff17", dark: "#ffffff17")
        static let glassHighlight = dynamic(light: "#ffffff0f", dark: "#ffffff0f")
        /// The solid twin, where nothing scrolls beneath (calendar, a page with no pictures).
        static let solidFill = dynamic(light: "#121315", dark: "#17191a")
    }

    // MARK: - Module (marks)

    enum Module {
        static let moduleStart = dynamic(light: "#2a2c30", dark: "#3b3d3e")
        static let moduleEnd = dynamic(light: "#0c0d0e", dark: "#0d0e0e")
        static let moduleGlyph = dynamic(light: "#f3f4f6", dark: "#f3f4f6")
        static let gradient = LinearGradient(colors: [moduleStart, moduleEnd],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - Control

    enum Control {
        /// Checkboxes, switches, radio rings.
        static let controlEdge = dynamic(light: "#8c9098", dark: "#6b706e")
        static let trafficClose = dynamic(light: "#ff5f57", dark: "#ff5f57")
        static let trafficMin = dynamic(light: "#febc2e", dark: "#febc2e")
        static let trafficMax = dynamic(light: "#28c840", dark: "#28c840")
        /// An unset star (`.stars{color:#3E4146}`).
        static let starOff = dynamic(light: "#c4c6cb", dark: "#606464")
        /// Ticks on the lens-barrel ruler and the mode dial's scale.
        static let tick = dynamic(light: "#a7aab1", dark: "#5c605f")
        static let tickMajor = dynamic(light: "#5d6168", dark: "#b4b8b6")
        static let scale = dynamic(light: "#b9bcc2", dark: "#4b5051")
        /// A volume LED that is idle (not scanned, no disk).
        static let ledIdle = dynamic(light: "#b4b7bd", dark: "#4b5051")
    }

    // MARK: - Radius

    enum Radius {
        /// Aperture has no 20 pt cards; what is left of a card is a 10 pt panel (`.smoke`, the drawer).
        static let card: CGFloat = 10
        static let panel: CGFloat = 8
        static let input: CGFloat = 8
        static let control: CGFloat = 8
        static let pill: CGFloat = 999
        static let icon: CGFloat = 10
        /// `.frame{border-radius:2px}`
        static let thumb: CGFloat = 2
        /// `.msheet{border-radius:14px}`
        static let sheet: CGFloat = 14
    }

    // MARK: - Typography

    /// SF Pro Display for titles, SF Pro Text for body (the system font switches optical size by point
    /// size on its own), SF Mono for metadata and every number.
    enum Typography {
        static let display: CGFloat = 34
        static let title: CGFloat = 24
        static let section: CGFloat = 15
        static let body: CGFloat = 13
        static let callout: CGFloat = 12.5
        static let caption: CGFloat = 11
        static let micro: CGFloat = 10
        /// The calendar's day figure, used once.
        static let display88: CGFloat = 88

        /// Tracking in em, as in the CSS; `tracking(_:size:)` turns it into points for SwiftUI.
        static let trackingDisplay: CGFloat = -0.02
        static let trackingEyebrow: CGFloat = 0.12
        static let heroTracking: CGFloat = -0.04
        static let tileTracking: CGFloat = -0.03
        static let fileTracking: CGFloat = 0
        static let columnTracking: CGFloat = 0.1
        /// `.osd button{letter-spacing:.06em}`, `.idx{.08em}`
        static let osdTracking: CGFloat = 0.06
        static let indexTracking: CGFloat = 0.08

        static let weightRegular: CGFloat = 400
        static let weightMedium: CGFloat = 500
        static let weightSemibold: CGFloat = 600
        static let weightDisplay: CGFloat = 600

        static let lineBody: CGFloat = 1.4
        static let lineTitle: CGFloat = 1.15
        static let lineLoose: CGFloat = 1.5
        static let lineEditorial: CGFloat = 1.5
        static let lineHero: CGFloat = 1.0

        /// SF Pro (Text below 20 pt, Display above).
        static func system(_ size: CGFloat, weight cssWeight: CGFloat = weightRegular) -> Font {
            Font(NSFont.systemFont(ofSize: size, weight: weight(cssWeight)))
        }
        /// SF Pro Display, for titles. The system font is Display at these sizes; named for intent.
        static func display(_ size: CGFloat, weight cssWeight: CGFloat = weightSemibold) -> Font {
            system(size, weight: cssWeight)
        }
        /// SF Mono. Its figures are tabular by construction.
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
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
        static let xxxl: CGFloat = 32
    }

    // MARK: - Motion

    /// Fast and crisp; nothing springs (RATIONALE §4, Motion).
    enum Motion {
        static let quick: Double = 0.12
        static let standard: Double = 0.16
        static let open: Double = 0.22
        static let gentle: Double = 0.5
        static let crossfade: Double = 0.16

        /// `--ease: cubic-bezier(.3,.7,.2,1)`. The name is kept for its callers; it no longer overshoots.
        static func spring(_ duration: Double = standard) -> Animation {
            .timingCurve(0.3, 0.7, 0.2, 1, duration: duration)
        }
        /// Reduce Motion swaps every movement for the crossfade, decided in one place.
        static func animation(_ base: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? .easeInOut(duration: crossfade) : base
        }
    }

    // MARK: - Layout

    enum Layout {
        /// `.win{grid-template-columns:208px 1fr 392px;grid-template-rows:52px 1fr}`
        static let sidebarWidth: CGFloat = 244
        static let inspectorWidth: CGFloat = 344
        static let stroke: CGFloat = 1
        static let strokeActive: CGFloat = 2

        /// The window has no gutters in Aperture; kept for the phone pages' own spacing.
        static let pageGutter: CGFloat = 12
        static let dockHeight: CGFloat = 34
        /// `.lrow{height:46px}`
        static let rowHeight: CGFloat = 46
        static let phoneRow: CGFloat = 30
        static let tableHead: CGFloat = 30

        static let popoverArrowOffset: CGFloat = -5
        static let statusDot: CGFloat = 3
        static let stackNearOffset: CGFloat = 14
        static let treeInset: CGFloat = 16
        static let folderRow: CGFloat = 24
        static let rowPosterWidth: CGFloat = 27
        static let miniHeight: CGFloat = 28
        static let smallControlHeight: CGFloat = 30
        static let stackFarOffset: CGFloat = 34
        static let navHeight: CGFloat = 28
        /// `.bar{height:52px}`
        /// The header: the title screen and the keys, over the lines.
        static let toolbarHeight: CGFloat = 74
        static let largeMark: CGFloat = 40
        static let searchHeight: CGFloat = 30
        static let statusHeight: CGFloat = 34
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
        static let sliderWidth: CGFloat = 80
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
        static let attributionHeight: CGFloat = 30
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
