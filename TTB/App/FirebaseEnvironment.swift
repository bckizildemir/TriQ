import FirebaseCore
import Foundation

/// Which Firebase project a launch talks to (docs/adr/0014).
///
/// Debug builds talk to staging: the simulator, the owner's own phone and every agent run. Release
/// builds (TestFlight, App Store) talk to production. No test may reach production, so a Debug build
/// that would load the production project stops at launch instead.
enum FirebaseEnvironment: Equatable, Sendable {
    case staging
    case production

    /// The production project. A staging launch must never load it.
    static let productionProjectID = "ttbp-9d652"
    static let stagingProjectID = "triq-staging-20261217"

    /// The project id in the staging plist until the owner drops in the real one from the console.
    static let stagingPlaceholderProjectID = "triq-staging-placeholder"

    static var current: FirebaseEnvironment {
        #if DEBUG
        .staging
        #else
        .production
        #endif
    }

    /// Each plist is named for its project. There is no plain `GoogleService-Info.plist`, so a bare
    /// `FirebaseApp.configure()` finds nothing and traps instead of quietly reaching production.
    var plistResourceName: String {
        switch self {
        case .staging:
            "GoogleService-Info-Staging"
        case .production:
            "GoogleService-Info-Production"
        }
    }
}

/// Why a launch refused its Firebase configuration.
enum FirebaseEnvironmentProblem: Error, Equatable, CustomStringConvertible {
    case missingPlist(resource: String)
    case unreadablePlist(resource: String)
    case stagingPointsAtProduction
    case productionPointsElsewhere(projectID: String)
    case stagingNotSetUp
    case unexpectedStagingProject
    case testHostPointsAtProduction
    case untrustedStagingRegistration

    var description: String {
        switch self {
        case .missingPlist(let resource):
            "\(resource).plist is not in the app bundle."
        case .unreadablePlist(let resource):
            "\(resource).plist could not be read as Firebase options."
        case .stagingPointsAtProduction:
            "The staging plist names the production project \(FirebaseEnvironment.productionProjectID). "
                + "Debug builds never talk to production."
        case .productionPointsElsewhere(let projectID):
            "The production plist names \(projectID), not \(FirebaseEnvironment.productionProjectID)."
        case .unexpectedStagingProject:
            "Only the pinned TriQ staging Firebase project is allowed in a Debug build."
        case .testHostPointsAtProduction:
            "A test host must not configure the production Firebase project."
        case .untrustedStagingRegistration:
            "The staging plist does not match the independently registered staging app and API key (docs/adr/0014)."
        case .stagingNotSetUp:
            "TTB/GoogleService-Info-Staging.plist is still the placeholder. Download the staging app's plist "
                + "from the Firebase console and replace it (docs/adr/0014)."
        }
    }
}

enum FirebaseEnvironmentPolicy {
    static func matchesStagingRegistration(
        apiKey: String?,
        googleAppID: String?,
        expectedAPIKey: String?,
        expectedGoogleAppID: String?
    ) -> Bool {
        guard let expectedAPIKey, !expectedAPIKey.isEmpty, !expectedAPIKey.hasPrefix("$("),
              let expectedGoogleAppID, !expectedGoogleAppID.isEmpty, !expectedGoogleAppID.hasPrefix("$(")
        else { return false }
        return apiKey == expectedAPIKey && googleAppID == expectedGoogleAppID
    }

    /// Nil when `projectID` is allowed for `environment`.
    ///
    /// `allowsPlaceholder` is true only for launches that connect to nothing: the unit-test host and
    /// the UI-test harness. A real launch on the placeholder would fail on its first request with an
    /// error that hides the cause, so it stops at launch with a message that names it.
    static func problem(
        environment: FirebaseEnvironment,
        projectID: String,
        allowsPlaceholder: Bool
    ) -> FirebaseEnvironmentProblem? {
        switch environment {
        case .staging:
            if projectID == FirebaseEnvironment.productionProjectID {
                return .stagingPointsAtProduction
            }
            if projectID == FirebaseEnvironment.stagingPlaceholderProjectID {
                return allowsPlaceholder ? nil : .stagingNotSetUp
            }
            return projectID == FirebaseEnvironment.stagingProjectID ? nil : .unexpectedStagingProject
        case .production:
            if allowsPlaceholder {
                return .testHostPointsAtProduction
            }
            if projectID == FirebaseEnvironment.productionProjectID {
                return nil
            }
            return .productionPointsElsewhere(projectID: projectID)
        }
    }
}

/// The adapter half: reads the plist from the bundle and configures the default Firebase app. Every
/// launch path calls this in place of `FirebaseApp.configure()` (`Scripts/guard.sh` check 4).
enum FirebaseConfigurator {
    static func configureDefaultApp(
        environment: FirebaseEnvironment = .current,
        allowsPlaceholder: Bool,
        bundle: Bundle = .main
    ) {
        guard FirebaseApp.app() == nil else { return }

        let resource = environment.plistResourceName
        guard let path = bundle.path(forResource: resource, ofType: "plist") else {
            preconditionFailure(FirebaseEnvironmentProblem.missingPlist(resource: resource).description)
        }
        guard let options = FirebaseOptions(contentsOfFile: path) else {
            preconditionFailure(FirebaseEnvironmentProblem.unreadablePlist(resource: resource).description)
        }
        if let problem = FirebaseEnvironmentPolicy.problem(
            environment: environment,
            projectID: options.projectID ?? "",
            allowsPlaceholder: allowsPlaceholder
        ) {
            preconditionFailure(problem.description)
        }
        if environment == .staging, options.projectID == FirebaseEnvironment.stagingProjectID {
            guard FirebaseEnvironmentPolicy.matchesStagingRegistration(
                apiKey: options.apiKey,
                googleAppID: options.googleAppID,
                expectedAPIKey: bundle.object(forInfoDictionaryKey: "TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY") as? String,
                expectedGoogleAppID: bundle.object(forInfoDictionaryKey: "TRIQ_EXPECTED_STAGING_FIREBASE_APP_ID") as? String
            ) else {
                preconditionFailure(FirebaseEnvironmentProblem.untrustedStagingRegistration.description)
            }
        }
        FirebaseApp.configure(options: options)
    }
}
