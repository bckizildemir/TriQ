import SwiftUI

/// Asks for the new email and the current password, then has Firebase mail a confirmation link (#262).
/// The email changes only after the user opens that link, so this sheet writes nothing to the profile.
struct ChangeEmailSheetView: View {
    let store: EmailChangeStore
    let currentEmail: String

    @Environment(\.dismiss) private var dismiss
    @State private var newEmail = ""
    @State private var password = ""
    @State private var isPasswordVisible = false

    private var canSend: Bool {
        !store.isSending
            && !newEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "profile.emailChange.sheet.newEmailPlaceholder"), text: $newEmail)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel(String(localized: "profile.emailChange.sheet.newEmailLabel"))

                    HStack {
                        if isPasswordVisible {
                            TextField(String(localized: "profile.emailChange.sheet.passwordPlaceholder"), text: $password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField(String(localized: "profile.emailChange.sheet.passwordPlaceholder"), text: $password)
                        }

                        Button(action: togglePasswordVisibility) {
                            Image(systemName: isPasswordVisible ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: isPasswordVisible ? "auth.password.hide" : "auth.password.show"))
                    }
                } footer: {
                    Text(String(localized: "profile.emailChange.sheet.explanation"))
                }

                if case .failed(let failure) = store.state {
                    Section {
                        Text(failure.errorDescription ?? "")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button(action: send) {
                        if store.isSending {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 44)
                        } else {
                            Text(String(localized: "profile.emailChange.sheet.send"))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    .disabled(!canSend)
                }
            }
            .navigationTitle(String(localized: "profile.emailChange.sheet.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SimulatorSafeSheetDismissButton {
                        Text(String(localized: "common.cancel"))
                    }
                    .disabled(store.isSending)
                }
            }
            .onAppear {
                // An error the user read last time must not greet them again.
                store.dismissFailure()
            }
        }
        // A swipe during the request would hide its result.
        .interactiveDismissDisabled(store.isSending)
    }

    private func togglePasswordVisibility() {
        isPasswordVisible.toggle()
    }

    private func send() {
        Task {
            await store.requestChange(to: newEmail, password: password, currentEmail: currentEmail)
            if store.pendingEmail != nil, store.state == .idle {
                dismiss()
            }
        }
    }
}
