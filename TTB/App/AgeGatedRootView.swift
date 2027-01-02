import SwiftUI

/// Asks the 18+ question before the app itself exists: no account, no listener and no shared link can open behind it.
struct AgeGatedRootView: View {
    @State private var ageGate = AgeGateModel()
    /// A link opened while the question is on screen; the app opens it afterwards.
    @State private var heldLink: URL?

    var body: some View {
        switch ageGate.answer {
        case .adult:
            AppEnvironmentRootView(initialDeepLinkURL: heldLink)
        case .underAge:
            AdultsOnlyView()
        case nil:
            AgeGateView(model: ageGate)
                .onOpenURL { heldLink = $0 }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { heldLink = $0.webpageURL }
        }
    }
}
