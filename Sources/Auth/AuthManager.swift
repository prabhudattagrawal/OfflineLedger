import Foundation
import CryptoKit
import Security
import CommonCrypto
import SwiftData

// MARK: - Authentication errors

enum AuthError: Error, LocalizedError, Equatable {
    case userNotFound
    case wrongPassword
    case passwordRequired
    case passwordTooShort
    case usernameInvalid
    case usernameTaken
    case profileLocked
    case keyUnwrapFailed
    case sessionExpired
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .userNotFound: return "No profile found with that username."
        case .wrongPassword: return "Incorrect password."
        case .passwordRequired: return "Enter a password."
        case .passwordTooShort: return "Password must be between 8 and 256 characters."
        case .usernameInvalid: return "Username must be 2–20 characters, using letters, numbers, hyphens or underscores, and start with a letter or number."
        case .usernameTaken: return "That username is already taken."
        case .profileLocked: return "Too many failed attempts. Try again in 15 minutes."
        case .keyUnwrapFailed: return "Could not unlock the encrypted data key."
        case .sessionExpired: return "Your session expired. Sign in again."
        case .unknown(let message): return message
        }
    }
}

// MARK: - Authentication manager

@MainActor
final class AuthManager: ObservableObject {
    // Injected by the app entry point
    var modelContext: ModelContext?
    /// Lets the data-location feature refuse a password change (for example to blank while a drive is linked).
    var passwordChangeGuard: ((String) -> String?)?

    // Session
    @Published var currentProfileID: String?
    @Published var sessionStart: Date?
    let sessionTimeout: TimeInterval = 12 * 60 * 60 // 12 hours
    private var sessionTimer: Timer?

    // Login attempt tracking. Counts survive relaunches so a restart cannot
    // reset the 5-failure / 15-minute lockout window.
    private var loginAttempts: [String: Int] = [:]        // usernameKey -> failure count
    private var loginAttemptTimestamps: [String: Date] = [:] // usernameKey -> first failure time
    let loginMaxFailures = 5
    let loginWindowSeconds: TimeInterval = 15 * 60 // 15 minutes
    static let loginLockoutDefaultsKey = "ledger.loginLockout.v1"

    private struct PersistedLoginAttempts: Codable {
        var count: Int
        var firstAttempt: Date
    }

    init() {
        loadLoginAttempts()
    }

    private func loadLoginAttempts() {
        guard let data = UserDefaults.standard.data(forKey: Self.loginLockoutDefaultsKey),
              let decoded = try? JSONDecoder().decode(
                  [String: PersistedLoginAttempts].self, from: data
              ) else { return }
        loginAttempts = decoded.mapValues(\.count)
        loginAttemptTimestamps = decoded.mapValues(\.firstAttempt)
    }

