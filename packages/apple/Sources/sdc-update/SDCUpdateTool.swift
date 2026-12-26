import Foundation
import SDCUpdateCore

@main
struct SDCUpdateTool {
    static let usage = """
    sdc-update: updates Sefer Design Co. apps from their checkouts on this Mac.

      sdc-update install --team <TEAMID> [--identity <name or hash>]
      sdc-update uninstall
      sdc-update register <bundle-id> <checkout> [--make install-mac]
      sdc-update unregister <bundle-id>
      sdc-update list
      sdc-update version <checkout> [--branch | --latest]
      sdc-update replace <built.app> <installed.app> [--also <old.app>] [--wait <seconds>] [--repo <checkout>] [--make install-mac] [--no-open]
      sdc-update run        answer requests (launchd keeps this running)
    """

    static func main() {
        do {
            try run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("sdc-update: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run(_ arguments: [String]) throws {
        var rest = arguments
        func option(_ name: String) throws -> String? {
            guard let index = rest.firstIndex(of: name) else { return nil }
            guard index + 1 < rest.count else { throw Failure("\(name) needs a value") }
            let value = rest[index + 1]
            rest.removeSubrange(index...index + 1)
            return value
        }
        let home = URL.homeDirectory.appending(path: ".sdc-update", directoryHint: .isDirectory)
        let registry = Registry(home: home)
        let team = try option("--team"), identity = try option("--identity"), make = try option("--make")
        let repo = try option("--repo"), wait = try option("--wait")
        var also: [URL] = []
        while let path = try option("--also") { also.append(URL(filePath: path)) }
        let opens = !rest.contains("--no-open")
        rest.removeAll { $0 == "--no-open" }
        let asksBranch = rest.contains("--branch")
        rest.removeAll { $0 == "--branch" }
        let asksLatest = rest.contains("--latest")
        rest.removeAll { $0 == "--latest" }

        switch (rest.first, rest.count) {
        case ("install", 1):
            guard let team else { throw Failure("install needs --team <TEAMID>") }
            guard let binary = Bundle.main.executableURL else { throw Failure("cannot find this program") }
            try Installer(home: home).install(team: team, identity: identity, from: binary)
            print("Installed \(home.path)/bin/sdc-update")
        case ("uninstall", 1):
            try Installer(home: home).uninstall()
        case ("register", 3):
            try registry.register(app: rest[1], repo: URL(filePath: rest[2], directoryHint: .isDirectory).standardizedFileURL, make: make ?? "install-mac")
        case ("unregister", 2):
            var config = try registry.load()
            config.apps[rest[1]] = nil
            try registry.save(config)
        case ("list", 1):
            for (id, app) in try registry.load().apps.sorted(by: { $0.key < $1.key }) { print("\(id)\t\(app.make)\t\(app.repo)") }
        case ("replace", 3):
            var replacement = Replacement(source: URL(filePath: rest[1]), destination: URL(filePath: rest[2]), alsoRemove: also)
            if let wait {
                guard let seconds = TimeInterval(wait) else { throw Failure("--wait needs a number of seconds") }
                replacement.wait = seconds
            }
            try replacement.run()
            print("Installed: \(rest[2])")
            if let repo { register(installed: replacement.destination, repo: repo, make: make ?? "install-mac", in: registry) }
            // -n, so another running copy (a debug build) is not brought forward instead.
            if opens { try sdc_update.run("open", ["-n", rest[2]]) }
        case ("version", 2):
            let checkout = URL(filePath: rest[1], directoryHint: .isDirectory)
            print(asksLatest ? Git.newestRelease(checkout) ?? "" : asksBranch ? Git.developmentBranch(checkout) : Git.version(checkout))
        case ("run", 1):
            guard let group = try registry.load().group else { throw Failure("not installed; run sdc-update install") }
            try Helper(exchange: Exchange(folder: groupFolder(group)), registry: registry).run()
        default:
            print(usage)
            if !arguments.isEmpty { exit(64) }
        }
    }

    /// Tells the helper which checkout updates this app. A worktree (its `.git` is a file) is left out, so it never becomes what
    /// updates build. The app is installed either way.
    static func register(installed: URL, repo: String, make: String, in registry: Registry) {
        let checkout = URL(filePath: repo, directoryHint: .isDirectory).standardizedFileURL
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: checkout.appending(path: ".git").path, isDirectory: &folder), folder.boolValue else { return }
        do {
            let plist = try Data(contentsOf: installed.appending(path: "Contents/Info.plist"))
            let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
            try registry.register(app: info?["CFBundleIdentifier"] as? String ?? "", repo: checkout, make: make)
        } catch {
            FileHandle.standardError.write(Data("sdc-update: installed, but not registered for updates: \(error)\n".utf8))
        }
    }
}
