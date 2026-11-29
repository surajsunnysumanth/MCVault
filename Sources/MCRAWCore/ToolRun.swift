import Foundation

/// Runs a command-line tool and returns what it wrote, without ever blocking on it.
///
/// `Process` + a pipe read to EOF is an unbounded wait: a child that cannot exit — `/sbin/mount` with a
/// wedged filesystem, `ffprobe` on a volume that stopped answering mid-read — parks the caller forever,
/// and on the launch path that looked like "the app will not start". Output therefore goes to a temp file
/// (reading a regular file cannot block), the child is polled against a deadline and escalated
/// SIGTERM → SIGKILL, and whatever it managed to write is the answer.
public enum Tool {
    /// Where a tool normally lives on this machine, first hit wins.
    public static func locate(_ name: String) -> String {
        ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/sbin"]
            .map { "\($0)/\(name)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? name
    }

    @discardableResult
    public static func run(_ exe: String, _ args: [String], timeout: TimeInterval = 10) -> String {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcvault-tool-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: tmp.path, contents: nil),
              let out = try? FileHandle(forWritingTo: tmp) else { return "" }
        defer { try? out.close(); try? FileManager.default.removeItem(at: tmp) }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }

        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(20_000) }
        if p.isRunning {
            p.terminate()
            let grace = Date().addingTimeInterval(1)
            while p.isRunning && Date() < grace { usleep(20_000) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        // Not waited on: a child stuck in an uninterruptible kernel wait cannot be reaped, and waiting for
        // it is the very hang this exists to avoid. It may still hold the write end; the file reads anyway.
        try? out.synchronize()
        let data = (try? Data(contentsOf: tmp)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