    private func persistLoginAttempts() {
        var persisted: [String: PersistedLoginAttempts] = [:]
        for (usernameKey, count) in loginAttempts {
            persisted[usernameKey] = PersistedLoginAttempts(
                count: count,
                firstAttempt: loginAttemptTimestamps[usernameKey] ?? .distantPast
            )
        }
        if persisted.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.loginLockoutDefaultsKey)
        } else if let data = try? JSONEncoder().encode(persisted) {
            UserDefaults.standard.set(data, forKey: Self.loginLockoutDefaultsKey)
        }
    }

    // MARK: - Validation

    func validateUsername(_ username: String) throws {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AuthError.usernameInvalid
        }
        guard trimmed.count >= 2 && trimmed.count <= 20 else {
            throw AuthError.usernameInvalid
        }
        guard trimmed.range(of: #"^[A-Za-z0-9][A-Za-z0-9_-]{1,19}$"#, options: .regularExpression) != nil else {
            throw AuthError.usernameInvalid
        }
    }

    func validatePassword(_ password: String) throws {
        guard !password.isEmpty else { return } // optional
        guard password.count >= 8 else {
            throw AuthError.passwordTooShort
        }
        guard password.count <= 256 else {
            throw AuthError.passwordTooShort
        }
    }

    // MARK: - Session

    var isSignedIn: Bool {
        currentProfileID != nil && sessionValid
    }

    var sessionValid: Bool {
        guard let start = sessionStart else { return false }
        return Date().timeIntervalSince(start) < sessionTimeout
    }

    func signOut() {
        sessionTimer?.invalidate()
        sessionTimer = nil
        currentProfileID = nil
        sessionStart = nil
    }

    private func beginSession(for profileID: String) {
        currentProfileID = profileID
        sessionStart = .now
        sessionTimer?.invalidate()
        sessionTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = self?.enforceSessionValidity()
            }
        }
    }

    /// Signs out if the 12-hour session has expired. Returns whether the
    /// session is still valid.
    @discardableResult
    func enforceSessionValidity() -> Bool {
        guard currentProfileID != nil else { return false }
        if sessionValid { return true }
        signOut()
        return false
    }

    func checkSession() throws {
        guard isSignedIn, sessionValid else {
            throw AuthError.sessionExpired
        }
    }

    // MARK: - Login attempt tracking

    private func recordFailure(usernameKey: String) {
        let now = Date()
        if let first = loginAttemptTimestamps[usernameKey],
           now.timeIntervalSince(first) > loginWindowSeconds {
            // Window expired, reset
            loginAttempts[usernameKey] = 1
            loginAttemptTimestamps[usernameKey] = now
        } else {
            loginAttempts[usernameKey, default: 0] += 1
            if loginAttemptTimestamps[usernameKey] == nil {
                loginAttemptTimestamps[usernameKey] = now
            }
        }
        persistLoginAttempts()
    }

    private func resetFailures(usernameKey: String) {
        guard loginAttempts[usernameKey] != nil || loginAttemptTimestamps[usernameKey] != nil else { return }
        loginAttempts[usernameKey] = nil
        loginAttemptTimestamps[usernameKey] = nil
        persistLoginAttempts()
    }

    func isLocked(usernameKey: String) -> Bool {
        guard let count = loginAttempts[usernameKey],
              let first = loginAttemptTimestamps[usernameKey] else {
            return false
        }
        guard count >= loginMaxFailures else { return false }
        return Date().timeIntervalSince(first) < loginWindowSeconds
    }

    // MARK: - Sign in

    func signIn(username: String, password: String) async throws -> ProfileModel {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        try validateUsername(trimmed)
        let usernameKey = trimmed.lowercased()

        if isLocked(usernameKey: usernameKey) {
            throw AuthError.profileLocked
        }

        guard let context = modelContext else {
            throw AuthError.unknown("Data store not initialized.")
        }

        // Look up profile by usernameKey
        let descriptor = FetchDescriptor<ProfileModel>(
            predicate: #Predicate { $0.usernameKey == usernameKey }
        )
        let matches: [ProfileModel]
        do {
            matches = try context.fetch(descriptor)
        } catch {
            throw AuthError.unknown("Could not read the profile store: \(error.localizedDescription)")
        }
        let candidates = matches.filter { $0.mergedIntoProfileID.isEmpty }
        guard !candidates.isEmpty else {
            recordFailure(usernameKey: usernameKey)
            throw AuthError.userNotFound
        }

        // Two devices can each create a profile with this username before they
        // sync. Combine only those this password opens, so that nobody else's
        // data is ever exposed.
        let open = candidates.filter { $0.passwordHash.isEmpty }
        let protected = candidates.filter { !$0.passwordHash.isEmpty }
        var unlocked: [ProfileModel] = []
        for profile in protected {
            // Verify off the main actor to avoid a UI freeze.
            let storedHash = profile.passwordHash
            let verified = await Task.detached(priority: .userInitiated) {
                AuthPassword.verify(password, against: storedHash)
            }.value
            if verified { unlocked.append(profile) }
        }
        if !unlocked.isEmpty || protected.isEmpty || password.isEmpty {
            unlocked += open
        }
        guard !unlocked.isEmpty else {
            recordFailure(usernameKey: usernameKey)
            throw AuthError.wrongPassword
        }

        let profile: ProfileModel
        do {
            profile = try LedgerDataService.mergeProfiles(unlocked, in: context)
        } catch {
            context.rollback()
            throw AuthError.unknown("Could not combine profiles with this username: \(error.localizedDescription)")
        }
        resetFailures(usernameKey: usernameKey)
        beginSession(for: profile.id)
        return profile
    }

    // MARK: - Create profile

    /// `enforcePolicy` applies the new-profile password rules (the sign-in screens
    /// turn it on). Existing profiles keep whatever password they have.
    func createProfile(fullName: String, username: String, password: String,
                       enforcePolicy: Bool = false) async throws -> ProfileModel {
        if enforcePolicy, let first = PasswordPolicy.problems(password).first {
            throw AuthError.unknown("Password rule: \(first)")
        }
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        try validateUsername(trimmedUsername)
        try validatePassword(password)

        guard let context = modelContext else {
            throw AuthError.unknown("Data store not initialized.")
        }

        let usernameKey = trimmedUsername.lowercased()
        let existing: [ProfileModel]
        do {
            existing = try context.fetch(FetchDescriptor<ProfileModel>(
                predicate: #Predicate { $0.usernameKey == usernameKey }
            ))
        } catch {
            throw AuthError.unknown("Could not read the profile store: \(error.localizedDescription)")
        }
        guard existing.allSatisfy({ !$0.mergedIntoProfileID.isEmpty }) else {
            throw AuthError.usernameTaken
        }

        // Hash password off main actor to avoid UI freeze
        let passwordHash: String
        if password.isEmpty {
            passwordHash = ""
        } else {
            do {
                passwordHash = try await Task.detached(priority: .userInitiated) {
                    try AuthPassword.hash(password)
                }.value
            } catch {
                throw AuthError.unknown("Could not secure the password: \(error.localizedDescription)")
            }
        }
        let now = Date()
        let profile = ProfileModel(
            id: UUID().uuidString.lowercased(),
            fullName: fullName.trimmingCharacters(in: .whitespacesAndNewlines),
            username: trimmedUsername,
            usernameKey: usernameKey,
            createdAt: LedgerDate.timestampString(from: now),
            passwordHash: passwordHash
        )
        context.insert(profile)
        do {
            try LedgerModelContainer.ensureDefaultCategories(for: profile.id, in: context)
            try context.save()
        } catch {
            context.rollback()
            throw AuthError.unknown("Could not save the profile: \(error.localizedDescription)")
        }
        LedgerModelContainer.markDefaultCategoriesSeeded(for: profile.id)

        beginSession(for: profile.id)
        return profile
    }

    // MARK: - Change password

    /// Verifies the current password (when one is set) and updates the stored
    /// hash. An empty new password makes the profile passwordless.
    func changePassword(current: String, new: String, enforcePolicy: Bool = false) async throws {
        try checkSession()
        guard let context = modelContext,
              let profileID = currentProfileID else {
            throw AuthError.sessionExpired
        }
        if let refusal = passwordChangeGuard?(new) { throw AuthError.unknown(refusal) }
        if enforcePolicy, !new.isEmpty, let first = PasswordPolicy.problems(new).first {
            throw AuthError.unknown("New password: \(first). \(PasswordPolicy.hint)")
        }
        if !new.isEmpty {
            try validatePassword(new)
        }
        let target = profileID
        let found: [ProfileModel]
        do {
            found = try context.fetch(FetchDescriptor<ProfileModel>(
                predicate: #Predicate { $0.id == target }
            ))
        } catch {
            throw AuthError.unknown("Could not read the profile store: \(error.localizedDescription)")
        }
        guard let profile = found.first else {
            throw AuthError.sessionExpired
        }
        if !profile.passwordHash.isEmpty {
            let storedHash = profile.passwordHash
            let entered = current
            let verified = await Task.detached(priority: .userInitiated) {
                AuthPassword.verify(entered, against: storedHash)
            }.value
            guard verified else { throw AuthError.wrongPassword }
        }

        let newHash: String
        if new.isEmpty {
            newHash = ""
        } else {
            do {
                newHash = try await Task.detached(priority: .userInitiated) {
                    try AuthPassword.hash(new)
                }.value
            } catch {
                throw AuthError.unknown("Could not secure the password: \(error.localizedDescription)")
            }
        }
        profile.passwordHash = newHash
        profile.updatedAt = .now
        do {
            try context.save()
        } catch {
            context.rollback()
            throw AuthError.unknown("Could not save the password: \(error.localizedDescription)")
        }
    }
}

