import CryptoKit
import Foundation
import CommonCrypto
import Security

// MARK: - Encryption envelope format: LEDGER-ENC-1
// [ENCRYPTED_MAGIC (12 bytes)][nonce (12 bytes)][ciphertext || GCM tag (16 bytes)]
// AAD = filename string encoded as UTF-8

enum LedgerCrypto {
    static let encryptedMagic = Data([0x4C, 0x45, 0x44, 0x47, 0x45, 0x52, 0x2D, 0x45, 0x4E, 0x43, 0x2D, 0x31]) // "LEDGER-ENC-1"
    static let nonceSize = 12
    static let gcmTagSize = 16

    // MARK: - Data key (per-device 256-bit key)

    /// Generate a fresh 256-bit data key.
    static func makeDataKey() -> SymmetricKey {
        SymmetricKey(size: SymmetricKeySize.bits256)
    }

    /// Encrypt raw bytes with the data key, prepend magic + nonce.
    static func encrypt(_ plaintext: Data, with key: SymmetricKey, aad: Data) throws -> Data {
        let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        var result = Data()
        result.reserveCapacity(encryptedMagic.count + nonceSize + sealed.ciphertext.count)
        result.append(encryptedMagic)
        result.append(sealed.nonce.data)
        result.append(sealed.ciphertext)
        result.append(sealed.tag)
        return result
    }

    /// Decrypt an LEDGER-ENC-1 envelope with the data key.
    static func decrypt(_ envelope: Data, with key: SymmetricKey, aad: Data) throws -> Data {
        let minCount = encryptedMagic.count + nonceSize + gcmTagSize
        guard envelope.count >= minCount else {
            throw LedgerCryptoError.invalidEnvelope
        }
        guard envelope.prefix(encryptedMagic.count).elementsEqual(encryptedMagic) else {
            throw LedgerCryptoError.badMagic
        }
        let nonceStart = encryptedMagic.count
        let nonceEnd = nonceStart + nonceSize
        let nonceBytes = envelope[nonceStart ..< nonceEnd]
        let nonce = try AES.GCM.Nonce(data: Data(nonceBytes))
        let ciphertextWithTag = Data(envelope[nonceEnd ..< envelope.endIndex])
        guard ciphertextWithTag.count >= gcmTagSize else {
            throw LedgerCryptoError.invalidEnvelope
        }
        let tag = ciphertextWithTag.suffix(gcmTagSize)
        let ciphertext = ciphertextWithTag.dropLast(gcmTagSize)
        let sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: Data(ciphertext), tag: Data(tag))
        return try AES.GCM.open(sealedBox, using: key, authenticating: aad)
    }

    // MARK: - Key wrapping (profile password -> KEK -> wraps data key)

    static let wrapIterations = 600_000
    /// Wrappers written earlier used fewer iterations; accept any sane value up to the cap.
    static let minAcceptedIterations = 100_000

    /// Derive a key encryption key from a profile password using PBKDF2-SHA256 (CommonCrypto).
    static func deriveKEK(password: String, salt: Data, iterations: Int = wrapIterations) throws -> SymmetricKey {
        guard iterations > 0, iterations <= 1_000_000,
              salt.count >= 8, salt.count <= 64 else {
            throw LedgerCryptoError.invalidWrapper
        }
        var derivedKey = [UInt8](repeating: 0, count: 32)
        let result = derivedKey.withUnsafeMutableBufferPointer { buffer in
            password.withCString { passwordPtr in
                salt.withUnsafeBytes { saltPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordPtr,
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
        guard result == kCCSuccess else {
            throw LedgerCryptoError.keyMissing
        }
        return SymmetricKey(data: Data(derivedKey))
    }

    /// Wrap a data key with a profile password. Returns JSON wrapper payload.
    static func wrapDataKey(_ dataKey: SymmetricKey, password: String, profileId: String) throws -> [String: String] {
        // 16 random bytes for the PBKDF2 salt
        var saltBytes = [UInt8](repeating: 0, count: 16)
        let result = saltBytes.withUnsafeMutableBufferPointer {
            SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!)
        }
        guard result == errSecSuccess else {
            throw LedgerCryptoError.keyMissing
        }
        let saltData = Data(saltBytes)
        let kek = try deriveKEK(password: password, salt: saltData)
        let sealed = try AES.GCM.seal(dataKey.rawBytes, using: kek, authenticating: Data(profileId.utf8))
        return [
            "version": "1",
            "profileId": profileId,
            "iterations": String(wrapIterations),
            "salt": saltData.base64EncodedString(),
            "nonce": sealed.nonce.data.base64EncodedString(),
            "ciphertext": (sealed.ciphertext + sealed.tag).base64EncodedString(), // ciphertext || tag
        ]
    }

    /// Unwrap a data key from a JSON wrapper payload using the profile password.
    static func unwrapDataKey(_ wrapper: [String: String], password: String) throws -> SymmetricKey {
        guard wrapper["version"] == "1",
              let profileId = wrapper["profileId"],
              let iterationsStr = wrapper["iterations"],
              let iterations = Int(iterationsStr),
              iterations >= minAcceptedIterations, iterations <= 1_000_000,
              let saltB64 = wrapper["salt"],
              let salt = Data(base64Encoded: saltB64),
              salt.count == 16,
              let nonceB64 = wrapper["nonce"],
              let nonceData = Data(base64Encoded: nonceB64),
              nonceData.count == nonceSize,
              let nonce = try? AES.GCM.Nonce(data: nonceData),
              let ctB64 = wrapper["ciphertext"],
              let ciphertextWithTag = Data(base64Encoded: ctB64),
              ciphertextWithTag.count == 32 + gcmTagSize else {
            throw LedgerCryptoError.invalidWrapper
        }
        let kek = try deriveKEK(password: password, salt: salt, iterations: iterations)
        let tag = ciphertextWithTag.suffix(gcmTagSize)
        let ciphertext = ciphertextWithTag.dropLast(gcmTagSize)
        let sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: Data(ciphertext), tag: Data(tag))
        let plaintext = try AES.GCM.open(sealedBox, using: kek, authenticating: Data(profileId.utf8))
        return SymmetricKey(data: plaintext)
    }
}

