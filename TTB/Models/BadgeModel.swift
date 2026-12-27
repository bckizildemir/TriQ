import SwiftUI
import FirebaseFirestore
import FirebaseAuth

@MainActor
class BadgeModel: ObservableObject {
    @Published private(set) var badges: [Badge] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorState = ErrorState()
    
    // MARK: - Badge Progress
    @Published private(set) var unlockedBadges: Set<String> = []
    @Published private(set) var badgeProgress: [String: Double] = [:]
    /// The newest earned badge this account has not seen celebrated on this device.
    @Published private(set) var newlyUnlockedBadge: Badge?
    
    private let store: BadgeStoring
    private let seenBadges: SeenBadges
    private var shownUserId: String?
    private var listenedUserId: String?
    /// Oldest first: the server appends.
    private var earnedIDs: [String] = []
    /// Goes up with each user document, so an earlier one that loads slower is dropped.
    private var documentGeneration = 0
    private var userListener: BadgeUserListening?

    init(store: BadgeStoring = LiveBadgeStore(), seenBadges: SeenBadges = SeenBadges()) {
        self.store = store
        self.seenBadges = seenBadges
    }

    #if DEBUG
    /// A test-only window onto the injected seam. Every store-reaching method here guards on the
    /// global `Auth.auth().currentUser`, which no unit test signs in, so a behavioral test cannot
    /// reach the store through the public surface. This lets a harness test prove that
    /// `AppEnvironment.uiTest` wired the inert store rather than a live Firestore one — FIX-6's
    /// acceptance criterion. Not compiled into a release build.
    var storeForTesting: BadgeStoring { store }

    /// Puts the given handle where the user-document listener lives, so a test can see `deinit`
    /// remove it without a signed-in user.
    func installUserListenerForTesting(_ listener: any BadgeUserListening) {
        userListener = listener
    }

    func badgeDefinitionIDsForTesting() async throws -> [String] {
        try await fetchBadgeDefinitions().map(\.id)
    }
    #endif

    private struct BadgeDefinition: Decodable {
        let id: String
        let title: String
        let description: String
        let icon: String
        let requirement: String
        let titleLocalizations: [String: String]?
        let descriptionLocalizations: [String: String]?
        let requirementLocalizations: [String: String]?
        let targetCount: Int
        let type: String
        let category: String?

        var badgeType: BadgeType {
            BadgeType(rawValue: type) ?? .total
        }
    }

