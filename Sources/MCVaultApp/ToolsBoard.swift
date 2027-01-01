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
    /// Downloaded, and open in Apple's Installer: there is no telling when the person finishes there, or whether.
    @Published private(set) var inInstaller: Toolkit?

    func install(_ tool: Toolkit, then done: @escaping @MainActor () -> Void) {
        guard installing == nil else { return }
        installing = tool
        progress = 0
        failures[tool] = nil
        Task { @MainActor in
            do {
                let package = try await Task.detached(priority: .userInitiated) {
                    try tool.install { f in Task { @MainActor in self.progress = f } }
                }.value
                if let package { open(package, for: tool, then: done) } else { done() }
            } catch {
                failures[tool] = "\(error)"
            }
            installing = nil
        }
    }
}

extension ToolShelf {
    private func open(_ package: URL, for tool: Toolkit, then done: @escaping @MainActor () -> Void) {
        guard NSWorkspace.shared.open(package) else {
            failures[tool] = "The installer could not be opened. It is \(package.path)."
            return
        }
        // Opened a second time, the first wait is still going.
        guard inInstaller == nil else { return }
        inInstaller = tool
        Task { @MainActor in
            while !tool.isInstalled { try? await Task.sleep(for: .seconds(1)) }
            // The Installer may still be reading the package for its last page.
            try? await Task.sleep(for: .seconds(5))
            tool.tidy()
            inInstaller = nil
            done()
        }
    }
}

/// The free tools MCVault works with, and installing those this Mac does not have.
struct ToolsBoard: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject private var shelf = ToolShelf.shared
    @State private var copied = false
    @State private var iPhone = IPhone.isAvailable
    @State private var macFUSE = bare ? nil : MCRAW4Vulkan.installedMacFuseVersion()

    /// See `Tool.find`.
    private static let bare = getenv("MCVAULT_BARE_MAC") != nil
    private static let macFUSEPage = URL(string: "https://github.com/macfuse/macfuse/releases/tag/macfuse-\(MCRAW4Vulkan.requiredMacFuse)")!
    static let fuseTPage = URL(string: "https://www.fuse-t.org")!
    static let adbTerms = URL(string: "https://developer.android.com/studio/terms")!
    static let brew = "brew install libimobiledevice"

    /// ffmpeg comes with the app, so only a copy built without it has anything to say about it.
    private func shown(_ tool: Toolkit) -> Bool { tool != .ffmpeg || !tool.isInstalled }
    private let mountsAlone = LibraryMount.needsNothingInstalled
    private var mounts: Bool { mountsAlone || macFUSE == MCRAW4Vulkan.requiredMacFuse }

    var body: some View {
        let own = Toolkit.allCases.filter(shown), missing = own.filter { !$0.isInstalled }
        Board(title: "Tools") {
            VStack(spacing: 0) {
                ForEach(own, id: \.self) { row($0, first: $0 == own.first) }
                // Comes with the app, like ffmpeg.
                if !iPhone {
                    BoardRow(title: "libimobiledevice", detail: "Reads iPhones. Needs Homebrew (brew.sh)", tone: HW.amber) {
                        HWWordKey(title: copied ? "Copied" : "Copy command", help: "Copies “\(Self.brew)”, to paste in Terminal", height: 26) {
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(Self.brew, forType: .string)
                        }
                    }
                }
                if !mounts {
                    BoardRow(title: "macFUSE \(MCRAW4Vulkan.requiredMacFuse)",
                             detail: macFUSE.map { "Mounts DNG frames. \($0) is installed and does not work" } ?? "Mounts DNG frames. Only this version works",
                             tone: HW.amber) {
                        HWWordKey(title: "Get macFUSE", height: 26) { NSWorkspace.shared.open(Self.macFUSEPage) }
                    }
                }
            }
        } note: {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(own.filter { shelf.failures[$0] != nil }, id: \.self) { Text(shelf.failures[$0]!).foregroundStyle(HW.ink) }
                Text("All free, and only needed for what they say here.")
                if missing.contains(.adb) {
                    Text("adb comes from Google and goes in MCVault’s own folder, with no password. Installing it accepts [Google’s terms](\(Self.adbTerms.absoluteString)).")
                }
                if missing.contains(.fuseT) {
                    Text("[FUSE-T](\(Self.fuseTPage.absoluteString)) is free for non-commercial use. It opens in Apple’s Installer, which asks for your Mac’s password.")
                }
            }
        }
    }

    private func row(_ tool: Toolkit, first: Bool) -> some View {
        let there = tool.isInstalled, waiting = shelf.inInstaller == tool
        let size = ByteCountFormatter.string(fromByteCount: tool.size, countStyle: .file)
        let use = switch tool {
        case .ffmpeg: "Plays log clips and movies, makes proxies"
        case .adb: "Reads Android phones"
        case .fuseT: "Reads Magic Lantern clips"
        }
        return BoardRow(title: tool.rawValue,
                        detail: there ? "\(use) · installed" : waiting ? "Finish in the Installer" : "\(use) · \(size)",
                        tone: there ? HW.lampDim : HW.amber, first: first) {
            if shelf.installing == tool {
                DotMeter(value: shelf.progress, colour: HW.main)
            } else if !there {
                HWWordKey(title: waiting ? "Open again" : "Install", tone: waiting ? .dark : .tile, height: 26) {
                    shelf.install(tool) {
                        switch tool {
                        case .adb: model.discoverPhones(force: true)
                        // Clips found earlier could not be read, so they are not in the library yet.
                        case .ffmpeg, .fuseT: if !model.volumes.isEmpty { model.refreshLibrary() }
                        }
                    }
                }
                .disabled(shelf.installing != nil)
            }
        }
    }
}
