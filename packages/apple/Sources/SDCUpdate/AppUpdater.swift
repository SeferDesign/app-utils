import Foundation
import Observation
// Apps name these types when they give an `UpdateBackend` of their own.
@_exported import SDCUpdateCore
import SeferUI

/// An update that found the checkout on a branch other than the default one.
public struct BranchQuestion: Equatable, Sendable {
    public var branch: String
    public var defaultBranch: String
}

/// Where this build stands, and what is being done about it. Make one for the app, give it to `.appUpdates(_:)` and put an
/// `UpdateStatusLine` at the foot of the sidebar. What it has to say shows in that line, or as a toast while none is on screen.
@MainActor @Observable
public final class AppUpdater {
    /// How often an app on screen looks for a newer release.
    static let checkEvery: Duration = .seconds(5 * 60)

    public let name: String
    public let running: String
    public let branch: String?
    public private(set) var status: BuildStatus
    public private(set) var checking = false
    public private(set) var updating = false
    public private(set) var progress: UpdateProgress?
    public var toast: Toast?
    public var branchQuestion: BranchQuestion?
    /// Each status line in a view, asked whether it can be seen: a collapsed sidebar keeps its views, hidden.
    @ObservationIgnored var lines: [UUID: @MainActor () -> Bool] = [:]
    var isLineShowing: Bool { lines.values.contains { $0() } }
    private let backend: (any UpdateBackend)?

    /// `running` and `branch` are the build's own, from Info.plist (`SDCVersion`, `SDCBranch`).
    public init(name: String, backend: (any UpdateBackend)? = HelperBackend(), running: String? = nil, branch: String? = nil) {
        let info = { (key: String) in (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : $0 } }
        self.name = name
        self.backend = backend
        self.running = running ?? info("SDCVersion") ?? "dev"
        self.branch = branch ?? info("SDCBranch")
        status = BuildStatus.of(running: self.running, latest: nil)
    }

    public var canCheck: Bool { backend != nil }
    public var label: String { BuildStatus.label(running, branch: branch) }

    /// Looks every few minutes for as long as the calling task lives, saying nothing when it cannot.
    public func watch() async {
        while !Task.isCancelled {
            await check(quietly: true)
            do { try await Task.sleep(for: Self.checkEvery) } catch { return }
        }
    }

    /// For a newer release the app heard of some other way (its own server's news).
    public func found(_ latest: Release?) { status = BuildStatus.of(running: running, latest: latest) }

    /// Looks now and says what it found.
    public func checkForUpdate() async { await check(quietly: false) }

    private func check(quietly: Bool) async {
        guard let backend, !checking, !updating else { return }
        checking = !quietly
        defer { checking = false }
        do {
            switch try await backend.check(running: running) {
            case .updating:
                await installUpdate()
            case .latest(let latest):
                status = BuildStatus.of(running: running, latest: latest)
                if !quietly { say(found: latest) }
            }
        } catch {
            if !quietly { toast = Toast(.failure, error.localizedDescription) }
        }
    }

    private func say(found latest: Release?) {
        let install: (label: String, perform: @MainActor () -> Void) = ("Update", { [weak self] in Task { await self?.installUpdate() } })
        toast = switch status {
        case .behind(let release): Toast(.success, "Update available: \(release.version). You have \(running).", action: install)
        case .development(let release?): Toast(.success, "The newest release is \(release.version). You have a development build, \(running).", action: install)
        case .current: Toast(.success, "You have the newest release, \(latest?.version ?? running).")
        case .development(nil), .unknown: Toast(.failure, "No numbered release found.")
        }
    }

    public func installUpdate(switchBranch: Bool = false) async {
        guard let backend, !updating else { return }
        updating = true
        defer { updating = false; progress = nil }
        progress = .starting
        var running = Toast(.progress, "Updating \(name)… the app restarts when it is installed.")
        running.progress = (UpdateProgress.starting.text, 0)
        toast = running
        do {
            let outcome = try await backend.update(running: self.running, switchBranch: switchBranch) { [weak self] step in
                self?.progress = step
                // Only while the toast is up: one that was tapped away stays away.
                if self?.toast?.id == running.id { self?.toast?.progress = (step.text, step.fraction) }
            }
            switch outcome {
            case .updated(let message):
                toast = Toast(.success, message)
            case .needsSwitch(let branch, let main):
                toast = nil
                branchQuestion = BranchQuestion(branch: branch, defaultBranch: main)
            }
        } catch is CancellationError {
            toast = nil
        } catch {
            toast = Toast(.failure, error.localizedDescription)
        }
    }
}
