import Foundation
import Network
import Observation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Whether anyone can see the app, whether the device is saving power or offline, and repeating work paced by that.
///
///     await Power.shared.every(Pace(onScreen: .seconds(60), hidden: .seconds(600))) { await reload() }
@MainActor @Observable
public final class Power {
    public static let shared = Power()

    public private(set) var conditions = Conditions()
    @ObservationIgnored private var waiting: [UUID: AsyncStream<Void>.Continuation] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let network = NWPathMonitor()

    public var isLowPower: Bool { conditions.lowPower }
    public var isOnScreen: Bool { conditions.onScreen }
    public var isOnline: Bool { conditions.online }

    /// For tests: nothing is observed, and `set` says what the conditions are.
    init(conditions: Conditions) { self.conditions = conditions }

    private init() {
        conditions.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        observe(.default, .NSProcessInfoPowerStateDidChange) { $0.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        #if os(macOS)
        conditions.visible = Self.hasVisibleWindow
        observe(.default, NSWindow.didChangeOcclusionStateNotification) { $0.visible = Self.hasVisibleWindow }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.displayAsleep = true }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.displayAsleep = false }
        #else
        observe(.default, UIApplication.didEnterBackgroundNotification) { $0.visible = false }
        observe(.default, UIApplication.willEnterForegroundNotification) { $0.visible = true }
        #endif
        network.pathUpdateHandler = { [weak self] path in
            let online = path.status != .unsatisfied
            MainActor.assumeIsolated {
                guard let self else { return }
                var next = self.conditions
                next.online = online
                self.set(next)
            }
        }
        network.start(queue: .main)
    }

    #if os(macOS)
    /// A titled window that is not wholly covered: a menu bar item is a window too, and always on screen, so it does not count.
    private static var hasVisibleWindow: Bool {
        NSApp?.windows.contains { $0.styleMask.contains(.titled) && $0.occlusionState.contains(.visible) } ?? false
    }
    #endif

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor @Sendable (inout Conditions) -> Void) {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            // Posted on the main queue; the power state notification can come from another thread first.
            MainActor.assumeIsolated {
                guard let self else { return }
                var next = self.conditions
                change(&next)
                self.set(next)
            }
        })
    }

    func set(_ next: Conditions) {
        guard next != conditions else { return }
        conditions = next
        for continuation in waiting.values { continuation.yield() }
    }

    /// Runs `work` now and then at the pace the conditions call for, until the calling task is cancelled. Coming back on screen
    /// runs it at once if it is overdue.
    public func every(_ pace: Pace, _ work: @MainActor () async -> Void) async {
        await run(pace, upTo: .zero) {
            await work()
            return true
        }
    }

    /// `every`, for work that has just been done or is read elsewhere when it first appears: the first turn is let go, and `work`
    /// runs a whole interval later. Off screen with no `hidden` pace there is no first turn to let go, so coming back runs it at once.
    public func repeating(_ pace: Pace, _ work: @MainActor () async -> Void) async {
        var skip = pace.interval(in: conditions) != nil
        await every(pace) {
            if skip { skip = false } else { await work() }
        }
    }

    /// `every`, for work that can fail: `work` returns false when it did, and each failure in a row doubles the wait, up to
    /// `longest`. A success, coming back on screen or coming back online returns to the pace.
    ///
    ///     await Power.shared.every(Pace(onScreen: .seconds(60), needsNetwork: true), backingOffTo: .seconds(900)) { await reload() }
    public func every(_ pace: Pace, backingOffTo longest: Duration, _ work: @MainActor () async -> Bool) async {
        await run(pace, upTo: longest, work)
    }

    private func run(_ pace: Pace, upTo longest: Duration, _ work: @MainActor () async -> Bool) async {
        let clock = ContinuousClock()
        var last: ContinuousClock.Instant?
        var failures = 0
        var seen = conditions
        while !Task.isCancelled {
            if conditions.onScreen && !seen.onScreen || conditions.online && !seen.online { failures = 0 }
            seen = conditions
            let interval = pace.interval(in: conditions, failures: failures, upTo: longest)
            if let last {
                guard let interval else {
                    await pause(nil)
                    continue
                }
                let remaining = interval - last.duration(to: clock.now)
                if remaining > .zero {
                    await pause(remaining)
                    continue
                }
            } else if interval == nil {
                await pause(nil)
                continue
            }
            failures = await work() ? 0 : failures + 1
            last = clock.now
        }
    }

    /// Returns after `duration`, when the conditions change, or when the task is cancelled.
    private func pause(_ duration: Duration?) async {
        let id = UUID()
        let (changes, continuation) = AsyncStream.makeStream(of: Void.self)
        waiting[id] = continuation
        defer { waiting[id] = nil }
        let timer = duration.map { duration in
            Task {
                guard (try? await Task.sleep(for: duration, tolerance: duration / 10)) != nil else { return }
                continuation.yield()
            }
        }
        defer { timer?.cancel() }
        for await _ in changes { return }
    }
}
