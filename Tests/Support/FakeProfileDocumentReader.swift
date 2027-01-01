import Foundation
@testable import TTB

/// Serves the user document a test sets. The data is taken when the read starts, as a server read
/// would see it, so a test can change `document` while a read is still on its way.
@MainActor
final class FakeProfileDocumentReader: ProfileDocumentReading {
    var document: [String: Any]?
    /// When set, every read waits here before it returns.
    var gate: TestGate?
    /// When set, a read that must reach the server fails with it.
    var serverError: (any Error)?

    private let reads: AsyncStream<Void>
    private let readSignal: AsyncStream<Void>.Continuation

    init(document: [String: Any]? = nil) {
        self.document = document
        (reads, readSignal) = AsyncStream.makeStream()
    }

    func waitUntilRead() async {
        for await _ in reads { return }
    }

    func userDocument(userId: String) async throws -> [String: Any]? {
        let served = document
        readSignal.yield()
        await gate?.pass()
        return served
    }

    func userDocumentFromServer(userId: String) async throws -> [String: Any]? {
        if let serverError { throw serverError }
        return try await userDocument(userId: userId)
    }
}
