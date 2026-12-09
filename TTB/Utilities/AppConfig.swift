//
//  AppConfig.swift
//  TTB
//
//  Created by AI Assistant on 2025-07-18.
//

import Foundation

struct AppConfig {
    // MARK: - Onboarding & Legal
    static let onboardingVersion = 2
    static let legalVersion = "2026-03"
    static let aiTabDisclosureVersion = 1
    static let guestDailyAIQueryLimit = 5

    static var termsURL: URL? {
        url(forInfoDictionaryKey: "TERMS_URL")
    }

    static var privacyURL: URL? {
        url(forInfoDictionaryKey: "PRIVACY_URL")
    }

    // MARK: - Rate Limiting
    static let rateLimitPerMinute = 30

    private static func url(forInfoDictionaryKey key: String) -> URL? {
        guard let rawValue = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !rawValue.isEmpty,
              rawValue != "$(\(key))",
              let url = URL(string: rawValue) else {
            return nil
        }
        return url
    }
}
