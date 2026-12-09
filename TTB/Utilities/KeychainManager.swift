//
//  KeychainManager.swift
//  TTB
//
//  Created by AI Assistant on 2025-07-18.
//

import Foundation
import os
import Security

final class KeychainManager: Sendable {
    static let shared = KeychainManager()

    private let service = "com.ttb.app"
    private let installationIDAccount = "notification-installation-id"
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.ttb.app",
        category: "Keychain")

    private init() {}

    func installationIdentifier() -> String {
        if let existing = getValue(forAccount: installationIDAccount) {
            return existing
        }

        let identifier = UUID().uuidString
        setValue(identifier, forAccount: installationIDAccount)
        return identifier
    }

    private func setValue(_ value: String, forAccount account: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data
        ]

        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)

        if status != errSecSuccess {
            logger.error("Error storing keychain value for \(account): \(status)")
        }
    }

    private func getValue(forAccount account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var dataTypeRef: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &dataTypeRef)
        guard status == errSecSuccess, let data = dataTypeRef as? Data else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }
}
