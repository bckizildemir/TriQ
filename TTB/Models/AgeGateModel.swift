import Foundation
import Observation

/// TriQ is for adults only. This is the answer given on this device, asked before anyone can sign in or continue as a
/// guest, and once more for each new legal version. An account has no field of its own for it: whoever accepts the
/// terms of `AppConfig.legalVersion` passed this question for the same version first.
@MainActor
@Observable
final class AgeGateModel {
    enum Answer: String {
        case adult
        case underAge
    }

    /// `nil` until the question is answered.
    private(set) var answer: Answer?

    private static let answerKey = "ageGate.answer"
    private static let versionKey = "ageGate.legalVersion"

    @ObservationIgnored private let legalVersion: String
    @ObservationIgnored private let defaults: UserDefaults

    init(legalVersion: String = AppConfig.legalVersion, defaults: UserDefaults = .standard) {
        self.legalVersion = legalVersion
        self.defaults = defaults
        if defaults.string(forKey: Self.versionKey) == legalVersion {
            answer = defaults.string(forKey: Self.answerKey).flatMap(Answer.init(rawValue:))
        }
    }

    func confirmAdult() {
        save(.adult)
    }

    func declareUnderAge() {
        save(.underAge)
    }

    /// The first answer stays: "under 18" cannot be taken back in the app.
    private func save(_ newAnswer: Answer) {
        guard answer == nil else { return }
        answer = newAnswer
        defaults.set(newAnswer.rawValue, forKey: Self.answerKey)
        defaults.set(legalVersion, forKey: Self.versionKey)
    }
}
