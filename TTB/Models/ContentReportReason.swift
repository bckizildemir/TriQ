import Foundation

/// Why a user reports content. The raw values are the ones `functions/contentReports.js` accepts.
enum ContentReportReason: String, CaseIterable, Identifiable {
    case hate
    case harassment
    case sexual
    case violence
    case selfHarm
    case spam
    case other

    var id: Self { self }
}
