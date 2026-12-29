/// What decides how often repeating work should run.
public struct Conditions: Equatable, Sendable {
    /// Some window of the app can be seen (on an iPhone or iPad, the app is not in the background).
    public var visible: Bool
    public var displayAsleep: Bool
    public var lowPower: Bool
    /// There is a network path.
    public var online: Bool

    public init(visible: Bool = true, displayAsleep: Bool = false, lowPower: Bool = false, online: Bool = true) {
        self.visible = visible
        self.displayAsleep = displayAsleep
        self.lowPower = lowPower
        self.online = online
    }

    /// Someone could be looking.
    public var onScreen: Bool { visible && !displayAsleep }
}

/// How often something repeats.
public struct Pace: Equatable, Sendable {
    public var onScreen: Duration
    /// While nobody can see the app; nil stops until somebody can.
    public var hidden: Duration?
    /// The shortest wait in Low Power Mode; nil doubles the one that would apply.
    public var lowPower: Duration?
    /// Stops while offline. Leave off for work that does not leave the device.
    public var needsNetwork: Bool

    public init(onScreen: Duration, hidden: Duration? = nil, lowPower: Duration? = nil, needsNetwork: Bool = false) {
        self.onScreen = onScreen
        self.hidden = hidden
        self.lowPower = lowPower
        self.needsNetwork = needsNetwork
    }

    /// The wait that applies now, or nil for none until the conditions change.
    public func interval(in conditions: Conditions) -> Duration? {
        if needsNetwork, !conditions.online { return nil }
        guard let base = conditions.onScreen ? onScreen : hidden else { return nil }
        guard conditions.lowPower else { return base }
        return max(base, lowPower ?? base * 2)
    }

    /// `interval`, doubled for each failure in a row, up to `longest` (never shorter than the interval itself).
    func interval(in conditions: Conditions, failures: Int, upTo longest: Duration) -> Duration? {
        guard let interval = interval(in: conditions) else { return nil }
        var wait = interval
        for _ in 0..<failures where wait < longest { wait = wait * 2 }
        return max(interval, min(wait, longest))
    }
}
