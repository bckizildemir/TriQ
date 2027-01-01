import Foundation

/// Whether this launch reports crashes to Sentry, and under which environment name.
///
/// `init(info:...)` returns `nil` when nothing may be sent: no valid client key (DSN), or a Debug build
/// on a simulator. Simulator runs are development, tests and agent checks; their crashes would use up
/// the plan's event quota and send a mail for each. A Debug build on a real iPhone reports as
/// `staging`, a Release build as `production`.
struct CrashReportingConfiguration: Equatable, Sendable {
    let dsn: String
    let environment: String

    /// `debugOptIn` turns a Debug simulator launch on for one run, to check the reporting itself.
    init?(info: [String: Any]?, isReleaseBuild: Bool, isSimulator: Bool, debugOptIn: Bool) {
        guard isReleaseBuild || !isSimulator || debugOptIn else { return nil }

        let value = (info?["SENTRY_DSN"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // https://<public key>@<host>/<project id>. An xcconfig cuts an unescaped "//" and leaves "https:".
        guard let url = URL(string: value),
              url.scheme == "https",
              url.user()?.isEmpty == false,
              url.host()?.isEmpty == false,
              Int(url.lastPathComponent) != nil
        else { return nil }

        dsn = value
        environment = isReleaseBuild ? "production" : "staging"
    }
}
