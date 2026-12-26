import FirebaseAuth
import SwiftUI

struct GuestUpgradeView: View {
  @EnvironmentObject var authModel: AuthModel
  @Environment(\.analytics) private var analytics
  @Environment(\.dismiss) private var dismiss

  @State private var username = ""
  @State private var email = ""
  @State private var validation = GuestUpgradeValidation()
  @State private var isPasswordVisible = false
  @State private var isConfirmPasswordVisible = false

  var body: some View {
    NavigationStack {
      ZStack {
        Color.theme.background
          .ignoresSafeArea()

        ScrollView {
          VStack(spacing: 28) {
            VStack(spacing: 12) {
              ZStack {
                Circle()
                  .fill(Color.accentColor.opacity(0.12))
                  .frame(width: 80, height: 80)
                Image(systemName: "person.badge.plus")
                  .font(.system(size: 36, weight: .semibold))
                  .foregroundStyle(Color.accentColor)
              }

              Text(String(localized: "auth.guestUpgrade.title"))
                .font(.title2.bold())
                .foregroundStyle(Color.theme.text)

              Text(String(localized: "auth.guestUpgrade.body"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            }
            .padding(.top, 24)

            VStack(spacing: 16) {
              AuthGroupedFieldSection {
                AuthLabeledFieldRow<Never>(
                  label: String(localized: "auth.field.username"),
                  placeholder: String(localized: "auth.register.usernamePlaceholder"),
                  text: $username,
                  textContentType: .username,
                  accessibilityLabel: String(localized: "auth.register.usernameAccessibility")
                )

                AuthFieldDivider()

                AuthLabeledFieldRow<Never>(
                  label: String(localized: "auth.field.email"),
                  placeholder: String(localized: "auth.register.emailPlaceholder"),
                  text: $email,
                  keyboardType: .emailAddress,
                  textContentType: .emailAddress,
                  accessibilityLabel: String(localized: "auth.register.emailAccessibility")
                )

                AuthFieldDivider()

                AuthLabeledFieldRow<Never>(
                  label: String(localized: "auth.field.password"),
                  placeholder: String(localized: "auth.register.passwordPlaceholder"),
                  text: $validation.password,
                  textContentType: .newPassword,
                  isSecure: true,
                  isPasswordVisible: isPasswordVisible,
                  showsPasswordToggle: true,
                  onTogglePasswordVisibility: { isPasswordVisible.toggle() },
                  accessibilityLabel: String(localized: "auth.register.passwordAccessibility")
                )

                AuthFieldDivider()

                AuthLabeledFieldRow<Never>(
                  label: String(localized: "auth.field.confirm"),
                  placeholder: String(localized: "auth.register.confirmPasswordPlaceholder"),
                  text: $validation.confirmation,
                  textContentType: .newPassword,
                  isSecure: true,
                  isPasswordVisible: isConfirmPasswordVisible,
                  showsPasswordToggle: true,
                  onTogglePasswordVisibility: { isConfirmPasswordVisible.toggle() },
                  accessibilityLabel: String(localized: "auth.register.confirmPasswordAccessibility")
                )
              }

              if let error = localError {
                Text(error)
                  .font(.caption)
                  .foregroundStyle(.red)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 4)
              }

              AuthPrimaryChipButton(
                title: String(localized: "auth.guestUpgrade.createAccount"),
                isLoading: authModel.isLoading,
                loadingAccessibilityLabel: String(localized: "auth.register.loading"),
                isEnabled: isFormValid
              ) {
                Task { await createAccount() }
              }
              .accessibilityLabel(String(localized: "auth.guestUpgrade.createAccount"))
              .accessibilityHint(String(localized: "auth.guestUpgrade.accessibilityHint"))
            }
            .padding(.horizontal, 24)
          }
          .padding(.bottom, 32)
        }
      }
      .navigationTitle(String(localized: "auth.guestUpgrade.navigationTitle"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          SimulatorSafeSheetDismissButton {
            Text(String(localized: "common.cancel"))
          }
        }
      }
      // A refusal stays on the form until the person changes what was refused.
      .onChange(of: [username, email, validation.password]) {
        authModel.dismissError()
      }
      .onDisappear {
        // While a call runs its error is still to come, and Profile shows that one.
        if !authModel.isLoading { authModel.dismissError() }
      }
    }
    .accessibilityIdentifier("guest-upgrade-sheet")
  }

  private var isFormValid: Bool {
    !username.isEmpty && !email.isEmpty && !validation.password.isEmpty && !validation.confirmation.isEmpty
  }

  private var localError: String? {
    switch validation.failure {
    case .invalidEmail: String(localized: "auth.error.invalidEmail")
    case .passwordMismatch: String(localized: "auth.error.passwordsDontMatch")
    case nil: authModel.errorState.isShowing ? authModel.errorState.message : nil
    }
  }

  private func createAccount() async {
    guard validation.validate(email: email) else { return }
    guard await authModel.linkAnonymousAccount(email: email, password: validation.password, username: username)
    else { return }
    analytics.capture(.signUpCompleted)
    dismiss()
  }
}

#Preview {
  GuestUpgradeView()
    .environmentObject(AuthModel())
}
