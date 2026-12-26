import Foundation
import Observation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Whether anyone can see the app and whether the device is saving power, and repeating work paced by that.
///
///     await Power.shared.every(Pace(onScreen: .seconds(60), hidden: .seconds(600))) { await reload() }
@MainActor @Observable
public final class Power {
    public static let shared = Power()

    public private(set) var conditions = Conditions()
    @ObservationIgnored private var waiting: [UUID: AsyncStream<Void>.Continuation] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    public var isLowPower: Bool { conditions.lowPower }
    public var isOnScreen: Bool { conditions.onScreen }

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
        let clock = ContinuousClock()
        var last: ContinuousClock.Instant?
        while !Task.isCancelled {
            let interval = pace.interval(in: conditions)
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
            await work()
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
