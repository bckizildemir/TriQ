import Foundation

@MainActor
extension ContentSafetyStore? {
    /// A screen outside `appEnvironment(_:)`, such as a preview, has no store and hides nothing.
    func visible(_ questions: [Question]) -> [Question] {
        self?.visible(questions) ?? questions
    }
}
