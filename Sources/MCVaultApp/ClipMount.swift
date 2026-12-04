import Foundation
import MCRAWCore

/// A clip's live mount, whichever reader produced it.
///
/// RAW clips mount one at a time through the engine; MLV clips mount as a source folder through
/// `mlvhelper`. The inspector and the sidebar only need to know that *this clip is served*, where its
/// DNG files are, and which vocabulary to use — so both cases travel as one type instead of duplicating
/// the mount row and the button state per format.
enum ClipMount {
    case dng(MountedClip)
    case mlv(MLVMounts.Mount)

    /// The folder Resolve reads the DNG sequence from.
    var point: URL {
        switch self {
        case .dng(let mount): return mount.mountPoint
        case .mlv(let mount): return URL(fileURLWithPath: mount.root)
        }
    }

    /// What the mount is, in the words the rest of the app uses.
    var detail: String {
        switch self {
        case .dng: return "DNG sequence"
        case .mlv(let mount):
            let n = mount.stems.count
            return "MLV · \(n) clip\(n == 1 ? "" : "s")"
        }
    }
}
