/// What decides how often repeating work should run.
public struct Conditions: Equatable, Sendable {
    /// Some window of the app can be seen (on an iPhone or iPad, the app is not in the background).
    public var visible: Bool
    public var displayAsleep: Bool
    public var lowPower: Bool

    public init(visible: Bool = true, displayAsleep: Bool = false, lowPower: Bool = false) {
        self.visible = visible
        self.displayAsleep = displayAsleep
        self.lowPower = lowPower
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

    public init(onScreen: Duration, hidden: Duration? = nil, lowPower: Duration? = nil) {
        self.onScreen = onScreen
        self.hidden = hidden
        self.lowPower = lowPower
    }

    /// The wait that applies now, or nil for none until the conditions change.
    public func interval(in conditions: Conditions) -> Duration? {
        guard let base = conditions.onScreen ? onScreen : hidden else { return nil }
        guard conditions.lowPower else { return base }
        return max(base, lowPower ?? base * 2)
    }
}
