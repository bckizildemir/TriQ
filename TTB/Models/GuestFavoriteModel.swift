import Foundation

enum GuestFavoriteToggleResult: Equatable {
    case added(count: Int)
    case removed(count: Int)
    case limitReached(count: Int)
    case unchanged(count: Int)
}

/// One-shot signal that a guest crossed the favorite milestone. The host observes it,
/// shows a toast, and clears it — the identity makes repeat milestones distinguishable
/// even when `count` and `limit` are unchanged.
struct GuestFavoriteMilestone: Identifiable, Equatable {
    let id = UUID()
    let count: Int
    let limit: Int
}

@MainActor
final class GuestFavoriteModel: ObservableObject {
    static let maxGuestFavorites = 10
    static let favoriteMilestoneThreshold = 3

    @Published private(set) var guestFavorites: [String]
    @Published private(set) var pendingFavoriteMilestone: GuestFavoriteMilestone?
    @Published var shouldShowGuestUpgrade = false
    @Published var migrationSuccessMessage: String?

    private let storage: UserDefaults
    private let favoritesKey: String
    private let ownerKey: String
    private var ownerUID: String?
    /// Counts owner changes, for a caller that awaits and then writes to the list.
    private(set) var ownerGeneration = 0
    // Delivery is marked at emit time, not at dismissal: the milestone now rides a
    // fire-and-forget toast, so there is no "still on screen" state to track.
    private var deliveredMilestoneThisSession = false

    /// Where guest favorites are held on the device.
    ///
    /// Named rather than written out twice: `UITestGuestFavoriteSeed` writes this same key before a
    /// harness builds the model, and a renamed literal would leave the seed writing to a key nobody
    /// reads — a harness that silently starts with no favorites.
    static let defaultFavoritesKey = "guest.favorite.questionIds"
    static let defaultOwnerKey = "guest.favorite.ownerUID"

    init(
        storage: UserDefaults = .standard,
        favoritesKey: String = GuestFavoriteModel.defaultFavoritesKey,
        ownerKey: String = GuestFavoriteModel.defaultOwnerKey
    ) {
        self.storage = storage
        self.favoritesKey = favoritesKey
        self.ownerKey = ownerKey
        let storedOwner = Self.normalizedOwnerUID(storage.string(forKey: ownerKey))
        let storedFavorites = storage.stringArray(forKey: favoritesKey) ?? []

        // A list with no owner cannot be shown to be this guest's, so it is discarded.
        guard let storedOwner else {
            self.ownerUID = nil
            self.guestFavorites = []
            if !storedFavorites.isEmpty {
                storage.removeObject(forKey: favoritesKey)
            }
            storage.removeObject(forKey: ownerKey)
            return
        }

        self.ownerUID = storedOwner
        let normalizedFavorites = Self.normalizedFavorites(storedFavorites)
        self.guestFavorites = normalizedFavorites
        if normalizedFavorites != storedFavorites {
            storage.set(normalizedFavorites, forKey: favoritesKey)
        }
    }

    func canAddFavorite() -> Bool {
        guestFavorites.count < Self.maxGuestFavorites
    }

    @discardableResult
    func toggleFavorite(questionId: String) -> GuestFavoriteToggleResult {
        if isFavorite(questionId: questionId) {
            removeFavorite(questionId: questionId)
            return .removed(count: guestFavorites.count)
        }

        return addFavorite(questionId: questionId)
    }

    @discardableResult
    func addFavorite(questionId: String) -> GuestFavoriteToggleResult {
        let normalizedQuestionId = Self.normalizedQuestionID(questionId)
        guard !normalizedQuestionId.isEmpty else {
            return .unchanged(count: guestFavorites.count)
        }

        guard !guestFavorites.contains(normalizedQuestionId) else {
            return .unchanged(count: guestFavorites.count)
        }

        guard canAddFavorite() else {
            return .limitReached(count: guestFavorites.count)
        }

        guestFavorites.append(normalizedQuestionId)
        persistFavorites()

        if guestFavorites.count == Self.favoriteMilestoneThreshold, !deliveredMilestoneThisSession {
            deliveredMilestoneThisSession = true
            pendingFavoriteMilestone = GuestFavoriteMilestone(
                count: guestFavorites.count,
                limit: Self.maxGuestFavorites
            )
        }

        return .added(count: guestFavorites.count)
    }

