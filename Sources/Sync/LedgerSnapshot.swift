import CryptoKit
import Foundation
import Security

// MARK: - Snapshot errors

enum LedgerSnapshotError: LocalizedError, Equatable {
    case passphraseRequired
    case passphraseTooShort
    case invalidFile
    case wrongPassphraseOrCorrupted
    case unsupportedVersion
    case invalidPayload(String)

    var errorDescription: String? {
        switch self {
        case .passphraseRequired:
            return "Enter a snapshot passphrase."
        case .passphraseTooShort:
            return "Use a snapshot passphrase of at least 8 characters."
        case .invalidFile:
            return "This is not a readable OfflineLedger encrypted snapshot."
        case .wrongPassphraseOrCorrupted:
            return "The passphrase is incorrect or the snapshot is damaged."
        case .unsupportedVersion:
            return "This snapshot was created by a newer version of OfflineLedger."
        case .invalidPayload(let message):
            return message
        }
    }
}

// MARK: - Snapshot envelope

enum LedgerSnapshot {
    static let envelopeFormat = "LEDGER-ENC-1"
    static let payloadFormat = "offlineledger-snapshot"
    static let payloadVersion = 1
    static let kdfName = "pbkdf2_sha256"
    static let iterations = 310_000
    static let saltSize = 16
    static let aad = Data("offlineledger-snapshot-v1".utf8)
    static let fileExtension = "ledgerbackup"
    static let minimumPassphraseLength = 8

    struct MergeResult {
        let tables: [String: [[String: Any]]]
        let counts: [String: Int]
    }

    private struct Envelope: Codable {
        let format: String
        let version: Int
        let kdf: String
        let iterations: Int
        let salt: String
        let ciphertext: String
    }

    // MARK: - Encrypt / decrypt

