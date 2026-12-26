/// Stands in for the seconds `ContentSafetyStore` gives the server. A test ends the wait itself.
@MainActor
final class ServerWait {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var isOver = false

    nonisolated func wait() async {
        await suspend()
    }

    /// Ends the wait and lets the store act on it.
    func end() async {
        isOver = true
        for continuation in continuations { continuation.resume() }
        continuations = []
        for _ in 0..<20 { await Task.yield() }
    }

    private func suspend() async {
        guard !isOver else { return }
        await withCheckedContinuation { continuations.append($0) }
    }
}
