import Foundation

/// Whether macOS lets the app read external drives. There is no way to ask without reading one: the first read makes macOS
/// put its question, and waits for the answer.
public enum DrivePermission: Equatable, Sendable {
    /// No external drive is connected, so there was nothing to ask about.
    case none
    case allowed(Int)
    case refused(String)

    public static func ask() -> DrivePermission { ask(external()) }

    static func external() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsInternalKey, .volumeIsLocalKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []).filter {
            guard $0.path.hasPrefix("/Volumes/"), let v = try? $0.resourceValues(forKeys: Set(keys)) else { return false }
            return v.volumeIsLocal == true && v.volumeIsInternal != true
        }
    }

    static func ask(_ drives: [URL]) -> DrivePermission {
        var read = 0
        for drive in drives {
            do { _ = try FileManager.default.contentsOfDirectory(atPath: drive.path); read += 1 }
            catch where refused(error) { return .refused(drive.lastPathComponent) }
            catch { continue }      // unplugged, or not readable for a reason of its own
        }
        return read == 0 ? .none : .allowed(read)
    }

    private static func refused(_ error: Error) -> Bool {
        let e = error as NSError, cause = e.userInfo[NSUnderlyingErrorKey] as? NSError
        return cause?.domain == NSPOSIXErrorDomain && cause?.code == Int(EPERM)
    }
}
