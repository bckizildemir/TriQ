import Foundation
import SwiftUI

/// Everything one save needs, decided before any of it happens.
///
/// Deciding up front is what removes the ordering hazard: the old protocol had five methods a caller
/// had to invoke in a mandated sequence, each re-deriving what the previous one had already computed,
/// with nothing in the type system to stop them being called out of order.
struct AnswerSavePlan {
    let questionId: String

    /// The editor's draft as the user left it, handed back if the save fails.
    let draft: AnswerDraft

    /// What the editor opened with. Only used to notice images the user removed.
    let baseline: NormalizedAnswer

    /// What the cache held before the optimistic write, kept verbatim so a rollback restores it
    /// exactly — same timestamp, same user id — rather than looking like a fresh answer.
    let previous: UserAnswer?

    /// What to show and store immediately. Slots still owing an upload contribute no URL yet.
    let optimistic: NormalizedAnswer

    let uploads: [AnswerImageUpload]

    /// The picked image of each slot that owes an upload, as the device already has it. The Home card
    /// shows these at once, until the Storage copy is ready. A suggestion slot appears here only when
    /// the editor had finished loading its preview.
    let previews: [Int: UIImage]

    /// Which save this is, among all the saves the store has planned: later saves get higher numbers.
    /// ``AnswerSaveQueue`` orders the saves of a question by it.
    let sequence: Int

    /// The host's session when the save was planned. When the host's session has changed by the time
    /// a step runs, the user this save was for is gone and the step must not write.
    let session: Int

    /// The signed-in user when the save was planned. Firebase switches the current user a moment
    /// before the host's session changes, so the session alone leaves that gap open.
    let userID: String?
}

/// Why a save stopped before it wrote anything.
private enum AnswerSaveSkipped: Error {
    case sessionEnded
}

/// A write that ended in an error, with what that says about the server.
private struct AnswerWriteFailure: Error {
    let underlying: any Error

    /// Whether the server can hold the answer all the same, because only its reply got lost.
    let mayBeStored: Bool
}

/// Saves an answer draft: one entry point, one order, one place the choreography lives.
///
/// Replaces ~250 lines of persistence orchestration that sat in `QuestionCardExpandedView` and three
/// entry points on `QuestionModel` that could only be called in one sequence. The store owns the
/// choreography, with one ``AnswerSaveQueue`` per question for saves that overlap, and nothing else —
/// the cached answer stays on `QuestionModel`, where its readers and
/// the Firestore listener that feeds it already are.
///
/// A save outlives the editor that starts it: ``save(_:baseline:for:in:)`` returns as soon as the
/// optimistic write is visible, and the uploads carry on afterwards. That is why failures are
/// reported to a host rather than returned, and why the three phases are separately callable — it is
/// what lets a test await the part that used to be unobservable.
@MainActor
final class AnswerDraftStore {
    private nonisolated let persister: AnswerPersisting?
    private nonisolated let images: AnswerImageStoring
    private nonisolated let cacheSeeder: any AnswerImageCacheSeeding
    private nonisolated let retryPolicy: AnswerSaveRetryPolicy

    /// Numbers the plans, so the newest save of a question can be told from an older one.
    private var plannedSaves = 0

    /// Who wrote each question a save was made for. Every pending and failed answer comes from a
    /// save, so this is enough to find them by author.
    private var questionAuthors: [String: String] = [:]

    /// What keeps overlapping saves of one question from undoing each other.
    private var queues: [AnswerSaveQueue.Key: AnswerSaveQueue] = [:]

    /// `persister` is optional to preserve the existing local mode: with no backend configured,
    /// saving updates the cache and nothing else, exactly as `persistAnswers` did when
    /// `questionService` was nil. AD-3 and AD-5 are where that optionality should go away.
    nonisolated init(
        persister: AnswerPersisting?,
        images: AnswerImageStoring,
        cacheSeeder: any AnswerImageCacheSeeding = NukeAnswerImageCacheSeeder(),
        retryPolicy: AnswerSaveRetryPolicy = .standard
    ) {
        self.persister = persister
        self.images = images
        self.cacheSeeder = cacheSeeder
        self.retryPolicy = retryPolicy
    }

