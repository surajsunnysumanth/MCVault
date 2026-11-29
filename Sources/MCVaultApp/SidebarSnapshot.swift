import AppKit
import MCRAWCore
import SwiftUI

/// Offscreen rendering of the sidebar's row states side by side — online, disconnected, selected, and
/// the same in the folder tree — so they can be checked without launching the app window. The user runs
/// a tiling window manager: opening a window to look at a row is not available, and "it compiles" has
/// already been proved insufficient for a visual change.
///
/// `MCVaultApp --snapshot <path.png>` renders and exits before any window or activation. The real
/// sidebar, on the real catalogue, is `--snapshot <path.png> --view sidebar` (`AppSnapshot`).
@MainActor
enum SidebarSnapshot {
    static func run(to path: String) {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("snapshot: render failed\n".utf8))
            exit(1)
        }
        try? png.write(to: URL(fileURLWithPath: path))
        print("wrote \(path) \(Int(image.size.width))x\(Int(image.size.height))")
        exit(0)
    }

    private static var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            AppHeaderRow(clipCount: 462)
            SidebarRule()

            SidebarSectionHeader(title: "Locations").padding(.top, SidebarMetrics.sectionGap)
            SidebarNavRow(title: "VAULT", detail: "8", selected: false) {
                SidebarPlate(symbol: "externaldrive")
            } action: {}
            SidebarNavRow(title: "VAULT", detail: "8", selected: true) {
                SidebarPlate(symbol: "externaldrive")
            } action: {}
            SidebarNavRow(title: "BACKUP-2TB", subtitle: "Not connected · readable", subtitleTone: Theme.Status.warning,
                          detail: "61", selected: false) {
                SidebarPlate(symbol: "externaldrive.badge.xmark", warning: true)
            } action: {}
            SidebarNavRow(title: "BACKUP-2TB", subtitle: "Not connected · readable", subtitleTone: Theme.Status.warning,
                          detail: "61", selected: true) {
                SidebarPlate(symbol: "externaldrive.badge.xmark", warning: true)
            } action: {}

            SidebarSectionHeader(title: "Folders").padding(.top, SidebarMetrics.sectionGap)
            FolderTreeRow(node: node("/Volumes/VAULT", "VAULT", depth: 0, subtotal: 24, children: true),
                          selected: false, offline: false, expanded: true, onSelect: {}, onToggle: {})
            FolderTreeRow(node: node("/Volumes/VAULT/Raw", "Raw Footage", depth: 1, subtotal: 24),
                          selected: true, offline: false, expanded: false, onSelect: {}, onToggle: {})
            FolderTreeRow(node: node("/Volumes/BACKUP-2TB", "BACKUP-2TB", depth: 0, subtotal: 61, children: true),
                          selected: false, offline: true, expanded: true, onSelect: {}, onToggle: {})
            FolderTreeRow(node: node("/Volumes/BACKUP-2TB/20261114", "20261114", depth: 1, subtotal: 61),
                          selected: false, offline: true, expanded: false, onSelect: {}, onToggle: {})

            SidebarNote(text: "selected: --selection pill, --text label, no rail · offline: amber plate")
                .padding(.top, Theme.Space.m)
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.bottom, Theme.Space.m)
        .frame(width: Theme.Layout.sidebarWidth, alignment: .leading)
        .background(SidebarBackground())
    }

    private static func node(_ path: String, _ name: String, depth: Int, subtotal: Int,
                             children: Bool = false) -> FolderNode {
        var n = FolderNode(path: path, name: name, depth: depth)
        n.subtotal = subtotal
        if children { n.children = [path + "/child"] }
        return n
    }
}
