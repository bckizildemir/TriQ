import SwiftUI

/// Everyone the user blocked, newest first, with a way back.
struct BlockedPeopleView: View {
    let contentSafety: ContentSafetyStore

    @Environment(\.toastCenter) private var toastCenter
    @State private var unblockingIDs: Set<BlockedPerson.ID> = []

    var body: some View {
        List {
            if !contentSafety.blockedPeople.isEmpty {
                if contentSafety.listState == .failed {
                    Section {
                        Label(String(localized: .blockedPeopleFailedTitle), systemImage: "wifi.exclamationmark")
                        Button(String(localized: "common.retry"), action: retry)
                    }
                }

                Section {
                    ForEach(contentSafety.blockedPeople) { person in
                        BlockedPersonRow(
                            displayName: person.displayName,
                            blockedAt: person.blockedAt,
                            isUnblocking: unblockingIDs.contains(person.id)
                        ) {
                            unblock(person)
                        }
                    }
                } footer: {
                    Text(.blockedPeopleFooter)
                }
            }
        }
        .overlay {
            if contentSafety.blockedPeople.isEmpty {
                BlockedPeoplePlaceholder(listState: contentSafety.listState, onRetry: retry)
            }
        }
        .navigationTitle(Text(.blockedPeopleTitle))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func retry() {
        Task {
            await contentSafety.retry()
        }
    }

    private func unblock(_ person: BlockedPerson) {
        guard unblockingIDs.insert(person.id).inserted else { return }
        Task {
            defer { unblockingIDs.remove(person.id) }
            do {
                try await contentSafety.unblock(person)
            } catch {
                toastCenter.showError((error as? ContentSafetyError ?? .failed).message)
            }
        }
    }
}

#Preview {
    NavigationStack {
        BlockedPeopleView(contentSafety: ContentSafetyStore())
    }
}
