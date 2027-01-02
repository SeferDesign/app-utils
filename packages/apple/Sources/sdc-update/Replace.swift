import AppKit
import Foundation

/// Puts a freshly built app where the installed one is. Only copies running from the replaced paths are asked to quit and waited
/// for, so another copy of the same app (a debug build) does not hold up an install.
struct Replacement {
    var source: URL
    var destination: URL
    /// Copies under an earlier name: quit like the installed one, then removed.
    var alsoRemove: [URL] = []
    var wait: TimeInterval = 30
    /// Asked the way ⌘Q does, never killed: an app may have something to finish or to ask first.
    var askToQuit: (pid_t) -> Void = { _ = NSRunningApplication(processIdentifier: $0)?.terminate() }

    func run() throws {
        let manager = FileManager.default
        guard destination.pathExtension == "app", alsoRemove.allSatisfy({ $0.pathExtension == "app" }) else { throw Failure("only an .app can be replaced") }
        guard manager.fileExists(atPath: source.appending(path: "Contents/Info.plist").path) else { throw Failure("\(source.path) is not an app") }
        let parent = destination.deletingLastPathComponent()
        let privileged = !manager.isWritableFile(atPath: parent.path)
        // Copied beside the old one before it is asked to quit, so a copy that fails leaves the installed app as it was, and running.
        let incoming = parent.appending(path: ".\(destination.lastPathComponent).new")
        try change(["rm", "-rf", incoming.path], privileged: privileged)
        do {
            // Not ditto, which can leave a file out and still report success.
            try change(["cp", "-Rp", source.path, incoming.path], privileged: privileged)
            try quit()
        } catch {
            try? change(["rm", "-rf", incoming.path], privileged: privileged)
            throw error
        }
        try change(["rm", "-rf", destination.path], privileged: privileged)
        try change(["mv", incoming.path, destination.path], privileged: privileged)
        for old in alsoRemove where manager.fileExists(atPath: old.path) {
            try change(["rm", "-rf", old.path], privileged: privileged)
        }
    }

    private func quit() throws {
        let apps = [destination] + alsoRemove
        let running = try Self.processes(in: apps)
        guard !running.isEmpty else { return }
        print("Asking \(destination.deletingPathExtension().lastPathComponent) to quit…")
        running.forEach(askToQuit)
        let deadline = Date().addingTimeInterval(wait)
        while try !Self.processes(in: apps).isEmpty {
            guard Date() < deadline else { throw Failure("\(destination.lastPathComponent) is still running. Not replacing it.") }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    /// The processes whose program is inside one of these apps.
    static func processes(in apps: [URL]) throws -> [pid_t] {
        let folders = apps.map { real($0.path) + "/Contents/MacOS/" }
        return try sdc_update.run("ps", ["-axo", "pid=,comm="]).split(separator: "\n").compactMap { line in
            let parts = line.drop(while: \.isWhitespace).split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let pid = pid_t(parts[0]) else { return nil }
            let program = real(parts[1].trimmingCharacters(in: .whitespaces))
            return folders.contains { program.hasPrefix($0) } ? pid : nil
        }
    }

    /// The path with its links followed, so `/var/…` and `/private/var/…` are the same place.
    private static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Runs on this program's own input and output, so sudo can ask for a password.
    private func change(_ command: [String], privileged: Bool) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = (privileged ? ["sudo"] : []) + command
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("\(command.joined(separator: " ")) failed") }
    }
}
