//
//  AIService.swift
//  TTB
//
//  Created by AI Assistant on 2025-07-18.
//

import FirebaseFunctions
import Foundation

// MARK: - AI Service Protocol
protocol AIServiceProtocol: Sendable {
    func askQuestion(_ question: String, category: AICategory) async throws -> [String]
    func suggestAnswers(for question: String) async throws -> [String]
    func suggestQuickAnswers(
        for question: String,
        category: String,
        excluding: [String],
        languageName: String?,
        limit: Int
    ) async throws -> [String]
    func generateQuestionPrompt(from idea: String, category: String) async throws -> String
    func generateQuestionVariations(from topic: String, count: Int) async throws -> [String]
    func generateTrioQuestionSuggestions(
        from topic: String,
        count: Int,
        excluding: [String],
        availableCategoryIDs: [String]
    ) async throws -> TrioQuestionSuggestionResult
}

// MARK: - AI Service Errors
enum AIServiceError: LocalizedError {
    case invalidURL
    case noAPIKey
    case invalidResponse
    case networkError(Error)
    case rateLimitExceeded
    case invalidResponseFormat
    case emptyResponse
    case apiKeyInvalid
    case timeout
    case serverError(Int)
    case parsingError
    case insufficientResponses(Int)
    case refused(CallableRefusal)
    /// This user has not allowed their text to go to the AI, so nothing was sent.
    case consentRequired
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return String(localized: "ai.error.invalidURL")
        case .noAPIKey:
            return String(localized: "ai.error.noAPIKey")
        case .invalidResponse:
            return String(localized: "ai.error.invalidResponse")
        case .networkError(let error):
            return String(
                format: String(localized: "ai.error.network"),
                locale: AppLocalization.currentLocale,
                error.localizedDescription
            )
        case .rateLimitExceeded:
            return String(localized: "ai.error.rateLimit")
        case .invalidResponseFormat:
            return String(localized: "ai.error.invalidResponseFormat")
        case .emptyResponse:
            return String(localized: "ai.error.emptyResponse")
        case .apiKeyInvalid:
            return String(localized: "ai.error.invalidAPIKey")
        case .timeout:
            return String(localized: "ai.error.timeout")
        case .serverError(let code):
            return String(
                format: String(localized: "ai.error.server"),
                locale: AppLocalization.currentLocale,
                code
            )
        case .parsingError:
            return String(localized: "ai.error.parsing")
        case .insufficientResponses(let count):
            return String(
                format: String(localized: "ai.error.insufficientResponses"),
                locale: AppLocalization.currentLocale,
                count
            )
        case .refused(let refusal):
            return refusal.message
        case .consentRequired:
            return String(localized: "ai.error.consentRequired")
        }
    }
}