    /// Starts a save. Returns whether there was anything to do.
    ///
    /// The caller may dismiss as soon as this returns; the rest completes in the background.
    @discardableResult
    func save(
        _ draft: AnswerDraft,
        baseline: NormalizedAnswer,
        for questionId: String,
        previewImages: [Int: UIImage] = [:],
        authorID: String? = nil,
        in host: any AnswerDraftHost
    ) -> Bool {
        remember(authorID, of: questionId)
        guard let plan = plan(
            for: draft,
            baseline: baseline,
            questionId: questionId,
            previewImages: previewImages,
            in: host
        ) else {
            return false
        }

        applyOptimistically(plan, in: host)
        // Here and not in the task: the order of the saves must not depend on when their tasks start.
        queue(for: plan).start(plan)
        Task { await finish(plan, in: host) }
        return true
    }

    /// Whether an answer of the reader on any question of this author is not safely saved. It does
    /// not depend on which questions are loaded or on screen.
    func hasUnsafeAnswer(byAuthor authorID: String?, in host: any AnswerDraftHost) -> Bool {
        guard let authorID else { return false }
        let questionIds = questionAuthors.filter { $0.value == authorID }.map(\.key)
        return hasUnsafeAnswer(for: questionIds, in: host)
    }

    /// Whether one of these questions has an answer that is not safely saved: its save still runs,
    /// or it failed and only the kept draft holds it.
    func hasUnsafeAnswer(for questionIds: [String], in host: any AnswerDraftHost) -> Bool {
        questionIds.contains { questionId in
            let key = AnswerSaveQueue.Key(
                questionId: questionId,
                session: host.answerSessionEpoch,
                userID: host.currentUserID
            )
            return host.unsavedDraft(for: questionId) != nil || queues[key]?.isIdle == false
        }
    }

    /// Saves and waits for the outcome. True only when nothing of the answer is left to try again.
    func saveConfirmed(
        _ draft: AnswerDraft,
        baseline: NormalizedAnswer,
        for questionId: String,
        previewImages: [Int: UIImage] = [:],
        authorID: String? = nil,
        in host: any AnswerDraftHost
    ) async -> Bool {
        remember(authorID, of: questionId)
        guard let plan = plan(
            for: draft,
            baseline: baseline,
            questionId: questionId,
            previewImages: previewImages,
            in: host
        ) else {
            return !hasUnsafeAnswer(for: [questionId], in: host)
        }

        applyOptimistically(plan, in: host)
        queue(for: plan).start(plan)
        return await finish(plan, in: host)
    }

    private func remember(_ authorID: String?, of questionId: String) {
        if let authorID {
            questionAuthors[questionId] = authorID
        }
    }

    /// Decides whether this draft is worth saving, and what saving it means.
    ///
    /// Two questions, both answered by comparing normalized values. Did the editor change anything
    /// since it opened? And is the result actually different from what is cached? The second is what
    /// `shouldPersistAnswers` did, including its special case for a question with no answer yet —
    /// which is just a comparison against the empty answer.
    ///
    /// A slot still owing an upload always warrants a save, without comparison: it is new by
    /// definition. That replaces the `allowEmpty` flag the old cache method needed.
    func plan(
        for draft: AnswerDraft,
        baseline: NormalizedAnswer,
        questionId: String,
        previewImages: [Int: UIImage] = [:],
        in host: any AnswerDraftHost
    ) -> AnswerSavePlan? {
        guard draft.hasChanges(against: baseline) else { return nil }

        let optimistic = draft.normalized()
        let previous = host.currentAnswer(for: questionId)
        let uploads = draft.pendingUploads

        guard !uploads.isEmpty || optimistic != (previous.map(NormalizedAnswer.init) ?? .empty) else {
            return nil
        }

        plannedSaves += 1

        return AnswerSavePlan(
            questionId: questionId,
            draft: draft,
            baseline: baseline,
            previous: previous,
            optimistic: optimistic,
            uploads: uploads,
            previews: Self.previews(for: uploads, suggestionImages: previewImages),
            sequence: plannedSaves,
            session: host.answerSessionEpoch,
            userID: host.currentUserID
        )
    }

