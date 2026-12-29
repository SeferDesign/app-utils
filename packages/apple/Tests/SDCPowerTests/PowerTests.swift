import Testing
@testable import SDCPower

@Test func pacePausesSlowsAndKeepsItsLowPowerFloor() {
    let pace = Pace(onScreen: .seconds(60))
    #expect(pace.interval(in: Conditions()) == .seconds(60))
    #expect(pace.interval(in: Conditions(visible: false)) == nil)
    #expect(pace.interval(in: Conditions(displayAsleep: true)) == nil)
    #expect(pace.interval(in: Conditions(lowPower: true)) == .seconds(120))

    let slow = Pace(onScreen: .seconds(60), hidden: .seconds(900), lowPower: .seconds(300))
    #expect(slow.interval(in: Conditions(visible: false)) == .seconds(900))
    #expect(slow.interval(in: Conditions(lowPower: true)) == .seconds(300))
    #expect(slow.interval(in: Conditions(visible: false, lowPower: true)) == .seconds(900))
}

@MainActor @Test func workWaitsWhileHiddenAndRunsOnceOnScreen() async throws {
    let power = Power(conditions: Conditions(visible: false))
    var runs = 0
    let task = Task { await power.every(Pace(onScreen: .seconds(60))) { runs += 1 } }
    try await Task.sleep(for: .milliseconds(100))
    #expect(runs == 0)
    power.set(Conditions())
    try await Task.sleep(for: .milliseconds(100))
    #expect(runs == 1)
    // Hidden and back within the interval: not due again.
    power.set(Conditions(visible: false))
    power.set(Conditions())
    try await Task.sleep(for: .milliseconds(100))
    #expect(runs == 1)
    task.cancel()
    await task.value
}

@Test func onlyPacesThatNeedTheNetworkStopOffline() {
    let offline = Conditions(online: false)
    #expect(Pace(onScreen: .seconds(60)).interval(in: offline) == .seconds(60))
    #expect(Pace(onScreen: .seconds(60), needsNetwork: true).interval(in: offline) == nil)
}

@Test func failuresDoubleTheWaitUpToTheLongest() {
    let pace = Pace(onScreen: .seconds(60))
    let wait = { pace.interval(in: Conditions(), failures: $0, upTo: .seconds(300)) }
    #expect(wait(0) == .seconds(60))
    #expect(wait(1) == .seconds(120))
    #expect(wait(2) == .seconds(240))
    #expect(wait(3) == .seconds(300))
    #expect(wait(1000) == .seconds(300))
    #expect(pace.interval(in: Conditions(), failures: 3, upTo: .seconds(10)) == .seconds(60))
}

@MainActor @Test func failingWorkBacksOffUntilBackOnline() async throws {
    let power = Power(conditions: Conditions())
    var runs = 0
    let task = Task {
        await power.every(Pace(onScreen: .milliseconds(200), needsNetwork: true), backingOffTo: .seconds(60)) {
            runs += 1
            return false
        }
    }
    // Runs at 0 and 400 ms; the next is not due until 1.2 s.
    try await Task.sleep(for: .milliseconds(800))
    #expect(runs == 2)
    power.set(Conditions(online: false))
    try await Task.sleep(for: .milliseconds(100))
    #expect(runs == 2)
    power.set(Conditions())
    try await Task.sleep(for: .milliseconds(100))
    #expect(runs == 3)
    task.cancel()
    await task.value
}
