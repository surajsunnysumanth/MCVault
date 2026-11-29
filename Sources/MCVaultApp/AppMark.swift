import AppKit

/// The app's own mark, wherever the UI needs to identify itself: the sidebar header, the empty
/// state, the About box and the window badge.
///
/// It is read from the bundle's `AppIcon.icns` rather than copied into the target as a SwiftPM
/// resource, so there is exactly one asset. Whatever Finder and the Dock draw is what the UI draws;
/// a second copy of the artwork could drift from it. Running unbundled (`swift run`) has no icon to
/// read, so callers get `nil` and fall back to text — which is also what keeps the terminal builds
/// honest instead of showing a blank square.
enum AppMark {
    static let icon: NSImage? = {
        if let appIcon = NSImage(named: NSImage.applicationIconName) { return appIcon }
        // `swift run` and `--snapshot` have no bundle: look beside the executable anyway, so a
        // developer running the binary from `build/MCVault.app` sees the real mark.
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let candidates = [
            executable.deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/AppIcon.icns"),
            executable.deletingLastPathComponent().appendingPathComponent("AppIcon.icns"),
        ]
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let image = NSImage(contentsOf: url) { return image }
        }
        return nil
    }()

    /// The mark on its own, off the icon's transparent margin, for use at small sizes inside the
    /// window. The macOS icon grid keeps ~10% clear around the artwork; at 22 pt that margin is
    /// most of the visible difference between "an app badge" and "a dot".
    static let mark: NSImage? = {
        guard let icon else { return nil }
        let largest = icon.representations
            .compactMap { $0 as? NSBitmapImageRep }
            .max { $0.pixelsWide < $1.pixelsWide }
        guard let rep = largest, let cg = rep.cgImage else { return icon }
        let side = CGFloat(cg.width)
        let inset = (side * 100 / 1024).rounded()          // the same 824/1024 grid the icon ships on
        let box = CGRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
        guard let cropped = cg.cropping(to: box) else { return icon }
        return NSImage(cgImage: cropped, size: NSSize(width: box.width / 2, height: box.height / 2))
    }()
}
