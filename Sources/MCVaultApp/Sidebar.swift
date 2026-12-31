import AppKit
import MCRAWCore
import SwiftUI

// MARK: - Sidebar
//
// The left column: what to show, where it lives, and its folders. Each list is a screen, its counts in lamps.
// Every place has a colour, and its line runs from its row up the left edge to the clips (`LineMap`).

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

/// A section's name, with an optional control at the trailing end.
struct SidebarSectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Text(title).font(Theme.Typography.system(12)).foregroundStyle(HW.ink2).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .frame(height: SidebarMetrics.sectionHeader)
    }
}

extension SidebarSectionHeader where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// A fine rule between two rows of a screen.
struct ScreenRule: View {
    var colour = HW.screenRow
    var body: some View { Rectangle().fill(colour).frame(height: 1) }
}

/// One line of a screen: an icon, a name and a count in lamps. Chosen, that part of the screen is lit.
struct ScreenRow: View {
    let title: String
    let icon: HWIcon
    var iconColour: Color = HW.ink2
    var count: String?
    /// Words instead of a count.
    var note: String?
    let selected: Bool
    var tint: Color = HW.lamp
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                HWIconView(icon: icon, size: 15, plain: true).foregroundStyle(iconColour)
                Text(title).font(Theme.Typography.system(13)).foregroundStyle(HW.ink).lineLimit(1)
                Spacer(minLength: 4)
                if let count { DotText(text: count) }
                if let note {
                    Text(note).font(Theme.Typography.mono(10)).foregroundStyle(HW.ink2).lineLimit(1)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 29)
            .litRow(selected, tint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One place: its picture in its colour, its name, how many clips, and what fills it. Chosen, it opens to
/// show the parts (`extra`).
struct PlaceCell<Second: View, Extra: View>: View {
    let device: DotDevice
    let name: String
    let colour: Color
    var count: String?
    var countColour: Color = HW.lamp
    var dim = false
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var second: Second
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        DotPicture(rows: device.rows, pitch: 2.2, colour: colour).frame(width: 22)
                        Text(name)
                            .font(Theme.Typography.system(13, weight: Theme.Typography.weightMedium))
                            .foregroundStyle(dim ? Theme.Text.tertiary : HW.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let count { DotText(text: count, colour: countColour) }
                    }
                    .frame(height: 18)
                    second
                        .font(Theme.Typography.mono(10))
                        .foregroundStyle(HW.ink2)
                        .lineLimit(1)
                        .padding(.leading, 30)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 47, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if selected {
                VStack(spacing: 0) { extra }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .overlay(alignment: .top) { ScreenRule(colour: colour.opacity(0.6)).padding(.horizontal, 6) }
            }
        }
        .litRow(selected, colour)
    }
}

/// A part of a chosen place: its lamps, its name and how much. One that narrows the view is a button.
struct PlacePart: View {
    let lamps: UsageDots
    let title: String
    let value: String
    var on = false
    var help = ""
    var action: (() -> Void)?
    @State private var hover = false

    var body: some View {
        let row = HStack(spacing: 8) {
            lamps
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.black))
            Text(title).font(Theme.Typography.system(12)).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).font(Theme.Typography.mono(11)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(on ? HW.screen : HW.ink)
        .padding(.horizontal, 3)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(on ? HW.lamp : hover && action != nil ? Color.white.opacity(0.11) : .clear))
        .contentShape(Rectangle())
        if let action {
            Button(action: action) { row }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
                .hint(help)
                .accessibilityAddTraits(on ? .isSelected : [])
        } else {
            row
        }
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

struct Sidebar: View {
    @ObservedObject var model: LibraryModel
    @State private var savingView = false
    @State private var newViewName = ""
    @State private var showMounted = false

