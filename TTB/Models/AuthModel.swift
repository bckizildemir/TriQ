import FirebaseAuth
import Foundation
import SwiftUI
import os

@MainActor
class AuthModel: ObservableObject {
  enum AuthState {
    case checking
    case authenticated
    case signedOut
  }

  // MARK: - Properties
  @Published private(set) var asksToSignInAfterEmailChange = false
  @Published var identifier = ""
  @Published var email = ""
  @Published var password = ""
  @Published var confirmPassword = ""
  @Published var username = ""
  @Published private(set) var isLoading = false
  @Published private(set) var isDeletingAccount = false
  @Published var errorState = ErrorState()
  @Published private(set) var authState: AuthState = .checking
  /// The account whose guest upgrade has no username yet.
  @Published private var unfinishedUpgradeUserID: String?

  var isUpgradeUnfinished: Bool {
    unfinishedUpgradeUserID != nil && unfinishedUpgradeUserID == currentUserId
  }

  var isAuthenticated: Bool {
    authState == .authenticated
  }

  var isAnonymous: Bool {
    dependencies.auth.currentUser?.isAnonymous ?? false
  }

  var currentUserId: String? {
    dependencies.auth.currentUser?.uid
  }

  @Published var showMainView = false
  @Published var navigationPath = NavigationPath()

  private let dependencies: AuthModelDependencies
  private var authStateHandler: AuthStateListenerHandle?
  private var authStateTask: Task<Void, Never>?
  private var authStateGeneration: UInt = 0
#if DEBUG
  private var authStateTaskCount = 0
  private var authStateIdleContinuations: [CheckedContinuation<Void, Never>] = []
#endif
  private var isCompletingSignUpBootstrap = false
  private let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.ttb.app",
    category: "AuthModel")

  struct ErrorState {
    var message: String = ""
    var isShowing: Bool = false
    /// The error came from `deleteAccount`, so the profile screen can offer a retry (TriQ#88).
    var isAccountDeletionFailure: Bool = false
  }

  enum AuthError: LocalizedError {
    case userNotFound
    case usernameAlreadyExists
    case invalidEmail
    case invalidPassword
    case passwordsDontMatch
    case wrongCredentials
    case unknown(Error)

    var errorDescription: String? {
      switch self {
      case .userNotFound:
        return String(localized: "auth.error.userNotFound")
      case .usernameAlreadyExists:
        return String(localized: "auth.error.usernameTaken")
      case .invalidEmail:
        return String(localized: "auth.error.invalidEmail")
      case .invalidPassword:
        return String(localized: "auth.error.invalidPassword")
      case .passwordsDontMatch:
        return String(localized: "auth.error.passwordsDontMatch")
      case .wrongCredentials:
        return String(localized: "auth.error.wrongCredentials")
      case .unknown(let error):
        return error.localizedDescription
      }
    }
  }

  convenience init() {
    self.init(dependencies: .live, registersAuthListener: true)
  }

  init(dependencies: AuthModelDependencies, registersAuthListener: Bool = true) {
    self.dependencies = dependencies
    authState = registersAuthListener ? .checking : .signedOut
    logger.debug("AuthModel initialized")
    if registersAuthListener {
      setupAuthStateHandler()
    }
  }

  /// `isolated` so the cleanup can read the main-actor listener handles. Below iOS 18.4 the
  /// compiler links a main-actor back-deploy shim, so this needs no deployment-target change.
  isolated deinit {
    authStateTask?.cancel()
    dependencies.auth.removeStateDidChangeListener(authStateHandler)
  }

  private func setupAuthStateHandler() {
    authStateHandler = dependencies.auth.addStateDidChangeListener { [weak self] user in
      Task { @MainActor in
        self?.enqueueAuthStateChange(user)
      }
    }
  }

  private func enqueueAuthStateChange(_ user: AuthModelUser?) {
    authStateGeneration &+= 1
    let generation = authStateGeneration
    authStateTask?.cancel()
#if DEBUG
    authStateTaskCount += 1
#endif
    authStateTask = Task { @MainActor [weak self] in
      guard let self else { return }
#if DEBUG
      defer { self.finishAuthStateTaskForTesting() }
#endif
      self.logger.debug("Auth state changed for user \(user?.uid ?? "nil")")

      if self.isCompletingSignUpBootstrap, user != nil {
        return
      }

      if let user {
        await self.handleAuthenticatedUser(user, expectedGeneration: generation)
      } else if generation == self.authStateGeneration, !Task.isCancelled {
        self.handleSignedOutUser()
      }
    }
  }