    /// The image the device holds for each slot owing an upload: a library pick is the image itself,
    /// a suggestion is the preview the editor already loaded (none yet means no optimistic image).
    private static func previews(
        for uploads: [AnswerImageUpload],
        suggestionImages: [Int: UIImage]
    ) -> [Int: UIImage] {
        var previews: [Int: UIImage] = [:]
        for upload in uploads {
            switch upload.source {
            case let .local(image):
                previews[upload.slotIndex] = image
            case .suggestion:
                previews[upload.slotIndex] = suggestionImages[upload.slotIndex]
            }
        }
        return previews
    }

    /// Shows the answer as saved before it is, pending images included.
    ///
    /// The pending images are replaced as a set: a slot this save does not upload to must not keep
    /// the image an earlier save left there.
    func applyOptimistically(_ plan: AnswerSavePlan, in host: any AnswerDraftHost) {
        let queue = queue(for: plan)
        let answer = queue.add(
            plan,
            cached: cachedAnswer(for: plan, in: host),
            kept: host.unsavedDraft(for: plan.questionId)
        )
        host.cache(answer, for: plan.questionId)
        host.setPendingImages(plan.previews, for: plan.questionId)
        host.keepUnsavedDraft(nil, for: plan.questionId)
        keepLostImages(of: queue, for: plan.questionId, in: host)
    }

    /// Persists the answer, uploads any images, then stores the URLs that arrived. ``AnswerSaveQueue``
    /// keeps these steps from undoing those of another save of the same question.
    ///
    /// A save outlives its session: the store lives as long as the app, and the user can sign out or
    /// switch account while an upload runs. Every step after an `await` first checks
    /// ``hasEnded(_:in:)`` and, for a save of an ended session, stops: the persister writes for the
    /// *current* user and the cache now belongs to the next one, so a later write would put this
    /// answer into someone else's. It does not delete the files it uploaded either: an answer image
    /// is addressed by question and slot, and the delete acts for the current user, so after a
    /// switch it would remove that user's file at the same path. A leftover file of the ended
    /// session is the lesser harm.
    ///
    /// Returns whether the text and every photo of this save were stored.
    @discardableResult
    func finish(_ plan: AnswerSavePlan, in host: any AnswerDraftHost) async -> Bool {
        let queue = queue(for: plan)
        queue.start(plan)
        defer { queue.end(plan) }

        guard let emptied = await storeAnswer(plan, queue, in: host) else { return false }
        let unreferenced = await storeImages(plan, queue, emptied: emptied, in: host)
        await deleteImages(at: unreferenced, plan, queue, in: host)
        return queue.lost.isEmpty
    }

    // MARK: - Phases

    /// Stores the text and the images that need no upload.
    ///
    /// Returns the slots whose old file may have to go, or `nil` when the save ends here.
    private func storeAnswer(
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        in host: any AnswerDraftHost
    ) async -> Set<Int>? {
        await queue.takeFirstTurn(plan)
        defer { queue.endFirstTurn(plan) }

        let answer = queue.firstWrite(of: plan)
        do {
            // A newer save carries this one's text, so resending it is pointless, except for a photo
            // that only this save holds.
            try await persist(answer, plan, in: host) {
                !queue.isSuperseded(plan) || plan.uploads.contains { queue.owns($0.slotIndex, plan) }
            }
        } catch {
            // The cache and the error line are the next session's by now: touch neither.
            guard !hasEnded(plan, in: host) else { return nil }

            host.didFailToStore(for: plan.questionId)
            if queue.isSuperseded(plan) {
                leaveToNewerSave(
                    plan,
                    queue,
                    after: (error as? AnswerWriteFailure)?.underlying ?? error,
                    in: host
                )
            } else {
                rollBack(plan, queue, unsaved: answer, in: host)
            }
            return nil
        }

        let before = queue.confirmed ?? queue.base.map(NormalizedAnswer.init)
        let carriedSlots = queue.unwritten.keys
        let emptied = (0 ..< AnswerDraft.slotCount).filter { slot in
            answer.urls[slot] == nil && (plan.baseline.urls[slot] != nil || carriedSlots.contains(slot))
        }
        queue.confirmed = answer
        queue.unwritten = [:]
        if !hasEnded(plan, in: host) {
            host.didStore(answer, for: plan.questionId)
            // A snapshot during the write put the answer from before it back on the card.
            if cachedAnswer(for: plan, in: host) == before {
                host.cache(queue.shown, for: plan.questionId)
            }
        }
        return Set(emptied)
    }

