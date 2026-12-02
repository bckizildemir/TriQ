import Foundation

/// A property value an analytics event may carry.
///
/// Only a boolean or a token from a closed set of enums. There is deliberately no `String` case, so
/// text a user typed (an answer, a list name, a username) cannot be attached to an event by accident.
enum AnalyticsValue: Equatable, Sendable {
    case bool(Bool)
    case token(String)

    init(_ token: some AnalyticsToken) {
        self = .token(token.rawValue)
    }

    /// The value as the analytics SDK takes it.
    var sdkValue: Any {
        switch self {
        case .bool(let value): value
        case .token(let value): value
        }
    }
}

/// A closed set of fixed strings that is safe to send.
protocol AnalyticsToken: RawRepresentable, Sendable where RawValue == String {}

/// What kind of link opened the app. The link itself never leaves the device.
enum AnalyticsDeepLinkType: String, AnalyticsToken {
    case question
    case questionList = "question_list"
    case other
}

/// The family of a problem the user saw. Never the message, which can hold user content.
enum AnalyticsErrorKind: String, AnalyticsToken {
    case network
    case auth
    case save
    case load
    case permission
    case quota
    case other
}

/// Every product-analytics event the app sends.
///
/// The enum is the allow-list: an event is a case here, its properties are typed, and
/// `sanitizedProperties` drops any key that `allowedPropertyKeys` does not name for that event.
enum AnalyticsEvent: Equatable, Sendable {
    case onboardingCompleted
    case signUpCompleted
    case loginCompleted
    case logout
    case accountDeleted
    case questionCardOpened
    case answerSaved(hasImage: Bool)
    case answerImageAdded
    case answerImageRemoved
    case findImageUsed
    case favoriteAdded
    case favoriteRemoved
    case listCreated
    case listRenamed
    case listDeleted
    case listShared
    case shareAccepted
    case trioComposerOpened
    case trioCreated
    case aiQuickAnswersRequested
    case aiDailyLimitReached
    case cardShared
    case deepLinkOpened(type: AnalyticsDeepLinkType)
    case notificationsToggled(enabled: Bool)
    case analyticsConsentChanged(granted: Bool)
    case errorShown(kind: AnalyticsErrorKind)

    /// The event name as PostHog sees it.
    var name: String {
        switch self {
        case .onboardingCompleted: "onboarding_completed"
        case .signUpCompleted: "sign_up_completed"
        case .loginCompleted: "login_completed"
        case .logout: "logout"
        case .accountDeleted: "account_deleted"
        case .questionCardOpened: "question_card_opened"
        case .answerSaved: "answer_saved"
        case .answerImageAdded: "answer_image_added"
        case .answerImageRemoved: "answer_image_removed"
        case .findImageUsed: "find_image_used"
        case .favoriteAdded: "favorite_added"
        case .favoriteRemoved: "favorite_removed"
        case .listCreated: "list_created"
        case .listRenamed: "list_renamed"
        case .listDeleted: "list_deleted"
        case .listShared: "list_shared"
        case .shareAccepted: "share_accepted"
        case .trioComposerOpened: "trio_composer_opened"
        case .trioCreated: "trio_created"
        case .aiQuickAnswersRequested: "ai_quick_answers_requested"
        case .aiDailyLimitReached: "ai_daily_limit_reached"
        case .cardShared: "card_shared"
        case .deepLinkOpened: "deep_link_opened"
        case .notificationsToggled: "notifications_toggled"
        case .analyticsConsentChanged: "analytics_consent_changed"
        case .errorShown: "error_shown"
        }
    }

    /// The properties this event carries, before the allow-list filter.
    var properties: [String: AnalyticsValue] {
        switch self {
        case .answerSaved(let hasImage): ["has_image": .bool(hasImage)]
        case .deepLinkOpened(let type): ["type": AnalyticsValue(type)]
        case .notificationsToggled(let enabled): ["enabled": .bool(enabled)]
        case .analyticsConsentChanged(let granted): ["granted": .bool(granted)]
        case .errorShown(let kind): ["kind": AnalyticsValue(kind)]
        default: [:]
        }
    }

    /// The only property keys this event may send.
    var allowedPropertyKeys: Set<String> {
        switch self {
        case .answerSaved: ["has_image"]
        case .deepLinkOpened: ["type"]
        case .notificationsToggled: ["enabled"]
        case .analyticsConsentChanged: ["granted"]
        case .errorShown: ["kind"]
        default: []
        }
    }

    /// `properties` limited to `allowedPropertyKeys`: what a service may hand to the SDK.
    var sanitizedProperties: [String: AnalyticsValue] {
        properties.filter { allowedPropertyKeys.contains($0.key) }
    }
}