    /// The boot volume, drawn with the internal-drive glyph rather than an external one.
    static let bootVolume: String? =
        (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]))?.volumeName

    /// Room on the left for the lines.
    static let gutter: CGFloat = 38

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    library
                    savedViews.padding(.top, 8)
                    locations.padding(.top, 8)
                    if model.mountCount > 0 { mounted.padding(.top, 8) }
                    if model.selectedPhone != nil {
                        phoneFolders.padding(.top, 8)
                    } else if !model.visibleFolders.isEmpty {
                        folders.padding(.top, 8)
                    }
                }
                .padding(.leading, Self.gutter)
                .padding(.trailing, 10)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.never)
            .linePin(LinePins.viewport)
        }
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

    private func headerButton(_ symbol: String, help: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(HW.ink2)
                .frame(width: 20, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .hint(help)
        .accessibilityLabel(help)
    }

    private var library: some View {
        VStack(spacing: 0) {
            ScreenRow(title: "All clips", icon: .grid, count: "\(model.presentClipCount)",
                      selected: model.showingLibrary && model.pendingDrive == nil && model.filterFlag != 1) {
                model.showLibrary(picksOnly: false)
            }
            ScreenRule()
            ScreenRow(title: "Picks", icon: .flag, iconColour: HW.pick, count: "\(model.picksCount)",
                      selected: model.showingLibrary && model.pendingDrive == nil && model.filterFlag == 1) {
                model.showLibrary(picksOnly: true)
            }
        }
        .screen()
    }

    private var savedViews: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Saved views") {
                headerButton("plus", help: "Save the current filters, sort and view as a named collection") {
                    newViewName = ""
                    savingView = true
                }
            }
            if !model.savedViews.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.savedViews) { view in
                        if view.id != model.savedViews.first?.id { ScreenRule() }
                        ScreenRow(title: view.name, icon: .keep, note: Self.facets(of: view), selected: false) {
                            model.applySavedView(view)
                        }
                        .contextMenu {
                            Button("Apply") { model.applySavedView(view) }
                            Button("Delete view", role: .destructive) { model.deleteSavedView(view) }
                        }
                    }
                }
                .screen()
            }
        }
    }

    private var locations: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Locations") {
                HStack(spacing: 0) {
                    if !model.adbMissing {
                        if model.phoneDiscovering {
                            Spinner(size: 11, line: 1.5).frame(width: 20, height: 18)
                        } else {
                            headerButton("arrow.clockwise", help: "Look for phones again") { model.discoverPhones(force: true) }
                        }
                        headerButton("wifi", help: "Connect an Android phone over Wi-Fi") { model.showWirelessPair = true }
                    }
                    headerButton("plus", help: "Catalogue a drive or folder (⌘O)", disabled: model.refreshing) {
                        model.catalogueFolder()
                    }
                }
            }
            VStack(spacing: 0) {
                ForEach(model.drivesInOrder) { v in
                    if v.id != model.drivesInOrder.first?.id { ScreenRule(colour: HW.screenEdge) }
                    drive(v)
                }
                if !model.adbMissing {
                    ForEach(model.offloadDevices, id: \.serial) { device in
                        ScreenRule(colour: HW.screenEdge)
                        if device.isUsable { phone(device) } else { lockedPhone(device) }
                    }
                }
                ForEach(model.uncataloguedVolumes, id: \.self) { name in
                    ScreenRule(colour: HW.screenEdge)
                    newDrive(name)
                }
                if model.volumes.isEmpty, model.uncataloguedVolumes.isEmpty, model.offloadDevices.isEmpty {
                    SidebarNote(text: "No locations yet").frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }
            }
            .screen()
            if let problem = model.phoneDiscoveryError { SidebarNote(text: problem).padding(.top, 4) }
        }
    }

    private func lineColourMenu(_ place: String, current: HW.Place?) -> some View {
        Menu("Line Colour") {
            ForEach(HW.Place.choices, id: \.self) { c in
                Button { model.setLineColour(c, for: place) } label: {
                    if c == current { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                }
            }
        }
    }

    private func device(_ volume: String) -> DotDevice {
        volume == Self.bootVolume ? .mac : model.driveSpace[volume]?.removable == true ? .card : .drive
    }

    private func clipCount(_ n: Int) -> String { n == 1 ? "1 clip" : "\(n.formatted()) clips" }

    // MARK: a drive

    private func drive(_ v: VolumeRow) -> some View {
        let name = model.displayVolume(v.name), offline = model.isOffline(v.name), colour = model.lineColour(v.name)
        let selected = model.selectedPhone == nil && model.selectedVolume == v.name
        let space = offline ? nil : model.driveSpace[v.name], use = model.places.usage(v.name)
        let partner = use.partners.first.map(model.lineColour) ?? HW.place(.offline)
        return PlaceCell(device: device(v.name), name: name, colour: colour, count: "\(v.count)",
                         countColour: offline ? HW.lampDim : HW.lamp, dim: offline, selected: selected) {
            model.selectVolume(v.name)
        } second: {
            if offline {
                Text("Not connected")
            } else if let space {
                let total = Double(space.total)
                VStack(alignment: .leading, spacing: 5) {
                    UsageDots(own: Double(use.ownBytes) / total, shared: Double(use.sharedBytes) / total,
                              other: max(0, Double(space.total - space.free - use.ownBytes - use.sharedBytes)) / total,
                              colour: colour, partner: partner, low: space.isLow)
                    if !selected { freeLine(space) }
                }
            } else {
                Text("Connected")
            }
        } extra: {
            PlacePart(lamps: UsageDots(own: 1, colour: colour, columns: 5), title: "Only here",
                      value: "\(use.ownCount)", on: model.filterCopies == .only,
                      help: "Show the clips that are on no other drive") { model.toggleCopies(.only) }
            PlacePart(lamps: UsageDots(own: 0, shared: 1, colour: colour, partner: partner, columns: 5),
                      title: use.partners.count == 1 ? "Also on \(model.displayVolume(use.partners[0]))" : "Also elsewhere",
                      value: "\(use.sharedCount)", on: model.filterCopies == .also,
                      help: use.partners.isEmpty ? "Show the clips another drive holds too"
                          : "Show the clips that are also on " + use.partners.map(model.displayVolume).joined(separator: ", ")) {
                model.toggleCopies(.also)
            }
            if let space {
                PlacePart(lamps: UsageDots(own: 0, other: 1, colour: colour, columns: 5), title: "Other files",
                          value: model.roundBytes(max(0, space.total - space.free - use.ownBytes - use.sharedBytes)))
                PlacePart(lamps: UsageDots(own: 0, colour: colour, low: space.isLow, columns: 5), title: "Free",
                          value: model.roundBytes(space.free))
            }
        }
        .linePin(v.name)
        .hint(offline ? "\(name) is not connected: its clips stay listed and readable, but cannot be played or moved"
                      : "\(name) · \(clipCount(v.count)), \(model.bytes(v.bytes))")
        .clipDropTarget { model.drop($0, ontoVolume: v.name) }
        .contextMenu {
            lineColourMenu(v.name, current: model.lineColours[v.name])
            Button("Remove from Library…") { model.requestRemoveVolume(v.name) }
                .disabled(v.name == Self.bootVolume)
        }
    }

    private func freeLine(_ space: DriveSpace) -> some View {
        HStack(spacing: 4) {
            if space.isLow { HWIconView(icon: .warn, size: 10, plain: true) }
            Text("\(model.roundBytes(space.free)) free")
        }
        .foregroundStyle(space.isLow ? HW.reject : HW.ink2)
    }

    // MARK: a phone

    private func phone(_ d: AndroidOffload.Device) -> some View {
        let name = LibraryModel.phoneName(d), selected = model.selectedPhone == d.serial
        let shares = model.phoneShares(d.serial), space = model.phoneStorage[d.serial]
        let colour = model.phoneLineColour(d.serial), partner = shares?.drive.map(model.lineColour) ?? HW.place(.blue)
        let n = Double(max(1, (shares?.new ?? 0) + (shares?.known ?? 0)))
        // adb names a network phone `host:port`; anything else came over the cable.
        let way = d.wireless ? "by Wi-Fi" : "by cable"
        let fresh = model.phoneNew[d.serial].flatMap { $0.count > 0 ? model.newSinceText($0) : nil }
        let refresh = { model.discoverPhones(force: true); if selected { model.reloadPhoneFolder() } }
        return PlaceCell(device: .phone, name: name, colour: colour, count: shares.map { $0.new > 0 ? "+\($0.new)" : "0" },
                         countColour: shares?.new == 0 ? HW.lampDim : HW.lamp, selected: selected) {
            model.selectPhone(d.serial)
        } second: {
            VStack(alignment: .leading, spacing: 5) {
                if let shares, shares.new + shares.known > 0 {
                    UsageDots(own: Double(shares.new) / n, shared: Double(shares.known) / n, colour: colour, partner: partner)
                }
                if !selected { Text(shares.map { $0.new > 0 ? "\($0.new) new, \(way)" : "Nothing new, \(way)" } ?? "Connected \(way)") }
            }
        } extra: {
            if let shares {
                PlacePart(lamps: UsageDots(own: 1, colour: colour, columns: 5), title: "New", value: "\(shares.new)")
                PlacePart(lamps: UsageDots(own: 0, shared: 1, colour: colour, partner: partner, columns: 5),
                          title: shares.drive.map { "On \(model.displayVolume($0))" } ?? "In the library",
                          value: "\(shares.known)")
            }
            if let space {
                PlacePart(lamps: UsageDots(own: 0, colour: colour, columns: 5), title: "Free", value: model.roundBytes(space.free))
            }
        }
        .linePin(d.serial)
        .hint([name, way, space.map { "\(model.bytes($0.free)) free of \(model.bytes($0.total))" }, fresh]
            .compactMap { $0 }.joined(separator: " · "))
        .contextMenu {
            Button("Refresh", action: refresh)
            lineColourMenu(d.key, current: model.lineColours[d.key] ?? .purple)
            // adb can only drop a phone it reached over the network; a USB phone is unplugged by hand.
            if d.wireless, !IPhone.isIPhone(d.serial) {
                Button("Disconnect") {
                    let serials = [d.serial] + d.aliases
                    if selected { model.leavePhone() }
                    Task { @MainActor in
                        await Task.detached { for serial in serials { try? AndroidOffload.disconnect(serial: serial) } }.value
                        model.discoverPhones(force: true)
                    }
                }
            }
        }
    }

    /// Attached, but locked or not trusted yet.
    private func lockedPhone(_ d: AndroidOffload.Device) -> some View {
        let iPhone = IPhone.isIPhone(d.serial)
        return PlaceCell(device: .phone, name: LibraryModel.phoneName(d), colour: HW.place(.offline), dim: true, selected: false) {
            model.discoverPhones(force: true)
        } second: {
            Text(!iPhone && d.state == "unauthorized" ? "Accept the USB debugging prompt" : d.state).foregroundStyle(HW.amber)
        } extra: {}
        .hint(iPhone ? IPhone.help(for: d.state)
                     : "Unlock the phone and accept the USB debugging prompt, then click here to look again")
    }

    // MARK: a drive that has not been read

    private func newDrive(_ name: String) -> some View {
        let scanning = model.scanningVolume == name, empty = model.scannedEmpty.contains(name), colour = model.lineColour(name)
        return PlaceCell(device: device(name), name: model.displayVolume(name), colour: colour,
                         count: scanning ? "\(Int(model.refreshProgress * 100))%" : empty ? "0" : nil,
                         countColour: scanning ? HW.lamp : HW.lampDim, selected: model.pendingDrive == name) {
            // A click says what is known; it does not start reading a card. Scan does.
            guard !scanning else { return }
            model.selectDrive(name)
        } second: {
            if scanning {
                HStack(spacing: 7) { DotMeter(value: model.refreshProgress, colour: colour); Text("Scanning") }
            } else {
                Text(empty ? "No footage found" : "Not scanned")
            }
        } extra: {}
        .overlay(alignment: .bottomTrailing) {
            if !scanning, !empty {
                Button { model.catalogueDrive(name) } label: {
                    Text("Scan").font(Theme.Typography.system(11)).padding(.horizontal, 6)
                }
                .buttonStyle(HWKeyStyle(height: 19))
                .disabled(model.refreshing)
                .hint("Read \(name) and add its clips to the library")
                .padding(.trailing, 5)
                .padding(.bottom, 4)
            }
        }
        .linePin(name)
        .hint(empty
              ? "\(name) was scanned and holds no camera clips. Open it to read it again."
              : "Open \(name): see whether it has been read, and read it if you want")
        .contextMenu {
            Button(empty ? "Scan Again" : "Catalogue…") { model.catalogueDrive(name) }
                .disabled(scanning)
            lineColourMenu(name, current: model.lineColours[name])
        }
    }

    // MARK: folders

    private var folders: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: model.selectedVolume.map { "Folders, \(model.displayVolume($0))" } ?? "Folders")
            // Preorder list flattened by the model, so only what is expanded gets built.
            LazyVStack(spacing: 0) {
                ForEach(model.visibleFolders) { node in
                    if node.id != model.visibleFolders.first?.id { ScreenRule() }
                    let volume = model.volumeName(forFolder: node.path) ?? Self.bootVolume ?? ""
                    FolderTreeRow(node: node,
                                  selected: model.selectedPhone == nil && model.selectedFolder == node.path,
                                  offline: model.isOfflinePath(node.path),
                                  expanded: model.expandedFolders.contains(node.path),
                                  colour: model.lineColour(volume),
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
                        Button("Remove Duplicates and Links…") {
                            model.requestCopies(inFolder: node.path, named: node.depth == 0 ? model.displayVolume(node.name) : node.name)
                        }
                        .disabled(model.isOfflinePath(node.path) || model.moveProgress != nil || model.offloadRunning)
                        Button("Reveal in Finder") { model.revealInFinder([node.path]) }
                    }
                }
            }
            .screen()
        }
    }

    /// Folders · Phone: the phone's source folder from its storage root down, and the folders beneath it
    /// that hold clips. Everything at or under the source folder opens in the browser.
    private var phoneFolders: some View {
        let tree = model.phoneTree
        let colour = model.selectedPhone.map(model.phoneLineColour) ?? HW.place(.purple)
        return VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Folders, " + (model.selectedDevice.map(LibraryModel.phoneName) ?? "phone"))
            VStack(spacing: 0) {
                ForEach(tree) { node in
                    if node.id != tree.first?.id { ScreenRule() }
                    let reachable = model.phoneReachable(node.path)
                    FolderTreeRow(node: node, selected: model.phoneFolder == node.path, offline: false,
                                  expanded: node.hasChildren, colour: colour) {
                        if reachable { model.openPhoneFolder(node.path) }
                    } onToggle: {}
                    .hint(reachable ? "Open \(node.name)" : "Above the phone's source folder")
                }
                if tree.isEmpty {
                    SidebarNote(text: "Listing the phone…").frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                }
            }
            .screen()
        }
    }

    /// Mounted: a count and one action. The list lives in a sheet, so the sidebar never grows with the number
    /// of mounts and the rows have room to say what they serve.
    private var mounted: some View {
        HStack(spacing: 0) {
            ScreenRow(title: "Mounted", icon: .seq, count: "\(model.mountCount)", selected: false) { showMounted = true }
                .hint("Show every mounted DNG sequence")
            Rectangle().fill(HW.screenRow).frame(width: 1, height: 29)
            Button { model.unmountEverything() } label: {
                Image(systemName: "eject.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(HW.ink2)
                    .frame(width: 32, height: 29)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.unmountingCount > 0)
            .hint("Unmount every DNG sequence")
            .accessibilityLabel("Unmount every DNG sequence")
        }
        .screen()
    }

    /// What a saved view constrains, in the order the filter bar reads ("Lens · Device").
    static func facets(of view: SavedView) -> String? {
        guard let data = view.payload.data(using: .utf8),
              let s = try? JSONDecoder().decode(LibraryModel.ViewState.self, from: data) else { return nil }
        let parts: [(Bool, String)] = [
            (s.volume != nil, "Volume"), (s.folder != nil, "Folder"), (s.lens != nil, "Lens"),
            (s.device != nil, "Device"), (s.fps != nil, "Frame rate"), (s.resolution != nil, "Resolution"),
            (s.day != nil, "Day"), (s.tag != nil, "Tag"), (s.minRating > 0, "Rating"), (s.flag != nil, "Flag"), (s.copies != nil, "Copies"), (s.motionCam != nil, "MotionCam file"),
            (!s.search.isEmpty, "Search"),
        ]
        let set = parts.filter(\.0).map(\.1)
        guard !set.isEmpty else { return nil }
        // One name and a remainder: the row is narrow, and the view's own name matters more.
        return set[0] + (set.count > 1 ? " +\(set.count - 1)" : "")
    }
}

