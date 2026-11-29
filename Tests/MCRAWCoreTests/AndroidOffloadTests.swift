import XCTest
@testable import MCRAWCore

final class AndroidOffloadTests: XCTestCase {
    func testParsesDevicesOutput() {
        let output = """
        List of devices attached
        R5CT30XXXXX            device product:e3qzcx model:SM_S938B device:e3q transport_id:1
        0123456789ABCDEF       unauthorized usb:1-2 transport_id:2
        192.168.1.44:5555      offline transport_id:3

        """
        let devices = AndroidOffload.parseDevices(output)
        XCTAssertEqual(devices.count, 3)
        XCTAssertEqual(devices[0].serial, "R5CT30XXXXX")
        XCTAssertEqual(devices[0].state, "device")
        XCTAssertEqual(devices[0].model, "SM S938B")     // underscores become spaces
        XCTAssertTrue(devices[0].isUsable)

        XCTAssertEqual(devices[1].state, "unauthorized")
        XCTAssertFalse(devices[1].isUsable, "an unauthorized phone must not be offered as usable")
        XCTAssertEqual(devices[2].state, "offline")
    }

    func testEmptyDeviceListIsEmptyNotAnError() {
        XCTAssertTrue(AndroidOffload.parseDevices("List of devices attached\n\n").isEmpty)
    }

    func testParsesFindPrintfIncludingSpacesInPaths() {
        let output = """
        123456789 /sdcard/Documents/MotionCam/261121_134830_VIDEO_63mm.mcraw
        42 /sdcard/Documents/MotionCam/Sub Folder/take 2.mcraw
        not-a-size /sdcard/Documents/MotionCam/junk.txt
        999 /sdcard/Documents/MotionCam/notes.txt

        """
        let files = AndroidOffload.parseFind(output)
        XCTAssertEqual(files.count, 2, "non-.mcraw lines are ignored")
        XCTAssertEqual(files[0].size, 123_456_789)
        XCTAssertEqual(files[0].name, "261121_134830_VIDEO_63mm.mcraw")
        XCTAssertEqual(files[1].path, "/sdcard/Documents/MotionCam/Sub Folder/take 2.mcraw",
                       "a path with spaces must survive intact")
        XCTAssertEqual(files[1].size, 42)
    }

    func testShellFallbackUsesSameShape() {
        // The toybox fallback prints "<stat size> <path>" per line; the parser is shared.
        let output = "7 /sdcard/Documents/MotionCam/a.mcraw\n"
        XCTAssertEqual(AndroidOffload.parseSized(output).first?.size, 7)
    }

    func testAdbPathResolvesToSomethingExecutable() throws {
        // Not asserting a phone exists — only that discovery does not silently fail on this machine.
        guard let path = AndroidOffload.adbPath else {
            throw XCTSkip("adb is not installed on this machine")
        }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: path))
    }

    func testDevicesThrowsNoDeviceRatherThanCrashing() {
        // With no phone attached this must report clearly; the failure text is what the UI shows.
        if AndroidOffload.adbPath == nil { return }
        do {
            let devices = try AndroidOffload.devices()
            // If a phone happens to be attached, the call should still have produced sane rows.
            for d in devices { XCTAssertFalse(d.serial.isEmpty) }
        } catch {
            XCTAssertTrue("\(error)".contains("adb") || "\(error)".contains("device"))
        }
    }
}