    /// Uploads the picked images and stores their URLs. Returns the slots whose file nothing refers to:
    /// those the first write `emptied`, and uploads whose URL was refused.
    ///
    /// When the reply to the URL write got lost, the server may refer to the files, so they stay. A
    /// leftover file is the lesser harm.
    ///
    /// A slot that a newer save changed meanwhile is left alone: that save decides what it shows.
    private func storeImages(
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        emptied: Set<Int>,
        in host: any AnswerDraftHost
    ) async -> Set<Int> {
        guard !plan.uploads.isEmpty, !hasEnded(plan, in: host) else { return emptied }
        let outcomes = await upload(plan, queue, in: host)

        await queue.take(.answer)
        defer { queue.give(.answer) }
        guard !hasEnded(plan, in: host) else { return [] }

        let settled = outcomes.filter { queue.owns($0.slotIndex, plan) }
        let failures = settled.compactMap(\.failure)
        let uploaded = settled.filter { $0.failure == nil }

        // No Storage copy is coming for a failed slot: stop showing its image, so the card reads as
        // the error says. The picked image goes back to the editor.
        for failure in failures {
            host.releasePendingImage(slotIndex: failure.slotIndex, for: plan.questionId)
            queue.lost[failure.slotIndex] = plan.draft[failure.slotIndex].image
        }
        // Now and not after the write below: a save the user makes meanwhile keeps what the draft holds.
        if !failures.isEmpty { keepLostImages(of: queue, for: plan.questionId, in: host) }

        var unreferenced = emptied
        var takenBack: Set<Int> = []
        if !uploaded.isEmpty {
            showUploaded(uploaded, plan, queue, in: host)
            // A snapshot replaces the cache during the upload, but it is no base for this write: it may
            // be older than this save. The last writer wins over another device's edit, rather than the
            // photo being lost whenever any snapshot arrived.
            let answer = (queue.confirmed ?? queue.shown).applying(uploaded)
            do {
                try await persist(answer, plan, in: host) {
                    uploaded.contains { queue.owns($0.slotIndex, plan) }
                }
                queue.confirmed = answer
                guard !hasEnded(plan, in: host) else { return [] }
                host.didStore(answer, for: plan.questionId)
                settle(uploaded, plan, queue, in: host)
            } catch {
                guard !hasEnded(plan, in: host) else { return [] }
                host.didFailToStore(for: plan.questionId)
                let mayBeStored = (error as? AnswerWriteFailure)?.mayBeStored ?? false
                takenBack = takeBack(uploaded, plan, queue, mayBeStored: mayBeStored, in: host)
                if mayBeStored {
                    unreferenced.subtract(uploaded.map(\.slotIndex))
                } else {
                    unreferenced.formUnion(takenBack)
                }
            }
        }

        // One error line is enough: `takeBack` has reported when it took an image back.
        if takenBack.isEmpty, let failure = failures.first {
            host.report(
                .imageUploadFailed(
                    slotIndex: failure.slotIndex,
                    underlyingDescription: failure.error.localizedDescription
                )
            )
        }
        return unreferenced
    }

