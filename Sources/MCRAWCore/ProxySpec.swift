import Foundation

/// The rules a proxy has to satisfy, in one place, so the generator, the publisher and the tests cannot
/// disagree about them.
///
/// Established by experiment (docs/PROXY-FINDINGS.md): DaVinci Resolve matches a proxy to a mounted DNG
/// sequence when the proxy is selected **as a directory** for a batch of clips, and the name that
/// matched was `<stem>.mov`. A single-file link ignores the name entirely. Nothing auto-links, so the
/// app publishes into a stable directory and prints the two actions the owner performs.
///
/// Rotation has to be baked into the pixels: Clip Attributes rotation reaches the sequence but not the
/// proxy, and a container display matrix is ignored. Colour is baked for the same reason — a clip has
/// one input interpretation and the proxy is a second encoding of it, so the proxy has to arrive looking
/// right on its own (the owner chose this over proxies-as-separate-media, which would cost the toggle).
public enum ProxySpec {

    /// The publishing name. `<stem>.mov` is what Resolve matched 3 of 3 clips against.
    public static func publishName(stem: String) -> String { "\(stem).mov" }

    /// Where the real file lives, keyed by content fingerprint: two copies of one recording share a
    /// fingerprint, so keying by clip id would encode the same bytes twice and lose the proxy on a
    /// re-index.
    public static func storeDirectory(root: URL, fingerprint: String) -> URL {
        root.appendingPathComponent(fingerprint, isDirectory: true)
    }

    /// The ffmpeg filter that applies MCVault's rotation, matching `LivePreview`'s chain exactly:
    /// 90 is `transpose=1` (clockwise), 270 is `transpose=2`. Empty for 0 or an unknown angle, which
    /// means "no rotation" rather than an error — a clip with no override is normal.
    public static func rotationFilter(_ degrees: Int) -> String {
        switch ((degrees % 360) + 360) % 360 {
        case 90: return "transpose=1"
        case 180: return "hflip,vflip"
        case 270: return "transpose=2"
        default: return ""
        }
    }

    /// Everything the bake pass needs, in the order `LivePreview` uses: rotate, bring the engine's TV-range
    /// BT.2020 into full-range RGB, apply the look, then return to video-range Rec.709 for ProRes.
    ///
    /// The order matters and was measured: applying `lut3d` straight to the engine's YUV gave the same
    /// picture in this test (the cube dominates) but it is not the chain the window runs, and a cube whose
    /// domain assumes full range would be wrong. With this chain a baked frame sits **0.4 luma** from the
    /// app's own render of the same frame, which is the acceptance test for the look.
    /// What range the cube's domain is expressed in.
    ///
    /// This cannot be expressed in the filter chain: a declared `out_range=tv` before `format=rgb48le`
    /// is normalised away by swscale's negotiation, so `--look-range video` and `full` baked
    /// byte-identical pixels (measured on clip 468, frame 100: 68.79 both ways). The range therefore
    /// has to live in the *table*: a `video` cube is re-sampled onto legal black…legal white so `lut3d`
    /// may always run full range.
    public enum LookRange: String {
        case full   // the app's cubes (live preview and posters)
        case video  // a LUT exported from Resolve
    }

    /// 10-bit TV-range legal levels, as fractions of full scale.
    public static let legalBlack = 16.0 / 255.0
    public static let legalWhite = 235.0 / 255.0

    public static func bakeFilter(rotation: Int, lookURL: URL?) -> String {
        var chain: [String] = []
        let rotate = rotationFilter(rotation)
        if !rotate.isEmpty { chain.append(rotate) }
        if let lookURL {
            chain.append("scale=in_color_matrix=bt2020nc:in_range=tv:out_range=pc:flags=area")
            chain.append("format=rgb48le")
            chain.append("lut3d='\(lookURL.path)'")
            chain.append("scale=out_range=tv:out_color_matrix=bt709")
        }
        chain.append("format=yuv422p10le")
        return chain.joined(separator: ",")
    }

