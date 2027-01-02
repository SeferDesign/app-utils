import Foundation
import Testing
@testable import sdc_update

/// A made-up app whose program only sleeps.
private func app(_ path: String, in root: URL, version: String) throws -> URL {
    let app = root.appending(path: path, directoryHint: .isDirectory)
    let programs = app.appending(path: "Contents/MacOS")
    try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
    try version.write(to: app.appending(path: "Contents/Info.plist"), atomically: true, encoding: .utf8)
    let source = root.appending(path: "sleep.c")
    try "#include <unistd.h>\nint main(void) { sleep(60); return 0; }\n".write(to: source, atomically: true, encoding: .utf8)
    try run("cc", [source.path, "-o", programs.appending(path: "Example").path])
    return app
}

private func start(_ app: URL) throws -> Process {
    let process = Process()
    process.executableURL = app.appending(path: "Contents/MacOS/Example")
    try process.run()
    return process
}

private func version(_ app: URL) throws -> String { try String(contentsOf: app.appending(path: "Contents/Info.plist"), encoding: .utf8) }

@Test func onlyTheReplacedCopiesAreAskedToQuit() throws {
    let root = URL.temporaryDirectory.appending(path: "replace-\(UUID().uuidString)", directoryHint: .isDirectory)
    let built = try app("built/Example.app", in: root, version: "2")
    let installed = try app("Applications/Example.app", in: root, version: "1")
    let old = try app("Applications/Old Example.app", in: root, version: "0")
    let debug = try app("debug/Example.app", in: root, version: "dev")
    let processes = try [installed, old, debug].map(start)
    defer { processes.forEach { $0.terminate() } }

    var asked: [pid_t] = []
    var replacement = Replacement(source: built, destination: installed, alsoRemove: [old], wait: 10)
    replacement.askToQuit = { asked.append($0); kill($0, SIGTERM) }
    try replacement.run()

    #expect(Set(asked) == Set(processes.prefix(2).map(\.processIdentifier)))
    #expect(processes[2].isRunning)
    #expect(try version(installed) == "2")
    #expect(!FileManager.default.fileExists(atPath: old.path))
}

@Test func aCopyThatFailsAsksNothingToQuit() throws {
    let root = URL.temporaryDirectory.appending(path: "replace-\(UUID().uuidString)", directoryHint: .isDirectory)
    let built = try app("built/Example.app", in: root, version: "2")
    let installed = try app("Applications/Example.app", in: root, version: "1")
    let process = try start(installed)
    defer { process.terminate() }
    // A file that cannot be read fails the copy.
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: built.appending(path: "Contents/MacOS/Example").path)

    var asked: [pid_t] = []
    var replacement = Replacement(source: built, destination: installed)
    replacement.askToQuit = { asked.append($0) }
    #expect(throws: Failure.self) { try replacement.run() }
    #expect(asked.isEmpty)
    #expect(try version(installed) == "1")
    #expect(try FileManager.default.contentsOfDirectory(atPath: installed.deletingLastPathComponent().path) == ["Example.app"])
}

@Test func anAppThatWillNotQuitIsLeftAsItWas() throws {
    let root = URL.temporaryDirectory.appending(path: "replace-\(UUID().uuidString)", directoryHint: .isDirectory)
    let built = try app("built/Example.app", in: root, version: "2")
    let installed = try app("Applications/Example.app", in: root, version: "1")
    let process = try start(installed)
    defer { process.terminate() }

    var replacement = Replacement(source: built, destination: installed, wait: 0.5)
    replacement.askToQuit = { _ in }
    #expect(throws: Failure.self) { try replacement.run() }
    #expect(try version(installed) == "1")
}
