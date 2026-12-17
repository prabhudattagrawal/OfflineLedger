import Foundation
import CryptoKit
import Security
import CommonCrypto

// MARK: - Authentication errors

enum AuthError: Error {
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
}

// MARK: - Authentication manager

@MainActor
final class AuthManager: ObservableObject {
    static let shared = AuthManager()

    // Session
    @Published var currentProfileID: String?
    @Published var sessionStart: Date?
    let sessionTimeout: TimeInterval = 12 * 60 * 60 // 12 hours

    // Login attempt tracking
    private var loginAttempts: [String: Int] = [:]        // usernameKey -> failure count
    private var loginAttemptTimestamps: [String: Date] = [:] // usernameKey -> first failure time
    let loginMaxFailures = 5
    let loginWindowSeconds: TimeInterval = 15 * 60 // 15 minutes

    private init() {}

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
        currentProfileID != nil
    }

    var sessionValid: Bool {
        guard let start = sessionStart else { return false }
        return Date().timeIntervalSince(start) < sessionTimeout
    }

    func signOut() {
        currentProfileID = nil
        sessionStart = nil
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
    }

    private func resetFailures(usernameKey: String) {
        loginAttempts[usernameKey] = nil
        loginAttemptTimestamps[usernameKey] = nil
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

    func signIn(username: String, password: String) throws -> ProfileModel {
        try validateUsername(username)
        let usernameKey = username.lowercased()

        if isLocked(usernameKey: usernameKey) {
            throw AuthError.profileLocked
        }

        // Look up profile (in production, this queries SwiftData/CloudKit)
        // For now, this is a placeholder that the store layer implements.
        throw AuthError.userNotFound
    }

    // MARK: - Create profile

    func createProfile(fullName: String, username: String, password: String) throws {
        try validateUsername(username)
        try validatePassword(password)
        // Profile creation is handled by the data store layer.
    }
}

// MARK: - Password hashing (PBKDF2-SHA256, matches Python engine)

enum AuthPassword {
    static let iterations = 310_000

    static func hash(_ password: String, salt: Data = AuthPassword.randomSalt(16)) -> String {
        let key = AuthPassword.deriveKey(fromPassword: password, salt: salt, iterations: iterations)
        let saltB64 = salt.base64EncodedString()
        let digestB64 = Data(key).base64EncodedString()
        return "pbkdf2_sha256\(iterations)\(saltB64)\(digestB64)"
    }

    static func verify(_ password: String, against storedHash: String) -> Bool {
        let parts = storedHash.split(separator: "$", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4,
              parts[0] == "pbkdf2_sha256",
              let iterations = Int(parts[1]),
              let salt = Data(base64Encoded: String(parts[2])),
              let expected = Data(base64Encoded: String(parts[3])) else {
            return false
        }
        let key = AuthPassword.deriveKey(fromPassword: password, salt: salt, iterations: iterations)
        return Data(key) == expected
    }

    private static func randomSalt(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = bytes.withUnsafeMutableBufferPointer { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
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
