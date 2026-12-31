import Foundation
import SDCUpdateCore
import Testing
@testable import SDCUpdate

@Test func aBuildIsPlacedAgainstTheNewestRelease() {
    let newest = Release(version: "2026.12.010")
    #expect(BuildStatus.of(running: "2026.12.009", latest: newest) == .behind(newest))
    #expect(BuildStatus.of(running: "2026.12.010", latest: newest) == .current)
    #expect(BuildStatus.of(running: "2027.01.001", latest: newest) == .current)
    #expect(BuildStatus.of(running: "dev-1a2b3c4", latest: newest) == .development(newest))
    #expect(BuildStatus.of(running: "dev-1a2b3c4", latest: Release(version: "2026.12.010", included: true)) == .current)
    #expect(BuildStatus.of(running: "2026.12.009", latest: nil) == .unknown)
    #expect(BuildStatus.numbers("2026.12.1") == nil)
    #expect(BuildStatus.label("dev-1a2b3c4", branch: "my-branch") == "Dev build 1a2b3c4 on my-branch")
}

@Test func onlyBundleIdentifiersNameApps() {
    #expect(Exchange.isAppID("com.seferdesign.biz"))
    #expect(!Exchange.isAppID("../../etc"))
    #expect(!Exchange.isAppID("com/seferdesign"))
}

private struct Fake: UpdateBackend {
    var latest: Release?
    var outcome: UpdateOutcome = .updated("Updated.")
    func check(running: String) async throws -> CheckResult { .latest(latest) }
    func update(running: String, switchBranch: Bool, progress: @escaping @MainActor @Sendable (UpdateProgress) -> Void) async throws -> UpdateOutcome {
        await progress(UpdateProgress(fraction: 0.5, text: "Building…"))
        return switchBranch ? .updated("Updated.") : outcome
    }
}

@MainActor @Test func aCheckSaysWhatItFoundAndAnUpdateAsksBeforeSwitching() async {
    let backend = Fake(latest: Release(version: "2026.12.002"), outcome: .needsSwitch(branch: "topic", defaultBranch: "main"))
    let updater = AppUpdater(name: "Biz", backend: backend, running: "2026.12.001")
    await updater.checkForUpdate()
    #expect(updater.toast?.text == "Update available: 2026.12.002. You have 2026.12.001.")
    await updater.installUpdate()
    #expect(updater.branchQuestion == BranchQuestion(branch: "topic", defaultBranch: "main"))
    #expect(!updater.updating && updater.progress == nil)
    await updater.installUpdate(switchBranch: true)
    #expect(updater.toast?.text == "Updated.")
}

@Test func anAppWithoutTheHelperIsToldSo() async {
    let backend = HelperBackend(exchange: Exchange(folder: URL.temporaryDirectory.appending(path: UUID().uuidString)), app: "com.example.app")
    await #expect(throws: UpdateError("sdc-update is not installed on this Mac.")) { _ = try await backend.check(running: "dev") }
}

@Test func anUpdateIsStillFollowedAfterAnotherCopyAsks() async throws {
    let exchange = Exchange(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: exchange.folder) }
    try exchange.markHelperInstalled()
    var backend = HelperBackend(exchange: exchange, app: "com.example.app")
    backend.poll = .milliseconds(20)
    let helper = Task {
        var taken = exchange.takeRequests()
        while taken.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
            taken = exchange.takeRequests()
        }
        try exchange.write(UpdateStatus(request: taken[0].request.id, state: .running), for: "com.example.app")
        try await Task.sleep(for: .milliseconds(200))
        try exchange.write(UpdateStatus(request: UUID(), state: .done, message: "Updated."), for: "com.example.app")
    }
    // Without following it, this would wait a minute and then fail.
    let outcome = try await backend.update(running: "dev", switchBranch: false) { _ in }
    #expect(outcome == .updated("Updated."))
    try await helper.value
}
