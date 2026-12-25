import Foundation

/// Keeps old answers that the user-answers listener delivers off the card.
///
/// The listener delivers all answers whenever one changes. The answer to a question this device has
/// just saved can then still be the one from before that save. On the card it would become what the
/// next editor opens with, and the next save would write it over the newer answer.
///
/// Everything that is not known to be old is taken, so an edit from another device gets through.
struct AnswerSnapshotFilter {
    /// What one answer says. Attributions follow the URL, and the server may drop fields from them.
    private struct Content: Hashable {
        let texts: [String]
        let urls: [String?]

        init(_ answer: NormalizedAnswer) {
            texts = answer.texts
            urls = answer.urls
        }

        init(_ answer: UserAnswer) {
            self.init(NormalizedAnswer(answer))
        }
    }

    /// This device's writes to one question since the last delivery that was taken for it.
    private struct Writes {
        var earlier: Set<Content> = []
        var last: Content
        var lastStoredAt: Date
    }

    /// How much later than the last write an answer can be dated and still be an earlier write: the
    /// date comes from the server's clock. Beyond it, the same content is a new edit.
    private static let clockTolerance: TimeInterval = 60

    /// The last delivery, without the answers that were held back. `nil` before the first one.
    private var taken: [String: UserAnswer]?

    /// Questions whose card may differ from the server after a failed write, so that even an
    /// unchanged answer is worth taking.
    private var doubtful: Set<String> = []

    private var writes: [String: Writes] = [:]

    /// What the cards show after a delivery, given what they show now.
    mutating func merge(_ delivered: [String: UserAnswer], into shown: [String: UserAnswer]) -> [String: UserAnswer] {
        var result = delivered
        var nowTaken = delivered
        for questionId in Set(delivered.keys).union(shown.keys) {
            if isOld(delivered[questionId], for: questionId) {
                result[questionId] = shown[questionId]
                nowTaken[questionId] = taken?[questionId]
            } else {
                writes[questionId] = nil
                doubtful.remove(questionId)
            }
        }
        taken = nowTaken
        return result
    }

    mutating func didStore(_ answer: NormalizedAnswer, for questionId: String) {
        let content = Content(answer)
        if var known = writes[questionId] {
            known.earlier.insert(known.last)
            known.last = content
            known.lastStoredAt = Date()
            writes[questionId] = known
        } else if taken?[questionId].map(Content.init) != content {
            // Otherwise the delivery of this write came before its reply: nothing older can follow.
            writes[questionId] = Writes(last: content, lastStoredAt: Date())
        }
    }

    mutating func didFailToStore(for questionId: String) {
        // With a write still to be delivered, what was taken before it is old, whatever failed since.
        if writes[questionId] == nil { doubtful.insert(questionId) }
    }

    private func isOld(_ answer: UserAnswer?, for questionId: String) -> Bool {
        if isUnchanged(answer, for: questionId) { return true }
        guard let answer, let known = writes[questionId] else { return false }

        let content = Content(answer)
        return content != known.last
            && known.earlier.contains(content)
            && answer.answeredAt <= known.lastStoredAt.addingTimeInterval(Self.clockTolerance)
    }

    /// Whether the server's answer is the one taken before. The card is then right already, or ahead.
    private func isUnchanged(_ answer: UserAnswer?, for questionId: String) -> Bool {
        guard let taken, !doubtful.contains(questionId) else { return false }

        switch (taken[questionId], answer) {
        case (nil, nil):
            return true
        case let (before?, now?):
            return before.answeredAt == now.answeredAt && Content(before) == Content(now)
        default:
            return false
        }
    }
}
