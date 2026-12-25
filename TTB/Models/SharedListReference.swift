import Foundation

/// How the user reached a shared question list: a recipient knows its id, a link preview only its code.
enum SharedListReference: Equatable {
    case accepted(id: String)
    case preview(code: String)
}
