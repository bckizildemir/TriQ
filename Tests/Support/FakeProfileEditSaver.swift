import UIKit
@testable import TTB

/// Records what Edit Profile saves. Each entry in `commitErrors` fails one username write.
@MainActor
final class FakeProfileEditSaver: ProfileEditSaving {
    private(set) var committedUsernames: [String] = []
    private(set) var uploadedPhotos: [UIImage] = []
    var commitErrors: [any Error] = []
    var uploadErrors: [any Error] = []

    func commitUsername(_ username: String, userId: String, renamesQuestions: Bool) async throws {
        if !commitErrors.isEmpty { throw commitErrors.removeFirst() }
        committedUsernames.append(username)
    }

    func uploadPhoto(_ image: UIImage, userId: String) async throws -> String {
        if !uploadErrors.isEmpty { throw uploadErrors.removeFirst() }
        uploadedPhotos.append(image)
        return "https://example.com/\(userId).jpg"
    }
}
