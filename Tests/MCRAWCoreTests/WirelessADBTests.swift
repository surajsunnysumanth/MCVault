import XCTest
@testable import MCRAWCore

final class WirelessADBTests: XCTestCase {
    // MARK: pure

    func testParsesMDNSServices() {
        let output = """
        List of discovered mdns services
        adb-R5CT30XXXXX-AbCdEf	_adb-tls-connect._tcp	192.168.1.23:37115
        MCVault-k3j9x2m4pq	_adb-tls-pairing._tcp.	192.168.1.23:41234
        adb-OTHER-Zz      _adb-tls-connect._tcp      [fe80::1c2:3]:40001
        something	_http._tcp	192.168.1.2:80
        garbage line

        """
        let services = WirelessADB.parseServices(output)
        XCTAssertEqual(services.count, 3)
        XCTAssertEqual(services[0], .init(name: "adb-R5CT30XXXXX-AbCdEf", type: WirelessADB.connectType, host: "192.168.1.23", port: 37115))
        XCTAssertEqual(services[1].type, WirelessADB.pairingType, "a trailing dot on the type is dropped")
        XCTAssertEqual(services[2].host, "fe80::1c2:3")
        XCTAssertEqual(services[2].address, "[fe80::1c2:3]:40001")
    }

    func testAddresses() {
        XCTAssertEqual(WirelessADB.splitAddress("192.168.1.20:37123")?.port, 37123)
        XCTAssertEqual(WirelessADB.splitAddress(" pixel.local:5555 ")?.host, "pixel.local")
        XCTAssertEqual(WirelessADB.splitAddress("[fe80::1]:40001")?.host, "fe80::1")
        for bad in ["192.168.1.20", "192.168.1.20:", ":5555", "192.168.1.20:99999", "a b:5555",
                    "1.2.3.4:55x", "1.2.3.4:5555; rm -rf /", "-s:5555x", "fe80::1:40001", "[zz]:1"] {
            XCTAssertNil(WirelessADB.splitAddress(bad), bad)
        }
    }

    func testPairingCodes() {
        XCTAssertEqual(WirelessADB.cleanCode("123 456"), "123456")
        XCTAssertEqual(WirelessADB.cleanCode("123-456"), "123456")
        XCTAssertNil(WirelessADB.cleanCode("12345"))
        XCTAssertNil(WirelessADB.cleanCode("12345a"))
        XCTAssertNil(WirelessADB.cleanCode("١٢٣٤٥٦"), "digits other than ASCII are not what the phone shows")
    }

    func testNetworkSerials() {
        XCTAssertTrue(WirelessADB.isNetworkSerial("192.168.1.44:5555"))
        XCTAssertTrue(WirelessADB.isNetworkSerial("adb-R5CT30XXXXX-AbCdEf._adb-tls-connect._tcp"))
        XCTAssertFalse(WirelessADB.isNetworkSerial("R5CT30XXXXX"))
        XCTAssertFalse(WirelessADB.isNetworkSerial("iphone-00008120-001A"))
        XCTAssertEqual(WirelessADB.serialInServiceName("adb-R5CT30XXXXX-AbCdEf._adb-tls-connect._tcp"), "R5CT30XXXXX")
        XCTAssertEqual(WirelessADB.serialInServiceName("adb-RF-8M-xyz"), "RF-8M")
        XCTAssertNil(WirelessADB.serialInServiceName("192.168.1.44:5555"))

        let devices = AndroidOffload.parseDevices("""
        List of devices attached
        R5CT30XXXXX            device usb:1-1 model:SM_S938B
        adb-R5CT30XXXXX-AbCdEf._adb-tls-connect._tcp device model:SM_S938B
        192.168.1.50:41877     device model:Pixel_9
        """)
        XCTAssertEqual(devices.map(\.wireless), [false, true, true])
    }

