import Foundation

/// Content another user wrote, named the way the server finds it.
enum ReportedContent: Equatable {
    case question(id: String)
    /// `text` is the answer exactly as `Question.answerStats` holds it. The server looks it up by
    /// that text, so a trimmed copy is not found.
    case answer(questionID: String, text: String)
    case share(SharedListReference)
}
