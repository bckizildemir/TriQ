import Foundation

extension ContentReportReason {
    var title: LocalizedStringResource {
        switch self {
        case .hate: .reportReasonHate
        case .harassment: .reportReasonHarassment
        case .sexual: .reportReasonSexual
        case .violence: .reportReasonViolence
        case .selfHarm: .reportReasonSelfHarm
        case .spam: .reportReasonSpam
        case .other: .reportReasonOther
        }
    }
}