/// The mounted-equipment sheet: every DNG sequence and MLV folder the app can see, with the same
/// Reveal/Unmount choices the sidebar rows used to carry. The sidebar itself keeps only the counter.
struct MountedSheet: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    enum Tab: Hashable { case clips, timelines }
    @State var tab: Tab = .clips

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
                    MonoLabel(text: "\(model.mounts.filter(\.live).count) DNG · \(model.mlvMounts.count) MLV"
                              + (externalCount > 0 ? " · \(externalCount) EXTERNAL" : "")
                              + (staleCount > 0 ? " · \(staleCount) STALE" : ""),
                              size: 10.5, tracking: 0.06)
                }
                Spacer(minLength: 0)
                ApertureSegmented(options: [(Tab.clips, "Clips"), (Tab.timelines, "Timelines")],
                                  selection: $tab, height: 28, segmentWidth: 82)
            }

            switch tab {
            case .clips: clipsList(total: total)
            case .timelines:
                MountSessionsList(model: model)
                    .padding(.top, 16)
            }

            HStack(spacing: 10) {
                MonoLabel(text: footer, size: 10, tracking: 0.06)
                Spacer(minLength: 0)
                Button("Close") { dismiss() }
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                    .keyboardShortcut(.cancelAction)
                Button(liveTotal == 0 && staleCount > 0 ? "Clear Stale" : "Unmount All") {
                    model.unmountEverything()
                }
                .buttonStyle(SheetButtonStyle(kind: .destructive))
                .disabled(model.unmountingCount > 0 || liveTotal == 0 && staleCount == 0)
            }
            .padding(.top, 16)
        }
        .padding(20)
        .frame(width: 620, height: 560)
        .onAppear { model.refreshSessions() }
    }

    private var staleCount: Int { model.mounts.filter { !$0.live }.count }
    private var liveTotal: Int { model.mounts.filter(\.live).count + model.mlvMounts.filter { !$0.external }.count }

    private var footer: String {
        switch tab {
        case .clips: return "\(model.mounts.count + model.mlvMounts.count) mounted · Resolve reads these folders"
        case .timelines: return "Mount a timeline before you open it in Resolve"
        }
    }

    @ViewBuilder private func clipsList(total: Int) -> some View {
        if total == 0 {
            VStack(spacing: 8) {
                Image(systemName: "eject")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Theme.Text.tertiary)
                Text("No sequences are mounted.")
                    .font(Theme.Typography.system(12.5))
                    .foregroundStyle(Theme.Text.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                            canUnmount: mount.clipID != nil && mount.live,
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
    }
}

/// The Timelines tab: every Resolve send that read mounted clips, under the project it went into, each with
/// how many of its clips are being served now. Mount brings back what a timeline (or a whole project) needs;
/// Unmount puts it away, so only the work in hand holds a server.
struct MountSessionsList: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        let projects = MountSessions.projects(model.mountSessions)
        if projects.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "film.stack")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Theme.Text.tertiary)
                Text("No Resolve sends yet.")
                    .font(Theme.Typography.system(12.5))
                    .foregroundStyle(Theme.Text.secondary)
                Text("Each send to Resolve is listed here with its clips, so its mounts can come back later.")
                    .font(Theme.Typography.system(11.5))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(projects) { project in
                        VStack(alignment: .leading, spacing: 6) {
                            row(title: project.name ?? "Project not recorded",
                                detail: project.name == nil ? "These sends did not finish"
                                    : "\(project.sessions.count) timeline\(project.sessions.count == 1 ? "" : "s")",
                                members: project.members, header: true,
                                label: project.name ?? "these sends")
                            ForEach(project.sessions) { session in
                                row(title: session.timeline,
                                    detail: Self.when(session) + (session.finished ? "" : " · did not finish"),
                                    members: session.members, header: false, label: session.timeline)
                                    .padding(.leading, 18)
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func row(title: String, detail: String, members: [MountSessions.Member], header: Bool,
                     label: String) -> some View {
        let live = model.liveCount(members)
        let busy = model.mountingCount > 0 || model.unmountingCount > 0
        return HStack(alignment: .center, spacing: 12) {
            LED(state: live == 0 ? .idle : live == members.count ? .ok : .warn, size: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(header ? Theme.Typography.display(13.5)
                          : Theme.Typography.system(12.5, weight: Theme.Typography.weightMedium))
                    .foregroundStyle(Theme.Text.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                MonoLabel(text: "\(detail) · \(live)/\(members.count) mounted", size: 9.5, tracking: 0.06)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HWWordKey(title: "Mount", height: 26) { model.mountMembers(members, label: label) }
                .fixedSize()
                .disabled(busy || live == members.count)
            HWWordKey(title: "Unmount", height: 26) { model.unmountMembers(members, label: label) }
                .fixedSize()
                .disabled(busy || live == 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, header ? 10 : 8)
        .screen()
    }

    static func when(_ session: MountSessions.Session) -> String {
        guard let date = session.date else { return session.id }
        let f = DateFormatter()
        f.dateFormat = "d MMM, HH:mm"
        return f.string(from: date)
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
        .screen()
    }

    private func sheetAction(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        HWWordKey(title: title, height: 26, action: action)
            .fixedSize()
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
                        .hint(mount.live ? "mounted" : "stale: the serving process is gone")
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
                        .hint(mount.external ? "mounted by another app" : "mounted")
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
        .hint(help)
    }
}

/// One folder. A drive's own row carries its line dot; a folder is indented under it. A name made only of
/// digits is set in mono, so a column of `20251213`s lines up by construction.
struct FolderTreeRow: View {
    let node: FolderNode
    let selected: Bool
    let offline: Bool
    let expanded: Bool
    var colour: Color = HW.ink2
    /// What to print instead of `node.name` — used to show a volume under its display alias while the path
    /// underneath stays the real one.
    var title: String? = nil
    let onSelect: () -> Void
    let onToggle: () -> Void

    private var isRoot: Bool { node.depth == 0 }
    private var name: String { title ?? node.name }
    private var numeric: Bool { !name.isEmpty && name.allSatisfy { $0.isNumber || $0 == "_" || $0 == "-" } }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onToggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 14, height: 27)
                    .foregroundStyle(node.hasChildren ? HW.ink2 : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!node.hasChildren)
            .accessibilityLabel(expanded ? "Close \(name)" : "Open \(name)")
            .accessibilityHidden(!node.hasChildren)

            Button(action: onSelect) {
                HStack(spacing: 7) {
                    if isRoot { LineDot(colour: colour, hollow: offline) }
                    Text(name)
                        .font(numeric && !isRoot ? Theme.Typography.mono(12) : Theme.Typography.system(13))
                        .foregroundStyle(offline ? Theme.Text.tertiary : HW.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    DotText(text: "\(node.subtotal)", colour: offline ? HW.lampDim : HW.lamp)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .padding(.leading, 5 + CGFloat(node.depth) * 11)
        .padding(.trailing, 9)
        .frame(height: 27)
        .litRow(selected, colour)
    }
}
