import FirebaseFirestore
import Foundation

/// Reads the signed-in user's `users/{userId}` document. `ProfileModel` owns what the fields mean;
/// this seam is what tests fake, so a document that appears late can be tested without Firebase.
@MainActor
protocol ProfileDocumentReading: Sendable {
    /// The document's data, or `nil` when it does not exist (yet).
    func userDocument(userId: String) async throws -> [String: Any]?
}

/// The live adapter. It only forwards to the SDK.
struct LiveProfileDocumentReader: ProfileDocumentReading {
    func userDocument(userId: String) async throws -> [String: Any]? {
        try await Firestore.firestore().collection("users").document(userId).getDocument().data()
    }
}
