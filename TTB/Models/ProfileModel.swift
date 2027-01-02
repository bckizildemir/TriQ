import Firebase
import FirebaseAuth
import FirebaseFirestore
import SwiftUI

enum ProfileModelError: LocalizedError {
  case creatorAttributionBatchTooLarge

  var errorDescription: String? {
    switch self {
    case .creatorAttributionBatchTooLarge:
      return String(localized: "profile.error.creatorAttributionBatchTooLarge")
    }
  }
}

@MainActor
class ProfileModel: ObservableObject {
  @Published var username: String = ""
  @Published var email: String = ""
  @Published var profileImage: UIImage?
  @Published var isEditing: Bool = false
  @Published var showingImagePicker: Bool = false
  @Published var showingAlert: Bool = false
  @Published var alertMessage: String = ""
  @Published private(set) var isAdmin: Bool = false
  @Published private(set) var statistics: Statistics = Statistics()
  private var statisticsDocument: [String: Any]?
  @Published private(set) var isLoading: Bool = false
  /// Edit Profile disables its photo and save controls while this is `true`, so an upload and a
  /// delete never race on the same Storage path.
  @Published private(set) var isRemovingPhoto: Bool = false
  /// True during `updateProfile()`, when `username` holds a draft. `isLoading` also covers loads.
  private var isSaving = false

  /// The download URL the photo was loaded from or uploaded to; the image cache key.
  private var profileImageURL: String?

  private let fileManager = LocalFileManager.shared
  private let documentReader: any ProfileDocumentReading
  private let photoRemover: any ProfilePhotoRemoving
  /// Owns "change email" (#262). The profile never writes a typed email: it writes the Auth email
  /// only once Auth has it.
  let emailChange: EmailChangeStore
  private let usernameClaimer: any ProfileUsernameClaiming
  private let editSaver: any ProfileEditSaving
  private var loadedUsername: String = ""
  private var loadedEmail: String = ""
  /// False until the user document was read once. At a sign-up the first read comes before the
  /// server wrote the document, and a first read can also fail offline.
  private var hasLoadedProfile = false
  private let loadsRemoteData: Bool
  private(set) var userId: String {
    didSet {
      guard oldValue != userId else { return }
      // The model is shared and outlives each sign-in (#70): drop the previous user's state first,
      // including on sign-out, so a new account never shows the old one's data.
      resetUserState()
      if loadsRemoteData && !userId.isEmpty {
        Task { @MainActor in
          // `loadUserProfile()` applies the statistics from the same document.
          await loadUserProfile()
        }
      }
    }
  }
  private var authListener: AuthStateDidChangeListenerHandle?

  struct Statistics {
    var daily: Int = 0
    var weekly: Int = 0
    var total: Int = 0
  }

  init(
    userId: String = "",
    startsAuthListener: Bool = true,
    loadsRemoteData: Bool = true,
    documentReader: any ProfileDocumentReading = LiveProfileDocumentReader(),
    photoRemover: any ProfilePhotoRemoving = LiveProfilePhotoRemover(),
    emailChanger: any ProfileEmailChanging = LiveProfileEmailChanger(),
    emailChangeMarker: EmailChangeMarker = .shared,
    usernameClaimer: any ProfileUsernameClaiming = LiveProfileUsernameClaimer(),
    editSaver: any ProfileEditSaving = LiveProfileEditSaver()
  ) {
    self.userId = userId
    self.loadsRemoteData = loadsRemoteData
    self.documentReader = documentReader
    self.photoRemover = photoRemover
    self.usernameClaimer = usernameClaimer
    self.editSaver = editSaver
    self.emailChange = EmailChangeStore(changer: emailChanger, marker: emailChangeMarker)
    if startsAuthListener {
      setupAuthListener()
    }
    // Only load data if userId is not empty
    if loadsRemoteData && !userId.isEmpty {
      Task { @MainActor in
        // `loadUserProfile()` applies the statistics from the same document.
        await loadUserProfile()
      }
    }
  }

