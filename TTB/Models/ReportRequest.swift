import Foundation

/// The content the report sheet is open for, with the text the user saw.
struct ReportRequest: Identifiable, Equatable {
    let content: ReportedContent
    let shownText: String

    var id: ReportedContent { content }
}
