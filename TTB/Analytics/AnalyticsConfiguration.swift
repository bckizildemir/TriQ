import Foundation

/// The PostHog project key and ingest host, read from the Info.plist keys that `Secrets.xcconfig` fills.
///
/// `init(info:)` returns `nil` unless both are present and valid, and a `nil` configuration means a
/// no-op service. The host is never defaulted: the SDK would fall back to its US host on a bad value,
/// which would send EU users' data out of the EU region.
struct AnalyticsConfiguration: Equatable, Sendable {
    let projectKey: String
    let host: URL

    init?(info: [String: Any]?) {
        let key = (info?["POSTHOG_API_KEY"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hostString = (info?["POSTHOG_HOST"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // A project key starts with `phc_`. A personal API key (`phx_`) would be rejected by the server.
        guard key.hasPrefix("phc_"), key.count > 4,
              let host = URL(string: hostString),
              host.scheme == "https",
              host.host()?.isEmpty == false
        else { return nil }

        projectKey = key
        self.host = host
    }
}
