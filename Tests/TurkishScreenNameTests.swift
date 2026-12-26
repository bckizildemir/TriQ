import Foundation
import Testing
@testable import TTB

struct TurkishScreenNameTests {
    /// The screen is "Topluluk" in Turkish, so a message that points there uses that name.
    @Test func theSubmitMessageNamesTheScreenAsItIsCalled() throws {
        let path = try #require(Bundle.main.path(forResource: "tr", ofType: "lproj"))
        let turkish = try #require(Bundle(path: path))

        let message = turkish.localizedString(forKey: "ai.trio.submitSuccessMessage", value: nil, table: nil)

        #expect(message == "Sorun onaylanırsa Topluluk'ta görünür.")
    }
}