  #if DEBUG
  convenience init(
    uiTestUsername: String,
    email: String,
    statistics: Statistics,
    isAdmin: Bool = false,
    userId: String = "ui-test-profile-user",
    profileImage: UIImage? = nil,
    profileImageURL: String? = nil,
    documentReader: any ProfileDocumentReading = LiveProfileDocumentReader(),
    photoRemover: any ProfilePhotoRemoving = LiveProfilePhotoRemover(),
    emailChanger: any ProfileEmailChanging = LiveProfileEmailChanger(),
    emailChangeMarker: EmailChangeMarker = .shared,
    usernameClaimer: any ProfileUsernameClaiming = LiveProfileUsernameClaimer(),
    editSaver: any ProfileEditSaving = LiveProfileEditSaver()
  ) {
    self.init(
      userId: userId,
      startsAuthListener: false,
      loadsRemoteData: false,
      documentReader: documentReader,
      photoRemover: photoRemover,
      emailChanger: emailChanger,
      emailChangeMarker: emailChangeMarker,
      usernameClaimer: usernameClaimer,
      editSaver: editSaver
    )
    self.profileImage = profileImage
    self.profileImageURL = profileImageURL
    username = uiTestUsername
    loadedUsername = uiTestUsername
    self.email = email
    loadedEmail = email
    self.statistics = statistics
    self.isAdmin = isAdmin
    isLoading = false
  }

  /// Sets what the model counts as saved, as a finished load or save would, so a test can change
  /// it while an email sync is suspended.
  func setLoadedProfileForTesting(username: String, email: String) {
    loadedUsername = username
    loadedEmail = email
  }
  #endif

  /// `isolated` so the cleanup can read the main-actor listener handles. Below iOS 18.4 the
  /// compiler links a main-actor back-deploy shim, so this needs no deployment-target change.
  isolated deinit {
    if let authListener = authListener {
      Auth.auth().removeStateDidChangeListener(authListener)
    }
  }

  private func setupAuthListener() {
    authListener = Auth.auth().addStateDidChangeListener { [weak self] (_, user) in
      guard let self = self else { return }
      Task { @MainActor in
        self.applySignedInUser(user?.uid ?? "")
      }
    }
  }

  /// Switches the model to another signed-in user, or to none (`""`) after a sign-out.
  func applySignedInUser(_ uid: String) {
    userId = uid
  }

  private func resetUserState() {
    username = ""
    email = ""
    loadedUsername = ""
    loadedEmail = ""
    hasLoadedProfile = false
    isLoading = false
    profileImage = nil
    profileImageURL = nil
    isEditing = false
    showingImagePicker = false
    showingAlert = false
    alertMessage = ""
    isAdmin = false
    statistics = Statistics()
    statisticsDocument = nil
    emailChange.reset()
  }

  @MainActor
  func loadUserProfile() async {
    guard !userId.isEmpty else { return }
    let loadedUserId = userId
    isLoading = true

    do {
      let document = try await documentReader.userDocument(userId: loadedUserId)
      // The user changed during the read: the new user's own load sets the state.
      guard userId == loadedUserId else { return }
      if let data = document {
        hasLoadedProfile = true
        username = data["username"] as? String ?? ""
        loadedUsername = username
        email = emailChange.registryRetryEmail(for: userId) ?? (data["email"] as? String ?? "")
        loadedEmail = email
        isAdmin = data["isAdmin"] as? Bool ?? false

        // The statistics live on this same document, and every caller loads both — so read them
        // here rather than making `loadStatistics()` fetch `users/{uid}` a second time.
        applyStatistics(from: data)

        await applyProfilePhoto(storedValue: data["profileImageURL"])
        guard userId == loadedUserId else { return }
      }
      isLoading = false
      await syncStoredEmail(forUserId: loadedUserId)
    } catch {
      guard userId == loadedUserId else { return }
      alertMessage = String(
        format: String(localized: "profile.error.loadProfile"),
        locale: AppLocalization.currentLocale,
        error.localizedDescription
      )
      showingAlert = true
      isLoading = false
    }
  }