    /// Sends `answer` to the backend, once more after a short wait if the first attempt failed in a
    /// way ``AnswerSaveRetryPolicy`` calls transient. The cache keeps showing the optimistic answer
    /// meanwhile; the caller rolls back only when this throws.
    ///
    /// No second attempt when the task is cancelled, or when a newer save made this write
    /// unnecessary during the wait (`isStillNeeded`). The first error is thrown in both cases. A
    /// failed write throws ``AnswerWriteFailure``.
    ///
    /// A newer *save* is what stops the retry, not a changed cache. The user-answers listener also
    /// replaces the cache, with what the server holds, and the server does not hold this answer yet:
    /// that is the very case the retry exists for (a fresh guest's Q1 fails cold while Q2 commits).
    private func persist(
        _ answer: NormalizedAnswer,
        _ plan: AnswerSavePlan,
        in host: any AnswerDraftHost,
        isStillNeeded: () -> Bool
    ) async throws {
        guard let persister else { return }

        // The user can change between planning and here, and the persister writes for whoever is
        // signed in now. `finish` treats this throw as an ended session: no rollback, no report.
        guard !hasEnded(plan, in: host) else { throw AnswerSaveSkipped.sessionEnded }

        do {
            try await persister.save(answer, for: plan.questionId)
        } catch let firstError {
            let firstFailure = AnswerWriteFailure(
                underlying: firstError,
                mayBeStored: !retryPolicy.isRefusal(firstError)
            )
            guard retryPolicy.isRetryable(firstError), !Task.isCancelled else { throw firstFailure }

            do {
                try await retryPolicy.wait()
            } catch {
                throw firstFailure
            }

            guard !Task.isCancelled, !hasEnded(plan, in: host), isStillNeeded() else { throw firstFailure }
            do {
                try await persister.save(answer, for: plan.questionId)
            } catch {
                // A refused second attempt does not undo a first one whose reply got lost.
                throw AnswerWriteFailure(
                    underlying: error,
                    mayBeStored: firstFailure.mayBeStored || !retryPolicy.isRefusal(error)
                )
            }
        }
    }

    /// Uploads every pending slot concurrently.
    ///
    /// Outcomes never throw, so one slot failing neither cancels the others nor discards the URLs
    /// that did arrive.
    private func upload(
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        in host: any AnswerDraftHost
    ) async -> [AnswerImageUploadOutcome] {
        await withTaskGroup(of: AnswerImageUploadOutcome?.self) { group in
            for upload in plan.uploads {
                group.addTask { await self.upload(upload, plan, queue, in: host) }
            }

            var outcomes: [AnswerImageUploadOutcome] = []
            for await outcome in group {
                if let outcome { outcomes.append(outcome) }
            }
            return outcomes
        }
    }

    /// Uploads one image, after any earlier upload or delete of the same file. Returns `nil` when a
    /// newer save took over the slot, or the session ended, before its turn came.
    private func upload(
        _ upload: AnswerImageUpload,
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        in host: any AnswerDraftHost
    ) async -> AnswerImageUploadOutcome? {
        let file = AnswerSaveQueue.Resource.file(slot: upload.slotIndex)
        await queue.take(file)
        defer { queue.give(file) }
        guard queue.owns(upload.slotIndex, plan), !hasEnded(plan, in: host) else { return nil }
        return await images.upload(upload, questionId: plan.questionId)
    }

    /// Removes the files of slots that the stored answer leaves empty. Best effort — a leftover file
    /// is not worth failing a save that otherwise succeeded.
    ///
    /// Checks before each delete, not once: the loop awaits, a delete acts for whoever is signed in
    /// when it runs, and a newer save may have put its own photo at the same path.
    private func deleteImages(
        at slots: Set<Int>,
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        in host: any AnswerDraftHost
    ) async {
        for slot in slots.sorted() {
            let file = AnswerSaveQueue.Resource.file(slot: slot)
            await queue.take(file)
            defer { queue.give(file) }
            guard !hasEnded(plan, in: host) else { return }
            guard queue.confirmed?.urls[slot] == nil, !queue.isTakenOver(slot, after: plan) else { continue }
            try? await images.deleteAnswerImage(questionId: plan.questionId, slotIndex: slot)
        }
    }

    // MARK: - What the user sees

    /// Puts the uploaded images on the card, and into a draft that waits to be tried again: without
    /// them, trying it again would delete them.
    private func showUploaded(
        _ uploaded: [AnswerImageUploadOutcome],
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        in host: any AnswerDraftHost
    ) {
        // A replaced photo keeps its download URL (fixed Storage path), and the image cache is keyed
        // by URL. Refresh it before the URL reaches the cache, so a card that loads the URL gets the
        // new photo, not the old one. The picked image itself is the new photo when we hold it.
        for case let .uploaded(slotIndex, url, _) in uploaded {
            cacheSeeder.refresh(downloadURL: url, with: plan.previews[slotIndex])
            queue.revive(slotIndex)
        }

        queue.shown = queue.shown.applying(uploaded)
        host.cache(queue.shown, for: plan.questionId)
        if let kept = host.unsavedDraft(for: plan.questionId) {
            host.keepUnsavedDraft(
                kept.fillingEmptyImages(at: uploaded.map(\.slotIndex), from: queue.shown),
                for: plan.questionId
            )
        }
    }

