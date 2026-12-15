import AppKit
import MCRAWCore
import SwiftUI

// MARK: - Sidebar
//
// Aperture's sidebar (`.side` in `design/overhaul/aperture/aperture.css`): flat graphite, mono section
// labels, square LEDs for volume state, and neutral grey selection. Orange is reserved for the clip, never
// for navigation.

/// The sidebar's literals (`.sec`, `.nav`, `.tree`, `.side-foot`).
enum SidebarMetrics {
    /// The identity row lines up with the 52 pt toolbar.
    static let identHeight: CGFloat = 52
    static let nameSize: CGFloat = 14
    /// `.sec{padding:6px 10px 12px}`
    static let sectionGap: CGFloat = 12
    /// `.sec h6{padding:0 10px 6px}`
    static let sectionHeader: CGFloat = 20
    /// `.nav{height:28px}`, `.nav.two{height:38px}`
    static let navHeight: CGFloat = 28
    static let navTwoHeight: CGFloat = 38
    static let glyph: CGFloat = 16
    static let plateGlyph: CGFloat = 14
    static let treeGlyph: CGFloat = 13
    /// The LED or glyph slot at the head of a row.
    static let plate: CGFloat = 16
    static let plateRadius: CGFloat = 6
    /// `.nav{border-radius:6px;gap:9px}`
    static let treeRadius: CGFloat = 6
    static let treeGap: CGFloat = 6
    static let treeLead: CGFloat = 4
    static let sumHeight: CGFloat = 16
    static let miniHeight: CGFloat = 24
    static let kbdRadius: CGFloat = 4
    static let kbdHeight: CGFloat = 16
    static let footerTop: CGFloat = 12
    static let footerCaption: CGFloat = 84
    static let disclosure: CGFloat = 10
    static let disclosureBox: CGFloat = 14
    /// How tall the open MOUNTED list may grow before it scrolls inside itself (~5 equipment rows), so
    /// sixteen mounts can never lengthen the sidebar.
    static let mountedMaxHeight: CGFloat = 230

    /// An SF Symbol drawn to fill a CSS icon box of `box` points.
    static func symbolFont(_ box: CGFloat) -> Font { .system(size: (box * 0.8).rounded()) }
}

/// The app's identity, at the top of the sidebar, level with the toolbar: the mark, the name, and what
/// the catalogue holds. Shared with `SidebarSnapshot` so the gallery renders the component that ships.
struct AppHeaderRow: View {
    var clipCount: Int? = nil

    var body: some View {
        HStack(spacing: 10) {
            if let mark = AppMark.mark {
                Image(nsImage: mark)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("MCVault")
                    .font(Theme.Typography.display(SidebarMetrics.nameSize))
                    .tracking(Theme.Typography.tracking(-0.01, size: SidebarMetrics.nameSize))
                    .foregroundStyle(Theme.Text.primary)
                MonoLabel(text: clipCount.map { "\($0.formatted()) clips catalogued" } ?? "MCRAW catalogue",
                          size: 9, tracking: 0.06)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .frame(height: SidebarMetrics.identHeight)
    }
}

/// Under the identity row: a plain hairline. (The gradient brand rule went with the brand colour.)
struct SidebarRule: View {
    var body: some View {
        Rectangle().fill(Theme.Surface.hairline)
            .frame(height: Theme.Layout.stroke)
            .padding(.bottom, Theme.Space.xs)
    }
}

/// `.sec h6`: a section's mono label, with an optional control at the trailing end.
struct SidebarSectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            MonoLabel(text: title, size: 10, tracking: 0.1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            trailing
        }
        .foregroundStyle(Theme.Text.tertiary)
        .padding(.horizontal, 10)
        .frame(height: SidebarMetrics.sectionHeader, alignment: .top)
    }
}

extension SidebarSectionHeader where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// `.nav svg`: a line glyph in the tertiary ink (the row brightens it when selected).
struct SidebarGlyph: View {
    let symbol: String
    var selected = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12.5))
            .foregroundStyle(selected ? Theme.Text.primary : Theme.Text.tertiary)
            .frame(width: SidebarMetrics.glyph, height: SidebarMetrics.glyph)
    }
}

