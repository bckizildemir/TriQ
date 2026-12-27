import FirebaseFirestore
import Foundation
import Testing
@testable import TTB

/// #264: Profile's "Today" and "This Week" must not show an earlier period's count.
@MainActor
struct AnswerPeriodTests {
    /// The same cases as `updatedPeriodCounts` in `functions/questionMutations.test.js`.
    /// 2026-12-28 is a Monday.
    @Test(arguments: [
        ("2026-12-28T00:00:00Z", "2026-12-28T23:59:59Z", 4, 7),
        ("2026-12-28T23:59:59Z", "2026-12-29T00:00:00Z", 0, 7),
        ("2026-12-28T12:00:00Z", "2027-01-03T23:59:59Z", 0, 7),
        ("2026-12-27T23:59:59Z", "2026-12-28T00:00:00Z", 0, 0),
        ("2026-12-21T12:00:00Z", "2026-12-28T12:00:00Z", 0, 0)
    ])
    func aCountShowsOnlyInItsOwnPeriod(last: String, now: String, day: Int, week: Int) throws {
        let last = try Date(last, strategy: .iso8601)
        let now = try Date(now, strategy: .iso8601)

        #expect(AnswerPeriod.day.current(4, lastAnswered: last, now: now) == day)
        #expect(AnswerPeriod.week.current(7, lastAnswered: last, now: now) == week)
    }

    @Test func profileShowsNothingForAnAnswerOfAnEarlierWeek() async {
        let statistics = await loadedStatistics(lastAnswered: Date(timeIntervalSinceNow: -8 * 86_400))

        #expect(statistics.daily == 0)
        #expect(statistics.weekly == 0)
        #expect(statistics.total == 9)
    }

    @Test func profileShowsTheCountsOfAnAnswerOfToday() async {
        let statistics = await loadedStatistics(lastAnswered: Date())

        #expect(statistics.daily == 4)
        #expect(statistics.weekly == 7)
        #expect(statistics.total == 9)
    }

    @Test func aScreenLeftOpenStartsTheCountsOverWhenTheAppReturns() async {
        let model = await loadedModel(lastAnswered: Date())

        model.startFinishedPeriodsOver(now: Date(timeIntervalSinceNow: 8 * 86_400))

        #expect(model.statistics.daily == 0)
        #expect(model.statistics.weekly == 0)
        #expect(model.statistics.total == 9)
    }

    private func loadedStatistics(lastAnswered: Date) async -> ProfileModel.Statistics {
        await loadedModel(lastAnswered: lastAnswered).statistics
    }

    private func loadedModel(lastAnswered: Date) async -> ProfileModel {
        let reader = FakeProfileDocumentReader(document: [
            "dailyAnswers": 4,
            "weeklyAnswers": 7,
            "totalAnswered": 9,
            "lastAnsweredDate": Timestamp(date: lastAnswered)
        ])
        let model = ProfileModel(userId: "user-1", startsAuthListener: false, documentReader: reader)
        await model.loadStatistics()
        return model
    }
}
