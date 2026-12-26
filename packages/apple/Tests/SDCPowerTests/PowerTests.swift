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
