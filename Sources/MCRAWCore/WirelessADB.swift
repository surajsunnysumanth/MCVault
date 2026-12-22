import Foundation

/// An Android phone over Wi-Fi, through the same `adb` the cable uses (Android 11 and later: Developer options
/// → Wireless debugging).
///
/// Pairing happens once per phone and Mac, in one of two ways:
///
/// - **QR code.** MCVault draws `qrPayload(name:password:)`; the phone scans it under "Pair device with QR code",
///   then advertises `_adb-tls-pairing._tcp` under that name. `pairByQR` waits for the service and runs
///   `adb pair` with the password. Android Studio pairs the same way.
/// - **Pairing code.** "Pair device with pairing code" shows an address and six digits; `pair(address:code:)`.
///
/// After pairing, the phone advertises `_adb-tls-connect._tcp`, and adb usually connects to it by itself. If it
/// has not within a few seconds, `connectAfterPairing` does it. An already paired phone is reached with
/// `connect(address:)`, given the address on the Wireless debugging screen.
///
/// Once connected the phone is an ordinary adb device. Its serial is `host:port` or the mDNS name
/// `adb-<serial>-<tag>._adb-tls-connect._tcp`, so listing, preview and copy need nothing new here.
public enum WirelessADB {
    public static let pairingType = "_adb-tls-pairing._tcp"
    public static let connectType = "_adb-tls-connect._tcp"

    public struct Service: Sendable, Equatable {
        public let name: String
        public let type: String
        public let host: String
        public let port: Int
        public var address: String { WirelessADB.joinAddress(host: host, port: port) }
        public init(name: String, type: String, host: String, port: Int) {
            self.name = name; self.type = type; self.host = host; self.port = port
        }
    }

    public enum Failure: Error, CustomStringConvertible, Equatable {
        case badAddress(String)
        case badCode
        case pairingRefused(String)
        case connectRefused(String)
        case notSeen
        case cancelled

        public var description: String {
            switch self {
            case .badAddress(let a):
                return "“\(a)” is not an address. Type it as the phone shows it, such as 192.168.1.20:37123"
            case .badCode: return "the pairing code is the six digits the phone shows"
            case .pairingRefused(let why): return "the phone did not pair: \(why)"
            case .connectRefused(let why): return "paired, but could not connect: \(why)"
            case .notSeen:
                return "the phone never appeared on the network. Check that the Mac and the phone are on the same Wi-Fi, "
                    + "or pair with a pairing code instead"
            case .cancelled: return "cancelled"
            }
        }
    }

    // MARK: pure parts

    /// `adb mdns services`: a heading, then one service per line, tab-separated:
    /// `adb-R5CT1234-AbCdEf	_adb-tls-connect._tcp	192.168.1.23:37115`. Older adbs put a trailing dot on the
    /// type (`_adb-tls-connect._tcp.`); some pad with spaces instead of tabs.
    public static func parseServices(_ output: String) -> [Service] {
        output.split(whereSeparator: \.isNewline).compactMap { line -> Service? in
            let parts = line.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard parts.count >= 3 else { return nil }
            var type = parts[1]
            if type.hasSuffix(".") { type.removeLast() }
            guard type.hasPrefix("_adb"), let (host, port) = splitAddress(parts[parts.count - 1]) else { return nil }
            return Service(name: parts[0], type: type, host: host, port: port)
        }
    }

    /// `192.168.1.20:37123` → host and port. IPv6 comes bracketed, `[fe80::1]:37123`. nil for anything else,
    /// which keeps a stray word away from `adb connect`.
    public static func splitAddress(_ text: String) -> (host: String, port: Int)? {
        let s = text.trimmingCharacters(in: .whitespaces)
        let host: Substring, portText: Substring
        if s.hasPrefix("[") {
            guard let close = s.firstIndex(of: "]"), s[s.index(after: close)...].hasPrefix(":") else { return nil }
            host = s[s.index(after: s.startIndex)..<close]
            portText = s[s.index(close, offsetBy: 2)...]
            guard host.contains(":"), host.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." || $0 == "%" }) else { return nil }
        } else {
            guard let colon = s.lastIndex(of: ":") else { return nil }
            host = s[..<colon]; portText = s[s.index(after: colon)...]
            guard !host.isEmpty, !host.contains(":"),
                  host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        }
        guard let port = Int(portText), (1...65535).contains(port), portText.allSatisfy(\.isNumber) else { return nil }
        return (String(host), port)
    }

    /// Joins a host and port the way adb wants them, bracketing IPv6.
    public static func joinAddress(host: String, port: Int) -> String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    /// A pairing code as typed, digits only: phones show it as `123 456`.
    public static func cleanCode(_ code: String) -> String? {
        let digits = code.filter { !$0.isWhitespace && $0 != "-" }
        return digits.count == 6 && digits.allSatisfy(\.isASCII) && digits.allSatisfy(\.isNumber) ? digits : nil
    }