// MARK: - Password hashing (PBKDF2-SHA256, matches Python engine)

/// Rules for the password of a NEW profile. Existing profiles are never checked
/// against this, so nobody is locked out.
enum PasswordPolicy {
    static let minLength = 8
    static let maxLength = 16
    static let hint = "8–16 characters with at least 2 numbers and 2 special characters. @, # and _ cannot be next to each other."

    static func isSpecial(_ c: Character) -> Bool {
        c.isASCII && !c.isLetter && !c.isNumber && !c.isWhitespace && !c.isNewline && c.asciiValue.map { $0 > 32 && $0 < 127 } == true
    }

    /// Every rule that is not met yet, in plain words. Empty means the password is accepted.
    static func problems(_ password: String) -> [String] {
        var result: [String] = []
        let chars = Array(password)
        if chars.count < minLength || chars.count > maxLength {
            result.append("Use \(minLength)–\(maxLength) characters (now \(chars.count)).")
        }
        let digits = chars.filter { $0.isASCII && $0.isNumber }.count
        if digits < 2 { result.append("Add at least 2 numbers (now \(digits)).") }
        let specials = chars.filter(isSpecial).count
        if specials < 2 { result.append("Add at least 2 special characters such as ! $ % & * (now \(specials)).") }
        let joined: Set<Character> = ["@", "#", "_"]
        if zip(chars, chars.dropFirst()).contains(where: { joined.contains($0) && joined.contains($1) }) {
            result.append("@, # and _ cannot be next to each other.")
        }
        if chars.contains(where: { $0.isWhitespace }) { result.append("Spaces are not allowed.") }
        return result
    }
}

