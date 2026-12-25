import Foundation

/// Why a user reports content. The raw values are the ones `functions/contentReports.js` accepts.
enum ContentReportReason: String, CaseIterable, Identifiable {
    case hate
    case harassment
    case sexual
    case violence
    case selfHarm
    case spam
    case other

    var id: Self { self }
}

/// How the user reached a shared question list: a recipient knows its id, a link preview only its code.
enum SharedListReference: Equatable {
    case accepted(id: String)
    case preview(code: String)
}

/// Content another user wrote, named the way the server finds it.
enum ReportedContent: Equatable {
    case question(id: String)
    /// `text` is the answer exactly as `Question.answerStats` holds it. The server looks it up by
    /// that text, so a trimmed copy is not found.
    case answer(questionID: String, text: String)
    case share(SharedListReference)
}

/// Whose content to stop seeing. The app names the content, not the person.
///
/// There is no case for an answer: equal answers are counted together, so an answer has no
/// single author to block.
enum BlockTarget: Equatable {
    case questionAuthor(questionID: String)
    case shareOwner(SharedListReference)
}
