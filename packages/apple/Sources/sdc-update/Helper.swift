import Foundation
import SDCUpdateCore

/// Takes requests as they arrive. It stays running and watches the folder, since launchd does not start a job for a file that
/// appears in an app group's folder.
struct Helper {
    var exchange: Exchange
    var registry: Registry
    var tick: TimeInterval = 0.5
    /// How often it looks while nothing is building, should the watch miss a request. Shorter than an app waits for an answer.
    var idleTick: TimeInterval = 15

    private struct Running {
        var request: UpdateRequest
        var app: RegisteredApp
        var latest: Release?
        var build: Build
    }

    /// `untilIdle` ends once nothing is waiting or building, for tests.
    func run(untilIdle: Bool = false) throws {
        try exchange.markHelperInstalled()
        let arrivals = FolderWatch(exchange.requests)
        var running: [String: Running] = [:]
        while true {
            // The loop never returns, so without a pool of its own the file handles of each git run are never let go.
            autoreleasepool {
                for request in exchange.takeRequests() {
                    handle(request, running: &running)
                }
                for (id, update) in running {
                    if let result = update.build.result {
                        finish(update, result)
                        running[id] = nil
                    } else {
                        report(UpdateStatus(request: update.request.id, state: .running, latest: update.latest, progress: update.build.progress.current()), id)
                    }
                }
            }
            if untilIdle, running.isEmpty, !exchange.hasRequests { return }
            arrivals.wait(upTo: running.isEmpty ? idleTick : tick)
        }
    }

    private func handle(_ request: UpdateRequest, running: inout [String: Running]) {
        // An app that asks again while it is updating gets the update it has, under the newest request.
        if running[request.app] != nil {
            running[request.app]?.request.id = request.id
            return
        }
        do {
            guard let app = try registry.load().apps[request.app] else {
                throw Failure("\(request.app) is not registered with sdc-update. Run its install target once.")
            }
            let repo = URL(filePath: app.repo, directoryHint: .isDirectory)
            try Registry.check(repo: repo)
            switch request.action {
            case .check:
                report(UpdateStatus(request: request.id, state: .checked, latest: try Git.latestRelease(repo, running: request.running)), request.app)
            case .update:
                let branch = try Git.branch(repo)
                let main = Git.defaultBranch(repo)
                // Checking out another branch would carry changes along, and a build of them is not the update.
                if try Git.isDirty(repo) { throw Failure("\(repo.path) has uncommitted changes. Commit or stash them, then update again.") }
                if branch != main, !request.switchBranch {
                    report(UpdateStatus(request: request.id, state: .needsSwitch, branch: branch, defaultBranch: main), request.app)
                    return
                }
                let latest = try? Git.latestRelease(repo, running: request.running)
                let progress = BuildProgress(name: repo.lastPathComponent, expected: expected(request.app))
                let build = try Build(repo: repo, script: Build.script(branch: main, target: app.make), progress: progress)
                running[request.app] = Running(request: request, app: app, latest: latest, build: build)
                report(UpdateStatus(request: request.id, state: .running, latest: latest, progress: .starting), request.app)
            }
        } catch {
            report(UpdateStatus(request: request.id, state: .failed, message: "\(error)"), request.app)
        }
    }

    private func finish(_ update: Running, _ result: Result<Void, Failure>) {
        let app = update.request.app
        switch result {
        case .success:
            if let seconds = update.build.progress.built { try? Data("\(Int(seconds))".utf8).write(to: timing(app)) }
            report(UpdateStatus(request: update.request.id, state: .done, latest: update.latest, message: "Updated."), app)
        case .failure(let failure):
            report(UpdateStatus(request: update.request.id, state: .failed, latest: update.latest, message: failure.description), app)
        }
    }

    private func report(_ status: UpdateStatus, _ app: String) {
        do { try exchange.write(status, for: app) } catch { FileHandle.standardError.write(Data("sdc-update: \(error)\n".utf8)) }
    }

    private func timing(_ app: String) -> URL { registry.home.appending(path: "\(app).seconds") }

    private func expected(_ app: String) -> TimeInterval {
        (try? String(contentsOf: timing(app), encoding: .utf8)).flatMap { TimeInterval($0) } ?? 150
    }
}
