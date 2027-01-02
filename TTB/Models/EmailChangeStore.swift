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

    @ObservationIgnored private var userGeneration = 0
    @ObservationIgnored private var requestCount = 0

    private struct SyncKey: Hashable {
        let generation: Int
        let userId: String
        let username: String
    }

    @ObservationIgnored private var syncing: Set<SyncKey> = []
    private struct RegistryRetry: Equatable {
        let userId: String
        let username: String
        let email: String
    }

    private var registryRetry: RegistryRetry?

    func registryRetryEmail(for userId: String) -> String? {
        guard registryRetry?.userId == userId else { return nil }
        return registryRetry?.email
    }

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
            let requesterId = try await changer.reauthenticate(password: password)
            guard generation == userGeneration else { return }
            let session = marker.sessionID
            marker.willRequest(trimmedEmail, by: requesterId)
            do {
                try await changer.sendVerification(beforeUpdatingEmail: trimmedEmail, forUserId: requesterId)
            } catch {
                marker.requestFailed(trimmedEmail, by: requesterId)
                throw error
            }
            marker.request(trimmedEmail, by: requesterId, session: session)
            guard generation == userGeneration else { return }
            requestCount += 1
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
    /// - Returns: the Auth-confirmed email, independent of registry availability, or `nil` for a stale or unchanged refresh.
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
        confirmed: @MainActor (String) -> Void = { _ in },
        currentUsername: @MainActor () -> String?
    ) async -> String? {
        guard !isSending, let username = currentUsername(), !username.isEmpty else { return nil }
        let key = SyncKey(generation: userGeneration, userId: userId, username: username)
        guard syncing.insert(key).inserted else { return nil }
        defer { syncing.remove(key) }
        let requestsBefore = requestCount
        guard let authEmail = try? await changer.reloadedAuthEmail(forUserId: userId),
              !authEmail.isEmpty, key.generation == userGeneration, currentUsername() == username
        else { return nil }

        let completesRequest = requestsBefore == requestCount
            && (pendingEmail == nil || pendingEmail?.caseInsensitiveCompare(authEmail) == .orderedSame)
        if completesRequest { pendingEmail = nil }
        let isStored = authEmail.caseInsensitiveCompare(storedEmail) == .orderedSame
        guard !isStored || registryRetryEmail(for: userId) != nil else {
            // Another device saved the new email first.
            if completesRequest { marker.finish(by: userId, changedTo: authEmail) }
            return nil
        }

        confirmed(authEmail)
        let retry = RegistryRetry(userId: userId, username: username, email: authEmail)
        registryRetry = retry
        do {
            try await changer.writeStoredEmail(userId: userId, username: username, email: authEmail)
        } catch {
            return key.generation == userGeneration ? authEmail : nil
        }
        guard key.generation == userGeneration else { return nil }
        if registryRetry == retry { registryRetry = nil }
        // Not before the write: its token refresh can end the session, and the sign-in screen must explain that.
        if completesRequest, requestsBefore == requestCount { marker.finish(by: userId, changedTo: authEmail) }
        return authEmail
    }

    func isChangeRequested(by userId: String) -> Bool {
        registryRetryEmail(for: userId) != nil || marker.isRequested(by: userId)
    }

    func signedOutByHand() {
        marker.forgetSession()
    }

    /// Clears the state when the signed-in user changes, so the next user sees no stale banner.
    func reset() {
        userGeneration += 1
        registryRetry = nil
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
