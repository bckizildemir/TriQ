import SwiftUI

/// The first screen of the app. Both answers are equally easy to read, and "under 18" asks once more, because it
/// closes the app for good on this device.
struct AgeGateView: View {
    let model: AgeGateModel
    @State private var isConfirmingUnderAge = false

    var body: some View {
        AgeNoticeLayout(title: .ageGateTitle, message: .ageGateMessage) {
            Button {
                model.confirmAdult()
            } label: {
                Text(.ageGateAdult)
                    .bold()
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("age-gate-adult-button")

            Button {
                isConfirmingUnderAge = true
            } label: {
                Text(.ageGateUnderAge)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("age-gate-under-age-button")
            .confirmationDialog(
                Text(.ageGateUnderAgeConfirmTitle),
                isPresented: $isConfirmingUnderAge,
                titleVisibility: .visible
            ) {
                Button(.ageGateUnderAge, role: .destructive) { model.declareUnderAge() }
                Button(.commonCancel, role: .cancel) {}
            }
        }
    }
}

#Preview {
    AgeGateView(model: AgeGateModel(defaults: UserDefaults(suiteName: "age-gate.preview") ?? .standard))
}
