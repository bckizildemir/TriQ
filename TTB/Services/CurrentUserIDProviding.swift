import FirebaseAuth

/// Who is signed in right now, read at call time. `QuestionModel` takes one so a test can stand in
/// for Firebase and change the user between two reads.
nonisolated protocol CurrentUserIDProviding: Sendable {
    var currentUserID: String? { get }
}

/// Reads `Auth.auth().currentUser?.uid` on every call and keeps nothing: Firebase switches
/// `currentUser` before the auth listener's event reaches the main actor, and the answer save
/// has to see that switch at once.
nonisolated struct FirebaseCurrentUserIDProvider: CurrentUserIDProviding {
    var currentUserID: String? {
        Auth.auth().currentUser?.uid
    }
}