/// A device row's head. A drive is an LED (green when connected, amber when not); any other device
/// (a phone) is its glyph in the tertiary ink, amber when it cannot be used.
struct SidebarPlate: View {
    let symbol: String
    var warning = false

    var body: some View {
        Group {
            if symbol.contains("drive") {
                LED(state: warning ? .warn : .ok)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(warning ? Theme.Status.warning : Theme.Text.tertiary)
            }
        }
        .frame(width: SidebarMetrics.plate, height: SidebarMetrics.plate)
    }
}

/// The selection every sidebar row shares: `--g3`, neutral, no rail.
private struct SidebarSelection: ViewModifier {
    let selected: Bool
    var radius: CGFloat = SidebarMetrics.treeRadius
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(selected ? Theme.Accent.selection : (hover ? Theme.Surface.rowHover : .clear))
            )
            .onHover { hover = $0 }
    }
}

extension View {
    func sidebarSelection(_ selected: Bool, radius: CGFloat = SidebarMetrics.treeRadius) -> some View {
        modifier(SidebarSelection(selected: selected, radius: radius))
    }
}

/// `.nav` and `.nav.two`: leading glyph or LED, the label (and an optional mono second line), and a
/// trailing mono count.
struct SidebarNavRow<Leading: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleTone: Color = Theme.Text.tertiary
    /// The trailing count or summary; nil draws nothing.
    var detail: String? = nil
    let selected: Bool
    @ViewBuilder var leading: Leading
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                leading
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(Theme.Typography.system(13))
                        .foregroundStyle(selected ? Theme.Text.primary : Theme.Text.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsTightening(true)
                    if let subtitle {
                        Text(subtitle.uppercased())
                            .font(Theme.Typography.mono(9.5))
                            .tracking(Theme.Typography.tracking(0.06, size: 9.5))
                            .foregroundStyle(subtitleTone)
                            .lineLimit(1)
                            .allowsTightening(true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let detail {
                    // A count is never cut; the label gives way instead.
                    Text(detail)
                        .font(Theme.Typography.mono(11))
                        .foregroundStyle(Theme.Text.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: subtitle == nil ? SidebarMetrics.navHeight : SidebarMetrics.navTwoHeight)
            .sidebarSelection(selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// `.none`: a quiet mono line where a section has nothing to list.
struct SidebarNote: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(Theme.Typography.mono(10.5))
            .tracking(Theme.Typography.tracking(0.04, size: 10.5))
            .foregroundStyle(Theme.Text.tertiary)
            .lineLimit(2)
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
    }
}

/// A shortcut hint: mono, on a recessed key. On a filled button it takes the fill's ink.
struct KeyHint: View {
    let keys: String
    var ink: Color = Theme.Text.secondary
    var edge: Color = Theme.Surface.hairline

    var body: some View {
        Text(keys)
            .font(Theme.Typography.mono(Theme.Typography.micro))
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Theme.Space.xxs)
            .frame(minWidth: SidebarMetrics.kbdHeight, minHeight: SidebarMetrics.kbdHeight)
            .background(RoundedRectangle(cornerRadius: SidebarMetrics.kbdRadius, style: .continuous)
                .fill(Theme.Surface.page))
            .overlay(RoundedRectangle(cornerRadius: SidebarMetrics.kbdRadius, style: .continuous)
                .strokeBorder(edge, lineWidth: Theme.Layout.stroke))
    }
}

/// `.side-foot`: Settings (also ⌘, in the menu).
struct SidebarFooter: View {
    /// The newer MCVault version, when there is one.
    var update: String?
    let onSettings: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Button(action: onSettings) {
                HStack(spacing: 7) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11.5))
                    Text("SETTINGS")
                        .font(Theme.Typography.mono(10))
                        .tracking(Theme.Typography.tracking(0.06, size: 10))
                }
                .foregroundStyle(hover ? Theme.Text.primary : Theme.Text.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("Export locations, the decoder and the cache (⌘,)")
            Spacer(minLength: 0)
            if let update {
                Button(action: onSettings) {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.Status.ok).frame(width: 6, height: 6)
                        Text("UPDATE")
                            .font(Theme.Typography.mono(10))
                            .tracking(Theme.Typography.tracking(0.06, size: 10))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.Status.ok)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("MCVault \(update) is available. Download it from Settings (⌘,)")
            } else {
                KeyHint(keys: "⌘,")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
        }
    }
}

