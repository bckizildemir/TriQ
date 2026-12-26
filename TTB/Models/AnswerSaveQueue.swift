import Foundation

/// The order in which the saves of one question touch the backend, and what they left there.
///
/// Every write replaces the whole answer, and a photo lives at one fixed file per slot. So two saves
/// of the same question that overlap can undo each other's text, URL or file. The queue stops that:
///
/// - One answer write at a time, and the first write of each save in the order the user saved.
/// - One file operation at a time per slot.
/// - Each write starts from ``confirmed``, what the last successful write left on the server, and
///   changes only what its own save changed. The cache cannot serve as that base: optimistic
///   writes and listener snapshots both land in it.
///
/// An upload does not hold the answer: a text edit made while a slow photo uploads is stored at once.
@MainActor
final class AnswerSaveQueue {
    /// Saves of one question in one session. Another user's saves never wait for these or build on them.
    struct Key: Hashable {
        let questionId: String
        let session: Int
        let userID: String?

        init(_ plan: AnswerSavePlan) {
            self.init(questionId: plan.questionId, session: plan.session, userID: plan.userID)
        }

        init(questionId: String, session: Int, userID: String?) {
            self.questionId = questionId
            self.session = session
            self.userID = userID
        }
    }

    enum Resource: Hashable {
        case answer
        case file(slot: Int)
    }

    /// What one slot holds: a stored image, or nothing.
    struct StoredImage {
        let url: String?
        let attribution: AnswerImageAttribution?
    }

    /// The cached answer before the first of these saves, for a rollback when none was stored.
    private(set) var base: UserAnswer?

    /// What the last successful write left on the server.
    var confirmed: NormalizedAnswer?

    /// What the card shows for the newest save.
    var shown: NormalizedAnswer = .empty

    /// Images the user picked whose upload or URL did not make it, by slot.
    var lost: [Int: SlotImage] = [:]

    /// Slot changes of a save that failed after a newer one had started. The newer editor opened with
    /// them already showing, so the newer save has to carry them.
    var unwritten: [Int: StoredImage] = [:]

    /// URLs that must not come back from a late snapshot: the user removed the photo, or its file is
    /// gone. Outlives the running saves, because the snapshot can too.
    private var deadURLs: [Int: String] = [:]

    /// What each unfinished save showed when the user made it, by sequence.
    private var optimistic: [Int: NormalizedAnswer] = [:]

    /// The newest save that changed each slot's image.
    private var slotOwner: [Int: Int] = [:]

    private var awaitingFirstWrite: Set<Int> = []
    private var busy: Set<Resource> = []
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var waitingSteps: Int { waiters.count }

    var isIdle: Bool { optimistic.isEmpty }

    // MARK: - The saves

    /// Takes in a save the user just made and returns what to show for it.
    ///
    /// `kept` is the draft that still waits to be tried again. An editor takes it out of the model, so
    /// when it is still there, the user has not seen its photos and this save must not drop them.
    func add(_ plan: AnswerSavePlan, cached: NormalizedAnswer?, kept: AnswerDraft?) -> NormalizedAnswer {
        if isIdle {
            base = plan.previous
            confirmed = nil
            unwritten = [:]
            slotOwner = [:]
        }

        for slot in 0 ..< AnswerDraft.slotCount where plan.changesImage(at: slot) {
            slotOwner[slot] = plan.sequence
            let removed = plan.optimistic.urls[slot] == nil && !plan.uploads(to: slot)
            deadURLs[slot] = removed ? plan.baseline.urls[slot] : nil
        }

        lost = [:]
        for slot in 0 ..< AnswerDraft.slotCount where !plan.changesImage(at: slot) {
            guard let image = kept?[slot].image, image.isPending else { continue }
            lost[slot] = image
        }

        // The editor may have opened before an earlier upload landed: it then shows an empty slot,
        // while the cache holds the photo. The user did not open with a photo they could remove.
        // It may also have opened with a photo whose URL was then not stored: that one is gone.
        shown = plan.optimistic.replacingImages { slot in
            guard !plan.changesImage(at: slot) else { return nil }
            let source = plan.optimistic.urls[slot] == nil ? cached : plan.optimistic
            guard let url = source?.urls[slot], url != deadURLs[slot] else {
                return StoredImage(url: nil, attribution: nil)
            }
            return StoredImage(url: url, attribution: source?.attributions[slot])
        }
        optimistic[plan.sequence] = shown
        return shown
    }