    /// Re-sample a `.cube` onto the 0…1 domain `lut3d` is handed, so the source convention stops
    /// mattering at bake time. `.full` is returned untouched; `.video` is interpolated at
    /// `legalBlack + (legalWhite - legalBlack) · x`.
    ///
    /// Cached beside the source: a 33³ table costs ~400 KB of text to rebuild and the bake is already
    /// the slow part.
    public static func domainMappedLook(_ url: URL, range: LookRange) -> URL {
        guard range == .video else { return url }
        let derived = url.deletingLastPathComponent()
            .appendingPathComponent("derived", isDirectory: true)
        let name = url.deletingPathExtension().lastPathComponent + "-full.cube"
        let out = derived.appendingPathComponent(name)
        let sourceModified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
        let current = (try? out.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
        if let current, current >= sourceModified { return out }
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let mapped = resample(cube: text, range: range) else { return url }
        try? FileManager.default.createDirectory(at: derived, withIntermediateDirectories: true)
        guard (try? mapped.write(to: out, atomically: true, encoding: .utf8)) != nil else { return url }
        return out
    }

    /// The maths behind `domainMappedLook`, exposed so it can be tested without a filesystem.
    public static func resample(cube text: String, range: LookRange) -> String? {
        guard range == .video else { return text }
        var size = 0
        var title = ""
        var values: [Double] = []
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            if t.hasPrefix("LUT_3D_SIZE") {
                size = Int(t.split(separator: " ").last.map(String.init) ?? "") ?? 0
            } else if t.hasPrefix("TITLE") {
                title = t.hasPrefix("TITLE") ? String(t.replacingOccurrences(of: "TITLE", with: ""))
                    .trimmingCharacters(in: .whitespaces) : ""
            } else if t.hasPrefix("DOMAIN_") {
                continue
            } else {
                for part in t.split(separator: " ") {
                    guard let v = Double(part) else { return nil }
                    values.append(v)
                }
            }
        }
        guard size > 1, values.count == size * size * size * 3 else { return nil }
        let n = size - 1
        let span = legalWhite - legalBlack
        func sample(_ axis: Int, _ r: Int, _ g: Int, _ b: Int) -> Double {
            values[((r + g * size + b * size * size) * 3) + axis]
        }
        /// Trilinear lookup at a fractional grid position.
        func lookup(_ x: Double, _ y: Double, _ z: Double) -> (Double, Double, Double) {
            let fx = min(max(x * Double(n), 0), Double(n)),
                fy = min(max(y * Double(n), 0), Double(n)),
                fz = min(max(z * Double(n), 0), Double(n))
            let x0 = min(Int(fx), n - 1), y0 = min(Int(fy), n - 1), z0 = min(Int(fz), n - 1)
            let dx = fx - Double(x0), dy = fy - Double(y0), dz = fz - Double(z0)
            var out = (0.0, 0.0, 0.0)
            for (i, j, k, w) in [
                (0, 0, 0, (1 - dx) * (1 - dy) * (1 - dz)),
                (1, 0, 0, dx * (1 - dy) * (1 - dz)),
                (0, 1, 0, (1 - dx) * dy * (1 - dz)),
                (1, 1, 0, dx * dy * (1 - dz)),
                (0, 0, 1, (1 - dx) * (1 - dy) * dz),
                (1, 0, 1, dx * (1 - dy) * dz),
                (0, 1, 1, (1 - dx) * dy * dz),
                (1, 1, 1, dx * dy * dz),
            ] {
                for axis in 0 ..< 3 {
                    let v = sample(axis, min(x0 + i, n), min(y0 + j, n), min(z0 + k, n)) * w
                    switch axis {
                    case 0: out.0 += v
                    case 1: out.1 += v
                    default: out.2 += v
                    }
                }
            }
            return out
        }
        var body = "TITLE \"\(title) — re-sampled to full range\"\nLUT_3D_SIZE \(size)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        body.reserveCapacity(text.count)
        for b in 0 ..< size {
            for g in 0 ..< size {
                for r in 0 ..< size {
                    let v = lookup(legalBlack + span * Double(r) / Double(n),
                                   legalBlack + span * Double(g) / Double(n),
                                   legalBlack + span * Double(b) / Double(n))
                    body += String(format: "%.6f %.6f %.6f\n",
                                   min(max(v.0, 0), 1), min(max(v.1, 0), 1), min(max(v.2, 0), 1))
                }
            }
        }
        return body
    }

    /// Tag the bake as Rec.709 so Resolve does not guess BT.2020 from the source proxy, which arrives as
    /// BT.2020 / unknown transfer / TV range.
    public static let colourTags = [
        "-color_primaries", "bt709",
        "-color_trc", "bt709",
        "-colorspace", "bt709",
        "-color_range", "tv",
    ]

    /// What the sidecar of mcraw4vulkan's own export claims about the source, so a proxy can be proven to
    /// belong to the clip it is about to be attached to. Shared stems are already a hazard in the mount
    /// registry, and the engine's own output folder is shared by every clip on the machine.
    public struct SourceClaim: Equatable {
        public let basename: String
        public let bytes: Int64
        public let frames: Int

        public init(basename: String, bytes: Int64, frames: Int) {
            self.basename = basename
            self.bytes = bytes
            self.frames = frames
        }

        /// Parsed from the `.json` mcraw4vulkan writes beside each proxy.
        public static func parse(_ data: Data) -> SourceClaim? {
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = json["source_file_basename"] as? String,
                  let bytes = (json["source_file_bytes"] as? NSNumber)?.int64Value,
                  let frames = (json["frame_count"] as? NSNumber)?.intValue else { return nil }
            return SourceClaim(basename: name, bytes: bytes, frames: frames)
        }

        /// Refuse rather than guess: a mismatch means this proxy belongs to something else, and adopting
        /// it would put another clip's footage under this clip's name in Resolve.
        public func matches(clipPath: String, fileSize: Int64, frameCount: Int) -> Bool {
            basename == (clipPath as NSString).lastPathComponent
                && bytes == fileSize
                && frames == frameCount
        }
    }
}
