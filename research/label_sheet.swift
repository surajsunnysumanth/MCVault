// Compose a labelled contact sheet offscreen (no windows): blocks of four images each,
// with the device name above the block and A/B/C/D on the cells.
import AppKit
import Foundation

struct Block: Decodable { let label: String; let cells: [String] }

let args = CommandLine.arguments
guard args.count >= 4 else {
    FileHandle.standardError.write("usage: label_sheet manifest.json out.jpg cellWidth\n".data(using: .utf8)!)
    exit(2)
}
let manifestPath: String = args[1]
let outPath: String = args[2]
let cellW: CGFloat = CGFloat(Int(args[3]) ?? 340)
// Optional cell height: portrait posters need a portrait cell or they letterbox to a sliver.
let cellH: CGFloat = args.count >= 5 ? CGFloat(Int(args[4]) ?? Int(cellW * 0.75)) : cellW * 0.75
let gap: CGFloat = 12.0
let headH: CGFloat = 34.0
let letters: [String] = ["A", "B", "C", "D"]

let blocks = try JSONDecoder().decode([Block].self, from: Data(contentsOf: URL(fileURLWithPath: manifestPath)))
let width: CGFloat = cellW * 4.0 + gap * 5.0
let blockH: CGFloat = headH + cellH + gap
let height: CGFloat = CGFloat(blocks.count) * blockH + gap

let pw: Int = Int(width.rounded())
let ph: Int = Int(height.rounded())
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                 pixelsWide: pw,
                                 pixelsHigh: ph,
                                 bitsPerSample: 8,
                                 samplesPerPixel: 4,
                                 hasAlpha: true,
                                 isPlanar: false,
                                 colorSpaceName: NSColorSpaceName.deviceRGB,
                                 bytesPerRow: 0,
                                 bitsPerPixel: 0) else { exit(1) }

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
guard let ctx = NSGraphicsContext.current else { exit(1) }
ctx.imageInterpolation = .high

let bg = NSColor(calibratedRed: 0.039, green: 0.043, blue: 0.047, alpha: 1)
bg.setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()

let ink = NSColor(calibratedRed: 0.925, green: 0.918, blue: 0.898, alpha: 1)

func draw(_ text: String, at point: NSPoint, size: CGFloat, color: NSColor,
          weight: NSFont.Weight = .regular, mono: Bool = false) {
    let font: NSFont = mono
        ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        : NSFont.systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    (text as NSString).draw(at: point, withAttributes: attrs)
}

for (i, block) in blocks.enumerated() {
    let idx: CGFloat = CGFloat(i)
    let topY: CGFloat = height - gap - (idx + 1.0) * blockH
    let labelY: CGFloat = topY + cellH + gap + 9.0
    draw(block.label, at: NSPoint(x: gap, y: labelY), size: 15, color: ink, weight: .semibold)

    for (j, path) in block.cells.enumerated() {
        guard let img = NSImage(contentsOfFile: path) else { continue }
        let jx: CGFloat = CGFloat(j)
        let x: CGFloat = gap + jx * (cellW + gap)
        let cell = NSRect(x: x, y: topY, width: cellW, height: cellH)

        // Aspect-FIT, never stretch: NSImage.draw(in:) scales to fill the rect, which silently
        // distorts a portrait poster into a landscape cell and makes a correct grid look broken.
        let rep = img.representations.first
        let iw: CGFloat = CGFloat(rep?.pixelsWide ?? Int(img.size.width))
        let ih: CGFloat = CGFloat(rep?.pixelsHigh ?? Int(img.size.height))
        var w: CGFloat = cellW
        var h: CGFloat = cellH
        if iw > 0 && ih > 0 {
            let ar: CGFloat = iw / ih
            let cellAR: CGFloat = cellW / cellH
            if ar > cellAR { h = cellW / ar } else { w = cellH * ar }
        }
        let rect = NSRect(x: x + (cellW - w) / 2.0, y: topY + (cellH - h) / 2.0, width: w, height: h)
        img.draw(in: rect, from: NSRect(origin: .zero, size: img.size),
                 operation: .sourceOver, fraction: 1.0)

        NSColor(calibratedWhite: 0.16, alpha: 1).setStroke()
        NSBezierPath(rect: rect).stroke()

        let badge = NSRect(x: x + 7.0, y: topY + cellH - 27.0, width: 24.0, height: 21.0)
        NSColor(calibratedWhite: 0, alpha: 0.62).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 3.0, yRadius: 3.0).fill()
        draw(letters[j], at: NSPoint(x: x + 14.0, y: topY + cellH - 25.0), size: 13,
             color: .white, weight: .bold, mono: true)
    }
}

NSGraphicsContext.restoreGraphicsState()

guard let tiff = rep.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { exit(1) }
try jpeg.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)  \(pw)x\(ph)")
