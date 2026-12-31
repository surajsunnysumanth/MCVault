import AppKit
import MCRAWCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Looks: the picker and the library
//
// A look lives where colour already lives — the toolbar's colour button, the inspector transport's LUT well,
// the expanded player's mono status row — and is managed in one Aperture sheet. Graphite throughout: the
// selection is a white radio, never orange (orange stays Send's). Every surface says "playback only",
// because posters, stills, proxies and Resolve sends keep the standard look.

/// `.opt`'s radio: a white disc with a dark dot when on, a graphite ring when off.
struct GraphiteRadio: View {
    let on: Bool
    var size: CGFloat = 14

    var body: some View {
        ZStack {
            Circle().fill(on ? Color(nsColor: Theme.color("#f3f4f6")) : Color(nsColor: Theme.color("#141517")))
            if !on { Circle().strokeBorder(Theme.Control.controlEdge, lineWidth: 1) }
            if on { Circle().fill(Color(nsColor: Theme.color("#0c0d0e"))).frame(width: size * 0.38, height: size * 0.38) }
        }
        .frame(width: size, height: size)
    }
}

/// The input-space badge: plain mono for Apple Log, sodium yellow for anything the preview cannot play.
struct LookInputBadge: View {
    let look: UserLook
    var size: CGFloat = 9.5

    var body: some View {
        MonoLabel(text: look.inputSpace.badge, size: size, tracking: 0.08,
                  ink: look.isSelectable ? HW.ink2 : Theme.Status.warning)
            .hint(look.disabledReason ?? "Built for Apple Log, the encoding MCVault's decoder delivers")
    }
}

/// What the look row says about the active look, in the mono vocabulary: "REC709", "LOG", "250D OSM".
extension ResolvedLook {
    var monoName: String {
        switch source {
        case .standard: return "REC709"
        case .log: return "LOG"
        case .user: return name
        }
    }
}

// MARK: Picker

/// The picker hanging from the header's look key, over the window, which dims a little behind it. A click
/// anywhere else or Escape puts it away.
struct LookDropdown: View {
    @ObservedObject var model: LibraryModel
    let key: CGRect
    let room: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = AppSnapshot.active

    var body: some View {
        let top = key.maxY + 9
        ZStack(alignment: .topLeading) {
            Color.black.opacity(shown ? 0.32 : 0)
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityHidden(true)
            Button("Close") { close() }.keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            LookPicker(model: model, listHeight: max(120, min(330, room.height - top - 330))) { close() }
                .environment(\.hintsInFront, true)
                .hwPanel()
                .scaleEffect(shown || reduceMotion ? 1 : 0.96, anchor: .topTrailing)
                .opacity(shown ? 1 : 0)
                .offset(x: max(10, min(key.maxX, room.width - 12) - LookPicker.width), y: top)
        }
        .onAppear {
            HintCenter.shared.covered = true
            withAnimation(.easeOut(duration: 0.14)) { shown = true }
        }
        .onDisappear { HintCenter.shared.covered = false }
    }

    private func close() { model.showLookPicker = false }
}

/// The look picker: Standard, Log, then the user's looks grouped by family, each with its colours. Opened from
/// the header's look key; changes the app-wide `previewLook`. A clip's own look is chosen in Develop.
struct LookPicker: View {
    static let width: CGFloat = 348
    @ObservedObject var model: LibraryModel
    var listHeight: CGFloat = 300
    var onDone: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HWIconView(icon: .look, size: 20).foregroundStyle(HW.lamp)
                DotText(text: "LOOK", pitch: 2.4)
                Spacer(minLength: 0)
                Text("Playback only").font(Theme.Typography.mono(11)).foregroundStyle(HW.lampDim)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .screen()
            .accessibilityElement(children: .combine)

            VStack(spacing: 0) {
                row(.standard, "Standard", "Resolve’s transform to Rec.709-A") { Self.swatch(saturation: 1) }
                ScreenRule()
                row(.log, "Log", "The flat picture, as recorded") { Self.swatch(saturation: 0.28) }
            }
            .screen()

            UserLookList(model: model, chosen: model.previewLook.userID, listHeight: listHeight) { look in
                model.previewLook = .user(look.id)
                onDone()
            }