  /// After the user opens the verification link, Auth has the new email but the profile and the
  /// username registry still hold the old one, so username sign-in would fail (#262). Write the Auth
  /// email once it differs; show Auth’s result even when the registry write must be retried. A load for another user, or an email the screen changed
  /// meanwhile, is left alone.
  ///
  /// The write re-sends the username, so it runs only while that username is still the saved one:
  /// a save of a new name during the reload would otherwise be undone on the server. `serverUsername` is sent
  /// instead of the loaded name when the caller has read a newer one.
  func syncStoredEmail(forUserId loadedUserId: String, serverUsername: String? = nil) async {
    let storedEmail = loadedEmail
    let knownUsername = loadedUsername
    guard let syncedEmail = await emailChange.syncStoredEmailIfNeeded(
      userId: loadedUserId,
      storedEmail: storedEmail,
      confirmed: { [self] confirmedEmail in
        if email == storedEmail { email = confirmedEmail }
      },
      currentUsername: { [self] in
        guard let username = usernameToSync(forUserId: loadedUserId, storedEmail: storedEmail) else { return nil }
        return username == knownUsername ? serverUsername ?? username : username
      }
    ) else { return }
    guard userId == loadedUserId, loadedEmail == storedEmail else { return }
    loadedEmail = syncedEmail
    if email == storedEmail {
      email = syncedEmail
    }
  }

  /// The write re-sends the username. This model can be hours old when the app comes back, and the name can have
  /// changed on another device, so the saved one is read from the server first. Without it nothing is written.
  ///
  /// The server's name goes into the write only. An open edit form still holds the loaded name, and a new one here
  /// would turn its next save into a rename back.
  func syncRequestedEmailChange() async {
    let requesterId = userId
    guard !isLoading, emailChange.isChangeRequested(by: requesterId) else { return }
    let knownUsername = loadedUsername
    guard let document = try? await documentReader.userDocumentFromServer(userId: requesterId),
          let serverUsername = document["username"] as? String, !serverUsername.isEmpty,
          userId == requesterId, !isSaving
    else { return }
    // A name saved here during the read is newer than what the read returned.
    await syncStoredEmail(
      forUserId: requesterId,
      serverUsername: loadedUsername == knownUsername ? serverUsername : nil
    )
  }

  /// The saved username to send with the email sync, or `nil` when the sync no longer applies: the
  /// signed-in user changed, the screen changed the stored email, or a save is in flight.
  private func usernameToSync(forUserId loadedUserId: String, storedEmail: String) -> String? {
    guard userId == loadedUserId, loadedEmail == storedEmail, !isLoading else { return nil }
    return loadedUsername
  }

  /// Applies the user document's `profileImageURL`. Internal, not private, so a test can reach
  /// each branch without Firestore.
  func applyProfilePhoto(storedValue: Any?) async {
    switch ProfilePhotoSource(storedValue: storedValue) {
    case .remote(let urlString):
      // Kept even when the download fails, so Edit Profile still offers Remove: a removal whose
      // Firestore write failed leaves this URL behind with no Storage file (#71).
      profileImageURL = urlString
      let photoUserId = userId
      // Try loading from Firebase Storage URL; fall back to local cache on failure
      let downloaded = try? await ImageService.shared.loadProfileImage(from: urlString)
      // The user changed during the download: this photo is not the new user's.
      guard userId == photoUserId else { return }
      if let remote = downloaded {
        profileImage = remote
      } else if let local = loadLocalProfileImage() {
        profileImage = local
      }
    case .removed:
      // The local copy must not bring a removed photo back.
      profileImageURL = nil
      profileImage = nil
    case .legacyLocal:
      profileImageURL = nil
      // Legacy: load from local storage for users who haven't uploaded to Firebase yet
      profileImage = loadLocalProfileImage()
    }
  }

  /// The avatar is shown in a 28 pt toolbar button, a 100 pt circle, and a full-screen viewer, so it
  /// never needs more than the picked-photo cap — and locally cached copies written before that cap
  /// existed are at the original camera resolution.
  private func loadLocalProfileImage() -> UIImage? {
    fileManager.loadImage(
      name: "profile_\(userId)",
      maxPixelSize: DownsampledImageDecoder.pickedPhotoMaxPixelSize
    )
  }