    /// A serial adb gave a phone it reached over the network rather than the cable.
    public static func isNetworkSerial(_ serial: String) -> Bool {
        serial.hasSuffix("." + connectType) || serial.hasSuffix("." + connectType + ".") || splitAddress(serial) != nil
    }

    /// The phone's own serial, when the mDNS name carries it: `adb-R5CT1234ABC-AbCdEf._adb-tls-connect._tcp`
    /// → `R5CT1234ABC`. nil for `host:port`, which carries nothing.
    public static func serialInServiceName(_ name: String) -> String? {
        let instance = name.components(separatedBy: "._adb").first ?? name
        guard instance.hasPrefix("adb-") else { return nil }
        let rest = instance.dropFirst(4)
        guard let dash = rest.lastIndex(of: "-") else { return nil }
        let serial = rest[..<dash]
        return serial.isEmpty ? nil : String(serial)
    }

    /// What the phone's QR scanner reads: the Wi-Fi QR format with type `ADB`. Name and password are kept to
    /// letters and digits, so nothing needs escaping.
    public static func qrPayload(name: String, password: String) -> String {
        "WIFI:T:ADB;S:\(name);P:\(password);;"
    }

    /// A fresh name and password for one QR code. The name is what the phone advertises back, so it has to be
    /// told apart from any other Mac pairing on the same network.
    public static func newQRPairing() -> (name: String, password: String) {
        ("MCVault-" + random(10), random(12))
    }

