import SwiftUI

/// The look the two 18+ screens share: the logo, a statement, and the buttons at the bottom.
struct AgeNoticeLayout<Actions: View>: View {
    let title: LocalizedStringResource
    let message: LocalizedStringResource
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                Image(decorative: "LaunchLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 72, height: 72)
                    .clipShape(.rect(cornerRadius: 16))
                    .padding(.vertical)

                Text(title)
                    .font(.largeTitle)
                    .bold()
                    .fontDesign(.rounded)
                    .foregroundStyle(Color.theme.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)

                Text(message)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack {
                actions
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .background(Color.theme.background)
        }
        .background(Color.theme.background)
    }
}
