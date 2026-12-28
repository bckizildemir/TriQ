import Testing
@testable import TTB

struct HurriedTapFilterTests {
    private static let opening = ContinuousClock.now

    @Test func theTapsOfAHurriedFingerNeverCount() {
        var filter = HurriedTapFilter(screenAppearedAt: Self.opening)

        let accepted = stride(from: 200, through: 6000, by: 400).filter {
            filter.accepts(tapAt: Self.opening + .milliseconds($0))
        }

        #expect(accepted.isEmpty)
    }

    @Test func aTapAfterReadingCounts() {
        var filter = HurriedTapFilter(screenAppearedAt: Self.opening)

        let afterReading = filter.accepts(tapAt: Self.opening + .seconds(3))

        #expect(afterReading)
    }

    @Test func aHurriedTapDoesNotSpoilALaterChoice() {
        var filter = HurriedTapFilter(screenAppearedAt: Self.opening)

        let accepted = [300, 1200, 2300].map { filter.accepts(tapAt: Self.opening + .milliseconds($0)) }

        #expect(accepted == [false, false, true])
    }
}
