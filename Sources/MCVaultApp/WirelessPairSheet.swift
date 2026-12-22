import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import MCRAWCore
import SwiftUI

/// Connect an Android phone over Wi-Fi: scan a QR code, type a pairing code, or reach a phone paired before.
/// The phone side is Settings → Developer options → Wireless debugging, on Android 11 or later.
struct WirelessPairSheet: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var pairing = WirelessPairing()
    @State private var way: WirelessPairing.Way
    @State private var address = ""
    @State private var code = ""

    init(model: LibraryModel, way: WirelessPairing.Way = .qr) {
        self.model = model
        _way = State(initialValue: way)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTitle(icon: .wireless, title: "Phone over Wi-Fi", note: "Android 11 or later")

            HStack {
                ApertureSegmented(options: [(WirelessPairing.Way.qr, "QR code"), (.code, "Pairing code"), (.paired, "Paired before")],
                                  selection: $way, height: 28, segmentWidth: 118)
                Spacer()
            }

            switch way {
            case .qr: qrPanel
            case .code: codePanel
            case .paired: pairedPanel
            }

            status

            Text("The Mac and the phone must be on the same Wi-Fi. Copying over Wi-Fi is slower than over the cable.")
                .font(Theme.Typography.system(12)).foregroundStyle(HW.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 4)

            HStack(spacing: 8) {
                Spacer()
                Button(pairing.state == .connected ? "Done" : "Close") { close() }
                    .buttonStyle(SheetButtonStyle(kind: pairing.state == .connected ? .defaultWhite : .plain))
                    .keyboardShortcut(pairing.state == .connected ? .defaultAction : .cancelAction)
                if way != .qr, pairing.state != .connected {
                    Button(way == .code ? "Pair" : "Connect") { submit() }
                        .buttonStyle(SheetButtonStyle(kind: .send))
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canSubmit)
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { if way == .qr { pairing.startQR(model: model) } }
        .onDisappear { pairing.cancel() }
        .onChange(of: way) { _, now in
            pairing.cancel()
            if now == .qr { pairing.startQR(model: model) }
        }
        .onExitCommand { close() }
    }

    // MARK: the three ways

    private var qrPanel: some View {
        HStack(alignment: .top, spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white)
                if let image = pairing.qrImage {
                    Image(nsImage: image).interpolation(.none).resizable().scaledToFit().padding(12)
                        .opacity(pairing.state == .connected ? 0.15 : 1)
                        .accessibilityLabel("QR code for pairing")
                }
                if pairing.state == .connected {
                    HWIconView(icon: .check, size: 44).foregroundStyle(HW.main)
                }
            }
            .frame(width: 196, height: 196)

            steps([
                "On the phone, open Settings → Developer options.",
                "Turn on Wireless debugging and open it.",
                "Tap Pair device with QR code, and point the phone at this code.",
            ])
        }
    }

    private var codePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            steps([
                "On the phone, open Settings → Developer options → Wireless debugging.",
                "Tap Pair device with pairing code. Type what it shows below, while it is still open.",
            ])
            HStack(spacing: 10) {
                field("IP address & port", text: $address, prompt: "192.168.1.20:37123", width: 250)
                field("Wi-Fi pairing code", text: $code, prompt: "123456", width: 130)
            }
        }
    }

    private var pairedPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            steps([
                "A phone paired before usually comes back by itself when Wireless debugging is on.",
                "If it does not, type the IP address & port from the top of its Wireless debugging screen. "
                    + "That port changes each time Wireless debugging is turned on.",
            ])
            field("IP address & port", text: $address, prompt: "192.168.1.20:41877", width: 250)
        }
    }

    // MARK: parts

    private func steps(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(lines.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)").font(Theme.Typography.mono(11)).foregroundStyle(HW.lampDim)
                        .frame(width: 12, alignment: .trailing)
                    Text(lines[i]).font(Theme.Typography.system(13)).foregroundStyle(HW.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func field(_ title: String, text: Binding<String>, prompt: String, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.Typography.system(12)).foregroundStyle(HW.ink2).padding(.leading, 4)
            TextField(title, text: text, prompt: Text(prompt).foregroundStyle(HW.lampDim))
                .textFieldStyle(.plain)
                .font(Theme.Typography.mono(13))
                .labelsHidden()
                .padding(.horizontal, 10)
                .frame(width: width, height: 30)
                .well()
                .onSubmit { if canSubmit { submit() } }
                .disabled(pairing.state == .working)
        }
    }

    @ViewBuilder private var status: some View {
        HStack(spacing: 10) {
            switch pairing.state {
            case .idle:
                EmptyView()
            case .waiting:
                Spinner(size: 11, line: 1.5)
                Text("Waiting for the phone to scan the code…").foregroundStyle(HW.ink)
            case .working:
                Spinner(size: 11, line: 1.5)
                Text(pairing.message).foregroundStyle(HW.ink)
            case .connected:
                HWIconView(icon: .check, size: 12, plain: true).foregroundStyle(HW.main)
                Text(pairing.message).foregroundStyle(HW.ink)
            case .failed:
                HWIconView(icon: .warn, size: 12, plain: true).foregroundStyle(HW.amber)
                Text(pairing.message).foregroundStyle(HW.amber).fixedSize(horizontal: false, vertical: true)
                if way == .qr {
                    Spacer(minLength: 8)
                    HWWordKey(title: "New code") { pairing.startQR(model: model) }
                }
            }
        }
        .font(Theme.Typography.system(12.5))
        .frame(minHeight: 20, alignment: .leading)
        .padding(.leading, 4)
    }

    private var canSubmit: Bool {
        guard pairing.state != .working, WirelessADB.splitAddress(address) != nil else { return false }
        return way == .paired || WirelessADB.cleanCode(code) != nil
    }

    private func submit() {
        if way == .code { pairing.pair(address: address, code: code, model: model) }
        else { pairing.connect(address: address, model: model) }
    }

    private func close() {
        pairing.cancel()
        dismiss()
    }
}