  /// The app-wide model outlives each profile presentation (#70). Drop an alert flag that no screen
  /// showed, such as a failed load at launch, and read the user document again: answers saved on
  /// other screens changed the counters, and a guest upgrade changed the name under the same uid.
  /// The photo stays as it is, unless the document was never read.
  func refreshForPresentation() async {
    startFinishedPeriodsOver()
    showingAlert = false
    guard loadsRemoteData, !userId.isEmpty else { return }
    guard hasLoadedProfile else {
      await loadUserProfile()
      return
    }

    let refreshedUserId = userId
    let savedUsername = loadedUsername
    let savedEmail = loadedEmail
    do {
      let document = try await documentReader.userDocument(userId: refreshedUserId)
      guard userId == refreshedUserId, let data = document else { return }
      applyStatistics(from: data)
      // A save or an email sync during the read is newer than what the read returned.
      guard !isSaving else { return }
      if loadedUsername == savedUsername {
        username = data["username"] as? String ?? ""
        loadedUsername = username
      }
      if loadedEmail == savedEmail {
        email = emailChange.registryRetryEmail(for: userId) ?? (data["email"] as? String ?? "")
        loadedEmail = email
      }
      await syncRequestedEmailChange()
    } catch {
      guard userId == refreshedUserId else { return }
      showStatisticsError(error)
    }
  }

  /// Refreshes just the answer counters. `loadUserProfile()` already applies them from the document
  /// it fetches, so this is for standalone refreshes rather than the initial load.
  @MainActor
  func loadStatistics() async {
    guard !userId.isEmpty else { return }
    let loadedUserId = userId
    do {
      let document = try await documentReader.userDocument(userId: loadedUserId)
      guard userId == loadedUserId else { return }
      applyStatistics(from: document)
    } catch {
      guard userId == loadedUserId else { return }
      showStatisticsError(error)
    }
  }

  /// Counts again from the document already loaded, for a screen left open past midnight.
  @MainActor
  func startFinishedPeriodsOver(now: Date = Date()) {
    applyStatistics(from: statisticsDocument, now: now)
  }

  private func showStatisticsError(_ error: any Error) {
    alertMessage = String(
      format: String(localized: "profile.error.loadStatistics"),
      locale: AppLocalization.currentLocale,
      error.localizedDescription
    )
    showingAlert = true
  }

  /// Read-only: the answer counters are server-owned (`saveAnswer`), and the rules refuse a client
  /// write of any of them (#168). An old document with only the legacy `totalAnswers` shows that
  /// value until the next answer, when the server writes `totalAnswered` from it.
  @MainActor
  private func applyStatistics(from data: [String: Any]?, now: Date = Date()) {
    guard let data else { return }

    statisticsDocument = data
    let lastAnswered = (data["lastAnsweredDate"] as? Timestamp)?.dateValue()
    statistics.daily = AnswerPeriod.day.current(data["dailyAnswers"] as? Int ?? 0, lastAnswered: lastAnswered, now: now)
    statistics.weekly = AnswerPeriod.week.current(data["weeklyAnswers"] as? Int ?? 0, lastAnswered: lastAnswered, now: now)
    statistics.total = data["totalAnswered"] as? Int
      ?? data["totalAnswers"] as? Int
      ?? 0
  }