/// The sidebar's ground: `--g1`, flat. Its right edge is the pane resizer's hairline.
struct SidebarBackground: View {
    var body: some View {
        Theme.Surface.sidebar
    }
}

struct Sidebar: View {
    @ObservedObject var model: LibraryModel
    @State private var savingView = false
    @State private var newViewName = ""
    @State private var showMounted = false

    /// The boot volume, drawn with the internal-drive glyph rather than an external one.
    static let bootVolume: String? =
        (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]))?.volumeName

    var body: some View {
        VStack(spacing: 0) {
            AppHeaderRow(clipCount: model.allClips.count)
                .padding(.horizontal, 10)
            SidebarRule()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    library
                    savedViews.padding(.top, SidebarMetrics.sectionGap)
                    locations.padding(.top, SidebarMetrics.sectionGap)
                    PhonesSection(model: model).padding(.top, SidebarMetrics.sectionGap)
                    if model.mountCount > 0 {
                        mounted.padding(.top, SidebarMetrics.sectionGap)
                    }
                    if model.selectedPhone != nil {
                        phoneFolders.padding(.top, SidebarMetrics.sectionGap)
                    } else if !model.visibleFolders.isEmpty {
                        folders.padding(.top, SidebarMetrics.sectionGap)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, Theme.Space.xs)
                .padding(.bottom, Theme.Space.m)
            }
            .scrollIndicators(.never)
            SidebarFooter(update: model.appUpdateAvailable ? model.appUpdate?.version : nil) {
                model.showSettings = true
            }
        }
        .background(SidebarBackground())
        .alert("Save view", isPresented: $savingView) {
            TextField("Collection name", text: $newViewName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.saveCurrentView(named: newViewName) }
        } message: {
            Text("Stores the current filters, sort order and view mode.")
        }
        .sheet(isPresented: $showMounted) {
            MountedSheet(model: model).apertureSheet()
        }
    }

    // MARK: sections

    private func addButton(help: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("+")
                .font(Theme.Typography.mono(11))
                .foregroundStyle(Theme.Text.tertiary)
                .frame(width: 16, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Library")
            let all = model.showingLibrary && model.filterFlag != 1
            SidebarNavRow(title: "All clips", detail: model.presentClipCount.formatted(), selected: all) {
                SidebarGlyph(symbol: "film.stack", selected: all)
            } action: {
                model.showLibrary(picksOnly: false)
            }
            let picks = model.showingLibrary && model.filterFlag == 1
            SidebarNavRow(title: "Picks", detail: "\(model.picksCount)", selected: picks) {
                SidebarGlyph(symbol: "flag", selected: picks)
            } action: {
                model.showLibrary(picksOnly: true)
            }
        }
    }

    private var savedViews: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Saved views") {
                addButton(help: "Save the current filters, sort and view as a named collection") {
                    newViewName = ""
                    savingView = true
                }
            }
            ForEach(model.savedViews) { view in
                SidebarNavRow(title: view.name, detail: Self.facets(of: view), selected: false) {
                    SidebarGlyph(symbol: "bookmark")
                } action: {
                    model.applySavedView(view)
                }
                .contextMenu {
                    Button("Apply") { model.applySavedView(view) }
                    Button("Delete view", role: .destructive) { model.deleteSavedView(view) }
                }
            }
            if model.savedViews.isEmpty {
                SidebarNote(text: "none yet")
            }
        }
    }

    private var locations: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Locations") {
                addButton(help: "Catalogue a drive or folder (⌘O)", disabled: model.refreshing) {
                    model.catalogueFolder()
                }
            }
            ForEach(model.volumes) { v in
                let offline = model.isOffline(v.name)
                SidebarNavRow(title: model.displayVolume(v.name),
                              subtitle: offline ? "Offline · readable" : nil,
                              subtitleTone: Theme.Status.warning,
                              detail: v.count == 0 ? "empty" : v.count.formatted(),
                              selected: model.selectedPhone == nil && model.selectedVolume == v.name) {
                    LED(state: offline ? .warn : .ok)
                } action: {
                    model.selectVolume(v.name)
                }
                .help(offline ? "\(model.displayVolume(v.name)) is not connected: its clips stay listed and readable, but cannot be played or moved" : "")
                .clipDropTarget { model.drop($0, ontoVolume: v.name) }
                .contextMenu {
                    Button("Remove from Library…") { model.requestRemoveVolume(v.name) }
                        .disabled(v.name == Self.bootVolume)
                }
            }
            ForEach(model.uncataloguedVolumes, id: \.self) { name in
                let scanning = model.scanningVolume == name
                let empty = model.scannedEmpty.contains(name)
                SidebarNavRow(title: model.displayVolume(name),
                              subtitle: scanning
                                  ? "Scanning · \(Int(model.refreshProgress * 100))%"
                                  : (empty ? "No footage found" : "Not scanned"),
                              subtitleTone: scanning ? Theme.Text.secondary : Theme.Text.tertiary,
                              selected: model.pendingDrive == name) {
                    if scanning {
                        Spinner(size: 8, line: 1.5)
                    } else {
                        LED(state: .idle)
                    }
                } action: {
                    // A click says what is known; it does not start reading a card. The page it opens has a
                    // Refresh button, so nothing long-running happens until someone asks for it.
                    guard !scanning else { return }
                    model.selectDrive(name)
                }
                .help(empty
                      ? "\(name) was scanned and holds no MotionCam clips. Open it to read it again."
                      : "Open \(name): see whether it has been read, and read it if you want")
                .contextMenu {
                    Button(empty ? "Scan Again" : "Catalogue…") { model.catalogueDrive(name) }
                        .disabled(scanning)
                }
            }
            if model.volumes.isEmpty {
                SidebarNote(text: "no indexed locations")
            }
        }
    }

    private var folders: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: model.selectedVolume.map { "Folders · \(model.displayVolume($0))" } ?? "Folders")
            // Preorder list flattened by the model, so only what is expanded gets built.
            ForEach(model.visibleFolders) { node in
                if node.depth == 0, node.id != model.visibleFolders.first?.id {
                    Rectangle().fill(Theme.Surface.hairline).frame(height: Theme.Layout.stroke)
                        .padding(.horizontal, 10)
                        .padding(.vertical, Theme.Space.xxs)
                }
                FolderTreeRow(node: node,
                              selected: model.selectedPhone == nil && model.selectedFolder == node.path,
                              offline: model.isOfflinePath(node.path),
                              expanded: model.expandedFolders.contains(node.path),
                              title: node.depth == 0 ? model.displayVolume(node.name) : nil) {
                    model.selectedPhone = nil
                    model.selectedFolder = node.path
                    model.applyFilters()
                } onToggle: {
                    model.toggleFolder(node.path)
                }
                .clipDropTarget { model.drop($0, ontoFolder: node.path) }
                // A folder can be renamed where it is named. The volume root (depth 0) is not a folder the app
                // owns, so the menu is offered for the ones under it only.
                .contextMenu {
                    if node.depth > 0 {
                        Button("Rename Folder…") { model.requestRenameFolder(node.path) }
                        Button("Move Folder to Trash…") { model.requestDeleteFolder(node.path) }
                            .disabled(model.moveProgress != nil || model.offloadRunning)
                    }
                    Button("Reveal in Finder") { model.revealInFinder([node.path]) }
                }
            }
        }
    }

    /// Folders · Phone: the phone's source folder from its storage root down, and the folders beneath it
    /// that hold clips. Everything at or under the source folder opens in the browser.
    private var phoneFolders: some View {
        let tree = model.phoneTree
        return VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Folders · Phone")
            ForEach(tree) { node in
                let reachable = model.phoneReachable(node.path)
                FolderTreeRow(node: node, selected: model.phoneFolder == node.path, offline: false,
                              expanded: node.hasChildren, rootSymbol: "smartphone") {
                    if reachable { model.openPhoneFolder(node.path) }
                } onToggle: {}
                .help(reachable ? "Open \(node.name)" : "Above the phone's source folder")
            }
            if tree.isEmpty { SidebarNote(text: "listing the phone…") }
        }
    }

    /// MOUNTED: a count and one action. The equipment list lives in a sheet, so the sidebar never grows
    /// with the number of mounts and the rows have room to say what they serve.
    private var mounted: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                Button {
                    showMounted = true
                } label: {
                    MonoLabel(text: "Mounted · \(model.mountCount)", size: 10, tracking: 0.1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show every mounted DNG sequence")

                Spacer(minLength: 0)

                Button {
                    model.unmountEverything()
                } label: {
                    Image(systemName: "eject.fill")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.Text.tertiary)
                        .frame(width: SidebarMetrics.disclosureBox, height: SidebarMetrics.disclosureBox)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.unmountingCount > 0)
                .help("Unmount every DNG sequence")
            }
            .foregroundStyle(Theme.Text.tertiary)
            .padding(.horizontal, 10)
            .frame(height: SidebarMetrics.sectionHeader, alignment: .top)
        }
    }

    /// What a saved view constrains, in the order the filter bar reads ("Lens · Device").
    static func facets(of view: SavedView) -> String? {
        guard let data = view.payload.data(using: .utf8),
              let s = try? JSONDecoder().decode(LibraryModel.ViewState.self, from: data) else { return nil }
        let parts: [(Bool, String)] = [
            (s.volume != nil, "Volume"), (s.folder != nil, "Folder"), (s.lens != nil, "Lens"),
            (s.device != nil, "Device"), (s.fps != nil, "Frame rate"), (s.resolution != nil, "Resolution"),
            (s.day != nil, "Day"), (s.tag != nil, "Tag"), (s.minRating > 0, "Rating"), (s.flag != nil, "Flag"),
            (!s.search.isEmpty, "Search"),
        ]
        let set = parts.filter(\.0).map(\.1)
        guard !set.isEmpty else { return nil }
        // Two names and a remainder: the summary is fixed-width, so it must stay short.
        return set.prefix(2).joined(separator: " · ") + (set.count > 2 ? " +\(set.count - 2)" : "")
    }
}

