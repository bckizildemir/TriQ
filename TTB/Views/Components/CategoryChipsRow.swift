import SwiftUI

/// Horizontally scrolling row of category pills, styled after the App Store's
/// category chips: flat capsules with a subtle system fill, no glass and no shadow.
/// Tapping a chip pushes the same destination as a section's
/// "View All" button so the categories stay reachable without scrolling the feed.
struct CategoryChipsRow<Destination: View>: View {
    let categories: [Category]
    var horizontalInset: CGFloat = 16
    @ViewBuilder var destination: (Category) -> Destination

    private var chipSpacing: CGFloat { 8 }

    var body: some View {
        ScrollView(.horizontal) {
            chips
                // Chips align with the surrounding page margins while still being able
                // to scroll edge-to-edge underneath them.
                .padding(.horizontal, horizontalInset)
                .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .padding(.horizontal, -horizontalInset)
    }

    private var chips: some View {
        HStack(spacing: chipSpacing) {
            ForEach(categories) { category in
                NavigationLink {
                    destination(category)
                } label: {
                    CategoryChipLabel(category: category)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home-category-chip-\(category.id)")
                .accessibilityLabel(Text(category.displayName))
                .accessibilityHint(Text(String(localized: "main.home.categoryChipHint")))
            }
        }
    }
}

private struct CategoryChipLabel: View {
    let category: Category

    /// Icon size follows Dynamic Type, relative to the label's text style.
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 20

    private var accentColor: Color {
        category.colorToken.color
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: category.iconSystemName)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(accentColor)

            Text(category.displayName)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        // Padding only, no fixed height, so the chip grows with Dynamic Type.
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .fixedSize(horizontal: true, vertical: false)
        .background(.fill.secondary, in: .capsule)
        .contentShape(.capsule)
    }
}

#Preview {
    NavigationStack {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                CategoryChipsRow(categories: Category.defaultCategories.filter { $0.id != "Daily" }) { category in
                    Text(category.displayName)
                }

                Text(verbatim: "Today's Questions")
                    .font(.title2.bold())
            }
            .padding(.horizontal)
        }
        .background(Color.theme.background)
    }
}
