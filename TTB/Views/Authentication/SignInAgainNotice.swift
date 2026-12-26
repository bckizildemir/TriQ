import SwiftUI

struct SignInAgainNotice: View {
    var body: some View {
        Label {
            Text(String(localized: "auth.login.emailChangeNotice"))
                .foregroundStyle(.primary)
        } icon: {
            Image(systemName: "envelope.badge")
                .foregroundStyle(.tint)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("login-email-change-notice")
    }
}

#Preview {
    SignInAgainNotice()
        .padding()
}