    func testQRPayload() {
        let (name, password) = WirelessADB.newQRPairing()
        XCTAssertTrue(name.hasPrefix("MCVault-"))
        XCTAssertEqual(password.count, 12)
        XCTAssertTrue((name + password).allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }, "nothing to escape")
        XCTAssertNotEqual(WirelessADB.newQRPairing().name, name)
        XCTAssertEqual(WirelessADB.qrPayload(name: "MCVault-a", password: "b"), "WIFI:T:ADB;S:MCVault-a;P:b;;")
    }

    func testAdbWordsDecide() {
        XCTAssertTrue(WirelessADB.pairSucceeded("Successfully paired to 192.168.1.2:41234 [guid=adb-X-Y]"))
        XCTAssertFalse(WirelessADB.pairSucceeded("Failed: Wrong password or connection was dropped."))
        XCTAssertTrue(WirelessADB.connectSucceeded("connected to 192.168.1.2:37115"))
        XCTAssertTrue(WirelessADB.connectSucceeded("already connected to 192.168.1.2:37115"))
        XCTAssertFalse(WirelessADB.connectSucceeded("failed to connect to '192.168.1.2:37115': Connection refused"))
        XCTAssertFalse(WirelessADB.connectSucceeded("failed to authenticate to 192.168.1.2:37115"))
        XCTAssertFalse(WirelessADB.connectSucceeded("cannot connect to 192.168.1.2:37115: No route to host"))
        XCTAssertEqual(WirelessADB.reason("Failed: Wrong password or connection was dropped.\n"),
                       "Wrong password or connection was dropped.")
    }

    func testOnePhoneOnBothIsListedOnTheCable() {
        let devices = [
            AndroidOffload.Device(serial: "R5CT30XXXXX", model: "SM S938B", state: "device"),
            AndroidOffload.Device(serial: "adb-R5CT30XXXXX-AbCdEf._adb-tls-connect._tcp", model: "SM S938B", state: "device", wireless: true),
            AndroidOffload.Device(serial: "192.168.1.50:41877", model: "Pixel 9", state: "device", wireless: true),
            AndroidOffload.Device(serial: "192.168.1.51:41877", model: nil, state: "offline", wireless: true),
        ]
        let ids = ["adb-R5CT30XXXXX-AbCdEf._adb-tls-connect._tcp": "R5CT30XXXXX", "192.168.1.50:41877": "PIXEL9SERIAL"]
        let resolved = WirelessADB.resolve(devices) { ids[$0] }
        XCTAssertEqual(resolved.map(\.serial), ["R5CT30XXXXX", "192.168.1.50:41877", "192.168.1.51:41877"])
        XCTAssertEqual(resolved.map(\.key), ["R5CT30XXXXX", "PIXEL9SERIAL", "192.168.1.51:41877"])
        XCTAssertTrue(resolved[1].wireless)
    }

    func testOnePhoneOnWiFiTwiceIsListedOnceUnderItsNetworkName() {
        let devices = [
            AndroidOffload.Device(serial: "192.168.100.254:44869", model: "SM S938B", state: "device", wireless: true),
            AndroidOffload.Device(serial: "adb-R5CY8-J63X9m._adb-tls-connect._tcp", model: "SM S938B", state: "device", wireless: true),
            AndroidOffload.Device(serial: "192.168.1.50:41877", model: "Pixel 9", state: "device", wireless: true),
        ]
        let ids = ["192.168.100.254:44869": "R5CY8", "adb-R5CY8-J63X9m._adb-tls-connect._tcp": "R5CY8",
                   "192.168.1.50:41877": "PIXEL"]
        let resolved = WirelessADB.resolve(devices) { ids[$0] }
        XCTAssertEqual(resolved.map(\.serial), ["adb-R5CY8-J63X9m._adb-tls-connect._tcp", "192.168.1.50:41877"])
        XCTAssertEqual(resolved[0].aliases, ["192.168.100.254:44869"], "Disconnect drops both links")
        XCTAssertEqual(resolved[0].key, "R5CY8")
        XCTAssertEqual(WirelessADB.resolve(devices.reversed()) { ids[$0] }.map(\.serial).sorted(),
                       resolved.map(\.serial).sorted(), "the order adb lists them in does not matter")
    }

    func testRefusesADestinationOnADriveThatIsNotConnected() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("vols-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("VAULT"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp); unsetenv("MCVAULT_VOLUMES_ROOT") }
        setenv("MCVAULT_VOLUMES_ROOT", tmp.path, 1)
        // A leftover folder of the drive's name is not the drive; nor is no folder at all.
        XCTAssertEqual(AndroidOffload.missingDrive(for: tmp.appendingPathComponent("VAULT/Raw Footage")), "VAULT")
        XCTAssertEqual(AndroidOffload.missingDrive(for: tmp.appendingPathComponent("Travel SSD/Footage")), "Travel SSD")
        XCTAssertNil(AndroidOffload.missingDrive(for: URL(fileURLWithPath: "/Users/someone/Movies")))
        let file = AndroidOffload.RemoteFile(path: "/sdcard/DCIM/MotionCam/a.mcraw", size: 10)
        XCTAssertThrowsError(try AndroidOffload.checkSpace([file], destination: tmp.appendingPathComponent("VAULT/Raw Footage"),
                                                           mode: .copy)) {
            XCTAssertEqual("\($0)", "VAULT is not connected. Plug it in, or choose another destination")
        }
        XCTAssertThrowsError(try PhoneGallery.checkSpace(PhoneGallery.Batch(motionCam: [file], stock: []), source: "/sdcard",
                                                         sourceRoots: [], destination: tmp.appendingPathComponent("VAULT/x"),
                                                         mode: .offload))
        // A real mount under the root: /dev is its own filesystem under /.
        setenv("MCVAULT_VOLUMES_ROOT", "/", 1)
        XCTAssertNil(AndroidOffload.missingDrive(for: URL(fileURLWithPath: "/dev/fd")))
        XCTAssertNil(AndroidOffload.missingDrive(for: URL(fileURLWithPath: "/")))
    }

    // MARK: against the scripted adb

    private var phone: URL!

    override func setUpWithError() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let adb = root.appendingPathComponent("scripts/fakeadb/adb")
        phone = FileManager.default.temporaryDirectory.appendingPathComponent("wadb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: phone.appendingPathComponent(".wireless"), withIntermediateDirectories: true)
        setenv("MCVAULT_ADB", adb.path, 1); setenv("FAKE_ADB_ROOT", phone.path, 1)
        setenv("FAKE_ADB_USB", "0", 1)
        // Never a real iPhone: the stand-in tools with no stand-in root attach none.
        setenv("MCVAULT_IDEVICE_DIR", root.appendingPathComponent("scripts/fakeidevice").path, 1)
        unsetenv("FAKE_IPHONE_ROOT")
    }

    override func tearDown() {
        unsetenv("MCVAULT_ADB"); unsetenv("FAKE_ADB_ROOT"); unsetenv("FAKE_ADB_USB"); unsetenv("FAKE_ADB_AUTOCONNECT")
        unsetenv("MCVAULT_IDEVICE_DIR")
        if let phone { try? FileManager.default.removeItem(at: phone) }
    }

    private func mark(_ name: String, _ text: String = "") throws {
        try text.write(to: phone.appendingPathComponent(".wireless/\(name)"), atomically: true, encoding: .utf8)
    }

    func testPairsWithACodeAndTheCodeStaysOutOfErrors() throws {
        try mark("scanned", "unused")
        XCTAssertThrowsError(try WirelessADB.pair(address: "192.168.1.44:41234", code: "65 43 21")) { error in
            XCTAssertEqual(error as? WirelessADB.Failure, .pairingRefused("Wrong password or connection was dropped."))
            XCTAssertFalse("\(error)".contains("654321"))
        }
        XCTAssertThrowsError(try WirelessADB.pair(address: "192.168.1.44", code: "123456")) {
            XCTAssertEqual($0 as? WirelessADB.Failure, .badAddress("192.168.1.44"))
        }
        XCTAssertThrowsError(try WirelessADB.pair(address: "192.168.1.44:41234", code: "1234")) {
            XCTAssertEqual($0 as? WirelessADB.Failure, .badCode)
        }

        try WirelessADB.pair(address: "192.168.1.44:41234", code: "123 456")
        try WirelessADB.connectAfterPairing(host: "192.168.1.44", poll: 0.05)
        let devices = try AndroidOffload.devices().filter { !IPhone.isIPhone($0.serial) }
        XCTAssertEqual(devices.map(\.serial), ["adb-FAKESERIAL-AbCdEf._adb-tls-connect._tcp"])
        XCTAssertEqual(devices.first?.key, "FAKESERIAL", "known by the serial it has on the cable")
        XCTAssertEqual(devices.first?.wireless, true)
    }

    func testPairsByQRAndConnectsWhenAdbDoesNot() throws {
        setenv("FAKE_ADB_AUTOCONNECT", "0", 1)
        try mark("scanned", "MCVault-test123")
        try mark("password", "pw1234567890")
        try WirelessADB.pairByQR(name: "MCVault-test123", password: "pw1234567890", timeout: 5, poll: 0.05)
        XCTAssertTrue(FileManager.default.fileExists(atPath: phone.appendingPathComponent(".wireless/connected").path),
                      "adb did not connect by itself, so MCVault did")
        XCTAssertEqual(try AndroidOffload.devices().filter { !IPhone.isIPhone($0.serial) }.count, 1)

        try AndroidOffload.disconnect(serial: "adb-FAKESERIAL-AbCdEf._adb-tls-connect._tcp")
        XCTAssertFalse(FileManager.default.fileExists(atPath: phone.appendingPathComponent(".wireless/connected").path),
                       "an mDNS-named phone is disconnected by its address")
    }

    func testQRWaitEndsWhenNobodyScansOrOnCancel() {
        XCTAssertThrowsError(try WirelessADB.pairByQR(name: "MCVault-nobody", password: "x", timeout: 0.3, poll: 0.05)) {
            XCTAssertEqual($0 as? WirelessADB.Failure, .notSeen)
        }
        XCTAssertThrowsError(try WirelessADB.pairByQR(name: "MCVault-nobody", password: "x", timeout: 30, poll: 0.05,
                                                      cancelled: { true })) {
            XCTAssertEqual($0 as? WirelessADB.Failure, .cancelled)
        }
    }

    func testConnectToAPairedPhone() throws {
        XCTAssertThrowsError(try WirelessADB.connect(address: "192.168.1.44:37115")) {
            guard case .connectRefused(let why)? = $0 as? WirelessADB.Failure else { return XCTFail("\($0)") }
            XCTAssertTrue(why.contains("Connection refused"))
        }
        try mark("paired")
        try WirelessADB.connect(address: "192.168.1.44:37115")
        XCTAssertEqual(try AndroidOffload.devices().filter { !IPhone.isIPhone($0.serial) }.first?.wireless, true)
    }

    func testWirelessPhoneIsReadLikeACabledOne() throws {
        try mark("paired"); try mark("connected")
        let folder = phone.appendingPathComponent("sdcard/DCIM/MotionCam")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 64).write(to: folder.appendingPathComponent("VIDEO_1.mcraw"))
        let serial = "adb-FAKESERIAL-AbCdEf._adb-tls-connect._tcp"
        let files = AndroidOffload.list(roots: ["/sdcard/DCIM/MotionCam"], serial: serial, timeout: 20).files
        XCTAssertEqual(files.map(\.name), ["VIDEO_1.mcraw"])
        XCTAssertEqual(files.first?.size, 64)
    }
}