    func removeFavorite(questionId: String) {
        let normalizedQuestionId = Self.normalizedQuestionID(questionId)
        let previousCount = guestFavorites.count
        guestFavorites.removeAll { $0 == normalizedQuestionId }

        if previousCount >= Self.favoriteMilestoneThreshold,
           guestFavorites.count < Self.favoriteMilestoneThreshold {
            deliveredMilestoneThisSession = false
            pendingFavoriteMilestone = nil
        }

        persistFavorites()
    }

    func isFavorite(questionId: String) -> Bool {
        guestFavorites.contains(Self.normalizedQuestionID(questionId))
    }

    func getFavoriteCount() -> Int {
        guestFavorites.count
    }

    /// Called by the host once the milestone toast has been handed to the toast center.
    func clearPendingFavoriteMilestone() {
        pendingFavoriteMilestone = nil
    }

    func requestGuestUpgrade() {
        shouldShowGuestUpgrade = true
    }

    /// The local half of migration, for when the write is somebody else's job: clears the
    /// device-held ids the account actually accepted, and raises the success message the host
    /// shows. Called by `FavoriteStore` once the backend has responded. Only the submitted ids can
    /// be cleared: a star added while the upload ran is still to be sent.
    ///
    /// An id in `unavailableQuestionIds` stays on the device and is retried on the next migration
    /// attempt, so a partial migration loses nothing — the same guarantee `clearGuestFavorites()`
    /// gives a fully-successful one.
    func completeMigration(submittedQuestionIds: [String], unavailableQuestionIds: Set<String>) {
        let accepted = Set(submittedQuestionIds).subtracting(unavailableQuestionIds)
        guestFavorites.removeAll { accepted.contains($0) }
        persistFavorites()
        deliveredMilestoneThisSession = false
        pendingFavoriteMilestone = nil
        migrationSuccessMessage = String(localized: "guest.favorite.migration.success")
    }

    func clearGuestFavorites() {
        guestFavorites = []
        deliveredMilestoneThisSession = false
        pendingFavoriteMilestone = nil
        persistFavorites()
    }

    /// Ties the on-device list to this guest. A list owned by anyone else is discarded.
    func bindOwner(_ userId: String) {
        guard let owner = Self.normalizedOwnerUID(userId) else {
            releaseOwner()
            return
        }
        if ownerUID == owner { return }

        guestFavorites = []
        deliveredMilestoneThisSession = false
        pendingFavoriteMilestone = nil
        ownerUID = owner
        ownerGeneration += 1
        persistFavorites()
    }

    /// Keeps the list only when it already belongs to this user, including after an upgrade
    /// that keeps the same UID. A missing or different owner is discarded.
    func retainIfOwned(by userId: String) {
        guard let owner = Self.normalizedOwnerUID(userId), ownerUID == owner else {
            releaseOwner()
            return
        }
    }

    func belongs(to userId: String) -> Bool {
        guard let owner = Self.normalizedOwnerUID(userId) else { return false }
        return ownerUID == owner
    }

    func releaseOwner() {
        guestFavorites = []
        deliveredMilestoneThisSession = false
        pendingFavoriteMilestone = nil
        ownerUID = nil
        ownerGeneration += 1
        persistFavorites()
    }

    func clearMigrationSuccessMessage() {
        migrationSuccessMessage = nil
    }

    private func persistFavorites() {
        guard let ownerUID else {
            storage.removeObject(forKey: favoritesKey)
            storage.removeObject(forKey: ownerKey)
            return
        }
        storage.set(guestFavorites, forKey: favoritesKey)
        storage.set(ownerUID, forKey: ownerKey)
    }

    private static func normalizedOwnerUID(_ ownerUID: String?) -> String? {
        guard let ownerUID else { return nil }
        let trimmed = ownerUID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func normalizedFavorites(_ favorites: [String]) -> [String] {
        var seen = Set<String>()
        var normalized: [String] = []

        for favorite in favorites {
            let questionId = normalizedQuestionID(favorite)
            guard !questionId.isEmpty, seen.insert(questionId).inserted else { continue }
            normalized.append(questionId)
            if normalized.count == maxGuestFavorites { break }
        }

        return normalized
    }

    private static func normalizedQuestionID(_ questionId: String) -> String {
        questionId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

}
