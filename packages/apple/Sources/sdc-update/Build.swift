import Foundation
import SDCUpdateCore
import Synchronization

/// How far a running update is. The output says which part it is in; a build, which says nothing until it ends, fills its part of
/// the bar by the time the last one took on this Mac. An app's make target may report steps of its own with a line
/// `@sdc:step <fraction> <text>`.
final class BuildProgress: Sendable {
    static let buildMark = "@sdc:build"

    private struct Reached {
        var stage = 0 // 0 pulling, 1 building, 2 installing, 3 the app's own step
        var since = Date()
        var built: TimeInterval?
        var own: UpdateProgress?
    }

    private let reached = Mutex(Reached())
    let name: String
    let expected: TimeInterval

    init(name: String, expected: TimeInterval) {
        self.name = name
        self.expected = max(expected, 1)
    }

    var built: TimeInterval? { reached.withLock { $0.built } }

    func read(_ line: String, at now: Date = Date()) {
        reached.withLock { reached in
            if let step = line.wholeMatch(of: /@sdc:step ([0-9.]+) (.+)/), let fraction = Double(step.1) {
                reached.own = UpdateProgress(fraction: fraction, text: String(step.2))
                reached.stage = 3
                return
            }
            // The quiet build wrapper every app uses prints "Building <app>: done" when the build ends.
            let stage = line == Self.buildMark ? 1 : line.hasPrefix("Building ") && line.hasSuffix(": done") ? 2 : 0
            guard stage > reached.stage else { return }
            if reached.stage == 1, stage == 2 { reached.built = now.timeIntervalSince(reached.since) }
            reached.stage = stage
            reached.since = now
        }
    }

    func current(at now: Date = Date()) -> UpdateProgress {
        reached.withLock { reached in
            switch reached.stage {
            case 0: UpdateProgress(fraction: 0.02, text: "Pulling…")
            // It waits short of the end for a build that runs longer than the last.
            case 1: UpdateProgress(fraction: 0.05 + 0.8 * min(now.timeIntervalSince(reached.since) / expected, 0.97), text: "Building \(name)…")
            case 2: UpdateProgress(fraction: 0.86, text: "Installing…")
            default: reached.own ?? UpdateProgress(fraction: 0.92, text: "Finishing…")
            }
        }
    }
}

/// An update under way: its script, run on a thread of its own.
final class Build: Sendable {
    let progress: BuildProgress
    private let ended = Mutex<Result<Void, Failure>?>(nil)

    var result: Result<Void, Failure>? { ended.withLock { $0 } }

    /// `target` is checked when the app is registered; the branch comes from git.
    static func script(branch: String, target: String) -> String {
        "exec 2>&1; git checkout \(quote(branch)) && git pull --ff-only && echo \(BuildProgress.buildMark) && make -C apple \(target)"
    }

    static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Far longer than any build takes: one still running is stuck (a pull that hangs, a password prompt).
    static let limit: TimeInterval = 30 * 60

    /// Everything the script prints is kept in `output`, replacing what the last one left. A script still running after `timeout`
    /// is killed.
    init(repo: URL, script: String, progress: BuildProgress, output log: URL, timeout: TimeInterval = Build.limit) throws {
        self.progress = progress
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", script]
        process.currentDirectoryURL = repo
        process.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0"]) { _, new in new }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let expired = Mutex(false)
        let pid = process.processIdentifier
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler {
            expired.withLock { $0 = true }
            // The whole group: what the script started holds the pipe open.
            kill(-pid, SIGKILL)
        }
        timer.resume()
        // Without its log an update still runs.
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let kept = try? FileHandle(forWritingTo: log)
        Thread.detachNewThread { [self] in
            var said: [String] = []
            var rest = Data()
            func take(_ data: Data) {
                let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                progress.read(line)
                if !line.isEmpty, !line.hasPrefix("@sdc:") { said.append(line) }
                if said.count > 50 { said.removeFirst() }
            }
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                try? kept?.write(contentsOf: chunk)
                rest.append(chunk)
                while let end = rest.firstIndex(of: 10) {
                    take(Data(rest[rest.startIndex..<end]))
                    rest = Data(rest[rest.index(after: end)...])
                }
            }
            take(rest)
            close(output)
            try? kept?.close()
            process.waitUntilExit()
            timer.cancel()
            // A script that ended well and left something holding the pipe until the limit still ended well.
            let why = expired.withLock({ $0 }) ? "The update did not finish in time." : Self.tail(said)
            let result: Result<Void, Failure> = process.terminationStatus == 0 ? .success(()) : .failure(Failure(why))
            ended.withLock { $0 = result }
        }
    }

    /// What a failed update said last, which is where the reason is: the last few lines, kept short.
    static func tail(_ lines: [String]) -> String {
        let text = String(lines.suffix(5).joined(separator: "\n").suffix(800))
        return text.isEmpty ? "The update failed without saying why." : text
    }
}