enum LedgerCryptoError: Error {
    case invalidEnvelope
    case badMagic
    case invalidWrapper
    case keyMissing
}

// MARK: - SymmetricKey raw bytes helper

extension SymmetricKey {
    var rawBytes: Data {
        withUnsafeBytes { Data($0) }
    }
}

// MARK: - AES.GCM.Nonce data access

extension AES.GCM.Nonce {
    var data: Data {
        withUnsafeBytes { Data($0) }
    }
}

// MARK: - Keychain storage for data key

enum LedgerKeychain {
    static let service = "com.malhuwan.offlineledger"
    static let account = "ledger-data-key"

    /// Store the data key in the Keychain.
    static func save(_ key: SymmetricKey) throws {
        let data = key.rawBytes
        guard data.count == 32 else {
            throw LedgerCryptoError.keyMissing
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        
        // Try to update existing item first
        let updateQuery: [String: Any] = query.merging([
            kSecValueData as String: data
        ]) { _, new in new }
        
        var status = SecItemUpdate(query as CFDictionary, updateQuery as CFDictionary)
        
        // If update fails (item doesn't exist), try to add
        if status == errSecItemNotFound {
            let addQuery = query.merging([
                kSecValueData as String: data
            ]) { _, new in new }
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        
        guard status == errSecSuccess else {
            throw LedgerCryptoError.keyMissing
        }
    }

    /// Load the data key from the Keychain.
    static func load() throws -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data, data.count == 32 else {
            throw LedgerCryptoError.keyMissing
        }
        return SymmetricKey(data: data)
    }

    /// Delete the data key from the Keychain.
    static func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
