//
//  UserManager.swift
//  Level10
//
//  Created by Dennis Beatty on 5/20/22.
//

import Foundation
import os

enum UserError: Error {
    case serverError
    case storageError
    case tooManyAttempts
}

enum UserPreference: String {
    case displayName = "userDisplayName"
    case skipNextPlayer = "skipNextPlayer"
}

final class UserManager {
    static let shared = UserManager()
    
    private(set) var id: String? = nil
    private(set) var token: String? = nil
    
    private var creatingUser = false
    private let idKey = "userId"
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "UserManager")
    
    private init() {
        try? restoreStoredUser()
    }

    private func restoreStoredUser() throws {
        guard let token = try getStoredToken() else {
            removeId()
            return
        }
        if let id = getId() {
            self.token = token
            self.id = id
        } else if !removeToken() {
            throw UserError.storageError
        }
    }

    /**
     Gets the user's token or creates a new one. This function should only be used when establishing a socket connection.
     Once it has been established, the `token` and `id` class properties should be used instead.
     
     - Throws:
        - `UserError.serverError` if there is some error getting a new token from the server
        - `UserError.storageError` if the token can't be stored in the Keychain for some reason
        - `UserError.tooManyAttempts` if the request to create a new token is rate limited
     
     - Returns: A string containing the user's token
     */
    func getToken() async throws -> String {
        if let token { return token }
        try restoreStoredUser()
        if let token { return token }
        try await createUser()
        guard let token else { throw UserError.storageError }
        return token
    }
    
    /**
     Gets the user's preference from previous games they may have played as a boolean.
     */
    func preferenceBool(forKey key: UserPreference) -> Bool? {
        return UserDefaults.standard.bool(forKey: key.rawValue)
    }
    
    /**
     Gets the user's preference from previous games they may have played as a string.
     */
    func preferenceString(forKey key: UserPreference) -> String? {
        return UserDefaults.standard.string(forKey: key.rawValue)
    }
    
    /**
     Stores the user's preference to be remembered when they create or join new games in the future.
     */
    func rememberPreference(_ value: Any?, forKey key: UserPreference) {
        UserDefaults.standard.set(value, forKey: key.rawValue)
    }
    
    /**
     Remove the existing token and create a new one to replace it.
     
     Emits the .didSetToken Notification when successful, with the token in the userInfo dictionary.
     */
    func refreshToken() {
        Task { [weak self] in
            guard let self = self else { return }
            guard removeToken() else { return }
            if let _ = try? await createUser(), let token = self.token {
                NotificationCenter.default.post(name: .didSetToken, object: nil, userInfo: ["token": token])
            }
        }
    }
    
    // MARK: Private functions
    
    private func createUser() async throws {
        // Make sure that we're only creating one user at a time to avoid race conditions
        if creatingUser { return }
        creatingUser = true
        defer { creatingUser = false }
        
        do {
            let user = try await NetworkManager.shared.createUser()
            if self.setToken(user.token) {
                self.setId(user.id)
            } else {
                throw UserError.storageError
            }
        } catch NetworkError.requestRateLimited {
            throw UserError.tooManyAttempts
        } catch {
            throw UserError.serverError
        }
    }
    
    private func getId() -> String? {
        var configuration = Configuration()
        return UserDefaults.standard.string(forKey: configuration.environment.userIdKey)
    }
    
    private func getStoredToken() throws -> String? {
        var configuration = Configuration()
        var ref: AnyObject?
        
        let getQuery = [
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: configuration.environment.tokenTag,
            kSecReturnData: true
        ] as CFDictionary
        
        let status = SecItemCopyMatching(getQuery, &ref)
        
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            logger.error("User token fetch failed: \(SecCopyErrorMessageString(status, nil) ?? "Unknown error" as CFString)")
            throw UserError.storageError
        }
        guard let data = ref as? Data, let token = String(data: data, encoding: .utf8) else {
            throw UserError.storageError
        }
        return token
    }
    
    private func removeToken() -> Bool {
        var configuration = Configuration()
        
        let removeQuery = [
            kSecAttrApplicationTag: configuration.environment.tokenTag,
            kSecClass: kSecClassKey
        ] as CFDictionary
        
        let status = SecItemDelete(removeQuery)
        
        if status == errSecSuccess || status == errSecItemNotFound {
            self.token = nil
            removeId()
            return true
        } else {
            return false
        }
    }
    
    private func removeId() {
        self.id = nil
        var configuration = Configuration()
        UserDefaults.standard.removeObject(forKey: configuration.environment.userIdKey)
    }
    
    private func setId(_ id: String) {
        self.id = id
        var configuration = Configuration()
        UserDefaults.standard.set(id, forKey: configuration.environment.userIdKey)
    }
    
    private func setToken(_ token: String) -> Bool {
        var configuration = Configuration()
        let tokenData = token.data(using: .utf8, allowLossyConversion: false)!
        
        let addQuery = [
            kSecValueData: tokenData,
            kSecAttrApplicationTag: configuration.environment.tokenTag,
            kSecClass: kSecClassKey
        ] as CFDictionary
        
        let status = SecItemAdd(addQuery, nil)
        
        if status != errSecSuccess {
            self.logger.error("User token write failed: \(SecCopyErrorMessageString(status, nil) ?? "Unknown error" as CFString)")
            return false
        }
        
        self.token = token
        return true
    }
}