/// The mounted-equipment sheet: every DNG sequence and MLV folder the app can see, with the same
/// Reveal/Unmount choices the sidebar rows used to carry. The sidebar itself keeps only the counter.
struct MountedSheet: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    private var externalCount: Int { model.mlvMounts.filter(\.external).count }

    var body: some View {
        let total = model.mounts.count + model.mlvMounts.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                SheetGlyph(symbol: "externaldrive.connected.to.line.below")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mounted sequences")
                        .font(Theme.Typography.display(15))
                        .foregroundStyle(Theme.Text.primary)
                    MonoLabel(text: "\(model.mounts.count) DNG · \(model.mlvMounts.count) MLV"
                              + (externalCount > 0 ? " · \(externalCount) EXTERNAL" : ""),
                              size: 10.5, tracking: 0.06)
                }
                Spacer(minLength: 0)
            }

            if total == 0 {
                VStack(spacing: 8) {
                    Image(systemName: "eject")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.Text.tertiary)
                    Text("No sequences are mounted.")
                        .font(Theme.Typography.system(12.5))
                        .foregroundStyle(Theme.Text.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 64)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 6) {
                        ForEach(model.mounts) { mount in
                            MountedSheetRow(
                                badge: "DNG",
                                name: mount.displayName,
                                detail: "DNG sequence · \(mount.frameCount) frames",
                                path: mount.mountPoint.path,
                                live: mount.live,
                                external: false,
                                canUnmount: mount.clipID != nil,
                                onReveal: { model.revealMount(mount) },
                                onUnmount: {
                                    guard let id = mount.clipID else { return }
                                    model.selectOnly(id)
                                    model.unmountSelection()
                                })
                        }
                        ForEach(model.mlvMounts) { mount in
                            MountedSheetRow(
                                badge: "MLV",
                                name: mount.displayName,
                                detail: "MLV folder · \(mount.stems.count) clip\(mount.stems.count == 1 ? "" : "s")",
                                path: mount.root,
                                live: true,
                                external: mount.external,
                                canUnmount: !mount.external,
                                onReveal: { model.revealMount(mount) },
                                onUnmount: { model.unmountMLV(mount) })
                        }
                    }
                }
                .scrollIndicators(.never)
                .padding(.top, 16)
            }

            HStack(spacing: 10) {
                MonoLabel(text: "\(total) mounted · Resolve reads these folders", size: 10, tracking: 0.06)
                Spacer(minLength: 0)
                Button("Close") { dismiss() }
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                    .keyboardShortcut(.cancelAction)
                Button("Unmount All") {
                    model.unmountEverything()
                }
                .buttonStyle(SheetButtonStyle(kind: .destructive))
                .disabled(model.unmountingCount > 0 || model.mounts.filter(\.live).isEmpty && model.mlvMounts.filter { !$0.external }.isEmpty)
            }
            .padding(.top, 16)
        }
        .padding(20)
        .frame(width: 620, height: 560)
    }
}