    /// The URLs are stored and the image cache is primed, so the card no longer needs the held images.
    private func settle(
        _ uploaded: [AnswerImageUploadOutcome],
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        in host: any AnswerDraftHost
    ) {
        let owned = uploaded.filter { queue.owns($0.slotIndex, plan) }
        // A snapshot may have landed during the URL save and replaced the answer with an older one.
        // The server holds the URLs now, so the next snapshot carries them; until then put the answer
        // back, so releasing the held image does not blank the photo. A snapshot that already holds
        // this save's URLs is the server's result (trimmed text, or another device's edit) and stays:
        // Firestore delivers snapshots in order.
        if !cachedAnswerHoldsUploadedURLs(owned, for: plan, in: host) {
            host.cache(queue.shown, for: plan.questionId)
        }
        for outcome in owned {
            host.releasePendingImage(slotIndex: outcome.slotIndex, for: plan.questionId)
        }
    }

    /// The text is stored; only the URLs failed. Takes the images off the card and gives them back to
    /// the editor. Returns their slots.
    ///
    /// When the server `mayBeStored` them, the next snapshot says so and shows them again.
    private func takeBack(
        _ uploaded: [AnswerImageUploadOutcome],
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        mayBeStored: Bool,
        in host: any AnswerDraftHost
    ) -> Set<Int> {
        let owned = Set(uploaded.map(\.slotIndex).filter { queue.owns($0, plan) })
        for case let .uploaded(slotIndex, url, _) in uploaded where owned.contains(slotIndex) {
            if !mayBeStored { queue.bury(url, in: slotIndex) }
            queue.lost[slotIndex] = plan.draft[slotIndex].image
            host.releasePendingImage(slotIndex: slotIndex, for: plan.questionId)
        }
        keepLostImages(of: queue, for: plan.questionId, in: host)
        guard !owned.isEmpty else { return [] }

        queue.shown = queue.shown.replacingImages { slot in
            owned.contains(slot) ? AnswerSaveQueue.StoredImage(url: nil, attribution: nil) : nil
        }
        host.cache(queue.shown, for: plan.questionId)
        host.report(.imageURLSaveFailed)
        return owned
    }

    /// Undoes the optimistic write of the newest save and keeps its draft: the editor closed when the
    /// save started, so this is the only copy of the answer.
    ///
    /// When the listener replaced the cache in the meantime, the cache already shows what the server
    /// holds, and putting the old answer back would overwrite that with an older state; only the
    /// images this save held still need to go.
    private func rollBack(
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        unsaved answer: NormalizedAnswer,
        in host: any AnswerDraftHost
    ) {
        if cachedAnswer(for: plan, in: host) == queue.shown {
            if let confirmed = queue.confirmed {
                host.cache(confirmed, for: plan.questionId)
            } else {
                host.restore(queue.base, for: plan.questionId)
            }
        }
        let stored = queue.confirmed ?? queue.base.map(NormalizedAnswer.init)
        queue.shown = stored ?? .empty
        queue.forgetRemovals(stillIn: stored)
        host.setPendingImages([:], for: plan.questionId)

        // The editor never saw a photo that landed after it opened: trying again must not remove it.
        let untouched = (0 ..< AnswerDraft.slotCount).filter { !plan.changesImage(at: $0) }
        host.keepUnsavedDraft(plan.draft.fillingEmptyImages(at: untouched, from: answer), for: plan.questionId)
        keepLostImages(of: queue, for: plan.questionId, in: host)
        host.report(.textSaveFailed)
    }

