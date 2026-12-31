import Foundation

// How an app and sdc-update talk: files in an app group folder that only apps signed by the same team can reach.
//   requests/<id>.json   written by an app, taken (and removed) by the helper
//   status/<app>.json    written by the helper, read by the app
//   helper.json          written by the helper, so an app can tell that it is installed
// A request names an app, never a path or a command: what is run comes from the helper's own registry.

/// The end of the app group's name; the team id goes in front (`ABCDE12345.com.seferdesign.update`).
public let updateGroupSuffix = "com.seferdesign.update"

public struct UpdateRequest: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable { case check, update }

    public var id: UUID
    /// The app's bundle identifier.
    public var app: String
    public var action: Action
    /// The version that asks, for the helper's log.
    public var running: String
    /// The person agreed to leave the branch the checkout is on for the default one.
    public var switchBranch: Bool

    public init(app: String, action: Action, running: String, switchBranch: Bool = false, id: UUID = UUID()) {
        self.id = id
        self.app = app
        self.action = action
        self.running = running
        self.switchBranch = switchBranch
    }
}

public struct UpdateProgress: Codable, Equatable, Sendable {
    /// 0 to 1.
    public var fraction: Double
    public var text: String

    public init(fraction: Double, text: String) {
        self.fraction = min(max(fraction, 0), 1)
        self.text = text
    }

    public static let starting = UpdateProgress(fraction: 0, text: "Starting…")
}

public struct UpdateStatus: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case checked, running, needsSwitch, done, failed }

    /// The request this answers.
    public var request: UUID
    public var state: State
    public var latest: Release?
    public var progress: UpdateProgress?
    public var message: String?
    /// The branch the checkout is on (`needsSwitch`), and the one it would switch to.
    public var branch: String?
    public var defaultBranch: String?
    public var time: Date

    public init(request: UUID, state: State, latest: Release? = nil, progress: UpdateProgress? = nil, message: String? = nil,
                branch: String? = nil, defaultBranch: String? = nil, time: Date = Date()) {
        self.request = request
        self.state = state
        self.latest = latest
        self.progress = progress
        self.message = message
        self.branch = branch
        self.defaultBranch = defaultBranch
        self.time = time
    }
}

/// The shared folder.
public struct Exchange: Sendable {
    public var folder: URL

    public init(folder: URL) { self.folder = folder }

    /// How long an app waits for an answer. A request older than this has been given up on.
    public static let requestLifetime: TimeInterval = 30

    public var requests: URL { folder.appending(path: "requests", directoryHint: .isDirectory) }
    private var statuses: URL { folder.appending(path: "status", directoryHint: .isDirectory) }
    private var helper: URL { folder.appending(path: "helper.json") }

    /// A bundle identifier, and so safe to use as a file name.
    public static func isAppID(_ id: String) -> Bool {
        id.count <= 155 && id.wholeMatch(of: /[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/) != nil
    }

    public var helperInstalled: Bool { FileManager.default.fileExists(atPath: helper.path) }

    public func markHelperInstalled() throws {
        try FileManager.default.createDirectory(at: requests, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: statuses, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: helper, options: .atomic)
    }

    public func send(_ request: UpdateRequest) throws {
        try FileManager.default.createDirectory(at: requests, withIntermediateDirectories: true)
        try JSONEncoder().encode(request).write(to: requests.appending(path: "\(request.id.uuidString).json"), options: .atomic)
    }

    /// Whether a request is waiting. An atomic write's hidden temporary file is not one yet.
    public var hasRequests: Bool { !requestFiles.isEmpty }

    private var requestFiles: [URL] {
        (try? FileManager.default.contentsOfDirectory(at: requests, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }

    /// Every waiting request and when it was sent, removed as it is read. A file that is not a request is removed too.
    public func takeRequests() -> [(request: UpdateRequest, sent: Date)] {
        requestFiles.compactMap { file in
            let data = try? Data(contentsOf: file)
            let sent = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            try? FileManager.default.removeItem(at: file)
            guard let data, let request = try? JSONDecoder().decode(UpdateRequest.self, from: data), Self.isAppID(request.app) else { return nil }
            return (request, sent)
        }
    }

    public func write(_ status: UpdateStatus, for app: String) throws {
        guard Self.isAppID(app) else { return }
        try FileManager.default.createDirectory(at: statuses, withIntermediateDirectories: true)
        try JSONEncoder().encode(status).write(to: statuses.appending(path: "\(app).json"), options: .atomic)
    }

    public func status(for app: String) -> UpdateStatus? {
        guard Self.isAppID(app), let data = try? Data(contentsOf: statuses.appending(path: "\(app).json")) else { return nil }
        return try? JSONDecoder().decode(UpdateStatus.self, from: data)
    }
}
