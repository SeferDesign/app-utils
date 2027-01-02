import Foundation
import SDCUpdateCore
import Testing
@testable import sdc_update

private func git(_ arguments: [String], in folder: URL) throws {
    try run("git", ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false"] + arguments, in: folder)
}

/// A clone of a made-up app whose `make install-mac` only says so, with a release tagged at its origin.
private func world(makefile: String = "install-mac:\n\t@echo 'Building App (Release): done'\n\ninstall-broken:\n\t@echo no certificate >&2; exit 3\n") throws -> (clone: URL, registry: Registry, exchange: Exchange) {
    let root = URL.temporaryDirectory.appending(path: "sdc-update-\(UUID().uuidString)", directoryHint: .isDirectory)
    let origin = root.appending(path: "origin", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: origin.appending(path: "apple"), withIntermediateDirectories: true)
    try git(["init", "-q", "-b", "trunk"], in: origin)
    try makefile.write(to: origin.appending(path: "apple/Makefile"), atomically: true, encoding: .utf8)
    try git(["add", "."], in: origin)
    try git(["commit", "-q", "-m", "first"], in: origin)
    try git(["tag", "2026.12.002"], in: origin)
    try git(["clone", "-q", "origin", "clone"], in: root)
    let clone = root.appending(path: "clone", directoryHint: .isDirectory)
    return (clone, Registry(home: root.appending(path: "home")), Exchange(folder: root.appending(path: "group")))
}

private func answer(_ request: UpdateRequest, _ world: (clone: URL, registry: Registry, exchange: Exchange)) throws -> UpdateStatus {
    try world.exchange.send(request)
    try Helper(exchange: world.exchange, registry: world.registry, tick: 0.05).run(untilIdle: true)
    let status = try #require(world.exchange.status(for: request.app))
    #expect(status.request == request.id)
    return status
}

private let app = "com.example.app"

@Test func aCheckFindsTheNewestTagAndAnUpdateBuildsTheDefaultBranch() throws {
    let w = try world()
    try w.registry.register(app: app, repo: w.clone, make: "install-mac")
    #expect(try answer(UpdateRequest(app: app, action: .check, running: "dev"), w).latest?.version == "2026.12.002")
    let done = try answer(UpdateRequest(app: app, action: .update, running: "dev"), w)
    #expect(done.state == .done, "\(done.message ?? "")")
}

@Test func anotherBranchIsAskedAboutAndUncommittedChangesAreRefused() throws {
    let w = try world()
    try w.registry.register(app: app, repo: w.clone, make: "install-mac")
    try git(["checkout", "-q", "-b", "topic"], in: w.clone)
    let asked = try answer(UpdateRequest(app: app, action: .update, running: "dev"), w)
    #expect(asked.state == .needsSwitch && asked.branch == "topic" && asked.defaultBranch == "trunk")
    #expect(try answer(UpdateRequest(app: app, action: .update, running: "dev", switchBranch: true), w).state == .done)
    try "x".write(to: w.clone.appending(path: "apple/Makefile"), atomically: true, encoding: .utf8)
    #expect(try answer(UpdateRequest(app: app, action: .update, running: "dev"), w).message?.contains("uncommitted") == true)
}

@Test func aFailedBuildSaysWhyAndAnUnregisteredAppIsRefused() throws {
    let w = try world()
    try w.registry.register(app: app, repo: w.clone, make: "install-broken")
    let failed = try answer(UpdateRequest(app: app, action: .update, running: "dev"), w)
    #expect(failed.state == .failed && failed.message?.contains("no certificate") == true)
    #expect(try answer(UpdateRequest(app: "com.example.other", action: .check, running: "dev"), w).message?.contains("not registered") == true)
    #expect(throws: (any Error).self) { try w.registry.register(app: app, repo: w.clone, make: "x; rm -rf /") }
}

@Test func aBuildThatHangsIsStopped() async throws {
    let w = try world()
    let build = try Build(repo: w.clone, script: "echo stuck; sleep 60", progress: BuildProgress(name: "App", expected: 1),
                          output: w.clone.appending(path: "../build.log"), timeout: 1)
    let started = Date()
    while build.result == nil, Date().timeIntervalSince(started) < 20 { try await Task.sleep(for: .milliseconds(50)) }
    guard case .failure(let failure) = build.result else { Issue.record("still running"); return }
    #expect(failure.description.contains("in time"))
}

@Test func aRequestTheAppGaveUpOnIsNotActedOn() throws {
    let w = try world()
    try w.registry.register(app: app, repo: w.clone, make: "install-mac")
    let request = UpdateRequest(app: app, action: .update, running: "dev")
    try w.exchange.send(request)
    let sent = Date().addingTimeInterval(-Exchange.requestLifetime - 1)
    try FileManager.default.setAttributes([.modificationDate: sent], ofItemAtPath: w.exchange.requests.appending(path: "\(request.id.uuidString).json").path)
    try Helper(exchange: w.exchange, registry: w.registry, tick: 0.05).run(untilIdle: true)
    #expect(w.exchange.status(for: app) == nil)
    #expect(!w.exchange.hasRequests)
}

@Test func aDevelopmentBuildWithTheNewestReleaseInItIsNotMissingIt() throws {
    let w = try world()
    try w.registry.register(app: app, repo: w.clone, make: "install-mac")
    let origin = w.clone.deletingLastPathComponent().appending(path: "origin")
    func build() throws -> String { "dev-" + (try run("git", ["rev-parse", "--short", "HEAD"], in: w.clone)) }
    func included() throws -> Bool? { try answer(UpdateRequest(app: app, action: .check, running: build()), w).latest?.included }

    try git(["commit", "-q", "--allow-empty", "-m", "after the release"], in: w.clone)
    #expect(try included() == true)
    try git(["commit", "-q", "--allow-empty", "-m", "second"], in: origin)
    try git(["tag", "-a", "-m", "annotated", "2026.12.003"], in: origin)
    #expect(try included() == false)
    try git(["pull", "-q", "--rebase"], in: w.clone)
    #expect(try included() == true)
}

@Test func aBuildIsStampedWithItsReleaseOrItsCommit() throws {
    let w = try world()
    #expect(Git.version(w.clone) == "2026.12.002")
    #expect(Git.developmentBranch(w.clone) == "")
    try "x".write(to: w.clone.appending(path: "apple/Makefile"), atomically: true, encoding: .utf8)
    #expect(Git.version(w.clone).hasPrefix("dev-"))
    try git(["checkout", "-q", "apple/Makefile"], in: w.clone)
    // A release tagged at the remote counts without being fetched.
    try git(["tag", "-d", "2026.12.002"], in: w.clone)
    #expect(Git.version(w.clone) == "2026.12.002")
    #expect(Git.newestRelease(w.clone) == "2026.12.002")
    try git(["checkout", "-q", "-b", "topic"], in: w.clone)
    try git(["commit", "-q", "--allow-empty", "-m", "work"], in: w.clone)
    #expect(Git.version(w.clone).hasPrefix("dev-"))
    #expect(Git.developmentBranch(w.clone) == "topic")
}

@Test func theProgressFollowsTheOutput() {
    let progress = BuildProgress(name: "App", expected: 100)
    let start = Date()
    #expect(progress.current(at: start).text == "Pulling…")
    progress.read("@sdc:build", at: start)
    #expect(abs(progress.current(at: start.addingTimeInterval(50)).fraction - 0.45) < 0.001)
    progress.read("Building App (Release): done", at: start.addingTimeInterval(60))
    #expect(progress.current().text == "Installing…")
    #expect(progress.built == 60)
    progress.read("@sdc:step 0.92 Updating the command…")
    #expect(progress.current() == UpdateProgress(fraction: 0.92, text: "Updating the command…"))
}

@Test func onlyDevelopmentIdentitiesAreTriedAndEachOnce() {
    let listing = """
      1) 29060C4C1D74114D455BC782D7C14DDC335253EE "Apple Development: a@example.com (AAAAAAAAAA)"
      2) 8A713A2CF1ADF4CA524E5E63A0420AA4DC27CC66 "Developer ID Application: Example (BBBBBBBBBB)"
      3) 29060C4C1D74114D455BC782D7C14DDC335253EE "Apple Development: a@example.com (AAAAAAAAAA)"
    """
    #expect(Installer.developmentIdentities(listing) == ["29060C4C1D74114D455BC782D7C14DDC335253EE"])
}

@Test func theJobsPathKeepsOnlyWhatWillStillBeThere() throws {
    let root = URL.temporaryDirectory.appending(path: "sdc-path-\(UUID().uuidString)", directoryHint: .isDirectory)
    let real = root.appending(path: "real"), shells = root.appending(path: ".local/state")
    try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: shells, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: shells.appending(path: "shell"), withDestinationURL: real)
    try FileManager.default.createSymbolicLink(at: root.appending(path: "opt"), withDestinationURL: real)
    let kept = Installer.lastingPath("\(shells.path)/shell:\(root.path)/opt:\(root.path)/gone:/usr/bin:/usr/bin").split(separator: ":")
    #expect(kept.count == 3 && kept[0].hasSuffix("/real") && kept[1].hasSuffix("/opt") && kept[2] == "/usr/bin")
}

/// launchd keeps the helper running for weeks and it runs git on every check, so a pipe left open adds up until nothing can be written.
@Test func runningAProgramLeavesNothingOpen() throws {
    func open() -> Int { (0..<10_000).reduce(0) { $0 + (fcntl(Int32($1), F_GETFD) != -1 ? 1 : 0) } }
    let before = open()
    for _ in 0..<60 { try run("true", []) }
    // Other tests run alongside and hold a few of their own.
    #expect(open() - before < 30)
}

@Test func folderWatchWakesForANewFile() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let watch = FolderWatch(folder)
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { try? Data().write(to: folder.appending(path: "request")) }
    let started = Date()
    watch.wait(upTo: 10)
    #expect(Date().timeIntervalSince(started) < 5)
}