private struct MountedSheetRow: View {
    let badge: String
    let name: String
    let detail: String
    let path: String
    let live: Bool
    let external: Bool
    let canUnmount: Bool
    let onReveal: () -> Void
    let onUnmount: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(badge)
                .font(Theme.Typography.mono(9, weight: Theme.Typography.weightSemibold))
                .tracking(0.08)
                .foregroundStyle(Theme.Text.secondary)
                .frame(width: 34, height: 22)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.Surface.field))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.Surface.hairline, lineWidth: 1))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(name)
                        .font(Theme.Typography.system(13, weight: Theme.Typography.weightMedium))
                        .foregroundStyle(Theme.Text.primary)
                        .lineLimit(1)
                    LED(state: live ? .ok : .warn, size: 5)
                    if external {
                        MonoLabel(text: "External", size: 8.5, tracking: 0.08, ink: Theme.Status.warning)
                    } else if !live {
                        MonoLabel(text: "Stale", size: 8.5, tracking: 0.08, ink: Theme.Status.warning)
                    }
                }
                MonoLabel(text: detail, size: 9.5, tracking: 0.06)
                Text(path)
                    .font(Theme.Typography.mono(9))
                    .foregroundStyle(Theme.Text.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                sheetAction("Reveal", enabled: true, action: onReveal)
                sheetAction("Unmount", enabled: canUnmount, action: onUnmount)
            }
            .padding(.top, 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.Surface.card))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.Surface.hairline, lineWidth: 1))
    }

    private func sheetAction(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(Theme.Typography.mono(9))
                .tracking(0.06)
                .foregroundStyle(enabled ? Theme.Text.secondary : Theme.Text.tertiary.opacity(0.5))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.Surface.field))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.Surface.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}


