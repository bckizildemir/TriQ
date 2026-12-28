/// Tells a chosen tap from one that was meant for the screen before: a finger that is still tapping
/// when a new screen opens lands on its buttons. A tap counts after a quiet second.
struct HurriedTapFilter {
    static let quietTime: Duration = .seconds(1)

    private var quietSince: ContinuousClock.Instant

    init(screenAppearedAt now: ContinuousClock.Instant) {
        quietSince = now
    }

    mutating func accepts(tapAt now: ContinuousClock.Instant) -> Bool {
        defer { quietSince = now }
        return now - quietSince >= Self.quietTime
    }
}
