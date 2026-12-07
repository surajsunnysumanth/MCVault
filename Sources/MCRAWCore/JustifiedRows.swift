import Foundation

/// Justified rows at each picture's true aspect: the Aperture contact sheet's layout maths, kept free of
/// SwiftUI so it can be tested and so the keyboard model and the pager read the same rows the grid draws.
///
/// Greedy fill: frames are added to a row until, at the target height, they would overflow the width.
/// The overflowing row is then either kept (and shrunk to fit) or closed without its last frame (and
/// grown to fit), whichever lands nearer the target height. A trailing row that is at least `fillLast`
/// full is justified too; otherwise it sits at the target height, left-aligned. This is the algorithm in
/// `design/overhaul/aperture/aperture.js` (`justify`).
public enum JustifiedRows {
    public struct Row: Equatable, Sendable {
        /// Indices into the aspect list, in order.
        public var items: Range<Int>
        /// The row's height; every frame in it is `aspect × height` wide.
        public var height: Double
        /// The row's top, with `gap` between rows and none above the first.
        public var y: Double
        /// False for an under-full trailing row drawn at the target height.
        public var justified: Bool
    }

    public enum Direction: Sendable { case left, right, up, down }

    /// Lays `aspects` (width ÷ height, each > 0) into rows `width` wide, aiming at `target` height.
    public static func layout(aspects: [Double], width: Double, target: Double, gap: Double,
                              fillLast: Double = 0.8) -> [Row] {
        guard !aspects.isEmpty, width > 0, target > 0 else { return [] }
        var rows: [Row] = []
        var start = 0
        var sum = 0.0
        var y = 0.0
        func close(_ end: Int, _ height: Double, justified: Bool = true) {
            rows.append(Row(items: start ..< end, height: height, y: y, justified: justified))
            y += height + gap
            start = end
            sum = 0
        }
        var i = 0
        while i < aspects.count {
            let a = max(aspects[i], 0.05)
            sum += a
            let n = Double(i - start + 1)
            if sum * target + gap * (n - 1) < width { i += 1; continue }
            let hWith = (width - gap * (n - 1)) / sum
            if n > 1 {
                let hWithout = (width - gap * (n - 2)) / (sum - a)
                if abs(hWithout - target) < abs(hWith - target) {
                    close(i, hWithout)
                    continue            // `i` starts the next row
                }
            }
            close(i + 1, hWith)
            i += 1
        }
        if start < aspects.count {
            let n = Double(aspects.count - start)
            let full = sum * target + gap * (n - 1)
            if full >= width * fillLast {
                close(aspects.count, (width - gap * (n - 1)) / sum)
            } else {
                close(aspects.count, target, justified: false)
            }
        }
        return rows
    }

    /// The total height the rows occupy.
    public static func height(of rows: [Row]) -> Double {
        rows.last.map { $0.y + $0.height } ?? 0
    }

    /// The row holding `index`, by binary search.
    public static func row(of index: Int, in rows: [Row]) -> Int? {
        var lo = 0, hi = rows.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let r = rows[mid].items
            if index < r.lowerBound { hi = mid - 1 } else if index >= r.upperBound { lo = mid + 1 } else { return mid }
        }
        return nil
    }

    /// The horizontal centre of `index` within its row.
    public static func centre(of index: Int, in row: Row, aspects: [Double], gap: Double) -> Double {
        var x = 0.0
        for i in row.items {
            let w = max(aspects[i], 0.05) * row.height
            if i == index { return x + w / 2 }
            x += w + gap
        }
        return x
    }

    /// Where an arrow key moves the cursor. Left and right walk the reading order; up and down land on the
    /// frame in the adjacent row whose centre is nearest the current one's (there is no fixed column step
    /// in a justified sheet). At an edge the cursor stays put.
    public static func step(from index: Int, _ direction: Direction, rows: [Row], aspects: [Double],
                            gap: Double) -> Int {
        let count = aspects.count
        guard count > 0 else { return index }
        switch direction {
        case .left: return max(0, index - 1)
        case .right: return min(count - 1, index + 1)
        case .up, .down:
            guard let r = row(of: index, in: rows) else { return index }
            let to = r + (direction == .down ? 1 : -1)
            guard rows.indices.contains(to) else { return index }
            let me = centre(of: index, in: rows[r], aspects: aspects, gap: gap)
            var best = rows[to].items.lowerBound
            var bestDistance = Double.infinity
            for i in rows[to].items {
                let d = abs(centre(of: i, in: rows[to], aspects: aspects, gap: gap) - me)
                if d < bestDistance { best = i; bestDistance = d }
            }
            return best
        }
    }

    /// The display aspect of a frame `width × height` as the catalogue records it: a quarter-turn
    /// orientation swaps the sides, and an anamorphic readout (`sampleX × sampleY`, e.g. MLV's 3×1) is
    /// unsqueezed. Used before a poster exists; the poster's own pixels win once it does.
    public static func displayAspect(width: Int, height: Int, orientation: Int?, sampleX: Int?,
                                     sampleY: Int?) -> Double? {
        guard width > 0, height > 0 else { return nil }
        var w = Double(width), h = Double(height)
        if let x = sampleX, let y = sampleY, x > 0, y > 0, x != y { w *= Double(x) / Double(y) }
        if let o = orientation, o == 90 || o == 270 || o == -90 { swap(&w, &h) }
        return w / h
    }
}
