import SwiftUI

struct BlockedPersonRow: View {
    let displayName: String?
    let blockedAt: Date?
    let isUnblocking: Bool
    let onUnblock: () -> Void

    private var name: String {
        displayName.map(UserHandleFormatter.handle) ?? String(localized: .blockedPeopleUnnamed)
    }

    var body: some View {
        // Large text puts the button under the name instead of squeezing both.
        ViewThatFits(in: .horizontal) {
            HStack {
                BlockedPersonLabel(name: name, blockedAt: blockedAt)
                    .fixedSize()
                Spacer()
                unblockButton
            }

            VStack(alignment: .leading) {
                BlockedPersonLabel(name: name, blockedAt: blockedAt)
                unblockButton
            }
        }
    }

    private var unblockButton: some View {
        Button(action: onUnblock) {
            Text(.blockedPeopleUnblock)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .disabled(isUnblocking)
        .accessibilityLabel(Text(.blockedPeopleUnblockAccessibility(name)))
    }
}

#Preview {
    List {
        BlockedPersonRow(displayName: "berk", blockedAt: .now, isUnblocking: false) {}
        BlockedPersonRow(displayName: nil, blockedAt: nil, isUnblocking: true) {}
    }
}
