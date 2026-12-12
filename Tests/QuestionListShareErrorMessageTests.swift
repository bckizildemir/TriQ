import Foundation
import Testing
@testable import TTB

/// The receiver's app text is Turkish, so a raw server, App Check or offline sentence (English, or a
/// bare code such as "UNAVAILABLE") must never reach the screen: each maps to a catalog sentence.
/// Expected texts come from the catalog, so the tests hold in any run language.
struct QuestionListShareErrorMessageTests {
    private static let appCheckError = NSError(
        domain: "com.firebase.appCheck",
        code: 2,
        userInfo: [NSLocalizedDescriptionKey: "App Check token could not be fetched."]
    )
    private static let functionsUnavailable = NSError(
        domain: "com.firebase.functions",
        code: 14,
        userInfo: [NSLocalizedDescriptionKey: "UNAVAILABLE"]
    )
    private static let firestoreOffline = NSError(
        domain: "FIRFirestoreErrorDomain",
        code: 14,
        userInfo: [NSLocalizedDescriptionKey: "Failed to get document because the client is offline."]
    )
    private static let internalError = NSError(
        domain: "com.firebase.functions",
        code: 13,
        userInfo: [NSLocalizedDescriptionKey: "INTERNAL"]
    )

    @Test func anAppCheckFailureHasItsOwnSentence() {
        #expect(
            QuestionListShareService.userFacingMessage(for: Self.appCheckError)
                == String(localized: "listShare.error.appCheck")
        )
    }

    @Test(arguments: [functionsUnavailable, firestoreOffline])
    func anUnreachableServerSaysTheConnectionFailed(error: NSError) {
        #expect(
            QuestionListShareService.userFacingMessage(for: error)
                == String(localized: "listShare.error.network")
        )
    }

    @Test func anUnknownRawErrorBecomesAPlainSentenceNotItsEnglishText() {
        let message = QuestionListShareService.userFacingMessage(for: Self.internalError)

        #expect(message == String(localized: "listShare.error.generic"))
        #expect(message != "INTERNAL")
    }

    @Test func theLocalFixtureErrorIsAlsoFromTheCatalog() {
        #expect(
            QuestionListShareService.userFacingMessage(for: QuestionListShareService.ShareError.localShareUnavailable)
                == String(localized: "listShare.error.localUnavailable")
        )
    }
}