    /// A newer save of the question holds this one's text, because its editor opened with it, and
    /// reports its own outcome. Only a photo picked here and not uploaded yet would be lost.
    private func leaveToNewerSave(
        _ plan: AnswerSavePlan,
        _ queue: AnswerSaveQueue,
        after error: any Error,
        in host: any AnswerDraftHost
    ) {
        queue.handOver(plan)

        let slots = plan.uploads.map(\.slotIndex).filter { queue.owns($0, plan) }
        guard let first = slots.first else { return }
        for slot in slots {
            queue.lost[slot] = plan.draft[slot].image
        }
        keepLostImages(of: queue, for: plan.questionId, in: host)
        host.report(
            .imageUploadFailed(slotIndex: first, underlyingDescription: error.localizedDescription)
        )
    }

    /// Gives picked images that were not stored back to the editor, on top of the newest answer.
    private func keepLostImages(
        of queue: AnswerSaveQueue,
        for questionId: String,
        in host: any AnswerDraftHost
    ) {
        guard !queue.lost.isEmpty else { return }
        var draft = host.unsavedDraft(for: questionId) ?? AnswerDraft(queue.shown)
        for (slot, image) in queue.lost {
            draft[slot].image = image
        }
        host.keepUnsavedDraft(draft, for: questionId)
    }

    // MARK: - Checks

    /// How many steps of all saves wait for their turn. For tests, which have to know that a save
    /// reached the queue before they let the one ahead of it go on.
    var waitingSteps: Int {
        queues.values.reduce(0) { $0 + $1.waitingSteps }
    }

    /// The queue of `plan`'s question, for the session the save belongs to.
    private func queue(for plan: AnswerSavePlan) -> AnswerSaveQueue {
        let key = AnswerSaveQueue.Key(plan)
        if let queue = queues[key] { return queue }

        queues = queues.filter { $0.key.session == plan.session || !$0.value.isIdle }
        let queue = AnswerSaveQueue()
        queues[key] = queue
        return queue
    }

    /// Whether the session `plan` started in has ended since: a sign-out, or a switch of account.
    private func hasEnded(_ plan: AnswerSavePlan, in host: any AnswerDraftHost) -> Bool {
        host.answerSessionEpoch != plan.session || host.currentUserID != plan.userID
    }

    /// Whether the cache already shows every URL this save uploaded, which is what a snapshot of the
    /// URL save's own commit looks like.
    private func cachedAnswerHoldsUploadedURLs(
        _ outcomes: [AnswerImageUploadOutcome],
        for plan: AnswerSavePlan,
        in host: any AnswerDraftHost
    ) -> Bool {
        let cached = cachedAnswer(for: plan, in: host)
        return outcomes.allSatisfy { outcome in
            guard case let .uploaded(slotIndex, url, _) = outcome else { return true }
            return cached?.urls[slotIndex] == url
        }
    }

    private func cachedAnswer(
        for plan: AnswerSavePlan,
        in host: any AnswerDraftHost
    ) -> NormalizedAnswer? {
        host.currentAnswer(for: plan.questionId).map(NormalizedAnswer.init)
    }
}

// MARK: - Injection

private struct AnswerDraftStoreKey: EnvironmentKey {
    /// A default rather than an `@EnvironmentObject`, deliberately.
    ///
    /// Nothing observes this store, so it needs no publishing — and an environment object would have
    /// to be added to all seven UI-test harness roots, where forgetting one is a runtime crash rather
    /// than a compile error. AD-1 paid exactly that tax for `FavoriteStore` across six of them.
    ///
    /// Cache-only, and deliberately so. The app installs its own store through
    /// `appEnvironment(_:)`, so this is what a screen gets when nothing wired it — an editor that
    /// still edits, and a save that reaches no backend. The default cannot be the live store: a
    /// harness that forgot the modifier would then write to Firestore, which is the direction
    /// `docs/adr/0005` argues against.
    ///
    /// Built lazily, so a screen that never saves an answer never constructs a Firebase client.
    static let defaultValue = AnswerDraftStore(
        persister: nil,
        images: LiveAnswerImageStore(suggestionService: nil)
    )
}

extension EnvironmentValues {
    /// The answer-draft store. Override in tests and previews; production reads the default.
    var answerDraftStore: AnswerDraftStore {
        get { self[AnswerDraftStoreKey.self] }
        set { self[AnswerDraftStoreKey.self] = newValue }
    }
}
