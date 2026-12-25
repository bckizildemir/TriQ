import Foundation

/// The web address that share links, the legal pages and incoming universal links use (docs/adr/0014).
///
/// It follows the Firebase project: a Debug build talks to staging, so its links point at the staging
/// site, and it does not accept links to the production site. A Release build uses the public
/// address and keeps accepting the two older production hosts that links shared before the move use.
enum AppWebHost {
    static let productionHost = "triq.web.app"
    static let stagingHost = "\(FirebaseEnvironment.stagingProjectID).web.app"

    /// Production hosts that links shared before `triq.web.app` (TestFlight builds) still point at.
    static let legacyProductionHosts: Set<String> = [
        "\(FirebaseEnvironment.productionProjectID).web.app",
        "\(FirebaseEnvironment.productionProjectID).firebaseapp.com",
    ]

    static var current: String {
        host(for: .current)
    }

    static func host(for environment: FirebaseEnvironment) -> String {
        switch environment {
        case .staging:
            stagingHost
        case .production:
            productionHost
        }
    }

    /// The hosts whose `https` links this build opens.
    static func acceptedHosts(for environment: FirebaseEnvironment) -> Set<String> {
        switch environment {
        case .staging:
            [stagingHost]
        case .production:
            legacyProductionHosts.union([productionHost])
        }
    }

    /// `https://<host><path>`; `path` starts with `/`.
    static func url(path: String, environment: FirebaseEnvironment = .current) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host(for: environment)
        components.path = path
        return components.url
    }
}
