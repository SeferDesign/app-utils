import Foundation
import SDCUpdateCore

/// Puts sdc-update in place: the program, signed so it may open the shared folder, and the launchd job that keeps it running.
struct Installer {
    static let label = "com.seferdesign.sdc-update"

    var home: URL
    var userHome: URL = .homeDirectory

    private var program: URL { home.appending(path: "bin/sdc-update") }
    private var plist: URL { userHome.appending(path: "Library/LaunchAgents/\(Self.label).plist") }
    private var domain: String { "gui/\(getuid())" }

    /// launchd starts a job with a bare PATH, so it takes the one of the shell that installed it (make, cargo, node).
    static func jobDefinition(program: String, path: String, home: String, log: String) throws -> Data {
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": [program, "run"],
            "RunAtLoad": true,
            "KeepAlive": true,
            // It only waits, and builds when asked.
            "ProcessType": "Standard",
            "EnvironmentVariables": ["PATH": path, "HOME": home],
            // A build's own processes outlive the helper (the app it reopens).
            "AbandonProcessGroup": true,
            "StandardOutPath": log,
            "StandardErrorPath": log,
        ]
        return try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
    }

    /// A shell's PATH as it will still be later: without folders that are not there or are listed twice, and with a shell's own
    /// links followed (a Node version manager points PATH at one under `.local/state`, gone when it closes). Other links stay
    /// as written, so an upgrade behind them (Homebrew's `opt`) is followed.
    static func lastingPath(_ path: String) -> String {
        var seen: Set<String> = []
        return path.split(separator: ":").map(String.init)
            .map { $0.contains("/.local/state/") || $0.hasPrefix("/tmp/") ? URL(filePath: $0).resolvingSymlinksInPath().path(percentEncoded: false) : $0 }
            .map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            .filter { FileManager.default.fileExists(atPath: $0) && seen.insert($0).inserted }
            .joined(separator: ":")
    }

    func install(team: String, identity: String?, from binary: URL) throws {
        guard team.wholeMatch(of: /[A-Z0-9]{10}/) != nil else { throw Failure("\(team) is not a team id (ten capitals and digits)") }
        let group = "\(team).\(updateGroupSuffix)"
        let manager = FileManager.default
        try manager.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Signed beside the installed one and moved over it, so a failure leaves the helper that works.
        let incoming = program.appendingPathExtension("new")
        try? manager.removeItem(at: incoming)
        defer { try? manager.removeItem(at: incoming) }
        try manager.copyItem(at: binary, to: incoming)
        let entitlements = home.appending(path: "entitlements.plist")
        try PropertyListSerialization.data(fromPropertyList: ["com.apple.security.application-groups": [group]], format: .xml, options: 0).write(to: entitlements)
        try sign(incoming, team: team, identity: identity, entitlements: entitlements)
        guard rename(incoming.path, program.path) == 0 else { throw Failure("cannot replace \(program.path)") }

        let registry = Registry(home: home)
        var config = try registry.load()
        config.group = group
        try registry.save(config)
        let exchange = Exchange(folder: groupFolder(group))
        try exchange.markHelperInstalled()

        try manager.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.jobDefinition(program: program.path,
                               path: Self.lastingPath(ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"), home: userHome.path,
                               log: home.appending(path: "sdc-update.log").path).write(to: plist)
        _ = try? run("launchctl", ["bootout", "\(domain)/\(Self.label)"])
        // launchd unloads the old job in the background, and loading the new one straight away can fail.
        for attempt in 1...8 {
            do {
                try run("launchctl", ["bootstrap", domain, plist.path])
                break
            } catch where attempt < 8 {
                Thread.sleep(forTimeInterval: 0.75)
            }
        }
    }

    /// The hashes of the valid "Apple Development" identities in `security find-identity`'s list.
    static func developmentIdentities(_ listing: String) -> [String] {
        var seen: Set<String> = []
        return listing.split(separator: "\n").compactMap { line in
            line.firstMatch(of: /([0-9A-F]{40}) "Apple Development:/).map { String($0.1) }
        }.filter { seen.insert($0).inserted }
    }

    /// Signs the program as `team`. A Mac often holds development certificates of several teams under one name, so without an
    /// identity each is tried and kept only if the signature it makes is the team's: the shared folder is closed to any other.
    private func sign(_ file: URL, team: String, identity: String?, entitlements: URL) throws {
        let identities = try identity.map { [$0] } ?? Self.developmentIdentities(run("security", ["find-identity", "-v", "-p", "codesigning"]))
        for identity in identities {
            try run("codesign", ["--force", "--sign", identity, "--identifier", Self.label, "--options", "runtime", "--entitlements", entitlements.path, file.path])
            if (try? run("codesign", ["--verify", "-R=certificate leaf[subject.OU] = \"\(team)\"", file.path])) != nil { return }
        }
        throw Failure("no signing identity of team \(team) in the keychain")
    }

    func uninstall() throws {
        _ = try? run("launchctl", ["bootout", "\(domain)/\(Self.label)"])
        if let group = try Registry(home: home).load().group {
            try? FileManager.default.removeItem(at: groupFolder(group).appending(path: "helper.json"))
        }
        try? FileManager.default.removeItem(at: plist)
        try? FileManager.default.removeItem(at: program)
    }
}

/// Asking the system for the folder, not spelling out its path, is what lets the signed program in without a prompt.
func groupFolder(_ group: String) -> URL {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) ?? URL.homeDirectory.appending(path: "Library/Group Containers/\(group)", directoryHint: .isDirectory)
}
