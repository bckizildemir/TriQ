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
    private(set) var files: [Int: String]

    nonisolated let uploadGate = UploadHoldGate()
    private let writeGates: [Int: UploadHoldGate]
    private let failingWrites: Set<Int>
    private let failure: any Error
    private let firstPhoto: UIImage
    private let failingSlots: Set<Int>
    private var writes = 0

    init(
        files: [Int: String],
        writeGates: [Int: UploadHoldGate],
        failingWrites: Set<Int>,
        failure: any Error,
        firstPhoto: UIImage,
        failingSlots: Set<Int>
    ) {
        self.files = files
        self.writeGates = writeGates
        self.failingWrites = failingWrites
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

    /// Lets this save run to its end while another request is held, when nothing makes it wait for
    /// that request. Saves that wait for each other cannot do that, so this gives up after a while:
    /// the test then releases the held request and waits for both.
    func finishIfNothingBlocksIt() async {
        for _ in 0 ..< 5_000 where !isFinished {
            await Task.yield()
        }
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

    init(
        hold: Set<Int> = [],
        fail: Set<Int> = [],
        failure: any Error = OverlapBackend.Refused(),
        failingSlotsOfA: Set<Int> = [],
        startsWithPhoto: Bool = false
    ) {
        host = FakeAnswerHost()
        writeGates = Dictionary(uniqueKeysWithValues: hold.map { ($0, UploadHoldGate()) })
        backend = OverlapBackend(
            files: startsWithPhoto ? [0: "X"] : [:],
            writeGates: writeGates,
            failingWrites: fail,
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
        if startsWithPhoto { host.cache(old, for: questionId) }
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

    private func save(_ draft: AnswerDraft, over baseline: NormalizedAnswer) throws -> RunningSave {
        let plan = try #require(store.plan(for: draft, baseline: baseline, questionId: questionId, in: host))
        store.applyOptimistically(plan, in: host)
        return RunningSave { [store, host] in await store.finish(plan, in: host) }
    }

    /// A's photo uploads slowly. B adds a photo in slot 1, and the write of its URL (write 3) is held
    /// while A's photo lands.
    func overlapWithPhotosInTwoSlots() async throws {
        let saveA = try saveA()
        await backend.uploadGate.waitUntilPaused()
        let saveB = try saveB(photoIn: 1)
        try await gate(3).waitUntilPaused()

        await backend.uploadGate.release()
        await saveA.finishIfNothingBlocksIt()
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
            failure: NSError(domain: FunctionsErrorDomain, code: FunctionsErrorCode.unavailable.rawValue)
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
        let snapshot = try #require(await race.backend.stored)

        await race.backend.uploadGate.release()
        try await race.gate(3).waitUntilPaused()
        race.host.cache(snapshot, for: race.questionId)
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
        await saveB.finishIfNothingBlocksIt()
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
        await saveB.finishIfNothingBlocksIt()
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
        await saveB.finishIfNothingBlocksIt()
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
        race.host.cache(race.old, for: race.questionId)
        try await race.gate(2).release()
        await saveB.finish()

        let stored = try #require(await race.backend.stored)
        #expect(stored.texts[0] == "Beans")
        #expect(stored.urls[0] == nil)
    }

    @Test func aLateFirstWriteDoesNotBringTheOldTextBack() async throws {
        let race = Race(hold: [1])
        await race.backend.uploadGate.release()
        let saveA = try race.saveA()
        try await race.gate(1).waitUntilPaused()
        let saveB = try race.saveB(photoIn: 0)
        await saveB.finishIfNothingBlocksIt()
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
    }
}
