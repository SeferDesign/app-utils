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
        case ("run", 1):
            guard let group = try registry.load().group else { throw Failure("not installed; run sdc-update install") }
            try Helper(exchange: Exchange(folder: groupFolder(group)), registry: registry).run()
        default:
            print(usage)
            if !arguments.isEmpty { exit(64) }
        }
    }
}