/// The sheet's work, off the main thread: adb calls block for seconds at a time.
@MainActor
final class WirelessPairing: ObservableObject {
    enum Way: Hashable { case qr, code, paired }
    enum State: Equatable { case idle, waiting, working, connected, failed }

    @Published private(set) var state: State = .idle
    @Published private(set) var message = ""
    @Published private(set) var qrImage: NSImage?

    private var stopFlag = StopFlag()
    private var generation = 0

    final class StopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }

    func cancel() {
        stopFlag.set()
        generation += 1
        if state == .waiting || state == .working { state = .idle; message = "" }
    }

    /// A fresh code on screen, and a wait for the phone to scan it.
    func startQR(model: LibraryModel) {
        cancel()
        let (name, password) = AppSnapshot.active ? ("MCVault-snapshot00", "snapshot0000") : WirelessADB.newQRPairing()
        qrImage = Self.qr(WirelessADB.qrPayload(name: name, password: password))
        state = .waiting
        guard !AppSnapshot.active else { return }
        run(model: model, success: "Paired and connected. The phone is under Locations.") { stop in
            try WirelessADB.pairByQR(name: name, password: password, cancelled: { stop.isSet })
        }
    }

    func pair(address: String, code: String, model: LibraryModel) {
        cancel()
        state = .working
        message = "Pairing…"
        let host = WirelessADB.splitAddress(address)?.host ?? ""
        run(model: model, success: "Paired and connected. The phone is under Locations.") { stop in
            try WirelessADB.pair(address: address, code: code)
            try WirelessADB.connectAfterPairing(host: host, cancelled: { stop.isSet })
        }
    }

    func connect(address: String, model: LibraryModel) {
        cancel()
        state = .working
        message = "Connecting…"
        run(model: model, success: "Connected. The phone is under Locations.") { _ in
            try WirelessADB.connect(address: address)
        }
    }

    private func run(model: LibraryModel, success: String, _ work: @escaping @Sendable (StopFlag) throws -> Void) {
        let stop = StopFlag()
        stopFlag = stop
        let mine = generation
        Task {
            let outcome: String? = await Task.detached(priority: .userInitiated) {
                do { try work(stop); return nil } catch { return "\(error)" }
            }.value
            guard mine == self.generation else { return }
            if let outcome {
                if outcome == "\(WirelessADB.Failure.cancelled)" { return }
                self.state = .failed
                self.message = Self.sentence(outcome)
            } else {
                self.state = .connected
                self.message = success
                model.discoverPhones(force: true)
            }
        }
    }

    /// Errors read as sentences in the sheet.
    static func sentence(_ text: String) -> String {
        guard let first = text.first else { return text }
        let s = first.uppercased() + text.dropFirst()
        return s.hasSuffix(".") ? s : s + "."
    }

    /// A crisp QR code: one image pixel per module, drawn without smoothing.
    static func qr(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}