#if DEBUG
  func waitForAuthStateTasksToFinishForTesting() async {
    guard authStateTaskCount > 0 else { return }
    await withCheckedContinuation { continuation in
      authStateIdleContinuations.append(continuation)
    }
  }

  private func finishAuthStateTaskForTesting() {
    authStateTaskCount -= 1
    guard authStateTaskCount == 0 else { return }
    let continuations = authStateIdleContinuations
    authStateIdleContinuations.removeAll()
    continuations.forEach { $0.resume() }
  }
#endif

  private func handleAuthenticatedUser(
    _ user: AuthModelUser,
    expectedGeneration: UInt? = nil
  ) async {
    // Before the wait: the server can end this session while the user document loads.
    dependencies.emailChangeMarker.signedIn(as: user.uid)
    await dependencies.userDocumentManager.ensureExists(for: user)
    guard shouldCommitAuthenticatedUser(user, expectedGeneration: expectedGeneration) else {
      return
    }

    authState = .authenticated
    asksToSignInAfterEmailChange = false
    logger.info("User is signed in: \(user.uid)")
    let sixMonthsInSeconds: TimeInterval = 180 * 24 * 60 * 60
    UserDefaults.standard.set(
      Date().addingTimeInterval(sixMonthsInSeconds),
      forKey: "authExpirationDate")
  }

  private func shouldCommitAuthenticatedUser(
    _ user: AuthModelUser,
    expectedGeneration: UInt?
  ) -> Bool {
    guard !Task.isCancelled, dependencies.auth.currentUser?.uid == user.uid else {
      return false
    }

    guard let expectedGeneration else {
      return true
    }

    return expectedGeneration == authStateGeneration
  }

  private func handleSignedOutUser() {
    if isDeletingAccount {
      dependencies.emailChangeMarker.signedOutByHand()
    }
    dependencies.emailChangeMarker.sessionEnded()
    asksToSignInAfterEmailChange = dependencies.emailChangeMarker.explainsEndedSession
    authState = .signedOut
    logger.info("User is signed out")
    UserDefaults.standard.removeObject(forKey: "authExpirationDate")
  }

  @MainActor
  private func clearFields() {
    identifier = ""
    email = ""
    password = ""
    confirmPassword = ""
    username = ""
  }

  @MainActor
  private func showError(message: String, isAccountDeletionFailure: Bool = false) {
    errorState.message = message
    errorState.isAccountDeletionFailure = isAccountDeletionFailure
    errorState.isShowing = true
  }

  @MainActor
  func dismissError() {
    errorState.isShowing = false
    errorState.message = ""
    errorState.isAccountDeletionFailure = false
  }

  @MainActor
  func signIn() async {
    isLoading = true
    errorState.isShowing = false

    do {
      let trimmedIdentifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmedIdentifier.contains("@") {
        try await dependencies.auth.signIn(withEmail: trimmedIdentifier, password: password)
      } else {
        let resolvedEmail = try await dependencies.usernameService.resolveEmail(for: trimmedIdentifier)
        try await dependencies.auth.signIn(withEmail: resolvedEmail, password: password)
      }

      showMainView = true
      clearFields()
    } catch {
      showError(message: Self.signInFailureMessage(for: error))
    }

    isLoading = false
  }

  /// Firebase Auth with email enumeration protection answers a wrong password with
  /// `invalidCredential`, whose SDK text is technical. Both codes mean the username or
  /// password is wrong: the user just typed them.
  static func signInFailureMessage(for error: Error) -> String {
    let nsError = error as NSError
    if nsError.domain == AuthErrors.domain, let code = AuthErrorCode(rawValue: nsError.code) {
      switch code {
      case .wrongPassword, .invalidCredential:
        return AuthError.wrongCredentials.localizedDescription
      default:
        break
      }
    }
    return error.localizedDescription
  }

  @MainActor
  func signUp() async {
    let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)

    guard !trimmedEmail.isEmpty, !password.isEmpty, !confirmPassword.isEmpty, !trimmedUsername.isEmpty else {
      showError(message: String(localized: "auth.error.fillAllFields"))
      return
    }

    guard isValidEmailFormat(trimmedEmail) else {
      showError(message: AuthError.invalidEmail.localizedDescription)
      return
    }

    guard password == confirmPassword else {
      showError(message: String(localized: "auth.error.passwordsDontMatch"))
      return
    }

    isLoading = true
    isCompletingSignUpBootstrap = true
    errorState.isShowing = false
    defer {
      isCompletingSignUpBootstrap = false
      isLoading = false
    }

    do {
      let user = try await dependencies.auth.createUser(withEmail: trimmedEmail, password: password)
      do {
        _ = try await dependencies.usernameService.claimUsername(
          trimmedUsername,
          email: trimmedEmail,
          isAnonymous: false
        )
      } catch {
        // The claim may have committed although the answer was lost: free the name while the
        // account can still call the server, then delete the account.
        await dependencies.usernameService.releaseUsername(
          trimmedUsername,
          restoreUsername: nil,
          restoreEmail: nil,
          restoreIsAnonymous: nil
        )
        await deletePartiallyCreatedAccount(user: user)
        authState = .signedOut
        throw error
      }

      await handleAuthenticatedUser(user)
      showMainView = true
      clearFields()
    } catch {
      showError(message: error.localizedDescription)
    }
  }

  @MainActor
  func signOut() async {
    do {
      try dependencies.auth.signOut()
      dependencies.emailChangeMarker.signedOutByHand()
      showMainView = false
    } catch {
      showError(message: error.localizedDescription)
    }
  }

  @MainActor
  func deleteAccount(password: String?) async {
    guard !isDeletingAccount else { return }

    isDeletingAccount = true
    errorState.isShowing = false
    let deletedUserId = dependencies.auth.currentUser?.uid

    defer {
      isDeletingAccount = false
    }

    do {
      try await dependencies.accountDeletionService.deleteCurrentAccount(password: password)
      if let deletedUserId {
        dependencies.emailChangeMarker.finish(by: deletedUserId)
      }
      showMainView = false
      clearFields()
    } catch {
      // Only the password was asked for, so a rejected one is named alone, as in the email change.
      let failure = EmailChangeFailure(error: error)
      let message = failure == .wrongPassword ? failure.localizedDescription : error.localizedDescription
      showError(message: message, isAccountDeletionFailure: true)
    }
  }

  /// Anonymous → tam hesap: UID aynı kaldığından tüm Firestore verisi (favoriler, cevaplar) otomatik korunur.
  /// `true` only when the account is permanent and holds the chosen name.
  @MainActor
  @discardableResult
  func linkAnonymousAccount(email: String, password: String, username: String) async -> Bool {
    guard !email.isEmpty, !password.isEmpty, !username.isEmpty else {
      showError(message: String(localized: "auth.error.fillAllFields"))
      return false
    }

    guard isValidEmailFormat(email) else {
      showError(message: AuthError.invalidEmail.localizedDescription)
      return false
    }

    isLoading = true
    errorState.isShowing = false
    defer { isLoading = false }

    do {
      let credential = EmailAuthProvider.credential(withEmail: email, password: password)
      guard let currentUser = dependencies.auth.currentUser else {
        throw AuthError.userNotFound
      }
      // A second try after the name was lost: the e-mail is already linked, only the name is left.
      if isUpgradeUnfinished, !currentUser.isAnonymous {
        _ = try await dependencies.usernameService.claimUsername(
          username,
          email: currentUser.email ?? email,
          isAnonymous: false
        )
        unfinishedUpgradeUserID = nil
        clearFields()
        return true
      }
      // Without the Guest profile nothing could be restored after a failure, so a failed read stops here.
      let previousProfile = try await dependencies.userDocumentManager.profileSnapshot(userId: currentUser.uid)

      unfinishedUpgradeUserID = currentUser.uid
      // Until the link succeeds, any failure (also a lost answer to the claim) hands the name back.
      // Release is idempotent on the server, so it is safe when the claim never committed.
      let linkedUser: AuthModelUser
      do {
        _ = try await dependencies.usernameService.claimUsername(
          username,
          email: email,
          isAnonymous: true
        )
        linkedUser = try await currentUser.linkAccount(with: credential)
      } catch {
        await dependencies.usernameService.releaseUsername(
          username,
          restoreUsername: previousProfile?.username,
          restoreEmail: previousProfile?.email,
          restoreIsAnonymous: previousProfile?.isAnonymous
        )
        unfinishedUpgradeUserID = nil
        throw error
      }

      // The account is permanent from here: never release or restore the Guest profile. Both steps are
      // repeatable, so a failure leaves the name held by the account that now owns it.
      guard await finishLinkedAccount(linkedUser, username: username, email: email) else { return false }
      unfinishedUpgradeUserID = nil
      clearFields()
      return true
    } catch {
      showError(message: error.localizedDescription)
      return false
    }
  }

  /// Refreshes the token and marks the claimed name as a permanent account's, once more on failure.
  /// Failures are logged only: the name is already held by this account. `false` when it is not.
  @MainActor
  private func finishLinkedAccount(_ linkedUser: AuthModelUser, username: String, email: String) async -> Bool {
    do {
      try await linkedUser.forceRefreshIDToken()
    } catch {
      logger.error("Token refresh after linking failed: \(error.localizedDescription)")
    }

    for attempt in 1...2 {
      do {
        _ = try await dependencies.usernameService.claimUsername(
          username,
          email: email,
          isAnonymous: false
        )
        return true
      } catch UsernameServiceError.usernameAlreadyExists {
        // The name went to someone else while the app was suspended: a retry cannot help, so say so.
        logger.error("Username taken after linking")
        showError(message: String(localized: "auth.error.usernameLostAfterUpgrade"))
        return false
      } catch {
        logger.error("Final username claim \(attempt) after linking failed: \(error.localizedDescription)")
      }
    }
    return true
  }

  private func deletePartiallyCreatedAccount(user: AuthModelUser) async {
    await dependencies.userDocumentManager.deleteUserAndAuth(user: user)
  }

  @MainActor
  func signInAnonymously() async {
    isLoading = true
    errorState.isShowing = false

    do {
      // The auth listener creates the user document (handleAuthenticatedUser): one path only.
      _ = try await dependencies.auth.signInAnonymously()
      showMainView = true
      clearFields()
    } catch {
      showError(message: error.localizedDescription)
    }

    isLoading = false
  }

  func resetPassword() async {
    guard !email.isEmpty else {
      showError(message: String(localized: "auth.error.enterEmail"))
      return
    }

    isLoading = true
    defer { isLoading = false }

    do {
      try await dependencies.auth.sendPasswordReset(withEmail: email)
      showError(message: String(localized: "auth.error.passwordResetEmailSent"))
      logger.info("Password reset email sent")
    } catch {
      showError(message: error.localizedDescription)
      logger.error("Password reset error: \(error.localizedDescription)")
    }
  }

  private func isValidEmailFormat(_ value: String) -> Bool {
    let pattern = #"^[A-Z0-9a-z._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$"#
    return value.range(of: pattern, options: .regularExpression) != nil
  }

  nonisolated static func normalizedUsername(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }
}
