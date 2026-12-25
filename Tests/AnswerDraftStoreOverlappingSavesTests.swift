import FirebaseFunctions
import Foundation
import Testing
import UIKit
@testable import TTB

/// A backend with one answer and one file per slot, as the server has them: a write replaces the
/// whole answer, and an upload replaces the slot's file. The URL of a file is the name of its photo.
private actor OverlapBackend: AnswerPersisting, AnswerImageStoring {
    struct Refused: Error {}

    private(set) var stored: NormalizedAnswer?
    /// What the user-answers listener delivers for `stored`.
    private(set) var snapshot: UserAnswer?
    private(set) var files: [Int: String]

    nonisolated let uploadGate = UploadHoldGate()
    private let writeGates: [Int: UploadHoldGate]
    private let failingWrites: Set<Int>
    private let writesWithLostReply: Set<Int>
    private let failure: any Error
    private let firstPhoto: UIImage
    private let failingSlots: Set<Int>
    private var writes = 0

    init(
        files: [Int: String],
        writeGates: [Int: UploadHoldGate],
        failingWrites: Set<Int>,
        writesWithLostReply: Set<Int>,
        failure: any Error,
        firstPhoto: UIImage,
        failingSlots: Set<Int>
    ) {
        self.files = files
        self.writeGates = writeGates
        self.failingWrites = failingWrites
        self.writesWithLostReply = writesWithLostReply
        self.failure = failure
        self.firstPhoto = firstPhoto
        self.failingSlots = failingSlots
    }

    func save(_ answer: NormalizedAnswer, for questionId: String) async throws {
        writes += 1
        let write = writes
        await writeGates[write]?.pause()
        if failingWrites.contains(write) { throw failure }
        stored = answer
        snapshot = UserAnswer(
            questionId: questionId,
            userId: "test-user",
            answers: answer.texts,
            answeredAt: Date(),
            imageURLs: answer.urls,
            imageAttributions: answer.attributions
        )
        if writesWithLostReply.contains(write) { throw failure }
    }

    func upload(_ upload: AnswerImageUpload, questionId: String) async -> AnswerImageUploadOutcome {
        let slot = upload.slotIndex
        guard case let .local(image) = upload.source, image === firstPhoto else {
            files[slot] = "B"
            return .uploaded(slotIndex: slot, url: "B", attribution: nil)
        }

        await uploadGate.pause()
        if failingSlots.contains(slot) { return .failed(slotIndex: slot, error: Refused()) }
        files[slot] = "A"
        return .uploaded(slotIndex: slot, url: "A", attribution: nil)
    }

    func deleteAnswerImage(questionId: String, slotIndex: Int) async throws {
        files[slotIndex] = nil
    }
}

private func functionsError(_ code: FunctionsErrorCode) -> NSError {
    NSError(domain: FunctionsErrorDomain, code: code.rawValue)
}

/// A save whose end a test can look at without waiting for it.
@MainActor
private final class RunningSave {
    private(set) var isFinished = false
    private var task: Task<Void, Never>?

    init(_ work: @escaping @MainActor () async -> Void) {
        task = Task {
            await work()
            isFinished = true
        }
    }

    func finish() async {
        await task?.value
    }
}

/// Two saves of one question. A is the first: "Coffee" and photo A in slot 0. B is the card opened
/// again while A runs: "Beans", and photo B in the slot a test picks.
///
/// `hold` and `fail` name answer writes by their 1-based number.
@MainActor
private struct Race {
    let questionId = "q-1"
    let host: FakeAnswerHost
    let backend: OverlapBackend
    private let store: AnswerDraftStore
    private let writeGates: [Int: UploadHoldGate]
    private let photoA = UIImage()
    private let photoB = UIImage()

    /// What the server held before both saves, when A removes a photo.
    let old = NormalizedAnswer(texts: ["Coffee"], urls: ["X"], attributions: [])
    var oldSnapshot: UserAnswer {
        .fixture(questionId: questionId, answers: old.texts, imageURLs: old.urls)
    }

