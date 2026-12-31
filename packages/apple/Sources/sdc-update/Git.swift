import Foundation
import SDCUpdateCore
import Synchronization

/// Runs a program and gives back what it printed; a failure carries its first line. One still running after `timeout` is killed.
@discardableResult
func run(_ program: String, _ arguments: [String], in folder: URL? = nil, timeout: TimeInterval? = nil) throws -> String {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = [program] + arguments
    process.currentDirectoryURL = folder
    // Nobody is there to answer a password prompt.
    process.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0", "GIT_SSH_COMMAND": "ssh -o BatchMode=yes -o ConnectTimeout=10"]) { _, new in new }
    let output = Pipe(), errors = Pipe()
    process.standardOutput = output
    process.standardError = errors
    // A Pipe stays open until something releases it, which in a loop that never returns may be never.
    defer { close(output); close(errors) }
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let expired = Mutex(false)
    let pid = process.processIdentifier
    let timer = DispatchSource.makeTimerSource(queue: .global())
    if let timeout {
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler {
            expired.withLock { $0 = true }
            // The whole group: git's own helpers hold the pipes open, and reading would go on waiting for them.
            kill(-pid, SIGKILL)
        }
    }
    timer.resume()
    defer { timer.cancel() }
    let said = output.fileHandleForReading.readDataToEndOfFile()
    let complained = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if expired.withLock({ $0 }) { throw Failure("\(program) \(arguments.first ?? "") did not finish in time") }
    guard process.terminationStatus == 0 else {
        let reason = String(decoding: complained, as: UTF8.self).split(separator: "\n").first.map(String.init) ?? "no output"
        throw Failure("\(program) \(arguments.first ?? "") failed: \(reason)")
    }
    return String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func close(_ pipe: Pipe) {
    try? pipe.fileHandleForReading.close()
    try? pipe.fileHandleForWriting.close()
}

enum Git {
    /// The helper answers one request at a time, so a remote that never answers must not hold the rest up.
    private static func git(_ arguments: [String], in repo: URL) throws -> String { try run("git", arguments, in: repo, timeout: 20) }

    static func branch(_ repo: URL) throws -> String { try git(["rev-parse", "--abbrev-ref", "HEAD"], in: repo) }

    /// The remote's default branch (`main`, `master`).
    static func defaultBranch(_ repo: URL) -> String {
        let head = (try? git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], in: repo)) ?? "origin/main"
        return head.hasPrefix("origin/") ? String(head.dropFirst("origin/".count)) : head
    }

    static func isDirty(_ repo: URL) throws -> Bool { try !git(["status", "--porcelain", "--untracked-files=no"], in: repo).isEmpty }

    /// What a build of this checkout stamps itself with: the newest release when HEAD is exactly it with nothing uncommitted, else
    /// `dev-<commit>`. A version names a commit, never uncommitted edits.
    static func version(_ repo: URL) -> String {
        guard let head = try? git(["rev-parse", "HEAD"], in: repo) else { return "dev" }
        let refs = tagRefs(repo)
        if let release = newest(refs), commit(of: release, in: refs) == head, (try? isDirty(repo)) == false { return release }
        return "dev-" + ((try? git(["rev-parse", "--short", "HEAD"], in: repo)) ?? String(head.prefix(7)))
    }

    /// The remote's tags, so a release made after the last fetch counts; offline, the ones this clone has.
    private static func tagRefs(_ repo: URL) -> String {
        (try? git(["ls-remote", "--tags", "origin"], in: repo)) ?? (try? git(["show-ref", "--tags", "-d"], in: repo)) ?? ""
    }

    /// The newest release's number, or nil before the first.
    static func newestRelease(_ repo: URL) -> String? { newest(tagRefs(repo)) }

    /// The commit a tag names. An annotated tag is listed twice: the `^{}` line is the commit.
    static func commit(of version: String, in refs: String) -> String? {
        let lines = refs.split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace) }.filter { $0.count == 2 }
        return (lines.first { $0[1] == "refs/tags/\(version)^{}" } ?? lines.first { $0[1] == "refs/tags/\(version)" }).map { String($0[0]) }
    }

    /// The branch a development build names: empty for a release, and for the default branch.
    static func developmentBranch(_ repo: URL) -> String {
        guard BuildStatus.isDevelopment(version(repo)), let branch = try? branch(repo), branch != defaultBranch(repo), branch != "HEAD" else { return "" }
        return branch
    }

    /// The newest `YYYY.MM.NNN` tag at the remote.
    static func latestRelease(_ repo: URL, running: String) throws -> Release? {
        let refs = try git(["ls-remote", "--tags", "origin"], in: repo)
        guard let version = newest(refs) else { return nil }
        let remote = (try? git(["remote", "get-url", "origin"], in: repo)) ?? ""
        return Release(version: version, url: releasePage(remote: remote, version: version), included: contains(repo, running: running, version: version, refs: refs))
    }

    /// Whether the commit of a `dev-<commit>` build has the release in its history. Nil for any other build.
    static func contains(_ repo: URL, running: String, version: String, refs: String) -> Bool? {
        guard let match = running.wholeMatch(of: /dev-([0-9a-f]{4,40})/) else { return nil }
        guard let commit = commit(of: version, in: refs) else { return false }
        return (try? git(["merge-base", "--is-ancestor", commit, String(match.1)], in: repo)) != nil
    }

    static func newest(_ refs: String) -> String? {
        refs.split(separator: "\n").compactMap { $0.split(separator: "/").last.map(String.init) }
            .filter { BuildStatus.numbers($0) != nil }.max()
    }

    static func releasePage(remote: String, version: String) -> String? {
        guard let match = remote.firstMatch(of: /github\.com[:\/]([\w.-]+)\/([\w.-]+?)(\.git)?\/?$/) else { return nil }
        return "https://github.com/\(match.1)/\(match.2)/releases/tag/\(version)"
    }
}