enum AuthPassword {
    static let iterations = 310_000

    static func hash(_ password: String, salt: Data? = nil) throws -> String {
        let salt = try salt ?? randomSalt(16)
        let key = AuthPassword.deriveKey(fromPassword: password, salt: salt, iterations: iterations)
        let saltHex = salt.map { String(format: "%02x", $0) }.joined()
        let digestHex = Data(key).map { String(format: "%02x", $0) }.joined()
        return "pbkdf2_sha256$\(iterations)$\(saltHex)$\(digestHex)"
    }

    static func verify(_ password: String, against storedHash: String) -> Bool {
        // Try new format: pbkdf2_sha256$iterations$salt$digest
        let parts = storedHash.split(separator: "$", omittingEmptySubsequences: false)
        if parts.count == 4,
           parts[0] == "pbkdf2_sha256",
           let iterations = Int(parts[1]),
           let salt = Data(hexString: String(parts[2])),
           let expected = Data(hexString: String(parts[3])) {
            let key = AuthPassword.deriveKey(fromPassword: password, salt: salt, iterations: iterations)
            return constantTimeEqual(Data(key), expected)
        }
        
        // Legacy fallback: pbkdf2_sha256310000$salt$digest (missing $ after algorithm)
        if storedHash.hasPrefix("pbkdf2_sha256"),
           let iterationsRange = storedHash.range(of: "$"),
           let digestRange = storedHash.range(of: "$", range: iterationsRange.upperBound..<storedHash.endIndex) {
            let iterationsStr = String(storedHash[storedHash.index(storedHash.startIndex, offsetBy: 13)..<iterationsRange.lowerBound])
            let saltStr = String(storedHash[iterationsRange.upperBound..<digestRange.lowerBound])
            let digestStr = String(storedHash[digestRange.upperBound...])
            
            if let iterations = Int(iterationsStr),
               let salt = Data(hexString: saltStr),
               let expected = Data(hexString: digestStr) {
                let key = AuthPassword.deriveKey(fromPassword: password, salt: salt, iterations: iterations)
                return constantTimeEqual(Data(key), expected)
            }
        }
        
        return false
    }
    
    private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var result: UInt8 = 0
        for i in 0..<a.count {
            result |= a[a.startIndex + i] ^ b[b.startIndex + i]
        }
        return result == 0
    }

    private static func randomSalt(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let result = bytes.withUnsafeMutableBufferPointer {
            SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!)
        }
        guard result == errSecSuccess else {
            throw AuthError.unknown("Failed to generate random salt.")
        }
        return Data(bytes)
    }

    private static func deriveKey(fromPassword password: String, salt: Data, iterations: Int) -> Data {
        var derived = [UInt8](repeating: 0, count: 32)
        _ = derived.withUnsafeMutableBufferPointer { buffer in
            password.withCString { pwdPtr in
                salt.withUnsafeBytes { saltPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwdPtr,
                        password.utf8.count,
                        saltPtr.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPBKDFAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        buffer.baseAddress!,
                        buffer.count
                    )
                }
            }
        }
        return Data(derived)
    }
}

// MARK: - Data hex helpers

extension Data {
    init?(hexString: String) {
        let len = hexString.count / 2
        var data = Data(capacity: len)
        for i in 0..<len {
            let j = hexString.index(hexString.startIndex, offsetBy: i * 2)
            let k = hexString.index(j, offsetBy: 2)
            let byte = hexString[j..<k]
            if let b = UInt8(byte, radix: 16) {
                data.append(b)
            } else {
                return nil
            }
        }
        self = data
    }
}