    static func encrypt(tables: [String: [[String: Any]]], profileID: String,
                        passphrase: String, exportedAt: Date = .now) throws -> Data {
        guard !passphrase.isEmpty else { throw LedgerSnapshotError.passphraseRequired }
        guard passphrase.count >= minimumPassphraseLength else {
            throw LedgerSnapshotError.passphraseTooShort
        }
        let normalized = try LedgerStateValidator.normalizeState(tables)
        var payload: [String: Any] = [
            "format": payloadFormat,
            "version": payloadVersion,
            "exportedAt": ISO8601DateFormatter().string(from: exportedAt),
            "tables": normalized,
        ]
        if !profileID.isEmpty {
            payload["profileID"] = profileID
        }
        let plaintext = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])

        let salt = try randomBytes(count: saltSize)
        let key = try LedgerCrypto.deriveKEK(password: passphrase, salt: salt, iterations: iterations)
        let sealed = try LedgerCrypto.encrypt(plaintext, with: key, aad: aad)

        let envelope = Envelope(
            format: envelopeFormat,
            version: 1,
            kdf: kdfName,
            iterations: iterations,
            salt: salt.base64EncodedString(),
            ciphertext: sealed.base64EncodedString()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(envelope)
    }

    static func decrypt(data: Data, passphrase: String) throws -> [String: [[String: Any]]] {
        guard !passphrase.isEmpty else { throw LedgerSnapshotError.passphraseRequired }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw LedgerSnapshotError.invalidFile
        }
        guard envelope.format == envelopeFormat,
              envelope.kdf == kdfName,
              envelope.version == 1 else {
            if envelope.format == envelopeFormat && envelope.version > 1 {
                throw LedgerSnapshotError.unsupportedVersion
            }
            throw LedgerSnapshotError.invalidFile
        }
        guard (10_000...2_000_000).contains(envelope.iterations),
              let salt = Data(base64Encoded: envelope.salt),
              salt.count == saltSize,
              let sealed = Data(base64Encoded: envelope.ciphertext),
              !sealed.isEmpty else {
            throw LedgerSnapshotError.invalidFile
        }

        let key: SymmetricKey
        do {
            key = try LedgerCrypto.deriveKEK(password: passphrase, salt: salt,
                                             iterations: envelope.iterations)
        } catch {
            throw LedgerSnapshotError.invalidFile
        }
        let plaintext: Data
        do {
            plaintext = try LedgerCrypto.decrypt(sealed, with: key, aad: aad)
        } catch {
            throw LedgerSnapshotError.wrongPassphraseOrCorrupted
        }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: plaintext)
        } catch {
            throw LedgerSnapshotError.wrongPassphraseOrCorrupted
        }
        guard let dictionary = object as? [String: Any] else {
            throw LedgerSnapshotError.invalidPayload("The snapshot payload is invalid.")
        }
        guard (dictionary["format"] as? String) == payloadFormat else {
            throw LedgerSnapshotError.invalidPayload("The snapshot format is not supported.")
        }
        guard let version = dictionary["version"] as? NSNumber,
              version.intValue == payloadVersion else {
            let value = (dictionary["version"] as? NSNumber)?.intValue ?? -1
            if value > payloadVersion { throw LedgerSnapshotError.unsupportedVersion }
            throw LedgerSnapshotError.invalidPayload("The snapshot version is not supported.")
        }
        guard let rawTables = dictionary["tables"] as? [String: Any] else {
            throw LedgerSnapshotError.invalidPayload("The snapshot does not contain ledger tables.")
        }
        var tables: [String: [[String: Any]]] = [:]
        for (name, value) in rawTables {
            guard let rows = value as? [[String: Any]] else {
                throw LedgerSnapshotError.invalidPayload("The snapshot table \(name) is invalid.")
            }
            tables[name] = rows
        }
        do {
            return try LedgerStateValidator.normalizeState(tables)
        } catch let error as LedgerStateError {
            throw LedgerSnapshotError.invalidPayload(error.localizedDescription)
        }
    }

    // MARK: - Deterministic merge

    static func merge(existing: [String: [[String: Any]]],
                      incoming: [String: [[String: Any]]]) throws -> MergeResult {
        let normalizedExisting = try LedgerStateValidator.normalizeState(existing)
        let normalizedIncoming = try LedgerStateValidator.normalizeState(incoming)
        var merged: [String: [[String: Any]]] = [:]
        var counts: [String: Int] = [:]

        for table in LedgerSchema.tables {
            var byID: [String: [String: Any]] = [:]
            for row in normalizedExisting[table] ?? [] {
                guard let id = row["id"] as? String else { continue }
                byID[id] = row
            }
            for row in normalizedIncoming[table] ?? [] {
                guard let id = row["id"] as? String else { continue }
                if let current = byID[id] {
                    if incomingWins(incoming: row, existing: current) {
                        byID[id] = row
                        counts[table, default: 0] += 1
                    }
                } else {
                    byID[id] = row
                    counts[table, default: 0] += 1
                }
            }
            merged[table] = byID.keys.sorted().compactMap { byID[$0] }
        }

        try LedgerStateValidator.validateIntegrity(merged)
        return MergeResult(tables: merged, counts: counts)
    }

    private static func incomingWins(incoming: [String: Any], existing: [String: Any]) -> Bool {
        for key in ["updatedAt", "updated"] {
            let left = timestamp(existing[key])
            let right = timestamp(incoming[key])
            if let left, let right, left != right {
                return right > left
            }
        }
        guard let leftData = try? JSONSerialization.data(withJSONObject: existing, options: [.sortedKeys]),
              let rightData = try? JSONSerialization.data(withJSONObject: incoming, options: [.sortedKeys]),
              let left = String(data: leftData, encoding: .utf8),
              let right = String(data: rightData, encoding: .utf8) else {
            return false
        }
        // Deterministic tie-break independent of merge order.
        return right > left
    }

    private static func timestamp(_ value: Any?) -> Date? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        return LedgerDate.date(from: text)
    }

    // MARK: - Helpers

    static func suggestedFilename(date: Date = .now) -> String {
        "OfflineLedger-\(LedgerDate.string(from: date)).\(fileExtension)"
    }

    private static func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = bytes.withUnsafeMutableBufferPointer {
            SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw LedgerSnapshotError.invalidFile
        }
        return Data(bytes)
    }
}
