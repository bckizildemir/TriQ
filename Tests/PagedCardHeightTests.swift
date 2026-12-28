import SwiftUI
import Testing
@testable import TTB

/// The pager centers a card taller than itself, so a cap cuts the first line of the question.
@MainActor
struct PagedCardHeightTests {
    @Test(arguments: [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5])
    func theLargestTextSizesShowTheWholeCard(size: DynamicTypeSize) {
        #expect(PagedCardView.shownHeight(ofCard: 1100, maximum: 620, dynamicTypeSize: size) == 1100)
    }

    @Test(arguments: [DynamicTypeSize.xSmall, .large, .xxxLarge])
    func theNormalTextSizesKeepTheirCap(size: DynamicTypeSize) {
        #expect(PagedCardView.shownHeight(ofCard: 1100, maximum: 620, dynamicTypeSize: size) == 620)
        #expect(PagedCardView.shownHeight(ofCard: 438, maximum: 620, dynamicTypeSize: size) == 438)
    }
}
