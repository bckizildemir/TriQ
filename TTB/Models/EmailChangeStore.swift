import Foundation
import Observation

/// Changes the account email without breaking sign-in (#262).
///
/// Username sign-in resolves the username to the email stored on the server and then signs in to
/// Firebase Auth with it, so the stored email must always be the one Auth has. This store therefore
/// never writes the new email to the profile when the user asks for it. It re-authenticates, asks
/// Auth to mail a verification link (Auth switches only after the user opens it), and shows
/// the pending email. The old email keeps working for both sign-in paths in the meantime. Once Auth reports
/// the new email, `syncStoredEmailIfNeeded` writes it to the profile and the registry.
@MainActor
@Observable
final class EmailChangeStore {
    enum State: Equatable {
        case idle
        /// Re-authenticating and asking Auth to mail the link.
        case sending
        case failed(EmailChangeFailure)
    }

    private(set) var state: State = .idle

    /// The email a verification link went to, while the user has not confirmed it. Auth still has
    /// the old email. Kept apart from `state`, so a failed second request does not hide it.
    private(set) var pendingEmail: String?

    @ObservationIgnored private let changer: any ProfileEmailChanging

    @ObservationIgnored private let marker: EmailChangeMarker

    /// Goes up when the signed-in user changes, so a late answer does not reach the next user.
    @ObservationIgnored private var userGeneration = 0
    @ObservationIgnored private var requestCount = 0

    init(
        changer: any ProfileEmailChanging,
        marker: EmailChangeMarker
    ) {
        self.changer = changer
        self.marker = marker
    }

    var isSending: Bool { state == .sending }

    /// Asks Auth to change the email to `newEmail` after the user confirms it from the inbox.
    /// Writes nothing to Firestore.
    func requestChange(to newEmail: String, password: String, currentEmail: String) async {
        guard !isSending else { return }
        let trimmedEmail = newEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedEmail.contains("@") else {
            state = .failed(.invalidEmail)
            return
        }
        guard trimmedEmail.caseInsensitiveCompare(currentEmail) != .orderedSame else {
            state = .failed(.sameEmail)
            return
        }
        guard changer.authEmail() != nil else {
            state = .failed(.notAvailable)
            return
        }

        state = .sending
        let generation = userGeneration
        do {
            try await changer.reauthenticate(password: password)
            guard generation == userGeneration else { return }
            let requesterId = try await changer.sendVerification(beforeUpdatingEmail: trimmedEmail)
            marker.request(by: requesterId)
            requestCount += 1
            guard generation == userGeneration else { return }
            pendingEmail = trimmedEmail
            state = .idle
        } catch {
            guard generation == userGeneration else { return }
            state = .failed(EmailChangeFailure(error: error))
        }
    }

    /// Brings the stored email in line with Auth. Run after the profile loads, which covers a
    /// launch, a sign-in and each time Profile opens.
    ///
    /// - Returns: the email written, or `nil` when nothing changed or the write failed. A failed
    ///   write is not shown: the next profile load tries again, and the old email still works.
    ///
    /// The write sends the username to the server, which re-registers it. A save of a new username
    /// during the reload would then be undone, so `currentUsername` is read before the reload and
    /// again after it, and the write is skipped unless both reads return the same non-empty name.
    ///
    /// - Parameters:
    ///   - userId: the user the sync is for; the changer refuses to run for anyone else.
    ///   - currentUsername: the username to write now, or `nil` when the sync no longer applies
    ///     (another user, an edited email, a save in flight).
    func syncStoredEmailIfNeeded(
        userId: String,
        storedEmail: String,
        currentUsername: @MainActor () -> String?
    ) async -> String? {
        guard !isSending, let username = currentUsername(), !username.isEmpty else { return nil }
        guard let authEmail = try? await changer.reloadedAuthEmail(forUserId: userId),
              !authEmail.isEmpty,
              authEmail.caseInsensitiveCompare(storedEmail) != .orderedSame
        else { return nil }
        // The reload suspended: the user may have switched, edited or saved a new username meanwhile.
        guard currentUsername() == username else { return nil }

        let requestsBefore = requestCount
        do {
            try await changer.writeStoredEmail(userId: userId, username: username, email: authEmail)
        } catch {
            return nil
        }
        // A link to another address, asked for meanwhile, still works.
        guard requestsBefore == requestCount else { return authEmail }
        if let pendingEmail, pendingEmail.caseInsensitiveCompare(authEmail) != .orderedSame {
            return authEmail
        }
        marker.finish(by: userId)
        pendingEmail = nil
        return authEmail
    }

    func isChangeRequested(by userId: String) -> Bool {
        marker.isRequested(by: userId)
    }

    func signedOutByHand() {
        marker.signedOutByHand()
    }

    /// Clears the state when the signed-in user changes, so the next user sees no stale banner.
    func reset() {
        userGeneration += 1
        state = .idle
        pendingEmail = nil
    }

    /// Clears an error the user has read; keeps the pending email.
    func dismissFailure() {
        if case .failed = state {
            state = .idle
        }
    }
}