    static func random(_ n: Int) -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<n).map { _ in alphabet.randomElement(using: &rng)! })
    }

    /// `adb pair` prints `Successfully paired to 192.168.1.20:37123 [guid=adb-R5CT…-AbCd]` and, in many builds,
    /// exits 0 even when it failed, so its words decide.
    public static func pairSucceeded(_ output: String) -> Bool {
        output.range(of: "Successfully paired", options: .caseInsensitive) != nil
    }

    /// `adb connect` also exits 0 on failure: `connected to …` and `already connected to …` are the successes;
    /// `failed to connect`, `failed to authenticate` and `cannot connect` are not.
    public static func connectSucceeded(_ output: String) -> Bool {
        let lower = output.lowercased()
        return (lower.contains("connected to") && !lower.contains("failed") && !lower.contains("cannot"))
    }

    /// The reason in adb's words, without the noise.
    static func reason(_ output: String) -> String {
        let line = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        var text = line
        for prefix in ["error: ", "Failed: ", "failed: "] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)) }
        return text.isEmpty ? "adb gave no reason" : text
    }

    // MARK: talking to adb

    /// Every adb service on the network that this Mac's adb can see.
    public static func services() throws -> [Service] {
        parseServices(try AndroidOffload.run(["mdns", "services"], timeout: 10).out)
    }

    /// Pair with the six digits from "Pair device with pairing code". The code never reaches an error message.
    public static func pair(address: String, code: String) throws {
        guard let (host, port) = splitAddress(address) else { throw Failure.badAddress(address) }
        guard let digits = cleanCode(code) else { throw Failure.badCode }
        try pair(host: host, port: port, secret: digits)
    }

    static func pair(host: String, port: Int, secret: String) throws {
        let target = joinAddress(host: host, port: port)
        let output: String
        do {
            output = try AndroidOffload.run(["pair", target, secret], timeout: 30).out
        } catch let AndroidOffload.Failure.command(_, detail) {
            throw Failure.pairingRefused(reason(detail.replacingOccurrences(of: secret, with: "…")))
        } catch AndroidOffload.Failure.timedOut {
            throw Failure.pairingRefused("the phone did not answer within 30 seconds")
        }
        guard pairSucceeded(output) else {
            throw Failure.pairingRefused(reason(output.replacingOccurrences(of: secret, with: "…")))
        }
    }

    /// Reach a phone that is already paired, at the address its Wireless debugging screen shows.
    public static func connect(address: String) throws {
        guard let (host, port) = splitAddress(address) else { throw Failure.badAddress(address) }
        let output: String
        do {
            output = try AndroidOffload.run(["connect", joinAddress(host: host, port: port)], timeout: 20).out
        } catch let AndroidOffload.Failure.command(_, detail) {
            throw Failure.connectRefused(reason(detail))
        } catch AndroidOffload.Failure.timedOut {
            throw Failure.connectRefused("the phone did not answer within 20 seconds")
        }
        guard connectSucceeded(output) else { throw Failure.connectRefused(reason(output)) }
    }

    /// QR pairing, from the moment the code is on screen: wait for the phone to advertise `name`, pair with
    /// `password`, then make sure it is connected. `cancelled` is asked between polls.
    public static func pairByQR(name: String, password: String, timeout: TimeInterval = 120,
                                poll: TimeInterval = 1, cancelled: @Sendable () -> Bool = { false }) throws {
        let deadline = Date().addingTimeInterval(timeout)
        var found: Service?
        while found == nil {
            if cancelled() { throw Failure.cancelled }
            found = (try? services())?.first { $0.type == pairingType && $0.name == name }
            if found == nil {
                guard Date() < deadline else { throw Failure.notSeen }
                Thread.sleep(forTimeInterval: poll)
            }
        }
        let service = found!
        try pair(host: service.host, port: service.port, secret: password)
        try connectAfterPairing(host: service.host, cancelled: cancelled)
    }

    /// Pairing done; adb normally connects by itself once the phone advertises `_adb-tls-connect._tcp`. Wait a
    /// little for that, and connect by hand if it does not happen. A phone that never advertises the service (a
    /// network that drops mDNS) is still paired: `connect(address:)` with the address on its screen finishes it.
    public static func connectAfterPairing(host: String, timeout: TimeInterval = 15, poll: TimeInterval = 1,
                                           grace: TimeInterval = 4,
                                           cancelled: @Sendable () -> Bool = { false }) throws {
        let deadline = Date().addingTimeInterval(timeout)
        // adb connects to the advertised service on its own, often a moment after it appears. Connecting by
        // address first gives adb a second link to the same phone, so it is given `grace` to do it.
        var seenAt: Date?
        while Date() < deadline {
            if cancelled() { throw Failure.cancelled }
            let attached = (try? AndroidOffload.run(["devices", "-l"], timeout: 10).out).map(AndroidOffload.parseDevices) ?? []
            let list = (try? services()) ?? []
            let atHost = list.filter { $0.type == connectType && $0.host == host }
            if attached.contains(where: { d in
                d.state == "device" && (d.serial.hasPrefix(host + ":")
                    || atHost.contains { d.serial == $0.name || d.serial.hasPrefix($0.name + ".") })
            }) { return }
            if let service = atHost.first {
                let first = seenAt ?? Date()
                seenAt = first
                if Date().timeIntervalSince(first) >= grace || Date().addingTimeInterval(poll) >= deadline {
                    try connect(address: joinAddress(host: service.host, port: service.port))
                    return
                }
            }
            Thread.sleep(forTimeInterval: poll)
        }
        throw Failure.connectRefused("paired, but the phone has not said where to connect. Type the address from its "
            + "Wireless debugging screen to finish")
    }

    // MARK: who a network phone is

    private static let identityLock = NSLock()
    nonisolated(unsafe) private static var identities: [String: String] = [:]

    /// The phone's own serial (`ro.serialno`), which is what adb calls it on the cable. A network phone is known
    /// by it, so its receipts, colour and chosen folder follow it from the cable to Wi-Fi and back. Asked once per
    /// network serial and remembered; nil if the phone would not say.
    public static func identity(of serial: String) -> String? {
        identityLock.lock()
        if let known = identities[serial] { identityLock.unlock(); return known }
        identityLock.unlock()
        let asked = (try? AndroidOffload.shell("getprop ro.serialno", serial: serial, timeout: 8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let id = (asked?.isEmpty == false ? asked : nil) ?? serialInServiceName(serial)
        if let id {
            identityLock.lock(); identities[serial] = id; identityLock.unlock()
        }
        return id
    }

    /// Network phones carry the serial they have on the cable; one attached both ways is listed once, on the
    /// cable, which is the faster way in. One reached over Wi-Fi twice (by address and by mDNS name) is listed
    /// once too, under its mDNS name, which outlives the port changing; the other is kept as an alias so
    /// Disconnect can drop both.
    public static func resolve(_ devices: [AndroidOffload.Device],
                               identity: (String) -> String? = WirelessADB.identity(of:)) -> [AndroidOffload.Device] {
        let cabled = Set(devices.filter { !$0.wireless && $0.isUsable }.map(\.serial))
        var out: [AndroidOffload.Device] = []
        var byIdentity: [String: Int] = [:]
        for d in devices {
            guard d.wireless, !IPhone.isIPhone(d.serial), d.isUsable, let id = identity(d.serial) else { out.append(d); continue }
            if cabled.contains(id) { continue }
            let phone = AndroidOffload.Device(serial: d.serial, model: d.model, state: d.state, wireless: true, identity: id)
            guard let i = byIdentity[id] else { byIdentity[id] = out.count; out.append(phone); continue }
            let kept = out[i]
            let (winner, loser) = splitAddress(kept.serial) != nil && splitAddress(d.serial) == nil ? (phone, kept) : (kept, phone)
            var merged = winner
            merged.aliases = kept.aliases + [loser.serial]
            out[i] = merged
        }
        return out
    }
}
