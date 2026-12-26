import Foundation

/// The newest numbered release of an app, as its checkout's remote tags it.
public struct Release: Codable, Hashable, Sendable {
    public var version: String
    /// The release's page, when the remote has one (GitHub).
    public var url: String?
    /// The development build that asked already has this release's commit, and so is not missing anything.
    public var included: Bool?

    public init(version: String, url: String? = nil, included: Bool? = nil) {
        self.version = version
        self.url = url
        self.included = included
    }

    public var link: URL? { url.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil } }
}

/// Where a build stands against the newest release. Releases are numbered `YYYY.MM.NNN`; a development build (`dev`,
/// `dev-<commit>`) is not one, so it is never "behind". One that contains the newest release is current; any other is its own kind, and
/// the newest release is what it can be replaced with.
public enum BuildStatus: Sendable, Equatable {
    case current
    case behind(Release)
    case development(Release?)
    case unknown

    public static func of(running: String, latest: Release?) -> BuildStatus {
        if isDevelopment(running) {
            if latest?.included == true { return .current }
            return .development(latest.flatMap { numbers($0.version) == nil ? nil : $0 })
        }
        guard let latest, let ours = numbers(running), let newest = numbers(latest.version) else { return .unknown }
        return ours.lexicographicallyPrecedes(newest) ? .behind(latest) : .current
    }

    /// `dev` or `dev-<commit>`: a build made from a checkout, not a numbered release.
    public static func isDevelopment(_ version: String) -> Bool { version == "dev" || version.hasPrefix("dev-") }

    /// `2026.12.092` as numbers to compare; anything else is not a release.
    public static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 3,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    /// "Release 2026.12.092" or "Dev build 1a2b3c4 on my-branch".
    public static func label(_ version: String, branch: String? = nil) -> String {
        guard isDevelopment(version) else { return "Release \(version)" }
        let name = version == "dev" ? "Dev build" : "Dev build \(version.dropFirst(4))"
        return branch.map { "\(name) on \($0)" } ?? name
    }

    /// The release a tap can install: the newest one, for a build that is behind it or a development build.
    public var installable: Release? {
        switch self {
        case .behind(let release): release
        case .development(let release): release
        case .current, .unknown: nil
        }
    }
}
