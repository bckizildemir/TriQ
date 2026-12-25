import FirebaseFirestore
import SwiftUI

/// The writes behind "save" in Edit Profile, after the username claim. `ProfileModel` owns the
/// rules; this seam is what tests fake.
@MainActor
protocol ProfileEditSaving: Sendable {
    /// Writes the username to the profile and, when `renamesQuestions` is true, to the questions
    /// the user created.
    func commitUsername(_ username: String, userId: String, renamesQuestions: Bool) async throws

    /// Uploads the photo, stores its download URL on the profile, and returns the URL.
    func uploadPhoto(_ image: UIImage, userId: String) async throws -> String
}

/// The live adapter. Its SDK calls run in no test; `authoredQuestions(in:)` holds its logic.
struct LiveProfileEditSaver: ProfileEditSaving {
    /// A batch takes 500 writes and the profile is one of them.
    static let maxRenamedQuestions = 499

    func commitUsername(_ username: String, userId: String, renamesQuestions: Bool) async throws {
        let db = Firestore.firestore()
        let batch = db.batch()
        batch.updateData([
            "username": username,
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: db.collection("users").document(userId))

        if renamesQuestions {
            let created = try await db.collection("questions")
                .whereField("createdBy", isEqualTo: userId)
                .getDocuments()
            let questionIDs = try Self.authoredQuestions(
                in: created.documents.map { (id: $0.documentID, source: $0.data()["source"] as? String) }
            )
            for questionID in questionIDs {
                batch.updateData(
                    ["creatorUsername": username],
                    forDocument: db.collection("questions").document(questionID)
                )
            }
        }

        try await batch.commit()
    }

    func uploadPhoto(_ image: UIImage, userId: String) async throws -> String {
        let downloadURL = try await ImageService.shared.uploadProfileImage(image)
        // Persist the download URL so other devices can load it.
        try await Firestore.firestore().collection("users").document(userId).updateData([
            "profileImageURL": downloadURL,
            "hasProfilePicture": true,
            "updatedAt": FieldValue.serverTimestamp(),
        ])
        return downloadURL
    }

    /// The questions that show the user's name. An official question an admin added belongs to the app.
    static func authoredQuestions(in questions: [(id: String, source: String?)]) throws -> [String] {
        let authored = questions
            .filter { $0.source == QuestionSource.userCreated.rawValue }
            .map(\.id)
        guard authored.count <= maxRenamedQuestions else {
            throw ProfileModelError.creatorAttributionBatchTooLarge
        }
        return authored
    }
}
