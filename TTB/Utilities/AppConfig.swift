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

    /// The legal pages live on the site of this build's Firebase project (`AppWebHost`).
    static var termsURL: URL? {
        AppWebHost.url(path: "/terms.html")
    }

    static var privacyURL: URL? {
        AppWebHost.url(path: "/privacy.html")
    }

    // MARK: - Rate Limiting
    static let rateLimitPerMinute = 30
}
