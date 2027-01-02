import FirebaseFunctions
import Foundation

enum AnswerImageSuggestionServiceError: LocalizedError {
    case invalidResponse
    case noResults
    case serviceUnavailable(Error)
    case refused(CallableRefusal)
    /// The user has not allowed sending answers to Pexels.
    case consentRequired

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return AppLocalization.prefersEnglish
                ? "Image results could not be read."
                : "Görsel sonuçları okunamadı."
        case .noResults:
            return AppLocalization.prefersEnglish
                ? "No matching images found. Try a different answer."
                : "Bu cevap için uygun görsel bulamadık. Daha farklı bir ifade dene."
        case let .serviceUnavailable(error):
            return error.localizedDescription
        case let .refused(refusal):
            return refusal.message
        case .consentRequired:
            return String(localized: .questionImageConsentRequired)
        }
    }
}

actor AnswerImageSuggestionService {
    /// Runs the search and returns its raw `data`. A test replaces it to see what would be sent.
    typealias SearchTransport = @Sendable (_ payload: [String: any Sendable]) async throws -> sending Any

    private let gate: AIConsentGate
    private let search: SearchTransport

    init(
        gate: AIConsentGate = AIConsentGate(store: AIConsentStore(topic: .imageSearch)),
        search: @escaping SearchTransport = AnswerImageSuggestionService.callSearch
    ) {
        self.gate = gate
        self.search = search
    }

    private static func callSearch(_ payload: [String: any Sendable]) async throws -> sending Any {
        // suggestAnswerImages accepts each App Check token once (functions/appCheckReplay.js).
        let options = HTTPSCallableOptions(requireLimitedUseAppCheckTokens: true)
        return try await Functions.europeWest1.httpsCallable("suggestAnswerImages", options: options).call(payload).data
    }

    func suggestImages(
        questionId: String,
        slotIndex: Int,
        answerText: String
    ) async throws -> [AnswerImageSuggestion] {
        let payload: [String: any Sendable] = [
            "questionId": questionId,
            "slotIndex": slotIndex,
            "answerText": answerText,
            "locale": AppLocalization.prefersEnglish ? "en-US" : "tr-TR",
        ]

        // Read at the moment of sending: a yes taken back in Profile counts for the next search.
        guard (try? gate.check()) != nil else { throw AnswerImageSuggestionServiceError.consentRequired }

        do {
            let result = try await search(payload)
            guard let data = result as? [String: Any],
                  let rawSuggestions = data["suggestions"] as? [Any]
            else {
                throw AnswerImageSuggestionServiceError.invalidResponse
            }

            let suggestions = rawSuggestions.compactMap(AnswerImageSuggestion.init(functionsValue:))
            guard !suggestions.isEmpty else {
                throw AnswerImageSuggestionServiceError.noResults
            }
            return suggestions
        } catch let error as AnswerImageSuggestionServiceError {
            throw error
        } catch {
            if let refusal = CallableRefusal(error as NSError) {
                throw AnswerImageSuggestionServiceError.refused(refusal)
            }
            throw AnswerImageSuggestionServiceError.serviceUnavailable(error)
        }
    }

    func saveSuggestedImage(
        _ suggestion: AnswerImageSuggestion,
        questionId: String,
        slotIndex: Int
    ) async throws -> (downloadURL: String, attribution: AnswerImageAttribution?) {
        let payload: [String: Any] = [
            "questionId": questionId,
            "slotIndex": slotIndex,
            "suggestion": suggestion.functionsPayload,
        ]

        do {
            let result = try await Functions.europeWest1.httpsCallable("saveSuggestedAnswerImage").call(payload)
            guard let data = result.data as? [String: Any],
                  let downloadURL = data["downloadURL"] as? String
            else {
                throw AnswerImageSuggestionServiceError.invalidResponse
            }

            let attribution = AnswerImageAttribution(firestoreValue: data["attribution"] as Any)
            return (downloadURL, attribution)
        } catch let error as AnswerImageSuggestionServiceError {
            throw error
        } catch {
            if let refusal = CallableRefusal(error as NSError) {
                throw AnswerImageSuggestionServiceError.refused(refusal)
            }
            throw AnswerImageSuggestionServiceError.serviceUnavailable(error)
        }
    }
}
