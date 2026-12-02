import Foundation

struct QuestionListShareActivityPayload: Identifiable, Equatable {
    let text: String
    let url: URL

    var id: String {
        "\(url.absoluteString)#\(text)"
    }

    var activityItems: [Any] {
        [text, url]
    }

    /// The sentence is looked up in the sender's language (the plural form of the count is in the
    /// catalog); the link goes on its own line outside the localized part.
    static func make(
        senderDisplayName: String,
        listName: String,
        questionCount: Int,
        url: URL
    ) -> QuestionListShareActivityPayload {
        let senderHandle = UserHandleFormatter.handle(senderDisplayName)
        let sentence = String(
            localized: "\(senderHandle) shared \"\(listName)\" with \(questionCount) questions on TriQ."
        )
        let text = "\(sentence)\n\(url.absoluteString)"
        return QuestionListShareActivityPayload(text: text, url: url)
    }
}
