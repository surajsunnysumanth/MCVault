import Foundation

/// Whether a newer MCVault has been released.
///
/// The engine updates itself; the app did not, so anyone who downloaded 0.1.0 had no way to hear about
/// 0.1.1. This asks the repository that publishes the app — its own GitHub releases — and compares the
/// newest tag against the running bundle. Nothing is downloaded: the update is a disk image a person opens,
/// and making that decision for them is not this app's business.
public enum AppUpdate {
    public static let repository = "surajsunnysumanth/MCVault"

    public struct Release: Sendable, Equatable {
        public var version: String      // "0.1.1"
        public var page: URL            // the release page, for a human to read
        public var download: URL?       // the .dmg asset, if attached
        public var notes: String
    }

    /// The version this build says it is. Read from the bundle, so it can only be right.
    public static func currentVersion() -> String? {
        let info = Bundle.main.infoDictionary
        if let short = info?["CFBundleShortVersionString"] as? String, !short.isEmpty { return short }
        // A bare executable has no Info.plist; the build number at least identifies it.
        if let build = info?["CFBundleVersion"] as? String, !build.isEmpty { return build }
        return nil
    }

    public static func isNewerAvailable(_ release: Release, than current: String?) -> Bool {
        guard let current, !current.isEmpty else { return false }
        return Engine.compare(release.version, current) > 0
    }

    /// How long an answer from GitHub is good for while the app stays open, and how soon to ask again when
    /// there was none.
    public static let checkInterval: TimeInterval = 6 * 3600
    public static let retryInterval: TimeInterval = 30 * 60

    /// Pure: whether to ask again. People leave the app open for days, so once per launch is not enough.
    public static func isCheckDue(lastAttempt: Date?, succeeded: Bool, now: Date = Date()) -> Bool {
        guard let lastAttempt else { return true }
        let age = now.timeIntervalSince(lastAttempt)
        // A clock set back would otherwise put the next check arbitrarily far away.
        return age < 0 || age >= (succeeded ? checkInterval : retryInterval)
    }

    public static func latest(timeout: TimeInterval = 20) throws -> Release? {
        let json = Tool.run("/usr/bin/curl",
                            ["-sS", "-L", "--max-time", "\(Int(timeout))",
                             "-H", "Accept: application/vnd.github+json",
                             "https://api.github.com/repos/\(repository)/releases?per_page=10"],
                            timeout: timeout + 5)
        return pickRelease(fromAPIJSON: json)
    }

    /// Pure: the newest published, non-draft release that carries a disk image.
    public static func pickRelease(fromAPIJSON json: String) -> Release? {
        guard let data = json.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        for entry in list {
            if (entry["draft"] as? Bool) == true { continue }
            let tag = (entry["tag_name"] as? String) ?? ""
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            guard !version.isEmpty else { continue }
            let assets = entry["assets"] as? [[String: Any]] ?? []
            let dmg = assets.first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
            let page = (entry["html_url"] as? String).flatMap(URL.init(string:))
                ?? URL(string: "https://github.com/\(repository)/releases")!
            return Release(version: version,
                           page: page,
                           download: (dmg?["browser_download_url"] as? String).flatMap(URL.init(string:)),
                           notes: (entry["name"] as? String) ?? "")
        }
        return nil
    }
}
