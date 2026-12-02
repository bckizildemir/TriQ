import Foundation

struct QuestionListShareActivityPayload: Identifiable, Equatable {
    /// The localized sentence only. It never contains the link: the link is `url`, a separate item.
    let text: String
    let url: URL

    var id: String {
        "\(url.absoluteString)#\(text)"
    }

    var activityItems: [Any] {
        [text, url]
    }

    /// The sentence is looked up in the sender's language (the plural form of the count is in the
    /// catalog). The link is not part of it: the activity sheet and `ShareLink` both receive the link
    /// as its own item, so a receiving app shows it once.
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
        return QuestionListShareActivityPayload(text: sentence, url: url)
    }
}
