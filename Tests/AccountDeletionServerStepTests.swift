import Foundation
import Testing
import UIKit
@testable import TTB

/// Account deletion runs in one server callable that deletes the data and then the Auth user; the
/// client only signs out after it succeeds (TriQ#88). These cover what happens around that
/// callable with a mock in its place.
@Suite(.timeLimit(.minutes(1)))
struct AccountDeletionServerStepTests {
    private static let downloadURL =
        "https://firebasestorage.googleapis.com/v0/b/test/o/profiles%2Fanon-1%2Fprofile.jpg?alt=media&token=t"

    private static func anonymousService(
        operations: MockAccountDeletionOperations,
        imageService: ImageService = ImageService()
    ) -> AccountDeletionService {
        AccountDeletionService(
            operations: operations,
            auth: MockAccountDeletionAuth(
                currentUserValue: MockAccountDeletionUser(uid: "anon-1", isAnonymous: true, email: nil)
            ),
            imageService: imageService
        )
    }

    @Test func callableFailureKeepsTheSession() async {
        let operations = MockAccountDeletionOperations()
        operations.failures["deleteAccountData"] = AccountDeletionError.dataDeletionFailed
        let service = Self.anonymousService(operations: operations)

        await #expect(throws: AccountDeletionError.dataDeletionFailed) {
            try await service.deleteCurrentAccount(password: nil)
        }

        #expect(operations.callLog == ["deleteAccountData"])
    }

    @Test func retryAfterAFailureRunsTheCallableAgainAndSignsOut() async throws {
        let operations = MockAccountDeletionOperations()
        operations.failures["deleteAccountData"] = AccountDeletionError.dataDeletionFailed
        let service = Self.anonymousService(operations: operations)
        _ = try? await service.deleteCurrentAccount(password: nil)

        operations.failures = [:]
        try await service.deleteCurrentAccount(password: nil)

        #expect(operations.callLog == [
            "deleteAccountData",
            "deleteAccountData",
            "deleteLocalProfileImage",
            "signOut",
        ])
    }

    /// The server deletes the photo from Storage, so the in-memory copy under its download URL
    /// must go too (#85).
    @Test func successEvictsTheCachedProfilePhoto() async throws {
        let operations = MockAccountDeletionOperations()
        operations.summary = AccountDeletionSummary(profileImageURL: Self.downloadURL)
        let imageService = ImageService()
        await imageService.cacheImage(Self.solidImage(), for: Self.downloadURL)
        let service = Self.anonymousService(operations: operations, imageService: imageService)

        try await service.deleteCurrentAccount(password: nil)

        #expect(await imageService.cachedImage(for: Self.downloadURL) == nil)
    }

    @Test func failureKeepsTheCachedProfilePhoto() async {
        let operations = MockAccountDeletionOperations()
        operations.summary = AccountDeletionSummary(profileImageURL: Self.downloadURL)
        operations.failures["deleteAccountData"] = AccountDeletionError.dataDeletionFailed
        let imageService = ImageService()
        await imageService.cacheImage(Self.solidImage(), for: Self.downloadURL)
        let service = Self.anonymousService(operations: operations, imageService: imageService)

        _ = try? await service.deleteCurrentAccount(password: nil)

        #expect(await imageService.cachedImage(for: Self.downloadURL) != nil)
    }

    /// A guest has no way to sign in again: signing out loses the uid, and with it the retry.
    @Test func refusedDeletionAsksAGuestToTryAgainHere() async {
        let operations = MockAccountDeletionOperations()
        operations.failures["deleteAccountData"] = AccountDeletionError.sessionExpired
        let service = Self.anonymousService(operations: operations)

        await #expect(throws: AccountDeletionError.dataDeletionFailed) {
            try await service.deleteCurrentAccount(password: nil)
        }

        #expect(operations.callLog == ["deleteAccountData"])
    }

    @Test func refusedDeletionAsksAPermanentAccountToSignInAgain() async {
        let operations = MockAccountDeletionOperations()
        operations.failures["deleteAccountData"] = AccountDeletionError.sessionExpired
        let service = AccountDeletionService(
            operations: operations,
            auth: MockAccountDeletionAuth(
                currentUserValue: MockAccountDeletionUser(uid: "u1", isAnonymous: false, email: "u1@example.com")
            )
        )

        await #expect(throws: AccountDeletionError.sessionExpired) {
            try await service.deleteCurrentAccount(password: "secret")
        }

        #expect(operations.callLog == ["reauthenticate", "deleteAccountData"])
    }

    @Test(arguments: [
        ("en", "profile.deleteAccount.failed.message", "Couldn't delete your account. Try again."),
        ("tr", "profile.deleteAccount.failed.message", "Hesabın silinemedi. Tekrar dene."),
        ("en", "safety.error.notSignedIn", "Sign in again, then try once more."),
        ("tr", "safety.error.notSignedIn", "Yeniden giriş yapıp tekrar dene."),
    ])
    func refusedDeletionTexts(language: String, key: String, expected: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))

        #expect(bundle.localizedString(forKey: key, value: nil, table: nil) == expected)
    }

    private static func solidImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }
}
