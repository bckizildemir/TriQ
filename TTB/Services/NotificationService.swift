import FirebaseAuth
import FirebaseFirestore
import FirebaseMessaging
import Foundation
import os
import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class NotificationService: NSObject, ObservableObject {
    static let shared = NotificationService()

    @Published private(set) var authorizationStatus: NotificationAuthorizationState = .notDetermined
    @Published private(set) var contentUpdatesEnabled = false
    @Published private(set) var isSyncing = false
    @Published var presentedReleaseID: String?

    private let notificationCenter = UNUserNotificationCenter.current()
    private var authListener: AuthStateDidChangeListenerHandle?
    private var deviceListener: ListenerRegistration?
    private var fcmToken: String?
    private var hasAPNSToken = false
    private lazy var tokenOwnership = PushTokenOwnership { [weak self] in
        try await self?.deleteFCMToken()
    }
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.ttb.app",
        category: "Notifications")

    private override init() {
        super.init()
        notificationCenter.delegate = self
        // A unit-test host must not read or rewrite the signed-in user's device document (#112): with
        // a cached user this listener opens a live Firestore listener and then syncs a device
        // registration against the live project.
        if !UnitTestHost.isHostingUnitTests {
            authListener = Auth.auth().addStateDidChangeListener { [weak self] _, _ in
                Task { @MainActor in
                    await self?.handleAuthStateChanged()
                }
            }
        }
        Task {
            await refreshAuthorizationStatus()
        }
    }

    /// `isolated` so the cleanup can read the main-actor listener handles. Below iOS 18.4 the
    /// compiler links a main-actor back-deploy shim, so this needs no deployment-target change.
    isolated deinit {
        if let authListener {
            Auth.auth().removeStateDidChangeListener(authListener)
        }
        deviceListener?.remove()
    }

    func configure(application: UIApplication) {
        Messaging.messaging().delegate = self
        application.registerForRemoteNotifications()
        Task {
            await refreshAuthorizationStatus()
            await syncCurrentDeviceRegistration()
        }
    }

    @discardableResult
    func requestAuthorization() async throws -> Bool {
        let granted = try await notificationCenter.requestAuthorization(options: [.alert, .badge, .sound])
        await refreshAuthorizationStatus()

        if granted {
            UIApplication.shared.registerForRemoteNotifications()
            contentUpdatesEnabled = true
            await syncCurrentDeviceRegistration()
        }

        return granted
    }

    func refreshAuthorizationStatus() async {
        let settings = await notificationCenter.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            authorizationStatus = .authorized
        case .denied:
            authorizationStatus = .denied
        case .notDetermined:
            authorizationStatus = .notDetermined
        @unknown default:
            authorizationStatus = .notDetermined
        }
    }

    func updateContentUpdatesEnabled(_ isEnabled: Bool) async {
        contentUpdatesEnabled = isEnabled
        await syncCurrentDeviceRegistration()
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func handleAPNSToken(_ deviceToken: Data) {
        hasAPNSToken = true
        Messaging.messaging().apnsToken = deviceToken
        Task {
            await syncCurrentDeviceRegistration()
        }
    }

    func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) {
        presentRelease(id: Self.releaseID(from: userInfo))
    }

    private func presentRelease(id releaseID: String?) {
        if let releaseID {
            presentedReleaseID = releaseID
        }
    }

    nonisolated static func releaseID(from userInfo: [AnyHashable: Any]) -> String? {
        userInfo["releaseId"] as? String
    }

    private func handleAuthStateChanged() async {
        let currentUserID = Auth.auth().currentUser?.uid

        deviceListener?.remove()
        deviceListener = nil
        await refreshAuthorizationStatus()

        guard let userId = currentUserID else {
            contentUpdatesEnabled = false
            // Someone may have signed in during the refresh above; the token is theirs then.
            if Auth.auth().currentUser == nil {
                await tokenOwnership.release()
            }
            return
        }

        let deviceRef = deviceDocumentReference(userId: userId)
        deviceListener = deviceRef.addSnapshotListener { [weak self] snapshot, _ in
            Self.deliverDeviceSnapshot(
                data: snapshot?.data(),
                documentID: snapshot?.documentID
            ) { isEnabled in
                self?.contentUpdatesEnabled = isEnabled
            }
        }

        let existingData = try? await deviceRef.getDocument().data()
        contentUpdatesEnabled = Self.initialContentUpdatesEnabled(
            existingData: existingData,
            installationID: installationID,
            authorizationStatus: authorizationStatus
        )

        await syncCurrentDeviceRegistration()
    }

    /// Reads the device document's content-updates flag. A missing document is no update.
    nonisolated static func contentUpdatesEnabled(
        data: [String: Any]?,
        documentID: String?
    ) -> Bool? {
        guard let data else { return nil }

        return NotificationDevice.fromFirestore(data, id: documentID ?? "").contentUpdatesEnabled
    }

    /// Delivers the flag from one snapshot callback on the main actor. A missing document delivers
    /// nothing.
    ///
    /// Kept out of the Firebase closure so a test can run the exact path a live snapshot takes.
    nonisolated static func deliverDeviceSnapshot(
        data: [String: Any]?,
        documentID: String?,
        to apply: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        guard let isEnabled = contentUpdatesEnabled(data: data, documentID: documentID) else { return }

        Task { @MainActor in apply(isEnabled) }
    }

    /// The flag after the first read of the device document: the stored flag when the document
    /// exists (the data is non-nil), else on when the user already allowed notifications.
    nonisolated static func initialContentUpdatesEnabled(
        existingData: [String: Any]?,
        installationID: String,
        authorizationStatus: NotificationAuthorizationState
    ) -> Bool {
        if let existingData {
            return NotificationDevice.fromFirestore(existingData, id: installationID).contentUpdatesEnabled
        }
        return authorizationStatus == .authorized
    }

    func syncCurrentDeviceRegistration() async {
        guard let userId = Auth.auth().currentUser?.uid else {
            // Retries a sign-out that could not end the token, for example offline.
            await tokenOwnership.release()
            return
        }
        guard hasAPNSToken else { return }
        // Never register a token that still belongs to the previous account.
        guard await tokenOwnership.claim(for: userId) else {
            logger.error("The push token of the previous account could not be replaced yet")
            return
        }
        let authorizationStatus = authorizationStatus
        var token = fcmToken
        if token == nil {
            token = try? await fetchFCMToken()
        }

        guard let token, !token.isEmpty else { return }
        // The user may have changed while the token was replaced or fetched.
        guard Auth.auth().currentUser?.uid == userId else { return }

        fcmToken = token
        isSyncing = true
        defer { isSyncing = false }

        let effectiveContentUpdatesEnabled = contentUpdatesEnabled
        let device = NotificationDevice(
            id: installationID,
            fcmToken: token,
            localeCode: preferredLocaleCode,
            contentUpdatesEnabled: effectiveContentUpdatesEnabled,
            authorizationStatus: authorizationStatus,
            isPushEligible: authorizationStatus == .authorized && effectiveContentUpdatesEnabled,
            appVersion: appVersion
        )

        do {
            try await deviceDocumentReference(userId: userId).setData(device.toFirestore(), merge: true)
            contentUpdatesEnabled = effectiveContentUpdatesEnabled
        } catch {
            logger.error("Failed to sync notification device: \(error.localizedDescription)")
        }
    }

    private var installationID: String {
        KeychainManager.shared.installationIdentifier()
    }

    private var preferredLocaleCode: String {
        AppLocalization.currentLanguageCode
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    }

    private func deviceDocumentReference(userId: String) -> DocumentReference {
        Firestore.firestore().collection("users")
            .document(userId)
            .collection("notificationDevices")
            .document(installationID)
    }

    /// Ends the current FCM token. `fetchFCMToken()` then gets a new one.
    private func deleteFCMToken() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            Messaging.messaging().deleteToken { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        fcmToken = nil
    }

    private func fetchFCMToken() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            Messaging.messaging().token { token, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: token ?? "")
                }
            }
        }
    }
}

extension NotificationService: MessagingDelegate {
    nonisolated func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken else { return }
        Task { @MainActor in
            self.fcmToken = fcmToken
            await self.syncCurrentDeviceRegistration()
        }
    }
}

extension NotificationService: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Parse here so only the `Sendable` release ID crosses to the main actor; `response` and
        // `completionHandler` stay in this method. The presentation runs on the next main-actor
        // turn, which is enough for a tap that opens the app.
        let releaseID = Self.releaseID(from: response.notification.request.content.userInfo)
        Task { @MainActor in
            self.presentRelease(id: releaseID)
        }
        completionHandler()
    }
}
