import SwiftUI

// MARK: - Panels, boards and switches: what sheets and pickers are made of

/// A piece of hardware lying on the window: its own body, a lit top edge, and a shadow that lifts it off.
private struct HWPanel: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background(shape.fill(LinearGradient(colors: [Color(nsColor: Theme.color("#2b2b2d")), Color(nsColor: Theme.color("#222224")),
                                                           Color(nsColor: Theme.color("#1d1d1f"))],
                                                  startPoint: .top, endPoint: .bottom)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.32), location: 0),
                                                               .init(color: .white.opacity(0.08), location: 0.12),
                                                               .init(color: .white.opacity(0.05), location: 1)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .background(shape.fill(Color(nsColor: Theme.color("#080909"))).padding(-2))
            .shadow(color: .black.opacity(0.5), radius: 4, y: 3)
            .shadow(color: .black.opacity(0.6), radius: 30, y: 18)
    }
}

extension View {
    func hwPanel() -> some View { modifier(HWPanel()) }
    /// The body's colour out to a system popover's edges and into its arrow.
    func hwPopover() -> some View { background(HW.base.padding(-80)).environment(\.colorScheme, .dark) }
}

/// A sheet's title, in lamps, as the window's own.
struct SheetTitle: View {
    let icon: HWIcon
    let title: String
    var note = ""

    var body: some View {
        HStack(spacing: 12) {
            HWIconView(icon: icon, size: 20)
                .foregroundStyle(HW.lamp)
                .shadow(color: .white.opacity(0.35), radius: 4)
            DotText(text: title.uppercased(), pitch: 2.6)
            Spacer(minLength: 8)
            if !note.isEmpty {
                Text(note).font(Theme.Typography.mono(11)).foregroundStyle(HW.lampDim).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .screen()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(note.isEmpty ? title : "\(title), \(note)")
        .accessibilityAddTraits(.isHeader)
    }
}

/// A named group of settings on one screen.
struct Board<Content: View, Note: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.Typography.system(13, weight: Theme.Typography.weightMedium)).foregroundStyle(HW.ink2)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }.screen()
            note
                .font(Theme.Typography.system(12))
                .foregroundStyle(HW.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }
}

extension Board where Note == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, content: content, note: { EmptyView() })
    }
}

/// One setting: its name and what it means now on the left, its keys on the right.
struct BoardRow<Control: View>: View {
    let title: String
    var detail: String?
    var tone: Color = HW.lampDim
    var first = false
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.Typography.system(13)).foregroundStyle(HW.ink)
                if let detail {
                    Text(detail).font(Theme.Typography.mono(10.5)).foregroundStyle(tone)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) { control }.fixedSize()
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .overlay(alignment: .top) { if !first { ScreenRule() } }
    }
}

/// One of a few choices on a screen; the chosen one is lit.
struct BoardChoice: View {
    let title: String
    let detail: String
    let on: Bool
    var first = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 11) {
                GraphiteRadio(on: on).padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Theme.Typography.system(13)).foregroundStyle(HW.ink)
                    Text(detail).font(Theme.Typography.system(12)).foregroundStyle(on ? HW.ink : HW.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .litRow(on, HW.lamp)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { if !first { ScreenRule() } }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A slide switch: a matte cap in a black slot, with a lamp that shows when it is on.
struct HWSwitch: View {
    let on: Bool

    var body: some View {
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(Color(nsColor: Theme.color("#080909")))
            Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            if on { Capsule().fill(HW.lamp.opacity(0.9)).padding(3).shadow(color: .white.opacity(0.4), radius: 3) }
            KeyFace(radius: 8, circle: true).frame(width: 16, height: 16).padding(2)
        }
        .frame(width: 34, height: 20)
    }
}

struct HWSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 9) {
                HWSwitch(on: configuration.isOn)
                configuration.label.foregroundStyle(HW.ink)
            }
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