    init(
        hold: Set<Int> = [],
        fail: Set<Int> = [],
        loseReply: Set<Int> = [],
        failure: any Error = functionsError(.permissionDenied),
        failingSlotsOfA: Set<Int> = [],
        startsWithPhoto: Bool = false
    ) {
        host = FakeAnswerHost()
        writeGates = Dictionary(uniqueKeysWithValues: hold.map { ($0, UploadHoldGate()) })
        backend = OverlapBackend(
            files: startsWithPhoto ? [0: "X"] : [:],
            writeGates: writeGates,
            failingWrites: fail,
            writesWithLostReply: loseReply,
            failure: failure,
            firstPhoto: photoA,
            failingSlots: failingSlotsOfA
        )
        store = AnswerDraftStore(
            persister: backend,
            images: backend,
            cacheSeeder: FakeAnswerImageCacheSeeder(),
            retryPolicy: AnswerSaveRetryPolicy(delay: .zero)
        )
        if startsWithPhoto { host.deliver(oldSnapshot, for: questionId) }
    }

    func gate(_ write: Int) throws -> UploadHoldGate {
        try #require(writeGates[write])
    }

    func saveA(photosIn slots: [Int] = [0]) throws -> RunningSave {
        let images = Dictionary(uniqueKeysWithValues: slots.map { ($0, SlotImage.pendingLocal(photoA)) })
        return try save(.fixture(["Coffee", "", ""], images: images), over: .empty)
    }

    func saveARemovingThePhoto() throws -> RunningSave {
        try save(.fixture(["Coffee", "", ""]), over: old)
    }

    /// `opened` is what the card showed when B's editor opened: by default, what it shows now.
    func saveB(photoIn slot: Int? = nil, opened: NormalizedAnswer? = nil) throws -> RunningSave {
        let opened = try #require(opened ?? card)
        var draft = AnswerDraft(opened)
        draft[0].text = "Beans"
        if let slot { draft[slot].image = .pendingLocal(photoB) }
        return try save(draft, over: opened)
    }

    func save(_ draft: AnswerDraft, over baseline: NormalizedAnswer) throws -> RunningSave {
        let plan = try #require(store.plan(for: draft, baseline: baseline, questionId: questionId, in: host))
        store.applyOptimistically(plan, in: host)
        return RunningSave { [store, host] in await store.finish(plan, in: host) }
    }

    /// Lets `save` go as far as it can while another request is held: to its end when nothing makes it
    /// wait for that request, or to its place in the queue. Only then is the order of the two decided.
    func letRunOrWait(_ save: RunningSave, sourceLocation: SourceLocation = #_sourceLocation) async {
        await waitUntil("the save ends or waits", sourceLocation: sourceLocation) {
            save.isFinished || store.waitingSteps > 0
        }
    }

    private func waitUntil(
        _ what: Comment,
        sourceLocation: SourceLocation,
        _ isTrue: () -> Bool
    ) async {
        for _ in 0 ..< 100_000 {
            if isTrue() { return }
            await Task.yield()
        }
        Issue.record("Waited in vain until \(what)", sourceLocation: sourceLocation)
    }

    /// A's photo uploads slowly. B adds a photo in slot 1, and the write of its URL (write 3) is held
    /// while A's photo lands.
    func overlapWithPhotosInTwoSlots() async throws {
        let saveA = try saveA()
        await backend.uploadGate.waitUntilPaused()
        let saveB = try saveB(photoIn: 1)
        try await gate(3).waitUntilPaused()

        await backend.uploadGate.release()
        await letRunOrWait(saveA)
        try await gate(3).release()
        await saveA.finish()
        await saveB.finish()
    }

    var card: NormalizedAnswer? { host.normalized(questionId) }
    var keptDraft: AnswerDraft? { host.unsavedDrafts[questionId] }
}

