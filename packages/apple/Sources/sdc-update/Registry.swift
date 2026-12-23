import Foundation
import SDCUpdateCore

/// An app sdc-update may build: its checkout and the make target that installs it. Kept outside the shared folder, so an app
/// cannot say what is run.
struct RegisteredApp: Codable, Equatable {
    var repo: String
    var make: String
}

struct Config: Codable, Equatable {
    var group: String?
    var apps: [String: RegisteredApp] = [:]
}

struct Registry {
    var home: URL

    private var file: URL { home.appending(path: "apps.json") }

    func load() throws -> Config {
        guard FileManager.default.fileExists(atPath: file.path) else { return Config() }
        return try JSONDecoder().decode(Config.self, from: Data(contentsOf: file))
    }

    func save(_ config: Config) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(config).write(to: file, options: .atomic)
    }

    func register(app: String, repo: URL, make: String) throws {
        guard Exchange.isAppID(app) else { throw Failure("\(app) is not a bundle identifier") }
        guard make.wholeMatch(of: /[A-Za-z][A-Za-z0-9_-]*/) != nil else { throw Failure("\(make) is not a make target") }
        try Self.check(repo: repo)
        var config = try load()
        config.apps[app] = RegisteredApp(repo: repo.path, make: make)
        try save(config)
    }

    static func check(repo: URL) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: repo.appending(path: ".git").path), manager.fileExists(atPath: repo.appending(path: "apple/Makefile").path) else {
            throw Failure("\(repo.path) is not an app's checkout (it needs .git and apple/Makefile)")
        }
    }
}

struct Failure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}