    private func loadBundledBadgeDefinitions() -> [BadgeDefinition] {
        guard let url = Bundle.main.url(forResource: "BadgeDefinitions", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let defs = try? JSONDecoder().decode([BadgeDefinition].self, from: data) else {
            return []
        }
        return defs
    }

    private func fetchBadgeDefinitions() async throws -> [BadgeDefinition] {
        let documents = try await store.getBadgeDefinitionDocuments()
        let remote: [BadgeDefinition] = documents.compactMap { id, data in
            guard let title = data["title"] as? String,
                  let description = data["description"] as? String,
                  let icon = data["icon"] as? String,
                  let requirement = data["requirement"] as? String else {
                return nil
            }
            return BadgeDefinition(
                id: id,
                title: title,
                description: description,
                icon: icon,
                requirement: requirement,
                titleLocalizations: Self.localizedMap(from: data["titleLocalizations"]),
                descriptionLocalizations: Self.localizedMap(from: data["descriptionLocalizations"]),
                requirementLocalizations: Self.localizedMap(from: data["requirementLocalizations"]),
                targetCount: data["targetCount"] as? Int ?? 0,
                type: data["type"] as? String ?? "total",
                category: data["category"] as? String
            )
        }

        let bundled = loadBundledBadgeDefinitions()
        if remote.isEmpty { return bundled }
        return Self.inBundledOrder(remote, bundled: bundled)
    }

    private static func inBundledOrder(
        _ remote: [BadgeDefinition],
        bundled: [BadgeDefinition]
    ) -> [BadgeDefinition] {
        let positions = Dictionary(
            bundled.enumerated().map { ($1.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return remote.enumerated()
            .sorted {
                (positions[$0.element.id] ?? .max, $0.offset) < (positions[$1.element.id] ?? .max, $1.offset)
            }
            .map(\.element)
    }

    nonisolated private static func doubleMap(from value: Any?) -> [String: Double] {
        if let typed = value as? [String: Double] { return typed }
        guard let raw = value as? [String: Any] else { return [:] }
        var result: [String: Double] = [:]
        for (key, item) in raw {
            if let doubleValue = item as? Double {
                result[key] = doubleValue
            } else if let intValue = item as? Int {
                result[key] = Double(intValue)
            } else if let number = item as? NSNumber {
                result[key] = number.doubleValue
            }
        }
        return result
    }
    
    // MARK: - Badge Loading
    func loadBadges() {
        documentGeneration += 1
        guard let userId = Auth.auth().currentUser?.uid else {
            listenedUserId = nil
            clear()
            isLoading = false
            return
        }

        guard Auth.auth().currentUser?.isAnonymous == false else {
            userListener?.remove()
            listenedUserId = nil
            clear()
            isLoading = false
            return
        }
        
        isLoading = true
        listenedUserId = userId
        newlyUnlockedBadge = nil
        clearBadges(unlessOf: userId)
        
        // Cancel any existing listener
        userListener?.remove()

        // The listener closure below outlives this task and keeps its own `[weak self]`, so the
        // model does not own a closure that owns the model. Capture weakly here as well: the
        // compiler flags a weak inner capture under an implicit strong outer one.
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Listen for user document changes
            userListener = store.observeUserDocument(userId: userId) { [weak self] result in
                guard let self = self else { return }

                let userData: [String: Any]
                switch result {
                case .failure(let error):
                    self.showError(
                        String(
                            format: String(localized: "badge.error.load"),
                            locale: AppLocalization.currentLocale,
                            error.localizedDescription
                        )
                    )
                    self.isLoading = false
                    return
                case .success(let data):
                    userData = data ?? [:]
                }

                Task {
                    guard self.listenedUserId == userId else { return }
                    await self.applyUserDocument(userData, userId: userId)
                }
            }
        }
    }

    /// The model outlives Profile, so the badges of the account before can still be here.
    func clearBadges(unlessOf userId: String) {
        if shownUserId != userId { clear() }
    }

    private func clear() {
        badges = []
        unlockedBadges = []
        badgeProgress = [:]
        earnedIDs = []
        shownUserId = nil
        newlyUnlockedBadge = nil
    }

    func applyUserDocument(_ userData: [String: Any], userId: String) async {
        documentGeneration += 1
        let generation = documentGeneration
        let earnedIDs = userData["unlockedBadges"] as? [String] ?? []
        let unlockedBadges = Set(earnedIDs)
        let badgeProgress = Self.doubleMap(from: userData["badgeProgress"])

        do {
            let badges = try await fetchBadgeDefinitions().map { def in
                Badge(
                    id: def.id,
                    title: def.title,
                    description: def.description,
                    icon: def.icon,
                    isLocked: !unlockedBadges.contains(def.id),
                    requirement: def.requirement,
                    progress: badgeProgress[def.id] ?? 0.0,
                    targetCount: def.targetCount,
                    type: def.badgeType,
                    category: def.category,
                    titleLocalizations: def.titleLocalizations ?? [:],
                    descriptionLocalizations: def.descriptionLocalizations ?? [:],
                    requirementLocalizations: def.requirementLocalizations ?? [:]
                )
            }

            guard generation == documentGeneration else { return }

            self.badges = badges.filter { !$0.isLocked } + badges.filter(\.isLocked)
            self.unlockedBadges = unlockedBadges
            self.badgeProgress = badgeProgress
            self.earnedIDs = earnedIDs
            shownUserId = userId
            newlyUnlockedBadge = newestUnseenBadge(for: userId)
        } catch {
            guard generation == documentGeneration else { return }
            showError(
                String(
                    format: String(localized: "badge.error.load"),
                    locale: AppLocalization.currentLocale,
                    error.localizedDescription
                )
            )
        }
        isLoading = false
    }

    /// One celebration covers the badges earned before it. One earned meanwhile gets its own.
    func celebrationAppeared(for badge: Badge) {
        guard let shownUserId, let index = earnedIDs.firstIndex(of: badge.id) else { return }
        seenBadges.add(Set(earnedIDs[...index]), for: shownUserId)
        newlyUnlockedBadge = newestUnseenBadge(for: shownUserId)
    }

    private func newestUnseenBadge(for userId: String) -> Badge? {
        let seen = seenBadges.ids(for: userId)
        return earnedIDs
            .filter { !seen.contains($0) }
            .compactMap { id in badges.first { $0.id == id } }
            .last
    }

    /// `isolated` so the cleanup can read the main-actor listener handles. Below iOS 18.4 the
    /// compiler links a main-actor back-deploy shim, so this needs no deployment-target change.
    isolated deinit {
        userListener?.remove()
    }
    
    // MARK: - Error Handling
    private func showError(_ message: String) {
        errorState.message = message
        errorState.isShowing = true
    }

    private static func localizedMap(from value: Any?) -> [String: String]? {
        if let typed = value as? [String: String] {
            return typed
        }

        guard let raw = value as? [String: Any] else {
            return nil
        }

        var parsed: [String: String] = [:]
        for (key, item) in raw {
            if let stringValue = item as? String {
                parsed[key] = stringValue
            }
        }
        return parsed.isEmpty ? nil : parsed
    }
    
    func dismissError() {
        errorState.isShowing = false
        errorState.message = ""
    }
}
