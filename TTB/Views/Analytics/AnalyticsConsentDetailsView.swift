import SwiftUI

/// What anonymous analytics collects and what it never does, in plain words.
/// Shared by the onboarding step and the Home prompt so the two never disagree.
struct AnalyticsConsentDetailsView: View {
  /// The Home prompt shows it under its buttons, except at the accessibility text sizes.
  var showsFootnote = true

  private let collected: [LocalizedStringKey] = [
    "analytics.consent.collected.1",
    "analytics.consent.collected.2",
    "analytics.consent.collected.3"
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 10) {
        ForEach(collected.indices, id: \.self) { index in
          Label(collected[index], systemImage: "checkmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .padding(14)
      .background(Color.theme.secondaryBackground, in: .rect(cornerRadius: 18))

      Text("analytics.consent.notCollected")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      if showsFootnote { AnalyticsConsentFootnote() }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct AnalyticsConsentFootnote: View {
  var body: some View {
    Text("analytics.consent.footnote")
      .font(.footnote)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}

#Preview {
  AnalyticsConsentDetailsView()
    .padding()
}
