import Foundation
import SDCUpdateCore

public enum CheckResult: Equatable, Sendable {
    case latest(Release?)
    /// An update is already being built (the app was opened again while it ran).
    case updating
}

public enum UpdateOutcome: Equatable, Sendable {
    case updated(String)
    /// The checkout is on `branch`; updating means switching it to `defaultBranch`. Nothing has been changed.
    case needsSwitch(branch: String, defaultBranch: String)
}

/// Who finds newer releases and installs them. The Mac's is sdc-update (`HelperBackend`); an app with a server of its own can
/// give another, say to update a phone.
public protocol UpdateBackend: Sendable {
    func check(running: String) async throws -> CheckResult
    func update(running: String, switchBranch: Bool, progress: @escaping @MainActor @Sendable (UpdateProgress) -> Void) async throws -> UpdateOutcome
}

public struct UpdateError: LocalizedError, Equatable {
    public var errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Asks sdc-update, through the app group's folder.
public struct HelperBackend: UpdateBackend {
    var exchange: Exchange
    var app: String
    var poll: Duration = .milliseconds(500)
    /// How long the helper is given to answer at all.
    var answerWithin: Duration = .seconds(Exchange.requestLifetime)

    public init(exchange: Exchange, app: String) {
        self.exchange = exchange
        self.app = app
    }

    /// From the app's Info.plist (`SDCUpdateGroup`, the app group it is entitled to); nil where there is none.
    public init?(bundle: Bundle = .main) {
        guard let group = bundle.object(forInfoDictionaryKey: "SDCUpdateGroup") as? String, !group.isEmpty, let app = bundle.bundleIdentifier,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        self.init(exchange: Exchange(folder: folder), app: app)
    }

    public func check(running: String) async throws -> CheckResult {
        let request = try send(.check, running: running)
        let status = try await answer(to: request)
        switch status.state {
        case .checked: return .latest(status.latest)
        case .running: return .updating
        default: throw UpdateError(status.message ?? "Could not check for an update.")
        }
    }

    public func update(running: String, switchBranch: Bool, progress: @escaping @MainActor @Sendable (UpdateProgress) -> Void) async throws -> UpdateOutcome {
        let request = try send(.update, running: running, switchBranch: switchBranch)
        var status = try await answer(to: request)
        var stale = 0
        while true {
            switch status.state {
            case .running:
                if let step = status.progress { await progress(step) }
            case .needsSwitch:
                return .needsSwitch(branch: status.branch ?? "another branch", defaultBranch: status.defaultBranch ?? "main")
            case .done:
                return .updated(status.message ?? "Updated.")
            case .failed, .checked:
                throw UpdateError(status.message ?? "The update failed.")
            }
            // The helper rewrites a running update's status all the time, so an old one means it has stopped. Seen twice, since
            // just after the Mac wakes it is old until the helper writes again.
            stale = Date().timeIntervalSince(status.time) < 60 ? 0 : stale + 1
            guard stale < 2 else { throw UpdateError("sdc-update stopped during the update. See ~/.sdc-update/sdc-update.log.") }
            try await Task.sleep(for: poll)
            if let next = exchange.status(for: app), follows(next, request: request.id, after: status) { status = next }
        }
    }

    /// Whether `next` carries on the update being followed. Another copy of the app asking while it runs gets it under its own
    /// request, so what follows a running status need not name ours.
    private func follows(_ next: UpdateStatus, request: UUID, after status: UpdateStatus) -> Bool {
        next.request == request || status.state == .running && [.running, .done, .failed].contains(next.state)
    }

    private func send(_ action: UpdateRequest.Action, running: String, switchBranch: Bool = false) throws -> UpdateRequest {
        guard exchange.helperInstalled else { throw UpdateError("sdc-update is not installed on this Mac.") }
        let request = UpdateRequest(app: app, action: action, running: running, switchBranch: switchBranch)
        try exchange.send(request)
        return request
    }

    private func answer(to request: UpdateRequest) async throws -> UpdateStatus {
        let clock = ContinuousClock()
        let deadline = clock.now + answerWithin
        while clock.now < deadline {
            if let status = exchange.status(for: app), status.request == request.id { return status }
            try await Task.sleep(for: poll)
        }
        throw UpdateError("sdc-update did not answer. See ~/.sdc-update/sdc-update.log.")
    }
}
