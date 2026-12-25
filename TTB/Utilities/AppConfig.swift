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
    static let legalVersion = "2026-12"
    static let aiTabDisclosureVersion = 1
    static let guestDailyAIQueryLimit = 5

    /// The legal pages live on the site of this build's Firebase project (`AppWebHost`).
    static var termsURL: URL? {
        AppWebHost.url(path: "/terms.html")
    }

    static var privacyURL: URL? {
        AppWebHost.url(path: "/privacy.html")
    }

    /// The support page: contact address and common questions. Feedback in Profile opens it.
    static var supportURL: URL? {
        AppWebHost.url(path: "/support")
    }

    // MARK: - AI
    /// The company the app names when it asks for the AI permission. It must match the server's
    /// provider (`AI_PROVIDER` in functions/aiProviderProxy.js, Groq by default).
    static let aiCompanyName = "Groq"

    // MARK: - Rate Limiting
    static let rateLimitPerMinute = 30
}
