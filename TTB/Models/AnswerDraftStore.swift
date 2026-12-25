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
    /// ``AnswerDraftStore`` compares it with the newest save applied for the same question to tell
    /// whether a newer save has started since.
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

/// Saves an answer draft: one entry point, one order, one place the choreography lives.
///
/// Replaces ~250 lines of persistence orchestration that sat in `QuestionCardExpandedView` and three
/// entry points on `QuestionModel` that could only be called in one sequence. The store owns the
/// choreography and nothing else — the cached answer stays on `QuestionModel`, where its readers and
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

    /// The sequence of the newest save applied for each question. A save whose own number is lower
    /// has been superseded: its answer is no longer the one the user wants stored.
    private var newestSave: [String: Int] = [:]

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
        in host: any AnswerDraftHost
    ) -> Bool {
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
        Task { await finish(plan, in: host) }
        return true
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
        newestSave[plan.questionId] = plan.sequence
        host.cache(optimisticKeepingURLsLandedSinceOpen(plan, in: host), for: plan.questionId)
        host.setPendingImages(plan.previews, for: plan.questionId)
        host.keepUnsavedDraft(nil, for: plan.questionId)
    }

    /// The reopened editor froze empty slots while an earlier upload was still running. If that
    /// upload finished before this save, the cache already holds the URL the draft never saw.
    /// Keep it: the user did not open with a photo they could remove.
    private func optimisticKeepingURLsLandedSinceOpen(
        _ plan: AnswerSavePlan,
        in host: any AnswerDraftHost
    ) -> NormalizedAnswer {
        optimistic(of: plan, keepingURLsFrom: cachedAnswer(for: plan, in: host))
    }

    /// What ``applyOptimistically(_:in:)`` writes when the cache holds `cached`.
    private func optimistic(of plan: AnswerSavePlan, keepingURLsFrom cached: NormalizedAnswer?) -> NormalizedAnswer {
        guard let cached else { return plan.optimistic }

        var urls = plan.optimistic.urls
        var attributions = plan.optimistic.attributions
        let uploading = Set(plan.uploads.map(\.slotIndex))
        for index in 0 ..< AnswerDraft.slotCount
            where plan.optimistic.urls[index] == nil
                && plan.baseline.urls[index] == nil
                && cached.urls[index] != nil
                && !uploading.contains(index) {
            urls[index] = cached.urls[index]
            attributions[index] = cached.attributions[index]
        }
        return NormalizedAnswer(texts: plan.optimistic.texts, urls: urls, attributions: attributions)
    }

    /// Persists the answer, uploads any images, then reconciles the URLs that arrived.
    ///
    /// A save outlives its session: the store lives as long as the app, and the user can sign out or
    /// switch account while an upload runs. Every step after an `await` first checks
    /// ``hasEnded(_:in:)`` and, for a save of an ended session, stops: the persister writes for the
    /// *current* user and the cache now belongs to the next one, so a later write would put this
    /// answer into someone else's. It does not delete the files it uploaded either: an answer image
    /// is addressed by question and slot, and the delete acts for the current user, so after a
    /// switch it would remove that user's file at the same path. A leftover file of the ended
    /// session is the lesser harm.
    func finish(_ plan: AnswerSavePlan, in host: any AnswerDraftHost) async {
        do {
            try await persist(plan.optimistic, plan, in: host)
        } catch {
            // The cache and the error line are the next session's by now: touch neither.
            guard !hasEnded(plan, in: host) else { return }

            // Both paths roll back here. Before AD-2 only the no-image path did, so a failed save
            // with a pending image left the answer looking stored locally while the backend never
            // received it.
            rollBack(plan, in: host)
            // A newer save of this question reports its own outcome; an error for this older one
            // would be about an answer the user has already replaced.
            if !isSuperseded(plan) {
                // The editor closed when the save started, so this is the only copy of the answer.
                let cached = cachedAnswer(for: plan, in: host)
                // A photo that was there at opening and is gone now was removed by the user.
                let unseen = (0 ..< AnswerDraft.slotCount).filter { plan.baseline.urls[$0] == nil }
                host.keepUnsavedDraft(
                    plan.draft.fillingEmptyImages(at: unseen, from: cached),
                    for: plan.questionId
                )
                host.report(.textSaveFailed)
            }
            return
        }

        // The text save can outlast the session; the upload and the delete would act for the next user.
        guard !hasEnded(plan, in: host) else { return }

        guard !plan.uploads.isEmpty else {
            await deleteRemovedImages(plan, finalURLs: plan.optimistic.urls, in: host)
            return
        }

        let outcomes = await upload(plan)

        // A newer save of this question may own the cache by now, in which case these URLs describe an
        // answer the user has already replaced and writing them would resurrect it. A changed cache
        // alone does not say that: the user-answers listener replaces it with what the server holds,
        // which may be older than this save (another question's commit cut the snapshot before this
        // text save landed), and bailing out then would drop the URLs for good.
        //
        // Trade-off: the URL save now also proceeds when another device edited this question during
        // the upload. The last writer wins and this save's photo is kept, rather than the photo being
        // lost whenever any snapshot arrived.
        guard !hasEnded(plan, in: host) else { return }

        // A newer save owns the cache. If that save left a slot empty while this upload was still
        // running, the editor had rebuilt from the optimistic answer, which has no URL yet. Write
        // this upload's URL into those empty slots so a text-only second save does not drop the photo.
        if isSuperseded(plan) {
            await mergeUploadsIntoEmptySlots(outcomes, plan, in: host)
            return
        }

        // Another save's photo may have landed in a slot this draft shows empty: start from it.
        let stored = answerKeepingCachedURLs(plan.optimistic, plan, in: host)
        let settled = stored.applying(outcomes)

        // A slot that failed has no Storage copy coming: stop showing its image, so the card reads as
        // the error says.
        for failure in outcomes.compactMap(\.failure) {
            host.releasePendingImage(slotIndex: failure.slotIndex, for: plan.questionId)
        }

        // A replaced photo keeps its download URL (fixed Storage path), and the image cache is keyed
        // by URL. Refresh it before the URL reaches the cache, so a card that loads the URL gets the
        // new photo, not the old one. The picked image itself is the new photo when we hold it.
        for case let .uploaded(slotIndex, url, _) in outcomes {
            cacheSeeder.refresh(downloadURL: url, with: plan.previews[slotIndex])
        }

        host.cache(settled, for: plan.questionId)

        do {
            try await persist(settled, plan, in: host)
        } catch {
            // A newer save of this question owns the cache, the held images and the Storage paths by
            // now (an answer image lives at a fixed path per slot, so deleting this save's upload
            // would delete the newer save's file). It reports its own outcome.
            guard !isSuperseded(plan), !hasEnded(plan, in: host) else { return }

            // The text is stored; only the URLs failed. Undo the cache — and the uploads
            // themselves: nothing will reference those files once the cache reads as it did
            // before this attempt, so leaving them in Storage would orphan them permanently.
            host.cache(stored, for: plan.questionId)
            host.setPendingImages([:], for: plan.questionId)
            await deleteUploaded(outcomes, plan, in: host)
            host.report(.imageURLSaveFailed)
            return
        }

        // The session may have ended during the URL save: the cache and the error line are the next
        // session's.
        guard !hasEnded(plan, in: host) else { return }

        // The URL is stored and the cache is primed, so the card no longer needs the held images.
        // Only while no newer save has started: it replaced the held set already.
        if !isSuperseded(plan) {
            // A snapshot may have landed during the URL save and replaced the settled answer with an
            // older one. The server holds the URLs now, so the next snapshot carries them; until then
            // put the settled answer back, so releasing the held image does not blank the photo. A
            // snapshot that already holds this save's URLs is the server's result (trimmed text, or
            // another device's edit) and stays: Firestore delivers snapshots in order.
            if !cachedAnswerHoldsUploadedURLs(outcomes, for: plan, in: host) {
                host.cache(settled, for: plan.questionId)
            }
            for case let .uploaded(slotIndex, _, _) in outcomes {
                host.releasePendingImage(slotIndex: slotIndex, for: plan.questionId)
            }
        }

        if let failure = outcomes.compactMap(\.failure).first {
            host.report(
                .imageUploadFailed(
                    slotIndex: failure.slotIndex,
                    underlyingDescription: failure.error.localizedDescription
                )
            )
        }

        await deleteRemovedImages(plan, finalURLs: settled.urls, in: host)
    }

    // MARK: - Phases

    /// Sends `answer` to the backend, once more after a short wait if the first attempt failed in a
    /// way ``AnswerSaveRetryPolicy`` calls transient. The cache keeps showing the optimistic answer
    /// meanwhile; the caller rolls back only when this throws.
    ///
    /// No second attempt when the task is cancelled, or when a newer save of the same question has
    /// started during the wait: it has its own save in flight, which a late resend of this older
    /// answer could overwrite. The first error is thrown in both cases.
    ///
    /// A newer *save* is what stops the retry, not a changed cache. The user-answers listener also
    /// replaces the cache, with what the server holds, and the server does not hold this answer yet:
    /// that is the very case the retry exists for (a fresh guest's Q1 fails cold while Q2 commits).
    private func persist(
        _ answer: NormalizedAnswer,
        _ plan: AnswerSavePlan,
        in host: any AnswerDraftHost
    ) async throws {
        guard let persister else { return }

        // The user can change between planning and here, and the persister writes for whoever is
        // signed in now. `finish` treats this throw as an ended session: no rollback, no report.
        guard !hasEnded(plan, in: host) else { throw AnswerSaveSkipped.sessionEnded }

        do {
            try await saveKeepingCachedURLs(answer, plan, in: host)
        } catch let firstError {
            guard retryPolicy.isRetryable(firstError), !Task.isCancelled else { throw firstError }

            do {
                try await retryPolicy.wait()
            } catch {
                throw firstError
            }

            guard !Task.isCancelled, !isSuperseded(plan), !hasEnded(plan, in: host) else {
                throw firstError
            }
            try await saveKeepingCachedURLs(answer, plan, in: host)
        }
    }

    /// Writes `answer`, then writes again if a URL landed in the cache during that await. A
    /// text-only save can start with a nil slot, lose the race to the upload merge, and otherwise
    /// land last with the photo gone.
    private func saveKeepingCachedURLs(
        _ answer: NormalizedAnswer,
        _ plan: AnswerSavePlan,
        in host: any AnswerDraftHost
    ) async throws {
        guard let persister else { return }
        var written = answerKeepingCachedURLs(answer, plan, in: host)
        try await persister.save(written, for: plan.questionId)
        // A merge can land during either write. Keep writing until the cache URLs match.
        for _ in 0 ..< AnswerDraft.slotCount {
            guard !hasEnded(plan, in: host) else { throw AnswerSaveSkipped.sessionEnded }
            let latest = answerKeepingCachedURLs(answer, plan, in: host)
            guard latest != written else { return }
            written = latest
            try await persister.save(written, for: plan.questionId)
        }
    }

    /// A text save planned while a photo URL was still missing must not wipe a URL that landed
    /// after the plan was made. Slots the user cleared stay empty: the optimistic cache already
    /// dropped those URLs.
    private func answerKeepingCachedURLs(
        _ answer: NormalizedAnswer,
        _ plan: AnswerSavePlan,
        in host: any AnswerDraftHost
    ) -> NormalizedAnswer {
        guard answer == plan.optimistic, let cached = cachedAnswer(for: plan, in: host) else {
            return answer
        }

        var urls = answer.urls
        var attributions = answer.attributions
        let uploading = Set(plan.uploads.map(\.slotIndex))
        for index in 0 ..< AnswerDraft.slotCount
            where urls[index] == nil
                && plan.baseline.urls[index] == nil
                && !uploading.contains(index) {
            urls[index] = cached.urls[index]
            attributions[index] = cached.attributions[index]
        }
        return NormalizedAnswer(texts: answer.texts, urls: urls, attributions: attributions)
    }

    /// Writes this save's uploaded URLs into slots the newer answer still left empty.
    ///
    /// A slot the newer save is uploading is left alone: that upload owns the slot. A slot that
    /// already has a URL is left alone too, so a replacement photo is not overwritten.
    private func mergeUploadsIntoEmptySlots(
        _ outcomes: [AnswerImageUploadOutcome],
        _ plan: AnswerSavePlan,
        in host: any AnswerDraftHost
    ) async {
        guard let current = cachedAnswer(for: plan, in: host) else { return }

        var urls = current.urls
        var attributions = current.attributions
        var mergedSlots: [Int] = []
        for case let .uploaded(slotIndex, url, attribution) in outcomes {
            guard urls[slotIndex] == nil,
                  host.pendingImage(slotIndex: slotIndex, for: plan.questionId) == nil
            else {
                continue
            }
            urls[slotIndex] = url
            attributions[slotIndex] = attribution
            mergedSlots.append(slotIndex)
            cacheSeeder.refresh(downloadURL: url, with: plan.previews[slotIndex])
        }
        guard !mergedSlots.isEmpty else { return }

        let merged = NormalizedAnswer(
            texts: current.texts,
            urls: urls,
            attributions: attributions
        )
        host.cache(merged, for: plan.questionId)
        // A failed text edit left its draft behind without this photo; retrying it would delete it.
        if let kept = host.unsavedDraft(for: plan.questionId) {
            host.keepUnsavedDraft(kept.fillingEmptyImages(at: mergedSlots, from: merged), for: plan.questionId)
        }

        do {
            try await persistMergedUpload(merged, plan, in: host)
        } catch {
            guard !hasEnded(plan, in: host) else { return }
            // A newer save may own the cache by now. Putting `current` back would wipe it.
            guard cachedAnswer(for: plan, in: host) == merged else { return }
            host.cache(current, for: plan.questionId)
            host.report(.imageURLSaveFailed)
        }
    }

    /// Persists a merge even though this save is superseded: the newer answer left the slot empty,
    /// so this URL is the photo that belongs there. Retry still stops if the session ended.
    private func persistMergedUpload(
        _ answer: NormalizedAnswer,
        _ plan: AnswerSavePlan,
        in host: any AnswerDraftHost
    ) async throws {
        guard let persister else { return }
        guard !hasEnded(plan, in: host) else { throw AnswerSaveSkipped.sessionEnded }

        do {
            try await persister.save(answer, for: plan.questionId)
        } catch let firstError {
            guard retryPolicy.isRetryable(firstError), !Task.isCancelled else { throw firstError }
            do {
                try await retryPolicy.wait()
            } catch {
                throw firstError
            }
            guard !Task.isCancelled, !hasEnded(plan, in: host) else { throw firstError }
            // A still-newer save may have replaced the cache during the wait.
            guard cachedAnswer(for: plan, in: host) == answer else { return }
            try await persister.save(answer, for: plan.questionId)
        }

        // A still-newer save may have replaced the cache while this merge was writing.
        guard !hasEnded(plan, in: host) else { return }
        if let current = cachedAnswer(for: plan, in: host), current != answer {
            try await persister.save(current, for: plan.questionId)
        }
    }

    /// Whether a save of the same question started after `plan`'s.
    private func isSuperseded(_ plan: AnswerSavePlan) -> Bool {
        guard let newest = newestSave[plan.questionId] else { return false }
        return newest > plan.sequence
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

    /// Uploads every pending slot concurrently.
    ///
    /// Outcomes never throw, so one slot failing neither cancels the others nor discards the URLs
    /// that did arrive.
    private func upload(_ plan: AnswerSavePlan) async -> [AnswerImageUploadOutcome] {
        let images = images
        let questionId = plan.questionId

        return await withTaskGroup(of: AnswerImageUploadOutcome.self) { group in
            for upload in plan.uploads {
                group.addTask { await images.upload(upload, questionId: questionId) }
            }

            var outcomes: [AnswerImageUploadOutcome] = []
            for await outcome in group {
                outcomes.append(outcome)
            }
            return outcomes
        }
    }

    /// Removes images the answer no longer refers to. Best effort — a leftover file is not worth
    /// failing a save that otherwise succeeded.
    ///
    /// Checks the session before each delete, not once: the loop awaits, and a delete acts for
    /// whoever is signed in when it runs.
    private func deleteRemovedImages(
        _ plan: AnswerSavePlan,
        finalURLs: [String?],
        in host: any AnswerDraftHost
    ) async {
        let images = images

        for index in 0 ..< AnswerDraft.slotCount
            where plan.baseline.urls[index] != nil && finalURLs[index] == nil {
            guard !hasEnded(plan, in: host) else { return }
            try? await images.deleteAnswerImage(questionId: plan.questionId, slotIndex: index)
        }
    }

    /// Deletes every slot this attempt uploaded. Called only when the follow-up URL save fails:
    /// the cache has already rolled back to a state with no URL for these slots, so nothing will
    /// ever reference the file again. Best effort, for the same reason as `deleteRemovedImages`.
    /// Checks the session before each delete, for the reason `deleteRemovedImages` does.
    private func deleteUploaded(
        _ outcomes: [AnswerImageUploadOutcome],
        _ plan: AnswerSavePlan,
        in host: any AnswerDraftHost
    ) async {
        let images = images

        for case let .uploaded(slotIndex, _, _) in outcomes {
            guard !hasEnded(plan, in: host) else { return }
            try? await images.deleteAnswerImage(questionId: plan.questionId, slotIndex: slotIndex)
        }
    }

    /// Undoes the optimistic write.
    ///
    /// A newer save of the question owns the cache and the held images, so it leaves both alone. When
    /// the listener replaced the cache in the meantime, the cache already shows what the server
    /// holds, and putting `plan.previous` back would overwrite that with an older state; only the
    /// images this save held still need to go.
    private func rollBack(_ plan: AnswerSavePlan, in host: any AnswerDraftHost) {
        guard !isSuperseded(plan) else { return }
        // The optimistic write also carries a photo that landed since the editor opened.
        let written = optimistic(of: plan, keepingURLsFrom: plan.previous.map(NormalizedAnswer.init))
        if cachedAnswer(for: plan, in: host) == written {
            host.restore(plan.previous, for: plan.questionId)
        }
        host.setPendingImages([:], for: plan.questionId)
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
