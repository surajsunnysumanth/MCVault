import Foundation

/// How fast a transfer is going, measured from what has actually landed rather than guessed from one tick.
///
/// A copy reports bytes in bursts (8 MiB chunks off a disk, a `.part` file polled twice a second off a phone),
/// so the rate between two neighbouring ticks jumps about. The meter keeps a short history of
/// `(time, cumulative bytes)` samples, measures the rate across the whole window, and eases the readout
/// towards each new measurement — so the number a person reads moves like a speedometer, not a dice roll.
///
/// It is a value type with no clock of its own: every call says what time it is, which is what lets the
/// tests drive it and the snapshot harness stage a transfer that never ran.
public struct TransferMeter: Sendable, Equatable {
    public struct Sample: Sendable, Equatable {
        public let time: TimeInterval
        public let bytes: Int64
    }

    /// When the batch started (seconds since the epoch).
    public let startedAt: TimeInterval
    /// The window the rate is measured across, in seconds.
    public let window: TimeInterval
    /// How far the readout moves towards a fresh measurement (0…1). Lower is calmer.
    public let smoothing: Double
    /// The samples still inside the window, oldest first, plus one anchor just before it.
    public private(set) var samples: [Sample] = []
    /// The smoothed rate, in bytes per second; nil until the window spans `minimumSpan`.
    public private(set) var bytesPerSecond: Double?
    /// The highest byte count recorded. The readout never runs backwards.
    public private(set) var bytes: Int64 = 0
    /// The time of the newest sample.
    public private(set) var lastSampleAt: TimeInterval?

    /// Below this span the window has not seen enough to say anything honest.
    public static let minimumSpan: TimeInterval = 0.75

    public init(startedAt: TimeInterval, window: TimeInterval = 5, smoothing: Double = 0.35) {
        self.startedAt = startedAt
        self.window = max(1, window)
        self.smoothing = min(1, max(0.01, smoothing))
    }

    public init(startedAt: Date, window: TimeInterval = 5, smoothing: Double = 0.35) {
        self.init(startedAt: startedAt.timeIntervalSince1970, window: window, smoothing: smoothing)
    }

    /// Record the cumulative bytes moved so far. A smaller count than before (a file boundary seen out of
    /// order) is held at the previous count rather than read as the transfer going backwards.
    public mutating func record(bytes newBytes: Int64, at time: TimeInterval) {
        let b = max(newBytes, bytes)
        bytes = b
        if let last = samples.last, time <= last.time {
            samples[samples.count - 1] = Sample(time: last.time, bytes: b)
            return
        }
        samples.append(Sample(time: time, bytes: b))
        lastSampleAt = time
        // Keep one sample at or before the window's start as the anchor the rate is measured from.
        while samples.count > 2, samples[1].time <= time - window { samples.removeFirst() }
        guard let first = samples.first, time - first.time >= Self.minimumSpan else { return }
        let measured = Double(b - first.bytes) / (time - first.time)
        if let current = bytesPerSecond {
            bytesPerSecond = current + smoothing * (measured - current)
        } else {
            bytesPerSecond = measured
        }
    }

    public mutating func record(bytes: Int64, at date: Date) {
        record(bytes: bytes, at: date.timeIntervalSince1970)
    }

    public func elapsed(at time: TimeInterval) -> TimeInterval { max(0, time - startedAt) }

    /// Bytes over the whole run so far. Nil for a run too short (or too empty) to divide by.
    public func average(at time: TimeInterval) -> Double? {
        let e = elapsed(at: time)
        guard e >= 0.5, bytes > 0 else { return nil }
        return Double(bytes) / e
    }

    /// Seconds left for `remaining` bytes at the smoothed rate. Nil while there is no rate, or it is too
    /// slow to give a number anyone should believe.
    public func eta(remaining: Int64) -> TimeInterval? {
        guard let rate = bytesPerSecond, rate >= 1024, remaining >= 0 else { return nil }
        return Double(remaining) / rate
    }
}

/// The words a transfer's numbers are read in. Pure, so the peek and the job pill agree and the tests can
/// pin them.
public enum TransferText {
    /// "38.2 MB/s" — decimal units, like every other size in the app.
    public static func rate(_ bytesPerSecond: Double?) -> String {
        guard let r = bytesPerSecond, r.isFinite, r > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(r.rounded()), countStyle: .file) + "/s"
    }

    /// "0:42", "12:05", "1:02:09": a clock, because these numbers tick.
    public static func duration(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "—" }
        let s = Int(seconds.rounded())
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "41%", never 100% before the last byte.
    public static func percent(_ part: Int64, of whole: Int64) -> String {
        guard whole > 0 else { return "—" }
        let p = Double(part) / Double(whole) * 100
        let shown = part < whole ? min(99, Int(p.rounded(.down))) : 100
        return "\(shown)%"
    }
}
