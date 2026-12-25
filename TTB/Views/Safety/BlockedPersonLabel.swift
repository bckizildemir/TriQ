import SwiftUI

struct BlockedPersonLabel: View {
    let name: String
    let blockedAt: Date?

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading) {
            Text(name)

            if let blockedAt {
                Text(.blockedPeopleDate(
                    blockedAt.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale))
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    BlockedPersonLabel(name: "@berk", blockedAt: .now)
}