  @MainActor
  @discardableResult
  func updateProfile() async -> Bool {
    guard !userId.isEmpty else { return false }
    let savedUserId = userId
    isLoading = true
    isSaving = true
    var didSave = false
    defer {
      isLoading = false
      isSaving = false
      // The edit sheet writes its drafts into this shared model before the save; a failed save
      // must not leave them on screen as if they were saved.
      if !didSave {
        username = loadedUsername
        email = loadedEmail
      }
    }

    do {
      let normalizedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)

      // The email is not edited here (#262): it changes through `emailChange`, and only the email
      // Auth has may reach the profile. The stored one is sent back unchanged.
      // A kept name is not claimed again: the server can refuse today what it accepted before,
      // and a new photo must still save.
      if normalizedUsername.isEmpty || normalizedUsername != loadedUsername {
        try await usernameClaimer.claimUsername(
          normalizedUsername,
          email: loadedEmail.isEmpty ? nil : loadedEmail
        )
      }

      // A sign-out during the claim: the rest would run for the next user.
      guard userId == savedUserId else { return false }

      try await editSaver.commitUsername(
        normalizedUsername,
        userId: userId,
        renamesQuestions: normalizedUsername != loadedUsername
      )
      guard userId == savedUserId else { return false }

      username = normalizedUsername
      loadedUsername = normalizedUsername
      didSave = true

      isEditing = false
    } catch UsernameServiceError.usernameAlreadyExists {
      guard userId == savedUserId else { return false }
      alertMessage = String(localized: "profile.error.usernameTaken")
      showingAlert = true
    } catch {
      guard userId == savedUserId else { return false }
      alertMessage = String(
        format: String(localized: "profile.error.updateProfile"),
        locale: AppLocalization.currentLocale,
        error.localizedDescription
      )
      showingAlert = true
    }
    return didSave
  }

  /// Saves what the edit sheet holds. Returns `true` when everything was saved, so the sheet can close.
  ///
  /// The picked photo belongs to the sheet and only passes through here: this model outlives the
  /// sheet, and a photo kept in it would be uploaded by a later save after the user cancelled.
  func saveEdits(username: String, photo: UIImage?) async -> Bool {
    let editedUserId = userId
    self.username = username
    guard await updateProfile() else { return false }
    guard let photo else { return true }
    // The upload goes to whoever is signed in now.
    guard userId == editedUserId, await uploadProfileImage(photo) else { return false }
    guard userId == editedUserId else { return false }

    withAnimation(Motion.contentChange) {
      profileImage = photo
    }
    return true
  }

  @MainActor
  @discardableResult
  func uploadProfileImage(_ image: UIImage) async -> Bool {
    guard !userId.isEmpty else { return false }
    let uploadingUserId = userId

    do {
      let downloadURL = try await editSaver.uploadPhoto(image, userId: uploadingUserId)
      guard userId == uploadingUserId else { return false }
      profileImageURL = downloadURL

      // Also cache locally for offline access. The JPEG encode plus disk write is several hundred
      // milliseconds, and this method is `@MainActor`, so keep it off the main thread.
      let localName = "profile_\(uploadingUserId)"
      await Task.detached(priority: .utility) {
        try? LocalFileManager.shared.saveImage(image, name: localName)
      }.value
      return true
    } catch {
      guard userId == uploadingUserId else { return false }
      alertMessage = String(
        format: String(localized: "profile.error.saveImage"),
        locale: AppLocalization.currentLocale,
        error.localizedDescription
      )
      showingAlert = true
      return false
    }
  }

  /// Whether Edit Profile offers "Remove photo". A stored URL counts even when its download failed,
  /// so a removal that deleted the Storage file but not the URL can be retried.
  var hasProfilePhoto: Bool {
    profileImage != nil || profileImageURL != nil
  }

  /// Deletes the photo in Storage, writes `""` to `profileImageURL`, and drops the local copy
  /// (#71). Home and Profile read this shared model, so both show the default avatar at once.
  func removeProfilePhoto() async {
    guard !userId.isEmpty, hasProfilePhoto, !isRemovingPhoto else { return }
    let removedUserId = userId
    isRemovingPhoto = true
    defer { isRemovingPhoto = false }

    do {
      try await photoRemover.deleteStoredPhoto(userId: removedUserId, downloadURL: profileImageURL)
      // The local copy is the fallback when a download fails. Once the Storage file is gone it
      // must go too, even if a later step fails, or a relaunch brings the removed photo back.
      fileManager.deleteImage(name: "profile_\(removedUserId)")
      // After a sign-out the write would run without this user's auth. The stored URL keeps
      // Remove on offer, so the user can finish the removal after the next sign-in.
      guard userId == removedUserId else { return }
      try await photoRemover.clearPhotoFields(userId: removedUserId)
    } catch {
      // A sign-out during the await already reset the state; its alert would show on the next user.
      guard userId == removedUserId else { return }
      alertMessage = String(
        format: String(localized: "profile.error.removeImage"),
        locale: AppLocalization.currentLocale,
        error.localizedDescription
      )
      showingAlert = true
      return
    }

    guard userId == removedUserId else { return }
    profileImageURL = nil
    withAnimation(Motion.contentChange) {
      profileImage = nil
    }
  }

  @MainActor
  private func showAlert(with message: String) {
    alertMessage = message
    showingAlert = true
  }

  @MainActor
  func signOut() async {
    isLoading = true

    do {
      try Auth.auth().signOut()
      emailChange.signedOutByHand()
    } catch {
      alertMessage = String(
        format: String(localized: "profile.error.signOut"),
        locale: AppLocalization.currentLocale,
        error.localizedDescription
      )
      showingAlert = true
    }

    isLoading = false
  }
}