/// mono, what it serves, and Reveal.
struct MountedRow: View {
    let mount: MountedClip
    let selected: Bool
    let onSelect: () -> Void
    let onReveal: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Button(action: onSelect) {
                HStack(spacing: 9) {
                    LED(state: mount.live ? .ok : .warn)
                        .help(mount.live ? "mounted" : "stale: the serving process is gone")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(mount.displayName)
                            .font(Theme.Typography.mono(11.5))
                            .foregroundStyle(Theme.Text.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(mount.live ? "DNG · \(mount.frameCount) FR" : "STALE MOUNT")
                            .font(Theme.Typography.mono(9.5))
                            .tracking(Theme.Typography.tracking(0.06, size: 9.5))
                            .foregroundStyle(mount.live ? Theme.Text.tertiary : Theme.Status.warning)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            EquipmentButton(glyph: "folder", help: "Reveal the mounted DNG folder", action: onReveal)
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(minHeight: 42)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(selected ? Theme.Accent.selection : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(mount.live ? Theme.Surface.hairline : Theme.Status.warningEdge, lineWidth: Theme.Layout.stroke))
    }
}

/// One MLV folder mount. The helper serves a folder, so the row is the folder, not a clip: it shows how
/// many clips it is serving and ejects the whole folder.
struct MLVMountedRow: View {
    let mount: MLVMounts.Mount
    let selected: Bool
    let onSelect: () -> Void
    let onReveal: () -> Void
    let onUnmount: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Button(action: onSelect) {
                HStack(spacing: 9) {
                    LED(state: .ok)
                        .help(mount.external ? "mounted by another app" : "mounted")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(mount.displayName)
                            .font(Theme.Typography.mono(11.5))
                            .foregroundStyle(Theme.Text.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("MLV · \(mount.stems.count) CLIP\(mount.stems.count == 1 ? "" : "S")"
                             + (mount.external ? " · OTHER APP" : ""))
                            .font(Theme.Typography.mono(9.5))
                            .tracking(Theme.Typography.tracking(0.06, size: 9.5))
                            .foregroundStyle(Theme.Text.tertiary)
                            .lineLimit(1)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            EquipmentButton(glyph: "folder", help: "Reveal the mounted DNG folder", action: onReveal)
            EquipmentButton(glyph: "eject", help: mount.external ? "Mounted by another app — unmount it there"
                                                                 : "Unmount this MLV folder", action: onUnmount)
                .disabled(mount.external)
                .opacity(mount.external ? 0.4 : 1)
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(minHeight: 42)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(selected ? Theme.Accent.selection : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
    }
}

/// `.eject`: a 24 pt icon button on an equipment row.
struct EquipmentButton: View {
    let glyph: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: glyph)
                .font(.system(size: 11.5))
                .foregroundStyle(hover ? Theme.Text.primary : Theme.Text.secondary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(hover ? Theme.Surface.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// `.tree .nav`: one folder. The volume root carries its chevron and subtotal; a dated folder name is set
/// in mono, so a column of `20251213`s lines up by construction.
struct FolderTreeRow: View {
    let node: FolderNode
    let selected: Bool
    let offline: Bool
    let expanded: Bool
    /// The root's glyph when it is not a volume (a phone's storage).
    var rootSymbol: String? = nil
    /// What to print instead of `node.name` — used to show a volume under its display alias while the path
    /// underneath stays the real one.
    var title: String? = nil
    let onSelect: () -> Void
    let onToggle: () -> Void

    private var indent: CGFloat { SidebarMetrics.treeLead + CGFloat(node.depth) * Theme.Layout.treeInset }
    private var isRoot: Bool { node.depth == 0 }
    private var name: String { title ?? node.name }
    /// `.tree .l2`: a name made only of digits and separators reads best in mono.
    private var numeric: Bool { !name.isEmpty && name.allSatisfy { $0.isNumber || $0 == "_" || $0 == "-" } }

    private var icon: String? {
        if isRoot { return offline ? nil : rootSymbol }
        return expanded && node.hasChildren ? "folder.fill" : "folder"
    }

    var body: some View {
        HStack(spacing: SidebarMetrics.treeGap) {
            Button(action: onToggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 12, height: Theme.Layout.folderRow)
                    .foregroundStyle(node.hasChildren ? Theme.Text.tertiary : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!node.hasChildren)

            Button(action: onSelect) {
                HStack(spacing: SidebarMetrics.treeGap + 2) {
                    if isRoot && offline {
                        LED(state: .warn)
                    } else if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 11.5))
                            .foregroundStyle(selected ? Theme.Text.primary : Theme.Text.tertiary)
                            .frame(width: SidebarMetrics.treeGlyph)
                    }
                    Text(name)
                        .font(numeric && !isRoot ? Theme.Typography.mono(11.5) : Theme.Typography.system(12.5))
                        .foregroundStyle(selected ? Theme.Text.primary : Theme.Text.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsTightening(true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(node.subtotal.formatted())
                        .font(Theme.Typography.mono(11))
                        .foregroundStyle(Theme.Text.tertiary)
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .opacity(offline && !selected ? 0.5 : 1)
        .padding(.leading, indent)
        .padding(.trailing, 10)
        .frame(height: Theme.Layout.folderRow)
        .sidebarSelection(selected, radius: SidebarMetrics.treeRadius)
    }
}