    /// Marks a save as running, so later ones wait for its first write.
    func start(_ plan: AnswerSavePlan) {
        guard optimistic[plan.sequence] != nil else { return }
        awaitingFirstWrite.insert(plan.sequence)
    }

    func end(_ plan: AnswerSavePlan) {
        optimistic[plan.sequence] = nil
        awaitingFirstWrite.remove(plan.sequence)
        wakeWaiters()
    }

    func isSuperseded(_ plan: AnswerSavePlan) -> Bool {
        optimistic.keys.contains { $0 > plan.sequence }
    }

    /// Whether `plan` is still the newest save that changed the image in `slot`.
    func owns(_ slot: Int, _ plan: AnswerSavePlan) -> Bool {
        slotOwner[slot] == plan.sequence
    }

    /// Whether a save newer than `plan` changed the image in `slot`.
    func isTakenOver(_ slot: Int, after plan: AnswerSavePlan) -> Bool {
        (slotOwner[slot] ?? 0) > plan.sequence
    }

    // MARK: - What to write

    /// The answer the first write of `plan` stores: its own changes on top of what is stored.
    func firstWrite(of plan: AnswerSavePlan) -> NormalizedAnswer {
        let own = optimistic[plan.sequence] ?? plan.optimistic
        return own.replacingImages { slot in
            guard !plan.changesImage(at: slot) else { return nil }
            if let carried = unwritten[slot] { return carried }
            if let url = confirmed?.urls[slot] {
                return StoredImage(url: url, attribution: confirmed?.attributions[slot])
            }
            guard let url = own.urls[slot], url == deadURLs[slot] else { return nil }
            return StoredImage(url: nil, attribution: nil)
        }
    }

    /// Hands the image changes of a failed save to the newer save that is waiting.
    func handOver(_ plan: AnswerSavePlan) {
        for slot in 0 ..< AnswerDraft.slotCount where plan.changesImage(at: slot) && !plan.uploads(to: slot) {
            unwritten[slot] = StoredImage(
                url: plan.optimistic.urls[slot],
                attribution: plan.optimistic.attributions[slot]
            )
        }
    }

    /// A stored photo is showing in `slot`: its URL is alive, also when it equals an old one.
    func revive(_ slot: Int) {
        deadURLs[slot] = nil
    }

    func bury(_ url: String, in slot: Int) {
        deadURLs[slot] = url
    }

    /// Forgets the removals that did not reach the server, once the card shows `answer` again.
    func forgetRemovals(stillIn answer: NormalizedAnswer?) {
        for slot in 0 ..< AnswerDraft.slotCount where answer?.urls[slot] != nil {
            deadURLs[slot] = nil
        }
    }

    // MARK: - Turns

    /// Waits until no earlier save still owes its first write and nobody else is writing.
    func takeFirstTurn(_ plan: AnswerSavePlan) async {
        await take(.answer) { self.awaitingFirstWrite.contains { $0 < plan.sequence } }
    }

    /// Ends the turn of a first write, also of one that failed or was skipped.
    func endFirstTurn(_ plan: AnswerSavePlan) {
        awaitingFirstWrite.remove(plan.sequence)
        give(.answer)
    }

    func take(_ resource: Resource) async {
        await take(resource) { false }
    }

    func give(_ resource: Resource) {
        busy.remove(resource)
        wakeWaiters()
    }

    private func take(_ resource: Resource, whileBlocked isBlocked: () -> Bool) async {
        while busy.contains(resource) || isBlocked() {
            await withCheckedContinuation { waiters.append($0) }
        }
        busy.insert(resource)
    }

    private func wakeWaiters() {
        let woken = waiters
        waiters = []
        for waiter in woken { waiter.resume() }
    }
}

extension AnswerSavePlan {
    func uploads(to slot: Int) -> Bool {
        uploads.contains { $0.slotIndex == slot }
    }

    /// Whether the user changed the image in `slot`: picked, removed or replaced it.
    func changesImage(at slot: Int) -> Bool {
        uploads(to: slot) || optimistic.urls[slot] != baseline.urls[slot]
    }
}

extension NormalizedAnswer {
    /// This answer with the image of each slot for which `replacement` returns one.
    func replacingImages(_ replacement: (Int) -> AnswerSaveQueue.StoredImage?) -> NormalizedAnswer {
        var urls = urls
        var attributions = attributions
        for slot in 0 ..< AnswerDraft.slotCount {
            guard let image = replacement(slot) else { continue }
            urls[slot] = image.url
            attributions[slot] = image.attribution
        }
        return NormalizedAnswer(texts: texts, urls: urls, attributions: attributions)
    }
}