            HWWordKey(title: "Manage looks…", icon: .gear, help: "Add, remove and set up your .cube looks") {
                onDone()
                // The picker must be gone before a sheet can attach to the window.
                DispatchQueue.main.async { model.showLookLibrary = true }
            }
            Text("A clip with a look or film of its own keeps it. Stills, proxies and Resolve keep the standard look.")
                .font(Theme.Typography.system(12))
                .foregroundStyle(HW.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 4)
        }
        .padding(12)
        .frame(width: Self.width)
        .environment(\.colorScheme, .dark)
    }

    /// The same ramp and hues the looks' own swatches are made of, before a look.
    private static func swatch(saturation: Double) -> some View {
        Canvas { context, size in
            let flat = saturation < 1
            for i in 0 ..< 8 {
                let v = Double(i) / 7
                context.fill(Path(CGRect(x: CGFloat(i) * size.width / 8, y: 0, width: size.width / 8 + 0.5, height: size.height / 2)),
                             with: .color(Color(white: flat ? 0.28 + v * 0.42 : v)))
            }
            for i in 0 ..< 6 {
                context.fill(Path(CGRect(x: CGFloat(i) * size.width / 6, y: size.height / 2, width: size.width / 6 + 0.5, height: size.height / 2)),
                             with: .color(Color(hue: Double(i) / 6, saturation: 0.72 * saturation, brightness: flat ? 0.6 : 0.82)))
            }
        }
        .frame(width: 56, height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
        .accessibilityHidden(true)
    }

    private func row(_ look: PreviewLook, _ title: String, _ detail: String, @ViewBuilder swatch: () -> some View) -> some View {
        let on = model.previewLook == look
        return Button {
            model.previewLook = look
            onDone()
        } label: {
            HStack(spacing: 11) {
                GraphiteRadio(on: on)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Typography.system(13)).foregroundStyle(HW.lamp)
                    Text(detail).font(Theme.Typography.system(12)).foregroundStyle(on ? HW.ink : HW.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
                swatch()
            }
            .padding(.horizontal, 12)
            .frame(height: 50)
            .litRow(on, HW.lamp)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The user's looks by family, one of them chosen. For the library's look and for a clip's own.
struct UserLookList: View {
    @ObservedObject var model: LibraryModel
    let chosen: String?
    var listHeight: CGFloat = 300
    let choose: (UserLook) -> Void

    var body: some View {
        let groups = LookGroups.make(model.userLooks)
        VStack(alignment: .leading, spacing: 10) {
            Text("Your looks").font(Theme.Typography.system(13, weight: Theme.Typography.weightMedium)).foregroundStyle(HW.ink2)
                .padding(.leading, 4)
                .padding(.bottom, -3)
            if model.userLooks.isEmpty {
                Text("None yet. Add a .cube file made for Apple Log.")
                    .font(Theme.Typography.system(12))
                    .foregroundStyle(HW.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(13)
                    .screen()
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(groups, id: \.title) { group in
                            if groups.count > 1 || group.title != LookGroups.ungrouped {
                                HStack {
                                    Text(group.title).lineLimit(1)
                                    Spacer(minLength: 6)
                                    Text("\(group.looks.count)")
                                }
                                .font(Theme.Typography.mono(11))
                                .foregroundStyle(HW.lampDim)
                                .padding(.horizontal, 12)
                                .frame(height: 26)
                                .background(HW.screenRow.opacity(0.6))
                            }
                            ForEach(group.looks) { look in
                                userRow(look)
                                if look.id != group.looks.last?.id { ScreenRule() }
                            }
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .frame(maxHeight: listHeight)
                .fixedSize(horizontal: false, vertical: true)
                .screen()
            }
        }
    }

    private func userRow(_ look: UserLook) -> some View {
        let on = chosen == look.id
        let present = model.lookLibrary.isPresent(look)
        let usable = look.isSelectable && present
        return Button {
            guard usable else { return }
            choose(look)
        } label: {
            HStack(spacing: 11) {
                GraphiteRadio(on: on)
                // "Warm Print 250", not "APPLE LOG Warm Print 250": the tip already says Apple Log.
                Text(look.shortName)
                    .font(Theme.Typography.system(13))
                    .foregroundStyle(HW.lamp)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if !present {
                    Text("Missing").font(Theme.Typography.system(12)).foregroundStyle(HW.amber)
                } else if !look.isSelectable {
                    LookInputBadge(look: look, size: 10)
                }
                if present { LookSwatchView(look: look, model: model) }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .opacity(usable ? 1 : 0.45)
            .litRow(on, HW.lamp)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hint(!present ? "The copy is missing from ~/.mcvault/looks. Remove it in Manage Looks… and add it again."
              : look.disabledReason ?? "\(look.name): \(look.sourceLine), \(look.size)³ nodes.")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Under the Look key in Develop: this clip's look.
struct ClipLooks: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var develop: DevelopState
    let manage: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            UserLookList(model: model, chosen: develop.lookID) { look in
                develop.choose(look: look.id)
                onDone()
            }
            HWWordKey(title: "Manage looks…", icon: .gear, help: "Add, remove and set up your .cube looks", action: manage)
        }
        .padding(12)
        .frame(width: LookPicker.width)
        .environment(\.colorScheme, .dark)
    }
}

/// Looks grouped by family, in the library's order; looks without one go last under "Other".
enum LookGroups {
    static let ungrouped = "Other"

    struct Group { let title: String; let looks: [UserLook] }

    static func make(_ looks: [UserLook]) -> [Group] {
        var order: [String] = []
        var byTitle: [String: [UserLook]] = [:]
        for look in looks {
            let key = look.family ?? ungrouped
            if byTitle[key] == nil { order.append(key) }
            byTitle[key, default: []].append(look)
        }
        order.sort { a, b in
            if a == ungrouped { return false }
            if b == ungrouped { return true }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        return order.map { Group(title: $0, looks: byTitle[$0] ?? []) }
    }
}

// MARK: Swatch

/// 56×20: the neutral ramp on top, six hue patches below, all through the look's own preview cube.
struct LookSwatchView: View {
    let look: UserLook
    @ObservedObject var model: LibraryModel
    var width: CGFloat = 56
    @State private var colours: (ramp: [[Double]], hues: [[Double]])?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        Canvas { ctx, size in
            guard let colours else { return }
            let half = size.height / 2
            func colour(_ c: [Double]) -> GraphicsContext.Shading {
                .color(Color(.sRGB, red: c[0], green: c[1], blue: c[2]))
            }
            let rw = size.width / CGFloat(colours.ramp.count)
            for (i, c) in colours.ramp.enumerated() {
                ctx.fill(Path(CGRect(x: CGFloat(i) * rw, y: 0, width: rw + 0.5, height: half)), with: colour(c))
            }
            let hw = size.width / CGFloat(colours.hues.count)
            for (i, c) in colours.hues.enumerated() {
                ctx.fill(Path(CGRect(x: CGFloat(i) * hw, y: half, width: hw + 0.5, height: half)), with: colour(c))
            }
        }
        .frame(width: width, height: 20)
        .background(shape.fill(Color.black))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.Surface.hairline, lineWidth: Theme.Layout.stroke))
        .task(id: "\(look.id)-\(look.outputEncoding.rawValue)") { await load() }
    }

    /// Off the main thread: opening the sheet on a 33-look library writes up to 33 derived cubes the first
    /// time. `preparedCube` reads only the value it is given and the files it names, never the manifest.
    private func load() async {
        let library = model.lookLibrary, look = look
        colours = await Task.detached(priority: .utility) { () -> (ramp: [[Double]], hues: [[Double]])? in
            // Read directly, not through `LookTableCache`: thirty swatches must not evict the playing table.
            guard let url = try? library.preparedCube(for: look, validate: false),
                  let cube = try? CubeFile.load(url) else { return nil }
            return LookSwatch.colours(cube)
        }.value
    }
}

// MARK: Library sheet

/// `Looks`: the user's `.cube` looks, copied into `~/.mcvault/looks`. Add (files or folders, starting at
/// Resolve's LUT folder), choose what plays, set what each look was built for and how its output is
/// encoded, reveal the copy or remove it (with a few seconds to undo). Apple Log input only in v1: other
/// looks can be kept but not played.
struct LookLibrarySheet: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var hovered: String?
    @State private var undo: (removed: LookLibrary.Removed, wasSelected: Bool)?
    @State private var undoToken = 0
    @State private var dropping = false

    private var selectable: Int { model.userLooks.filter(\.isSelectable).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let outcomes = model.lookImport, !outcomes.isEmpty {
                ImportReview(outcomes: outcomes, model: model) { model.lookImport = nil }
                    .padding(.top, 16)
            }
            if model.userLooks.isEmpty {
                empty
            } else {
                list.padding(.top, 16)
            }
            footer.padding(.top, 16)
        }
        .padding(.top, 20)
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .frame(width: 648, height: 600, alignment: .top)
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.Text.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            Task { @MainActor in
                var urls: [URL] = []
                for p in providers {
                    if let url = await Self.fileURL(from: p) { urls.append(url) }
                }
                if !urls.isEmpty { model.importLooks(urls) }
            }
            return true
        }
        .onDisappear { model.lookImport = nil }
    }

    private var header: some View {
        let n = model.userLooks.count
        return SheetTitle(icon: .look, title: "Looks",
                          note: "\(n) look\(n == 1 ? "" : "s")" + (selectable != n ? ", \(selectable) playable" : "") + ", for Apple Log")
    }

    // MARK: list

    private var list: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                ForEach(LookGroups.make(model.userLooks), id: \.title) { group in
                    groupHead(group.title, group.looks.count)
                    ForEach(group.looks) { row($0) }
                }
            }
            .screen()
        }
        .scrollIndicators(.never)
        .frame(maxHeight: .infinity)
    }

    /// `.sgrp`
    private func groupHead(_ title: String, _ n: Int) -> some View {
        HStack(spacing: 10) {
            (Text(title.uppercased()).foregroundStyle(Theme.Text.primary).fontWeight(.medium) + Text(" · \(n)"))
                .font(Theme.Typography.mono(9.5))
                .tracking(Theme.Typography.tracking(0.1, size: 9.5))
                .foregroundStyle(Theme.Text.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(HW.screenRow.opacity(0.6))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Surface.hairline).frame(height: 1) }
    }

    /// `.srow` for a look: radio, swatch, name and source, then what it was built for, its size and output.
    private func row(_ look: UserLook) -> some View {
        let on = model.previewLook == .user(look.id)
        let present = model.lookLibrary.isPresent(look)
        let usable = look.isSelectable && present
        let hover = hovered == look.id
        return HStack(spacing: 10) {
            Button {
                if usable { model.previewLook = .user(look.id) }
            } label: {
                GraphiteRadio(on: on).frame(width: 22, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!usable)
            .hint(usable ? "Play MCRAW previews through this look" : (look.disabledReason ?? "The copy is missing"))

            Group {
                if present { LookSwatchView(look: look, model: model) }
                else {
                    RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.Status.warningEdge, lineWidth: 1)
                        .frame(width: 56, height: 20)
                }
            }
            .opacity(usable ? 1 : 0.4)

            VStack(alignment: .leading, spacing: 2) {
                Text(look.name)
                    .font(Theme.Typography.system(12.5))
                    .foregroundStyle(Theme.Text.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                MonoLabel(text: present ? look.sourceLine : "Missing from ~/.mcvault/looks", size: 9, tracking: 0.06,
                          ink: !present ? Theme.Status.warning : on ? HW.ink : Theme.Text.tertiary)
                    .truncationMode(.middle)
            }
            .opacity(usable ? 1 : 0.55)
            .frame(maxWidth: .infinity, alignment: .leading)

            if hover {
                rowButton("folder", help: "Reveal the copy in Finder") { model.revealLook(look) }
                rowButton("xmark", help: "Remove from Looks. Only MCVault's copy is deleted; the original stays where it is.") {
                    remove(look)
                }
            }

            Button {
                PopupMenu.show("Built for", LogSpace.allCases.map { s in
                    PopupItem(s.displayName, on: look.inputSpace == s) { model.setLookInput(id: look.id, s) }
                })
            } label: {
                LookInputBadge(look: look).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .hint(look.disabledReason.map { $0 + " Click to change what it was built for." }
                  ?? "Built for Apple Log\(look.inputSpaceGuess.map { " (guessed from “\($0)”)" } ?? ""). Click to change.")

            MonoLabel(text: look.sizeBadge, size: 9.5, tracking: 0.04, ink: on ? HW.ink : Theme.Text.tertiary)
                .frame(width: 34, alignment: .trailing)
                .hint(look.size > CubeFile.largeSize ? "A large cube: \(look.size)³ nodes use more memory while it plays"
                                                     : "\(look.size)³ nodes")

            Button {
                PopupMenu.show("Output", DisplayEncoding.allCases.map { e in
                    PopupItem(e.displayName, on: look.outputEncoding == e) { model.setLookOutput(id: look.id, e) }
                })
            } label: {
                MonoLabel(text: look.outputEncoding.badge, size: 9.5, tracking: 0.08, ink: on ? HW.ink : Theme.Text.tertiary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .frame(width: 64, alignment: .trailing)
            .hint("Output: \(look.outputEncoding.displayName). Monitoring LUTs target Rec.709 Gamma 2.4; MCVault re-encodes that for the Mac's Rec.709-A display.")
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: 46)
        .litRow(on, HW.lamp)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? look.id : (hovered == look.id ? nil : hovered) }
        .contextMenu {
            Button("Reveal Copy in Finder") { model.revealLook(look) }
            if FileManager.default.fileExists(atPath: look.sourcePath) {
                Button("Reveal Original in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: look.sourcePath)])
                }
            }
            Divider()
            Button("Remove from Looks") { remove(look) }
        }
    }

    private func rowButton(_ glyph: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.Text.secondary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.Surface.field))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hint(help)
    }

    private func remove(_ look: UserLook) {
        let wasSelected = model.previewLook == .user(look.id)
        guard let removed = model.removeLook(id: look.id) else { return }
        undo = (removed, wasSelected)
        undoToken += 1
        let token = undoToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if undoToken == token { undo = nil }
        }
    }

    // MARK: empty

    /// `07-empty`: an empty crop-mark slate, what is missing, and what to do about it.
    private var empty: some View {
        VStack(spacing: 12) {
            ZStack {
                CropMarks(length: 18, weight: 1.5).fill(Theme.Text.tertiary.opacity(0.8))
                VStack(spacing: 4) {
                    Text("0 LOOKS")
                    Text("APPLE LOG → .CUBE")
                }
                .font(Theme.Typography.mono(11))
                .foregroundStyle(Theme.Text.tertiary)
            }
            .frame(width: 180, height: 110)
            .padding(.bottom, 6)
            Text("No looks yet")
                .font(Theme.Typography.display(15))
                .foregroundStyle(Theme.Text.primary)
            Text("Add a .cube built for Apple Log. MCVault keeps a copy on this Mac for previews. "
                 + "It's never bundled, shared or sent to Resolve.")
                .font(Theme.Typography.system(12))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.Text.secondary)
                .frame(maxWidth: 380)
            HStack(spacing: 8) {
                OutlineButton(title: "Add Looks…", glyph: "plus", help: "Choose .cube files or folders") { addLooks() }
                    .frame(width: 150)
                if Self.resolveFolderExists {
                    OutlineButton(title: "Open Resolve's LUT folder", glyph: "folder",
                                  help: LookLibrary.resolveLUTFolder.path) {
                        NSWorkspace.shared.open(LookLibrary.resolveLUTFolder)
                    }
                    .frame(width: 210)
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: footer

    private var footer: some View {
        HStack(spacing: 10) {
            if let undo {
                (Text("Removed “\(undo.removed.look.name)”. ").foregroundStyle(Theme.Text.secondary)
                 + Text("The original is untouched.").foregroundStyle(Theme.Text.tertiary))
                    .font(Theme.Typography.system(12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("Undo") {
                    model.restoreLook(undo.removed, select: undo.wasSelected)
                    self.undo = nil
                }
                .buttonStyle(.plain)
                .font(Theme.Typography.system(12, weight: Theme.Typography.weightSemibold))
                .foregroundStyle(Theme.Text.primary)
            } else {
                MonoLabel(text: "A copy stays on this Mac · never bundled or sent", size: 10, tracking: 0.06)
            }
            Spacer(minLength: 0)
            if !model.userLooks.isEmpty {
                Button("Add Looks…") { addLooks() }
                    .buttonStyle(SheetButtonStyle(kind: .plain))
            }
            Button("Done") { dismiss() }
                .buttonStyle(SheetButtonStyle(kind: .defaultWhite))
                .keyboardShortcut(.defaultAction)
        }
    }

    static var resolveFolderExists: Bool {
        FileManager.default.fileExists(atPath: LookLibrary.resolveLUTFolder.path)
    }

    private func addLooks() {
        let panel = NSOpenPanel()
        panel.title = "Add Looks"
        panel.message = "Choose .cube files or folders of them. MCVault copies each one; the originals are not changed."
        panel.prompt = "Add"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data, .folder]
        if Self.resolveFolderExists { panel.directoryURL = LookLibrary.resolveLUTFolder }
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        model.importLooks(panel.urls)
    }

    private static func fileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { cont in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in cont.resume(returning: url) }
        }
    }
}

// MARK: Import review

/// What the last Add did, shown inline above the list: a quiet line when everything went in, an amber
/// notice when something was skipped, with each file's one-line reason.
struct ImportReview: View {
    let outcomes: [LookLibrary.ImportOutcome]
    @ObservedObject var model: LibraryModel
    let dismiss: () -> Void

    private var added: [UserLook] { outcomes.compactMap { if case .added(let l) = $0.kind { return l } else { return nil } } }
    private var foreign: [UserLook] {
        outcomes.compactMap { if case .notAppleLog(let l) = $0.kind { return l } else { return nil } }
            .filter { look in model.userLooks.contains { $0.id == look.id && !$0.isSelectable } }
    }
    private var duplicates: [LookLibrary.ImportOutcome] {
        outcomes.filter { if case .duplicate = $0.kind { return true } else { return false } }
    }
    private var rejected: [LookLibrary.ImportOutcome] {
        outcomes.filter { if case .rejected = $0.kind { return true } else { return false } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                if foreign.isEmpty && rejected.isEmpty {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.Text.secondary).padding(.top, 2)
                    summary.font(Theme.Typography.system(12)).foregroundStyle(Theme.Text.secondary)
                    Spacer(minLength: 0)
                } else {
                    ApertureNotice(text: summary)
                }
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.Text.tertiary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hint("Dismiss")
            }
            let lines = detailLines
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(lines.prefix(6).enumerated()), id: \.offset) { _, line in
                        HStack(spacing: 8) {
                            Text(line.file).font(Theme.Typography.mono(10.5)).foregroundStyle(Theme.Text.secondary)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(line.reason).font(Theme.Typography.system(11)).foregroundStyle(Theme.Text.tertiary)
                                .lineLimit(1)
                        }
                    }
                    if lines.count > 6 {
                        MonoLabel(text: "and \(lines.count - 6) more", size: 9.5, tracking: 0.06)
                    }
                }
                .padding(.horizontal, 12)
            }
            if !foreign.isEmpty {
                HStack(spacing: 8) {
                    Button("Remove the \(foreign.count) not built for Apple Log") {
                        model.removeLooks(foreign.map(\.id))
                    }
                    .buttonStyle(SheetButtonStyle(kind: .plain))
                    Text("Or set what each was built for from its badge.")
                        .font(Theme.Typography.system(11.5))
                        .foregroundStyle(Theme.Text.tertiary)
                }
                .padding(.horizontal, 12)
            }
        }
    }

    private var summary: Text {
        var parts: [String] = ["\(added.count) added"]
        let foreignAll = outcomes.filter { if case .notAppleLog = $0.kind { return true } else { return false } }.count
        if foreignAll > 0 { parts.append("\(foreignAll) not built for Apple Log (kept, can't play)") }
        if !duplicates.isEmpty { parts.append("\(duplicates.count) already in Looks") }
        if !rejected.isEmpty { parts.append("\(rejected.count) skipped") }
        return Text(parts.joined(separator: " · ")).fontWeight(.medium).foregroundStyle(Theme.Text.primary)
    }

    private var detailLines: [(file: String, reason: String)] {
        outcomes.compactMap { o in
            switch o.kind {
            case .rejected(let why): return (o.fileName, why)
            case .notAppleLog(let look):
                return (o.fileName, look.inputSpace == .unknown ? "input space unknown" : "built for \(look.inputSpace.displayName)")
            case .duplicate(let existing): return (o.fileName, "already in Looks as “\(existing.name)”")
            case .added: return nil
            }
        }
    }
}
