import CoreGraphics

/// The app's own icon set: one 20-point grid, one line weight. Each icon has at most one accent, which says
/// what the key does to a file. Red takes the original away, green adds and leaves it alone.
enum HWIcon: String, CaseIterable {
    case grid, flag, reject, rotateLeft, rotateRight, still, proxy, move, copy
    case folder, look, refresh, gear, enlarge, undo, sort, tree, keep
    case more, find, dropper, auto, split, reset, gcopy, gpaste, movie
    case film, seq, back, prev, next, play, pause, stop, sound
    case trash, slip, selectAll, smallTiles, check, library, phone, mac, cable
    case phoneToMac, tag, note, star, label, warn, wireless

    enum Ink { case main, accent, add, remove, still, proxy }
    enum Geometry { case path(String), circle(CGFloat, CGFloat, CGFloat) }

    struct Layer {
        let geometry: Geometry
        let ink: Ink
        let filled: Bool
        let width: CGFloat
        let dashed: Bool
        /// Drawn a touch smaller than its grid.
        let shrunk: Bool

        init(_ geometry: Geometry, _ ink: Ink = .main, filled: Bool = false, width: CGFloat = 1.8,
             dashed: Bool = false, shrunk: Bool = false) {
            self.geometry = geometry; self.ink = ink; self.filled = filled
            self.width = width; self.dashed = dashed; self.shrunk = shrunk
        }
    }

