import Foundation
import Testing
import UIKit
@testable import TTB

/// Edit Profile uploads a photo only when the user picked it in the sheet that is being saved. The
/// app-wide model outlives the sheet, so a photo from a cancelled edit must not be left in it.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ProfileEditPhotoTests {
    private static func makeModel(
        saver: FakeProfileEditSaver,
        claimer: FakeProfileUsernameClaimer = FakeProfileUsernameClaimer()
    ) -> ProfileModel {
        ProfileModel(
            uiTestUsername: "saved-name",
            email: "saved@example.com",
            statistics: .init(),
            userId: "edit-photo-\(UUID().uuidString)",
            emailChanger: FakeProfileEmailChanger(),
            usernameClaimer: claimer,
            editSaver: saver
        )
    }

    @Test func aPhotoFromACancelledEditIsNotUploadedByALaterSave() async {
        let saver = FakeProfileEditSaver()
        let model = Self.makeModel(saver: saver)
        saver.commitErrors = [URLError(.notConnectedToInternet)]
        #expect(await model.saveEdits(username: "new-name", photo: UIImage()) == false)
        // The user closes the sheet, opens it again later and changes only the name.
        model.showingAlert = false

        #expect(await model.saveEdits(username: "other-name", photo: nil))

        #expect(saver.uploadedPhotos.isEmpty)
        #expect(saver.committedUsernames == ["other-name"])
        #expect(model.profileImage == nil)
    }

    @Test func aPickedPhotoIsUploadedAndShown() async {
        let saver = FakeProfileEditSaver()
        let model = Self.makeModel(saver: saver)
        let photo = UIImage()

        #expect(await model.saveEdits(username: "saved-name", photo: photo))

        #expect(saver.uploadedPhotos == [photo])
        #expect(model.profileImage === photo)
        #expect(model.hasProfilePhoto)
    }

    /// The sheet stays open after a failed upload, so a second save sends the same photo again.
    @Test func aFailedUploadShowsAnAlertAndCanBeRetried() async {
        let saver = FakeProfileEditSaver()
        let model = Self.makeModel(saver: saver)
        let photo = UIImage()
        saver.uploadErrors = [URLError(.timedOut)]

        #expect(await model.saveEdits(username: "saved-name", photo: photo) == false)
        #expect(model.showingAlert)
        #expect(model.profileImage == nil)
        model.showingAlert = false

        #expect(await model.saveEdits(username: "saved-name", photo: photo))
        #expect(saver.uploadedPhotos == [photo])
    }

    /// The upload goes to whoever is signed in, so an account switch during the save must stop it.
    @Test func anAccountSwitchDuringTheSaveUploadsNothing() async {
        let gate = TestGate()
        let saver = FakeProfileEditSaver()
        let model = Self.makeModel(saver: saver, claimer: FakeProfileUsernameClaimer(gate: gate))

        let save = Task { await model.saveEdits(username: "new-name", photo: UIImage()) }
        await gate.waitUntilStarted()
        model.applySignedInUser("next-user")
        gate.open()

        #expect(await save.value == false)
        #expect(saver.committedUsernames.isEmpty)
        #expect(saver.uploadedPhotos.isEmpty)
        #expect(model.username.isEmpty)
        #expect(model.profileImage == nil)
    }

    @Test func aRenameTouchesOnlyTheUsersOwnQuestions() throws {
        let ids = try LiveProfileEditSaver.authoredQuestions(in: [
            (id: "mine", source: "userCreated"), (id: "official", source: "seeded"), (id: "old", source: nil),
        ])

        #expect(ids == ["mine"])
    }

    @Test func aRenameOfMoreQuestionsThanABatchHoldsIsRefused() throws {
        let questions = (0..<500).map { (id: "q\($0)", source: "userCreated" as String?) }

        #expect(try LiveProfileEditSaver.authoredQuestions(in: Array(questions.dropLast())).count == 499)
        #expect(throws: ProfileModelError.self) {
            try LiveProfileEditSaver.authoredQuestions(in: questions)
        }
    }
}
