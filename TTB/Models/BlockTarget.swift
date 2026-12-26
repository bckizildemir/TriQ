import Foundation

/// Whose content to stop seeing. The app names the content, not the person.
///
/// There is no case for an answer: equal answers are counted together, so an answer has no
/// single author to block.
enum BlockTarget: Equatable {
    case questionAuthor(questionID: String)
    case shareOwner(SharedListReference)
}
