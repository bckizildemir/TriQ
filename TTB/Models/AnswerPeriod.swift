import Foundation

/// The day or week an answer count belongs to. The server starts a count over only at the next answer,
/// so a count of an earlier period is still stored and has to show as 0 (#264).
///
/// The rule is `updatedPeriodCounts` in `functions/questionMutations.js`: UTC days, weeks from Monday.
enum AnswerPeriod {
    case day
    case week

    func current(_ count: Int, lastAnswered: Date?, now: Date = Date()) -> Int {
        guard let lastAnswered, number(of: lastAnswered) == number(of: now) else { return 0 }
        return count
    }

    private func number(of date: Date) -> Int {
        let day = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
        return switch self {
        case .day: day
        // Day 0, 1970-01-01, was a Thursday.
        case .week: (day + 3) / 7
        }
    }
}
