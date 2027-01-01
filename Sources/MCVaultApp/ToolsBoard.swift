import AppKit
import MCRAWCore
import SwiftUI

/// Installing the tools this Mac lacks. Shared, so a download goes on when Settings is closed.
@MainActor
final class ToolShelf: ObservableObject {
    static let shared = ToolShelf()
    @Published private(set) var installing: Toolkit?
    @Published private(set) var progress = 0.0
    @Published private(set) var failures: [Toolkit: String] = [:]
    /// Installed since the app opened: their rows stay, to say so.
    @Published private(set) var fresh: Set<Toolkit> = []

    func install(_ tool: Toolkit, then done: @escaping @MainActor () -> Void) {
        guard installing == nil else { return }
        installing = tool
        progress = 0
        failures[tool] = nil
        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try tool.install { f in Task { @MainActor in self.progress = f } }
                }.value
                fresh.insert(tool)
                done()
            } catch {
                failures[tool] = "\(error)"
            }
            installing = nil
        }
    }
}

/// The free tools MCVault works with that this Mac does not have yet. Nothing at all when it has them.
struct ToolsBoard: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject private var shelf = ToolShelf.shared
    @State private var copied = false
    @State private var iPhone = IPhone.isAvailable
    @State private var macFUSE = bare ? nil : MCRAW4Vulkan.installedMacFuseVersion()
    @State private var fuseT = hasFuseT

    /// See `Tool.find`.
    private static let bare = getenv("MCVAULT_BARE_MAC") != nil
    private static let macFUSEPage = URL(string: "https://github.com/macfuse/macfuse/releases/tag/macfuse-\(MCRAW4Vulkan.requiredMacFuse)")!
    static var hasFuseT: Bool { !bare && FileManager.default.fileExists(atPath: "/usr/local/lib/libfuse-t.dylib") }
    static let fuseTPage = URL(string: "https://www.fuse-t.org")!
    static let adbTerms = URL(string: "https://developer.android.com/studio/terms")!
    static let brew = "brew install libimobiledevice"

    private func shown(_ tool: Toolkit) -> Bool { !tool.isInstalled || shelf.fresh.contains(tool) }
    private let mountsAlone = LibraryMount.needsNothingInstalled
    private var mounts: Bool { mountsAlone || macFUSE == MCRAW4Vulkan.requiredMacFuse }

    var body: some View {
        let own = Toolkit.allCases.filter(shown)
        if !own.isEmpty || !iPhone || !mounts || !fuseT {
            Board(title: "Tools to add") {
                VStack(spacing: 0) {
                    ForEach(own, id: \.self) { row($0, first: $0 == own.first) }
                    if !mounts {
                        BoardRow(title: "macFUSE \(MCRAW4Vulkan.requiredMacFuse)",
                                 detail: macFUSE.map { "Mounts DNG frames. \($0) is installed and does not work" } ?? "Mounts DNG frames. Only this version works",
                                 tone: HW.amber, first: own.isEmpty) {
                            HWWordKey(title: "Get macFUSE", height: 26) { NSWorkspace.shared.open(Self.macFUSEPage) }
                        }
                    }
                    if !fuseT {
                        BoardRow(title: "FUSE-T", detail: "Reads Magic Lantern clips", tone: HW.amber, first: own.isEmpty && mounts) {
                            HWWordKey(title: "Get FUSE-T", height: 26) { NSWorkspace.shared.open(Self.fuseTPage) }
                        }
                    }
                    if !iPhone {
                        BoardRow(title: "libimobiledevice", detail: "Reads iPhones. Needs Homebrew (brew.sh)", tone: HW.amber, first: own.isEmpty && mounts && fuseT) {
                            HWWordKey(title: copied ? "Copied" : "Copy command", help: "Copies “\(Self.brew)”, to paste in Terminal", height: 26) {
                                NSPasteboard.general.clearContents()
                                copied = NSPasteboard.general.setString(Self.brew, forType: .string)
                            }
                        }
                    }
                }
            } note: {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(own.filter { shelf.failures[$0] != nil }, id: \.self) { Text(shelf.failures[$0]!).foregroundStyle(HW.ink) }
                    Text("RAW clips play without any of these. Install puts a tool in MCVault’s own folder, with no password.")
                    if shown(.adb) {
                        Text("adb comes from Google. Installing it accepts [Google’s terms](\(Self.adbTerms.absoluteString)).")
                    }
                }
            }
        }
    }

    private func row(_ tool: Toolkit, first: Bool) -> some View {
        let there = tool.isInstalled, size = ByteCountFormatter.string(fromByteCount: tool.size, countStyle: .file)
        return BoardRow(title: tool.rawValue,
                        detail: there ? "\(tool.version) · installed" : (tool == .ffmpeg ? "Plays log clips and movies, makes proxies" : "Reads Android phones") + " · \(size)",
                        tone: there ? HW.lampDim : HW.amber, first: first) {
            if shelf.installing == tool {
                DotMeter(value: shelf.progress, colour: HW.main)
            } else if !there {
                HWWordKey(title: "Install", tone: .tile, height: 26) {
                    shelf.install(tool) {
                        switch tool {
                        case .adb: model.discoverPhones(force: true)
                        // Movies found earlier could not be read, so they are not in the library yet.
                        case .ffmpeg: if !model.volumes.isEmpty { model.refreshLibrary() }
                        }
                    }
                }
                .disabled(shelf.installing != nil)
            }
        }
    }
}
