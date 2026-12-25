import Foundation
import Testing
@testable import TTB

/// No test may reach production (docs/adr/0014). The policy is the one place a Debug build could end
/// up on the production project, so every combination is asserted here.
@Suite(.timeLimit(.minutes(1)))
struct FirebaseEnvironmentPolicyTests {
    private static let production = FirebaseEnvironment.productionProjectID
    private static let placeholder = FirebaseEnvironment.stagingPlaceholderProjectID

    // MARK: - Staging

    @Test func stagingRefusesTheProductionProject() {
        let problem = FirebaseEnvironmentPolicy.problem(
            environment: .staging, projectID: Self.production, allowsPlaceholder: true)
        #expect(problem == .stagingPointsAtProduction)
    }

    @Test func stagingAcceptsItsOwnProject() {
        let problem = FirebaseEnvironmentPolicy.problem(
            environment: .staging, projectID: FirebaseEnvironment.stagingProjectID, allowsPlaceholder: false)
        #expect(problem == nil)
    }

    @Test func stagingRejectsAnUnrecognizedProject() {
        #expect(FirebaseEnvironmentPolicy.problem(
            environment: .staging, projectID: "other-project", allowsPlaceholder: false) == .unexpectedStagingProject)
    }

    @Test func aReleaseTestHostCannotConfigureProduction() {
        #expect(FirebaseEnvironmentPolicy.problem(
            environment: .production, projectID: Self.production, allowsPlaceholder: true) == .testHostPointsAtProduction)
    }

    @Test func realStagingRequiresIndependentlyMatchedRegistration() {
        let matches = FirebaseEnvironmentPolicy.matchesStagingRegistration
        #expect(matches("stage-key", "stage-app", "stage-key", "stage-app"))
        #expect(!matches("prod-key", "stage-app", "stage-key", "stage-app"))
        #expect(!matches("stage-key", "other-app", "stage-key", "stage-app"))
        #expect(!matches("stage-key", "stage-app", nil, "stage-app"))
        #expect(!matches("stage-key", "stage-app", "stage-key", "$(UNSET)"))
    }

    @Test func aRealLaunchRefusesThePlaceholder() {
        let problem = FirebaseEnvironmentPolicy.problem(
            environment: .staging, projectID: Self.placeholder, allowsPlaceholder: false)
        #expect(problem == .stagingNotSetUp)
    }

    @Test func aTestHostMayRunOnThePlaceholder() {
        let problem = FirebaseEnvironmentPolicy.problem(
            environment: .staging, projectID: Self.placeholder, allowsPlaceholder: true)
        #expect(problem == nil)
    }

    // MARK: - Production

    @Test func productionAcceptsOnlyTheProductionProject() {
        #expect(FirebaseEnvironmentPolicy.problem(
            environment: .production, projectID: Self.production, allowsPlaceholder: false) == nil)
        #expect(FirebaseEnvironmentPolicy.problem(
            environment: .production, projectID: "triq-staging", allowsPlaceholder: false)
            == .productionPointsElsewhere(projectID: "triq-staging"))
    }

    // MARK: - This build

    @Test func aDebugBuildIsStaging() {
        #if DEBUG
        #expect(FirebaseEnvironment.current == .staging)
        #else
        #expect(FirebaseEnvironment.current == .production)
        #endif
    }

    /// The unit tests run a Debug build. Its bundle must hold the staging plist and must not hold the
    /// production one (`EXCLUDED_SOURCE_FILE_NAMES` in the Debug configuration), and nothing may be left
    /// under the old name a bare `FirebaseApp.configure()` reads.
    @Test func aDebugBundleCarriesNoProductionConfiguration() {
        #if DEBUG
        let bundle = Bundle.main
        #expect(bundle.path(forResource: "GoogleService-Info-Staging", ofType: "plist") != nil)
        #expect(bundle.path(forResource: "GoogleService-Info-Production", ofType: "plist") == nil)
        #expect(bundle.path(forResource: "GoogleService-Info", ofType: "plist") == nil)
        #endif
    }
}
