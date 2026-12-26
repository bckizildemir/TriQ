import Foundation
import Testing
@testable import TTB

/// A Debug build must not send anyone to the production site, and a Release build must not send anyone
/// to staging (docs/adr/0014). Every link the app builds or opens goes through `AppWebHost`.
@Suite(.timeLimit(.minutes(1)))
struct AppWebHostTests {
    @Test func eachEnvironmentHasItsOwnSite() {
        #expect(AppWebHost.host(for: .production) == "triq.web.app")
        #expect(AppWebHost.host(for: .staging) == "triq-staging-20261217.web.app")
    }

    @Test func stagingAndProductionAcceptNoHostOfTheOther() {
        let staging = AppWebHost.acceptedHosts(for: .staging)
        let production = AppWebHost.acceptedHosts(for: .production)

        #expect(staging.isDisjoint(with: production))
        #expect(staging == [AppWebHost.stagingHost])
        #expect(production.contains("triq.web.app"))
        #expect(production.contains("ttbp-9d652.web.app"))
        #expect(production.contains("ttbp-9d652.firebaseapp.com"))
    }

    @Test func aDebugBuildBuildsEveryLinkOnTheStagingSite() throws {
        #if DEBUG
        #expect(AppWebHost.current == AppWebHost.stagingHost)
        #expect(try #require(AppConfig.termsURL).host == AppWebHost.stagingHost)
        #expect(try #require(AppConfig.privacyURL).host == AppWebHost.stagingHost)
        #expect(AppConfig.supportURL?.absoluteString == "https://triq-staging-20261217.web.app/support")
        #expect(try #require(QuestionListShare.shareURL(for: "code")).host == AppWebHost.stagingHost)
        #endif
    }

    @Test func aURLKeepsItsPathAndEscapesIt() throws {
        let url = try #require(AppWebHost.url(path: "/share/lists/share code", environment: .production))
        #expect(url.absoluteString == "https://triq.web.app/share/lists/share%20code")
    }
}