// MARK: - AI Service Actor
actor AIService: AIServiceProtocol {
    // Rate limiting
    private var requestCount = 0
    private var lastRequestTime = Date()
    private let rateLimitPerMinute = AppConfig.rateLimitPerMinute
    
    /// Runs one AI callable and returns its raw `data`. A test replaces it to see what would be sent.
    typealias Transport = @Sendable (
        _ functionName: String,
        _ payload: [String: any Sendable]
    ) async throws -> sending Any

    private let gate: AIConsentGate
    private let transport: Transport

    // MARK: - Initialization
    init(
        gate: AIConsentGate = AIConsentGate(),
        transport: @escaping Transport = AIService.callFunction
    ) {
        self.gate = gate
        self.transport = transport
    }
    
    // MARK: - Public Methods
    func askQuestion(_ question: String, category: AICategory) async throws -> [String] {
        return try await callResponseList(
            "askAIQuestion",
            payload: basePayload([
                "question": question,
                "category": category.localizedName
            ]),
            exactCount: 3
        )
    }
    
    func suggestAnswers(for question: String) async throws -> [String] {
        return try await callResponseList(
            "suggestAIAnswers",
            payload: basePayload(["question": question]),
            exactCount: 3
        )
    }

    func suggestQuickAnswers(
        for question: String,
        category: String,
        excluding: [String] = [],
        languageName: String? = nil,
        limit: Int = 5
    ) async throws -> [String] {
        let normalizedLimit = max(1, limit)
        let aiCandidates = try await callResponseList(
            "suggestQuickAnswers",
            payload: basePayload([
                "question": question,
                "category": category,
                "excluding": excluding,
                "limit": normalizedLimit
            ], languageName: languageName),
            exactCount: nil
        )
        let merged = QuickAnswerSuggestionResolver.merge(
            localCandidates: [],
            aiCandidates: aiCandidates,
            excluding: excluding,
            limit: normalizedLimit
        )

        guard !merged.isEmpty else {
            throw AIServiceError.insufficientResponses(aiCandidates.count)
        }

        return merged
    }

    func generateQuestionPrompt(from idea: String, category: String) async throws -> String {
        let result = try await callDictionary(
            "generateQuestionPrompt",
            payload: basePayload([
                "idea": idea,
                "category": category
            ])
        )
        guard let question = result["question"] as? String, !question.isEmpty else {
            throw AIServiceError.invalidResponse
        }
        return question
    }

    func generateQuestionVariations(from topic: String, count: Int) async throws -> [String] {
        let variations = try await callStringList(
            "generateQuestionVariations",
            payload: basePayload([
                "topic": topic,
                "count": count
            ]),
            key: "variations"
        )
        guard variations.count >= count else {
            throw AIServiceError.insufficientResponses(variations.count)
        }

        return Array(variations.prefix(count))
    }

    func generateTrioQuestionSuggestions(
        from topic: String,
        count: Int,
        excluding: [String],
        availableCategoryIDs: [String]
    ) async throws -> TrioQuestionSuggestionResult {
        let result = try await callDictionary(
            "generateTrioQuestionSuggestions",
            payload: basePayload([
                "topic": topic,
                "count": count,
                "excluding": excluding,
                "availableCategoryIds": availableCategoryIDs
            ])
        )
        guard let suggestions = result["suggestions"] as? [String],
              let suggestedCategoryID = result["suggestedCategoryId"] as? String
        else {
            throw AIServiceError.invalidResponse
        }
        guard suggestions.count >= count else {
            throw AIServiceError.insufficientResponses(suggestions.count)
        }

        return TrioQuestionSuggestionResult(
            suggestions: Array(suggestions.prefix(count)),
            suggestedCategoryID: suggestedCategoryID
        )
    }
    
    // MARK: - Private Methods
    private func checkRateLimit() throws {
        let now = Date()
        let timeSinceLastRequest = now.timeIntervalSince(lastRequestTime)
        
        // Reset counter if more than a minute has passed
        if timeSinceLastRequest > 60 {
            requestCount = 0
        }
        
        if requestCount >= rateLimitPerMinute {
            throw AIServiceError.rateLimitExceeded
        }
        
        requestCount += 1
        lastRequestTime = now
    }
    

    private func basePayload(
        _ values: [String: any Sendable],
        languageName: String? = nil
    ) -> [String: any Sendable] {
        var payload = values
        payload["languageName"] = languageName ?? AppLocalization.aiPromptLanguageName
        return payload
    }

    /// Drops the simple Markdown marks a model adds. Answers are shown and saved as plain text.
    static func plainAnswer(_ answer: String) -> String {
        answer
            // Only marks that stand around words: "2**3" and "__init__" are not emphasis.
            .replacing(/(^|[^\w*])\*\*([^\s*](?:[^*]*[^\s*])?)\*\*(?![\w*])/) { "\($0.output.1)\($0.output.2)" }
            // Underscores only around a phrase: one word between them is usually a name in code.
            .replacing(/(^|\W)__([^\s_][^_]*\s[^_]*[^\s_])__(?!\w)/) { "\($0.output.1)\($0.output.2)" }
            .replacing(/`([^`]+)`/) { $0.output.1 }
            .replacing(/^#{1,6}\s+/, with: "")
    }

    private func callResponseList(
        _ functionName: String,
        payload: [String: any Sendable],
        exactCount: Int?
    ) async throws -> [String] {
        let responses = try await callStringList(functionName, payload: payload, key: "responses")
            .map(Self.plainAnswer)
        if let exactCount, responses.count != exactCount {
            throw AIServiceError.insufficientResponses(responses.count)
        }
        return responses
    }

    private func callStringList(
        _ functionName: String,
        payload: [String: any Sendable],
        key: String
    ) async throws -> [String] {
        let result = try await callDictionary(functionName, payload: payload)
        return try Self.stringList(from: result, key: key)
    }

    /// Reads a list of strings from a callable's payload. A missing or non-array `key` is
    /// `invalidResponse`; array entries that are not strings are dropped.
    static func stringList(from result: [String: Any], key: String) throws -> [String] {
        guard let values = result[key] as? [Any] else {
            throw AIServiceError.invalidResponse
        }
        return values.compactMap { $0 as? String }
    }

    private func callDictionary(_ functionName: String, payload: [String: any Sendable]) async throws -> [String: Any] {
        // First, so a refused request sends nothing and does not use up the minute limit.
        try gate.check()
        try checkRateLimit()

        do {
            return try Self.dictionary(from: await transport(functionName, payload))
        } catch let error as AIServiceError {
            throw error
        } catch {
            throw Self.mapFunctionsError(error)
        }
    }

    /// The one line of AI traffic no unit test runs: the Firebase call itself.
    static let callFunction: Transport = { functionName, payload in
        // The AI callables accept each App Check token once (functions/appCheckReplay.js), so
        // every call must ask for a fresh limited-use token instead of the cached one.
        let options = HTTPSCallableOptions(requireLimitedUseAppCheckTokens: true)
        return try await Functions.europeWest1.httpsCallable(functionName, options: options).call(payload).data
    }

    /// A callable's payload must be a dictionary; anything else is `invalidResponse`.
    static func dictionary(from payload: Any) throws -> [String: Any] {
        guard let data = payload as? [String: Any] else {
            throw AIServiceError.invalidResponse
        }
        return data
    }

    static func dataLossError(from nsError: NSError) -> AIServiceError {
        guard let details = nsError.userInfo[FunctionsErrorDetailsKey] as? [String: Any] else {
            return .parsingError
        }
        let reason = details["reason"] as? String
        switch reason {
        case "insufficient-responses":
            let count: Int
            if let n = details["count"] as? Int {
                count = n
            } else if let num = details["count"] as? NSNumber {
                count = num.intValue
            } else {
                count = 0
            }
            return .insufficientResponses(count)
        case "invalid-response", "empty-response":
            return .invalidResponse
        default:
            return .parsingError
        }
    }

    static func mapFunctionsError(_ error: Error) -> AIServiceError {
        let nsError = error as NSError
        guard nsError.domain == FunctionsErrorDomain else {
            if let urlError = error as? URLError, urlError.code == .timedOut {
                return .timeout
            }
            return .networkError(error)
        }
        if let refusal = CallableRefusal(nsError) {
            return .refused(refusal)
        }

        switch FunctionsErrorCode(rawValue: nsError.code) {
        case .resourceExhausted:
            return .rateLimitExceeded
        case .unauthenticated:
            // `CallableRefusal` above claims every `unauthenticated` error except the provider-key
            // fault, which is a server configuration fault rather than an App Check refusal, so this
            // case is only ever that fault (#112). There is no second `unauthenticated` shape left
            // to map; a new one belongs in `CallableRefusal`, not in a fallback here.
            return .apiKeyInvalid
        case .failedPrecondition:
            return .noAPIKey
        case .unavailable:
            return .serverError(503)
        case .dataLoss:
            return Self.dataLossError(from: nsError)
        case .invalidArgument:
            return .invalidResponse
        case .deadlineExceeded:
            return .timeout
        default:
            return .networkError(error)
        }
    }
}