/// Two saves of the same question that run at once must not lose a photo or a text without saying so.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AnswerDraftStoreOverlappingSavesTests {
    @Test(arguments: [false, true])
    func theLastURLWriteKeepsThePhotoOfTheOtherSave(failsOnce: Bool) async throws {
        let race = Race(
            hold: [3],
            fail: failsOnce ? [3] : [],
            failure: functionsError(.unavailable)
        )
        try await race.overlapWithPhotosInTwoSlots()

        #expect(await race.backend.stored?.urls == ["A", "B", nil])
        #expect(race.card?.urls == ["A", "B", nil])
        #expect(race.host.reported.isEmpty)
    }

    /// Whether B's URL reached the server with A's write or not at all depends on the order of the
    /// writes. Either way the answer names no missing file, the card agrees, and B's photo is not gone.
    @Test func aFailedURLWriteDeletesNoPhotoTheAnswerStillNames() async throws {
        let race = Race(hold: [3], fail: [3])
        try await race.overlapWithPhotosInTwoSlots()

        let stored = try #require(await race.backend.stored)
        let files = await race.backend.files
        #expect(stored.urls[0] == "A")
        #expect(files[0] == "A")
        #expect(files[1] == stored.urls[1])
        #expect(race.card == stored)
        #expect(race.host.reported == [.imageURLSaveFailed])
        #expect(stored.urls[1] == "B" || race.keptDraft?[1].image.isPending == true)
    }

    @Test(arguments: [false, true])
    func anOlderSnapshotDoesNotEraseTheLandedPhoto(writeFails: Bool) async throws {
        let race = Race(hold: [3], fail: writeFails ? [3] : [])
        let saveA = try race.saveA()
        await race.backend.uploadGate.waitUntilPaused()
        try await race.saveB().finish()
        let snapshot = try #require(await race.backend.snapshot)

        await race.backend.uploadGate.release()
        try await race.gate(3).waitUntilPaused()
        race.host.deliver(snapshot, for: race.questionId)
        try await race.gate(3).release()
        await saveA.finish()

        if writeFails {
            #expect(race.host.reported == [.imageURLSaveFailed])
            #expect(race.keptDraft?[0].image.isPending == true)
            #expect(race.keptDraft?[0].text == "Beans")
        } else {
            #expect(await race.backend.stored?.urls[0] == "A")
            #expect(race.card?.urls[0] == "A")
        }
    }

    @Test(arguments: [false, true])
    func aPhotoThatFailsAfterANewerTextEditIsReportedAndKept(textWriteFails: Bool) async throws {
        let race = Race(
            hold: textWriteFails ? [1] : [],
            fail: textWriteFails ? [1] : [],
            failingSlotsOfA: textWriteFails ? [] : [0]
        )
        let gate = textWriteFails ? try race.gate(1) : race.backend.uploadGate
        let saveA = try race.saveA()
        await gate.waitUntilPaused()
        let saveB = try race.saveB()
        await race.letRunOrWait(saveB)
        await gate.release()
        await saveA.finish()
        await saveB.finish()

        #expect(race.host.reported.count == 1)
        #expect(race.keptDraft?[0].image.isPending == true)
        #expect(await race.backend.stored?.texts[0] == "Beans")
    }

    @Test func aLateUploadDoesNotReplaceTheNewerPhoto() async throws {
        let race = Race()
        let saveA = try race.saveA()
        await race.backend.uploadGate.waitUntilPaused()
        let saveB = try race.saveB(photoIn: 0)
        await race.letRunOrWait(saveB)
        await race.backend.uploadGate.release()
        await saveA.finish()
        await saveB.finish()

        #expect(await race.backend.files[0] == "B")
        #expect(await race.backend.stored?.urls[0] == "B")
    }

    @Test func aLateRemovalDoesNotDeleteTheReplacement() async throws {
        let race = Race(hold: [1, 3], startsWithPhoto: true)
        let saveA = try race.saveARemovingThePhoto()
        try await race.gate(1).waitUntilPaused()
        let saveB = try race.saveB(photoIn: 0)
        await race.letRunOrWait(saveB)
        try await race.gate(1).release()
        await saveA.finish()
        try await race.gate(3).release()
        await saveB.finish()

        #expect(await race.backend.stored?.urls[0] == "B")
        #expect(await race.backend.files[0] == "B")
    }

    @Test func aSnapshotFromBeforeARemovalDoesNotBringThePhotoBack() async throws {
        let race = Race(hold: [2], startsWithPhoto: true)
        try await race.saveARemovingThePhoto().finish()
        let saveB = try race.saveB()
        try await race.gate(2).waitUntilPaused()
        race.host.deliver(race.oldSnapshot, for: race.questionId)
        try await race.gate(2).release()
        await saveB.finish()

        let stored = try #require(await race.backend.stored)
        #expect(stored.texts[0] == "Beans")
        #expect(stored.urls[0] == nil)
        #expect(race.card == stored)
        #expect(await race.backend.files[0] == nil)
    }

    @Test func aLateFirstWriteDoesNotBringTheOldTextBack() async throws {
        let race = Race(hold: [1])
        await race.backend.uploadGate.release()
        let saveA = try race.saveA()
        try await race.gate(1).waitUntilPaused()
        let saveB = try race.saveB(photoIn: 0)
        await race.letRunOrWait(saveB)
        try await race.gate(1).release()
        await saveA.finish()
        await saveB.finish()

        #expect(await race.backend.stored?.texts[0] == "Beans")
        #expect(await race.backend.stored?.urls[0] == "B")
    }

    /// A uploads two photos: slot 1 fails, and the URL write of slot 0 fails after B replaced that
    /// photo. Only B's photo is wanted in slot 0, but the one in slot 1 is lost.
    @Test func aFailedPhotoIsReportedWhenTheOtherOneWasReplacedDuringItsFailedWrite() async throws {
        let race = Race(hold: [2], fail: [2], failingSlotsOfA: [1])
        await race.backend.uploadGate.release()
        let saveA = try race.saveA(photosIn: [0, 1])
        try await race.gate(2).waitUntilPaused()
        let saveB = try race.saveB(photoIn: 0)
        try await race.gate(2).release()
        await saveA.finish()
        await saveB.finish()

        #expect(race.host.reported.count == 1)
        #expect(race.keptDraft?[1].image.isPending == true)
        #expect(await race.backend.stored?.urls == ["B", nil, nil])
    }

    /// B's editor opened without the photo, so B has to finish the removal that A could not store.
    @Test func aRemovalThatFailsIsStoredByTheNewerSave() async throws {
        let race = Race(hold: [1], fail: [1], startsWithPhoto: true)
        let saveA = try race.saveARemovingThePhoto()
        try await race.gate(1).waitUntilPaused()
        let saveB = try race.saveB()
        try await race.gate(1).release()
        await saveA.finish()
        await saveB.finish()

        let stored = try #require(await race.backend.stored)
        #expect(stored.texts[0] == "Beans")
        #expect(stored.urls[0] == nil)
        #expect(await race.backend.files.isEmpty)
        #expect(race.host.reported.isEmpty)
    }

    /// B's editor opened while the card already showed photo A, whose URL then failed to be stored.
    @Test func aCardOpenedWithAPhotoThatWasTakenBackDoesNotShowItAgain() async throws {
        let race = Race(hold: [2], fail: [2])
        await race.backend.uploadGate.release()
        let saveA = try race.saveA()
        try await race.gate(2).waitUntilPaused()
        let opened = try #require(race.card)
        #expect(opened.urls[0] == "A")
        try await race.gate(2).release()
        await saveA.finish()
        #expect(race.host.reported == [.imageURLSaveFailed])

        try await race.saveB(opened: opened).finish()

        #expect(await race.backend.stored?.texts[0] == "Beans")
        #expect(await race.backend.stored?.urls[0] == nil)
        #expect(race.card?.urls[0] == nil)
        #expect(race.keptDraft?[0].image.isPending == true, "the photo can still be tried again")
        #expect(race.keptDraft?[0].text == "Beans")
    }

    /// The editor takes the kept draft out of the model, so a photo missing there was dropped by the user.
    @Test func aPhotoTheUserDroppedFromTheKeptDraftDoesNotComeBack() async throws {
        let race = Race(fail: [2])
        await race.backend.uploadGate.release()
        try await race.saveA().finish()
        #expect(race.keptDraft?[0].image.isPending == true)

        race.host.keepUnsavedDraft(nil, for: race.questionId)
        try await race.saveB().finish()

        #expect(race.keptDraft == nil)
        #expect(race.card?.texts[0] == "Beans")
    }

    // MARK: - Old snapshots

    /// Another question's commit delivers every answer again, this one as it was before the photo.
    @Test func aTextEditAfterAnOldSnapshotKeepsTheStoredPhoto() async throws {
        let race = Race()
        let saveA = try race.saveA()
        await race.backend.uploadGate.waitUntilPaused()
        let snapshot = try #require(await race.backend.snapshot)
        await race.backend.uploadGate.release()
        await saveA.finish()

        race.host.deliver(snapshot, for: race.questionId)
        #expect(race.card?.urls[0] == "A")
        try await race.saveB().finish()

        #expect(await race.backend.stored?.urls[0] == "A")
        #expect(race.card?.urls[0] == "A")
    }

    /// Adding only a photo first stores the same text again. That write has a new date, and its delivery
    /// comes after the photo is stored.
    @Test func aTextEditAfterALateRepeatOfTheSameAnswerKeepsTheAddedPhoto() async throws {
        let race = Race(hold: [2])
        let first = UserAnswer.fixture(questionId: race.questionId, answers: ["Coffee", "", ""])
        race.host.deliver(first, for: race.questionId)
        let opened = try #require(race.card)
        var draft = AnswerDraft(opened)
        draft[0].image = .pendingLocal(UIImage())
        let savePhoto = try race.save(draft, over: opened)
        try await race.gate(2).waitUntilPaused()
        let repeated = try #require(await race.backend.snapshot)
        #expect(repeated.answeredAt != first.answeredAt)
        try await race.gate(2).release()
        await savePhoto.finish()

        race.host.deliver(repeated, for: race.questionId)
        #expect(race.card?.urls[0] == "B")
        try await race.saveB().finish()

        #expect(await race.backend.stored?.texts[0] == "Beans")
        #expect(await race.backend.stored?.urls[0] == "B")
    }

    @Test func aTextEditDoesNotPutTheRemovedPhotoOverItsReplacement() async throws {
        let race = Race(hold: [3], startsWithPhoto: true)
        try await race.saveARemovingThePhoto().finish()
        let saveB = try race.saveB(photoIn: 0)
        try await race.gate(3).waitUntilPaused()
        race.host.deliver(race.oldSnapshot, for: race.questionId)
        let opened = try #require(race.card)
        try await race.gate(3).release()
        await saveB.finish()
        #expect(race.card?.urls[0] == "B")

        var edited = AnswerDraft(opened)
        edited[0].text = "Edited"
        try await race.save(edited, over: opened).finish()

        #expect(await race.backend.stored?.texts[0] == "Edited")
        #expect(await race.backend.stored?.urls[0] == "B")
        #expect(race.host.reported.isEmpty)
    }

    @Test func aFailedTextEditAfterAnOldSnapshotKeepsTheStoredPhoto() async throws {
        let race = Race(hold: [3], fail: [3])
        let saveA = try race.saveA()
        await race.backend.uploadGate.waitUntilPaused()
        let snapshot = try #require(await race.backend.snapshot)
        await race.backend.uploadGate.release()
        await saveA.finish()
        let saveB = try race.saveB()
        try await race.gate(3).waitUntilPaused()
        race.host.deliver(snapshot, for: race.questionId)
        try await race.gate(3).release()
        await saveB.finish()
        #expect(race.card == (await race.backend.stored))

        let kept = try #require(race.keptDraft)
        try await race.save(kept, over: #require(race.card)).finish()

        #expect(await race.backend.stored?.texts[0] == "Beans")
        #expect(await race.backend.stored?.urls[0] == "A")
    }

    // MARK: - Lost replies

    @Test(arguments: [FunctionsErrorCode.deadlineExceeded.rawValue, FunctionsErrorCode.internal.rawValue])
    func aLostReplyDoesNotDeleteTheStoredPhoto(rawCode: Int) async throws {
        // Write 3 is the second attempt after `internal`.
        let race = Race(loseReply: [2, 3], failure: NSError(domain: FunctionsErrorDomain, code: rawCode))
        await race.backend.uploadGate.release()
        try await race.saveA().finish()

        #expect(await race.backend.stored?.urls[0] == "A")
        #expect(await race.backend.files[0] == "A")
        #expect(race.host.reported == [.imageURLSaveFailed])
        #expect(race.keptDraft?[0].image.isPending == true)

        race.host.deliver(await race.backend.snapshot, for: race.questionId)
        try await race.saveB().finish()

        #expect(await race.backend.stored?.urls[0] == "A")
        #expect(race.card?.urls[0] == "A")
    }

    /// The upload wrote over the file of the old photo, so the removal of that one must not delete it.
    @Test func aLostReplyDoesNotDeleteAStoredReplacement() async throws {
        let race = Race(loseReply: [2], failure: URLError(.networkConnectionLost), startsWithPhoto: true)
        var draft = AnswerDraft(race.old)
        draft[0].image = .pendingLocal(UIImage())
        try await race.save(draft, over: race.old).finish()

        #expect(await race.backend.stored?.urls[0] == "B")
        #expect(await race.backend.files[0] == "B")
    }

    /// The answer from before a text edit is delivered while the server still works on the edit.
    @Test func aTextEditStaysOnTheCardWhenTheAnswerBeforeItIsDeliveredLate() async throws {
        let race = Race(hold: [3])
        await race.backend.uploadGate.release()
        try await race.saveA().finish()
        let saveB = try race.saveB()
        try await race.gate(3).waitUntilPaused()
        race.host.deliver(await race.backend.snapshot, for: race.questionId)
        try await race.gate(3).release()
        await saveB.finish()

        #expect(race.card?.texts[0] == "Beans")
        #expect(race.card?.urls[0] == "A")
    }
}