    var layers: [Layer] {
        switch self {
        case .grid: [
            .init(.path("M3 3h6v6H3zM11 3h6v6h-6zM3 11h6v6H3zM11 11h6v6h-6z"), filled: true),
        ]
        case .flag: [
            .init(.path("M5 18V3")),
            .init(.path("M5 3h11l-3 4 3 4H5z"), .accent, filled: true),
        ]
        case .reject: [
            .init(.path("M4 4l12 12M16 4L4 16"), width: 2.6),
        ]
        case .rotateLeft: [
            .init(.path("M4 9a6.5 6.5 0 1 1 1.6 5.6")),
            .init(.path("M3.6 4v5.2h5.2"), .accent),
        ]
        case .rotateRight: [
            .init(.path("M16 9a6.5 6.5 0 1 0-1.6 5.6")),
            .init(.path("M16.4 4v5.2h-5.2"), .accent),
        ]
        case .still: [
            .init(.path("M2.5 4h15v12h-15z")),
            .init(.path("M3 14l4-4.5 3 3 2.5-2.5 4.5 4")),
            .init(.circle(13, 7.3, 1.6), .still, filled: true),
        ]
        case .proxy: [
            .init(.path("M2 3.5h13v9H2z")),
            .init(.path("M10 9.5h8v6.5h-8z"), .proxy, filled: true),
        ]
        case .move: [
            .init(.path("M2.5 16V4.5h5l1.5 2h8.5V9")),
            .init(.path("M2.5 16h5")),
            .init(.path("M9.5 14h8M14.5 11l3 3-3 3"), .remove, width: 2.3),
        ]
        case .copy: [
            .init(.path("M2.5 16V4.5h5l1.5 2h8.5V9")),
            .init(.path("M2.5 16h6")),
            .init(.path("M14 10.5v7M10.5 14h7"), .add, width: 2.3),
        ]
        case .folder: [
            .init(.path("M2.5 16V4.5h5l1.5 2h8.5V16z")),
        ]
        case .look: [
            .init(.circle(10, 7.2, 4.4)),
            .init(.circle(7, 12.3, 4.4)),
            .init(.circle(13, 12.3, 4.4), .accent),
        ]
        case .refresh: [
            .init(.path("M16.5 8.5A7 7 0 0 0 4 6.5M3.5 11.5a7 7 0 0 0 12.5 2")),
            .init(.path("M3.5 2.8v4.2h4.2M16.5 17.2V13h-4.2"), .accent),
        ]
        case .gear: [
            .init(.path("M8.6 2h2.8l.5 2.3 1.5.6 2-1.2 2 2-1.2 2 .6 1.5 2.2.4v2.8l-2.2.5-.6 1.5 1.2 2-2 2-2-1.2-1.5.6-.5 2.2H8.6l-.5-2.2-1.5-.6-2 1.2-2-2 1.2-2-.6-1.5L1 12.4V9.6l2.2-.5.6-1.5-1.2-2 2-2 2 1.2 1.5-.6z"), shrunk: true),
            .init(.circle(10, 10, 2.5), .accent, filled: true),
        ]
        case .enlarge: [
            .init(.path("M3 8V3h5M17 12v5h-5")),
            .init(.path("M11.5 8.5L17 3M12.5 3H17v4.5M8.5 11.5L3 17M7.5 17H3v-4.5"), .accent),
        ]
        case .undo: [
            .init(.path("M7 4L3 8l4 4")),
            .init(.path("M3.5 8H12a4.5 4.5 0 0 1 0 9H8")),
        ]
        case .sort: [
            .init(.path("M3 5h14M3 10h9M3 15h5")),
        ]
        case .tree: [
            .init(.path("M4 2.5V15h4M4 8h4")),
            .init(.path("M10 5.8h7v4.5h-7zM10 12.8h7v4.5h-7z"), filled: true),
        ]
        case .keep: [
            .init(.path("M5 2.5h10V17l-5-4-5 4z")),
        ]
        case .more: [
            .init(.path("M3 8.5h3v3H3zM8.5 8.5h3v3h-3zM14 8.5h3v3h-3z"), filled: true),
        ]
        case .find: [
            .init(.circle(8.5, 8.5, 5.5)),
            .init(.path("M12.7 12.7L17.5 17.5")),
        ]
        case .dropper: [
            .init(.path("M11 5.5l3.5 3.5M12.2 7.3L4.5 15v1.5H6l7.7-7.7")),
            .init(.path("M12.5 4.5l2-2 3 3-2 2z"), .accent, filled: true),
        ]
        case .auto: [
            .init(.path("M3 17L10 10")),
            .init(.path("M12.5 2v4M12.5 10v3M7.5 7.8h3M14.8 7.8h3.2"), .accent),
        ]
        case .split: [
            .init(.circle(10, 10, 7)),
            .init(.path("M10 3a7 7 0 0 0 0 14z"), filled: true),
        ]
        case .reset: [
            .init(.path("M3 6h14M3 14h14")),
            .init(.circle(10, 6, 2.3), .accent, filled: true),
            .init(.circle(10, 14, 2.3), .accent, filled: true),
        ]
        case .gcopy: [
            .init(.path("M2.5 6h8M2.5 14h8")),
            .init(.circle(5, 6, 1.9), filled: true),
            .init(.circle(8, 14, 1.9), filled: true),
            .init(.path("M15.5 16V5M12.7 7.8L15.5 5l2.8 2.8"), .accent),
        ]
        case .gpaste: [
            .init(.path("M2.5 6h8M2.5 14h8")),
            .init(.circle(5, 6, 1.9), filled: true),
            .init(.circle(8, 14, 1.9), filled: true),
            .init(.path("M15.5 4v11M12.7 12.2l2.8 2.8 2.8-2.8"), .accent),
        ]
        case .movie: [
            .init(.path("M12.5 7V3.5h-10v13h10V13")),
            .init(.path("M4.3 5.3h1.7v1.7H4.3zM4.3 9.1h1.7v1.7H4.3zM4.3 13h1.7v1.7H4.3z"), filled: true),
            .init(.path("M8.5 10h9.5M15 7l3 3-3 3"), .accent),
        ]
        case .film: [
            .init(.path("M2.5 3.5h15v13h-15zM6.5 3.5v13M13.5 3.5v13M2.5 7.8h4M2.5 12.2h4M13.5 7.8h4M13.5 12.2h4")),
        ]
        case .seq: [
            .init(.path("M2.5 8h10v9h-10z")),
            .init(.path("M5 5.5h10v9M7.5 3h10v9")),
        ]
        case .back: [
            .init(.path("M9 4l-6 6 6 6M3.5 10H17")),
        ]
        case .prev: [
            .init(.path("M12.5 4l-6 6 6 6")),
        ]
        case .next: [
            .init(.path("M7.5 4l6 6-6 6")),
        ]
        case .play: [
            .init(.path("M5.5 2.5v15l12-7.5z"), filled: true),
        ]
        case .pause: [
            .init(.path("M4.5 3H8v14H4.5zM12 3h3.5v14H12z"), filled: true),
        ]
        case .stop: [
            .init(.path("M4 4h12v12H4z"), filled: true),
        ]
        case .sound: [
            .init(.path("M2.5 7.5h3l4-3.5v12l-4-3.5h-3z"), filled: true),
            .init(.path("M12.5 7.5q2 2.5 0 5M15 5q4 5 0 10"), .accent),
        ]
        case .trash: [
            .init(.path("M3 5.5h14M8 5V3h4v2"), .remove),
            .init(.path("M5 5.5l1 12h8l1-12M8.5 9v5M11.5 9v5")),
        ]
        case .slip: [
            .init(.path("M4.5 2.5h11v15l-2.2-1.5-1.8 1.5-1.5-1.5-1.5 1.5L6.7 16l-2.2 1.5z")),
            .init(.path("M7.5 7h5M7.5 10.5h5")),
        ]
        case .selectAll: [
            .init(.path("M3 3h14v14H3z"), dashed: true),
            .init(.path("M6.5 10.2l2.5 2.5 4.8-5.2"), .accent),
        ]
        case .smallTiles: [
            .init(.path("M4 5h3v3H4zM8.5 5h3v3h-3zM13 5h3v3h-3zM4 10h3v3H4zM8.5 10h3v3h-3zM13 10h3v3h-3z"), filled: true),
        ]
        case .check: [
            .init(.path("M2.5 3h8v14h-8z")),
            .init(.path("M5 7h3M5 10h3")),
            .init(.path("M10.5 12.5l2.7 2.7L18 9.5"), .add, width: 2.2),
        ]
        case .library: [
            .init(.path("M3 3v14M7 3v14M11 3v14")),
            .init(.path("M14 4l3.5 12.5"), .add),
        ]
        case .phone: [
            .init(.path("M6 2h8v16H6zM9 15.5h2")),
        ]
        case .mac: [
            .init(.path("M3 4h14v9H3zM1.5 16h17")),
        ]
        case .cable: [
            .init(.path("M10 18V4M10 13l4-2V8.5M10 11L6.5 9V7")),
            .init(.circle(10, 3.5, 1.6), filled: true),
        ]
        case .phoneToMac: [
            .init(.path("M1.5 4h6v12h-6z")),
            .init(.path("M14 5.5h4.5v9H14")),
            .init(.path("M9.5 10h6M13 7.5l2.5 2.5-2.5 2.5"), .remove),
        ]
        case .wireless: [
            .init(.path("M2.5 6h6v12h-6zM4.75 15.5h1.5")),
            .init(.path("M11.5 8.5a3.5 3.5 0 0 1 3.5 3.5M11.5 4.5a7.5 7.5 0 0 1 7.5 7.5"), .accent),
            .init(.circle(11.8, 11.7, 1.2), .accent, filled: true),
        ]
        case .tag: [
            .init(.path("M3 3h7l7.5 7.5-7 7L3 10z")),
            .init(.circle(6.8, 6.8, 1.3), filled: true),
        ]
        case .note: [
            .init(.path("M3 3h14v10l-4 4H3zM6 7.5h8M6 11h5")),
        ]
        case .star: [
            .init(.path("M10 2l2.5 5.4 5.9.7-4.4 4 1.2 5.9L10 15.1 4.8 18 6 12.1l-4.4-4 5.9-.7z"), filled: true),
        ]
        case .label: [
            .init(.path("M4.5 4.5h11v11h-11z"), filled: true),
        ]
        case .warn: [
            .init(.path("M10 2l9 16H1z"), filled: true),
        ]
        }
    }
}
