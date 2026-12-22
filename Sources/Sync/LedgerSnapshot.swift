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
    case profileMismatch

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
        case .profileMismatch:
            return "This snapshot was exported from a different profile."
        }
    }
}

// MARK: - Snapshot envelope

enum LedgerSnapshot {
    static let envelopeFormat = "LEDGER-ENC-1"
    static let payloadFormat = "offlineledger-snapshot"
    /// Version 2 can contain deleted rows in every table. Older app versions
    /// would show those as normal rows, so it makes them refuse the file.
    static let payloadVersion = 2
    static let kdfName = "pbkdf2_sha256"
    static let iterations = 310_000
    static let saltSize = 16
    static let aad = Data("offlineledger-snapshot-v1".utf8)
    static let fileExtension = "ledgerbackup"
    static let minimumPassphraseLength = 8

    struct Payload: @unchecked Sendable {
        let tables: [String: [[String: Any]]]
        let profileID: String?
    }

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

    private struct SendableTables: @unchecked Sendable {
        let tables: [String: [[String: Any]]]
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
            "version": containsNewTombstones(normalized) ? payloadVersion : 1,
            "exportedAt": LedgerDate.timestampString(from: exportedAt),
            "tables": encodeMoneyAsStrings(normalized),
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

    /// Runs the passphrase KDF off the main actor for UI callers.
    static func encryptAsync(tables: [String: [[String: Any]]], profileID: String,
                             passphrase: String, exportedAt: Date = .now) async throws -> Data {
        let box = SendableTables(tables: tables)
        return try await Task.detached(priority: .userInitiated) {
            try encrypt(tables: box.tables, profileID: profileID,
                        passphrase: passphrase, exportedAt: exportedAt)
        }.value
    }

    static func decrypt(data: Data, passphrase: String) throws -> [String: [[String: Any]]] {
        try decryptPayload(data: data, passphrase: passphrase).tables
    }

    static func decryptPayload(data: Data, passphrase: String) throws -> Payload {
        guard !passphrase.isEmpty else { throw LedgerSnapshotError.passphraseRequired }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw LedgerSnapshotError.invalidFile
        }
        guard envelope.format == envelopeFormat,
              envelope.version == 1,
              envelope.kdf == kdfName else {
            if envelope.format == envelopeFormat && envelope.version > 1 {
                throw LedgerSnapshotError.unsupportedVersion
            }
            throw LedgerSnapshotError.invalidFile
        }
        // Version 1 always uses the fixed work factor. Rejecting attacker-chosen
        // iteration counts also prevents CPU-exhaustion payloads.
        guard envelope.iterations == iterations,
              let salt = Data(base64Encoded: envelope.salt),
              salt.count == saltSize,
              let sealed = Data(base64Encoded: envelope.ciphertext),
              sealed.count > LedgerCrypto.gcmTagSize else {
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
              !LedgerValue.isBoolean(version),
              (1...payloadVersion).contains(version.intValue) else {
            let value = (dictionary["version"] as? NSNumber)?.intValue ?? -1
            if value > payloadVersion { throw LedgerSnapshotError.unsupportedVersion }
            throw LedgerSnapshotError.invalidPayload("The snapshot version is not supported.")
        }
        guard let rawTables = dictionary["tables"] as? [String: Any] else {
            throw LedgerSnapshotError.invalidPayload("The snapshot does not contain ledger tables.")
        }
        var profileID: String?
        if let rawProfileID = dictionary["profileID"] {
            guard let value = rawProfileID as? String,
                  !value.isEmpty,
                  LedgerStateValidator.isValidID(value) else {
                throw LedgerSnapshotError.invalidPayload("The snapshot profile identifier is invalid.")
            }
            profileID = value
        }
        var tables: [String: [[String: Any]]] = [:]
        for (name, value) in rawTables {
            guard let rows = value as? [[String: Any]] else {
                throw LedgerSnapshotError.invalidPayload("The snapshot table \(name) is invalid.")
            }
            tables[name] = rows
        }
        do {
            let normalized = try LedgerStateValidator.normalizeState(tables)
            return Payload(tables: normalized, profileID: profileID)
        } catch let error as LedgerStateError {
            throw LedgerSnapshotError.invalidPayload(error.localizedDescription)
        }
    }

    /// Runs the passphrase KDF off the main actor for UI callers.
    static func decryptPayloadAsync(data: Data, passphrase: String) async throws -> Payload {
        try await Task.detached(priority: .userInitiated) {
            try decryptPayload(data: data, passphrase: passphrase)
        }.value
    }

    // MARK: - Deterministic merge

    static func merge(existing: [String: [[String: Any]]],
                      incoming: [String: [[String: Any]]],
                      sourceProfileID: String? = nil,
                      targetProfileID: String? = nil) throws -> MergeResult {
        let normalizedExisting = try LedgerStateValidator.normalizeState(existing)
        var normalizedIncoming = try LedgerStateValidator.normalizeState(incoming)

        let sourceProfile = sourceProfileID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetProfile = targetProfileID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sameProfile = !sourceProfile.isEmpty && sourceProfile == targetProfile

        // Reconcile categories by natural key (type + case-insensitive name).
        // Matching categories share the existing ID; colliding IDs from a
        // different profile are remapped so default categories never overwrite
        // the target profile's categories.
        let existingCategories = normalizedExisting["categories"] ?? []
        var existingCategoryByID: [String: [String: Any]] = [:]
        var categoryKeyToID: [String: String] = [:]
        var categoryNameByID: [String: String] = [:]
        let deletedCategoryIDs = idsDeleted(by: normalizedIncoming["categories"] ?? [], in: existingCategories) {
            sameProfile || LedgerStateReconciler.categoryKey($0) == LedgerStateReconciler.categoryKey($1)
        }
        for row in existingCategories {
            guard let id = row["id"] as? String else { continue }
            existingCategoryByID[id] = row
            if let name = row["name"] as? String { categoryNameByID[id] = name }
            if !deletedCategoryIDs.contains(id), let key = LedgerStateReconciler.categoryKey(row) {
                categoryKeyToID[key] = id
            }
        }
        var usedCategoryIDs = Set(existingCategoryByID.keys)
        var incomingCategories: [[String: Any]] = []
        var categoryIDMap: [String: String] = [:]
        let sortedIncomingCategories = (normalizedIncoming["categories"] ?? []).sorted {
            (($0["id"] as? String) ?? "") < (($1["id"] as? String) ?? "")
        }
        for row in sortedIncomingCategories {
            guard let oldID = row["id"] as? String else { continue }
            let key = LedgerStateReconciler.categoryKey(row)
            let isSameCategory = sameProfile
                || existingCategoryByID[oldID].flatMap(LedgerStateReconciler.categoryKey) == key
            if LedgerStateValidator.isTombstone(row) {
                // Skip a deletion of another profile's category that only
                // happens to have the same ID.
                if isSameCategory || !usedCategoryIDs.contains(oldID) {
                    usedCategoryIDs.insert(oldID)
                    incomingCategories.append(row)
                }
                continue
            }
            if let key, let existingID = categoryKeyToID[key] {
                if existingID == oldID {
                    incomingCategories.append(row)
                    categoryIDMap[oldID] = oldID
                    if let name = row["name"] as? String { categoryNameByID[oldID] = name }
                } else {
                    categoryIDMap[oldID] = existingID
                }
                continue
            }
            if usedCategoryIDs.contains(oldID) {
                if isSameCategory {
                    incomingCategories.append(row)
                    categoryIDMap[oldID] = oldID
                    if let name = row["name"] as? String { categoryNameByID[oldID] = name }
                } else {
                    let freshID = makeFreshID(excluding: usedCategoryIDs)
                    var remapped = row
                    remapped["id"] = freshID
                    usedCategoryIDs.insert(freshID)
                    incomingCategories.append(remapped)
                    categoryIDMap[oldID] = freshID
                    if let key, let name = remapped["name"] as? String {
                        categoryKeyToID[key] = freshID
                        categoryNameByID[freshID] = name
                    }
                }
            } else {
                usedCategoryIDs.insert(oldID)
                incomingCategories.append(row)
                categoryIDMap[oldID] = oldID
                if let key { categoryKeyToID[key] = oldID }
                if let name = row["name"] as? String { categoryNameByID[oldID] = name }
            }
        }
        normalizedIncoming["categories"] = incomingCategories

        // Rewrite incoming category references after merge/remap.
        if var transactions = normalizedIncoming["transactions"] {
            for index in transactions.indices {
                guard let oldID = transactions[index]["categoryId"] as? String,
                      let newID = categoryIDMap[oldID] else { continue }
                transactions[index]["categoryId"] = newID
                if let name = categoryNameByID[newID] {
                    transactions[index]["category"] = name
                }
            }
            normalizedIncoming["transactions"] = transactions
        }
        if var rules = normalizedIncoming["categoryRules"] {
            for index in rules.indices {
                if let oldID = rules[index]["categoryId"] as? String,
                   let newID = categoryIDMap[oldID] {
                    rules[index]["categoryId"] = newID
                }
            }
            normalizedIncoming["categoryRules"] = rules
        }
        if var budgets = normalizedIncoming["budgets"] {
            for index in budgets.indices {
                if let oldID = budgets[index]["categoryId"] as? String,
                   let newID = categoryIDMap[oldID] {
                    budgets[index]["categoryId"] = newID
                }
            }
            normalizedIncoming["budgets"] = budgets
        }
        if var recurring = normalizedIncoming["recurring"] {
            for index in recurring.indices {
                if let oldID = recurring[index]["categoryId"] as? String,
                   let newID = categoryIDMap[oldID] {
                    recurring[index]["categoryId"] = newID
                }
            }
            normalizedIncoming["recurring"] = recurring
        }

        // Budgets are unique by (period, category). Keep the local row on a
        // natural-key conflict from another row, but let the same ID merge by
        // timestamp instead of aborting the whole import.
        var existingBudgetIDByKey: [String: String] = [:]
        let deletedBudgetIDs = idsDeleted(
            by: normalizedIncoming["budgets"] ?? [], in: normalizedExisting["budgets"] ?? []
        )
        for row in normalizedExisting["budgets"] ?? [] {
            if let id = row["id"] as? String, !deletedBudgetIDs.contains(id) {
                existingBudgetIDByKey[LedgerStateReconciler.budgetKey(row)] = id
            }
        }
        var filteredIncomingBudgets: [[String: Any]] = []
        for row in normalizedIncoming["budgets"] ?? [] {
            if LedgerStateValidator.isTombstone(row) {
                filteredIncomingBudgets.append(row)
                continue
            }
            let key = LedgerStateReconciler.budgetKey(row)
            let id = row["id"] as? String ?? ""
            if let existingID = existingBudgetIDByKey[key] {
                if existingID == id { filteredIncomingBudgets.append(row) }
            } else {
                existingBudgetIDByKey[key] = id
                filteredIncomingBudgets.append(row)
            }
        }
        normalizedIncoming["budgets"] = filteredIncomingBudgets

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

        merged = LedgerStateReconciler.reconcile(merged)
        try LedgerStateValidator.validateIntegrity(merged)
        return MergeResult(tables: merged, counts: counts)
    }

    private static func incomingWins(incoming: [String: Any], existing: [String: Any]) -> Bool {
        let existingTime = rowTimestamp(existing)
        let incomingTime = rowTimestamp(incoming)
        if let existingTime, let incomingTime {
            if incomingTime != existingTime { return incomingTime > existingTime }
            // Equal timestamps: pick the same winner on every device, so two
            // devices that merge each other's copies converge.
            let incomingDeleted = LedgerStateValidator.isTombstone(incoming)
            let existingDeleted = LedgerStateValidator.isTombstone(existing)
            if incomingDeleted != existingDeleted { return incomingDeleted }
            return canonicalString(incoming) > canonicalString(existing)
        }
        if existingTime != nil { return false }
        if incomingTime != nil { return true }
        // Rows without a timestamp keep the local value on conflict. This
        // avoids reverting local edits based on arbitrary JSON ordering.
        return false
    }

    private static func canonicalString(_ row: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(row),
              let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else {
            return String(describing: row)
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func rowTimestamp(_ row: [String: Any]) -> Date? {
        if let value = row["updatedAt"] as? String, let date = LedgerDate.timestamp(from: value) {
            return date
        }
        if let value = row["updated"] as? String, let date = LedgerDate.timestamp(from: value) {
            return date
        }
        return nil
    }

    /// Existing rows that are deleted already, or will be by this import. Their
    /// names and months are free for another row to use.
    private static func idsDeleted(
        by incoming: [[String: Any]], in existing: [[String: Any]],
        matches: ([String: Any], [String: Any]) -> Bool = { _, _ in true }
    ) -> Set<String> {
        var deletions: [String: [String: Any]] = [:]
        for row in incoming where LedgerStateValidator.isTombstone(row) {
            if let id = row["id"] as? String { deletions[id] = row }
        }
        return Set(existing.compactMap { row in
            guard let id = row["id"] as? String else { return nil }
            if LedgerStateValidator.isTombstone(row) { return id }
            guard let deletion = deletions[id], matches(deletion, row),
                  incomingWins(incoming: deletion, existing: row) else { return nil }
            return id
        })
    }

    private static func containsNewTombstones(_ tables: [String: [[String: Any]]]) -> Bool {
        tables.contains { $0.key != "transactions" && $0.value.contains(where: LedgerStateValidator.isTombstone) }
    }

    private static func makeFreshID(excluding used: Set<String>) -> String {
        var id = UUID().uuidString.lowercased()
        while used.contains(id) {
            id = UUID().uuidString.lowercased()
        }
        return id
    }

    // MARK: - Helpers

    static func suggestedFilename(date: Date = .now) -> String {
        "OfflineLedger-\(LedgerDate.string(from: date)).\(fileExtension)"
    }

    /// JSON numbers lose decimal exactness (8.03 becomes 8.029999999999999).
    /// Encode money fields as strings so backups restore exactly.
    private static func encodeMoneyAsStrings(_ tables: [String: [[String: Any]]]) -> [String: [[String: Any]]] {
        var output = tables
        for table in LedgerSchema.tables {
            guard var rows = output[table], let fields = LedgerSchema.fields[table] else { continue }
            let moneyFields = fields.filter { $0.kind == .money }.map(\.name)
            guard !moneyFields.isEmpty else { continue }
            for index in rows.indices {
                for field in moneyFields {
                    guard let raw = rows[index][field], !(raw is NSNull),
                          let decimal = LedgerStateValidator.decimalFromAny(raw) else { continue }
                    rows[index][field] = NSDecimalNumber(decimal: decimal).stringValue
                }
            }
            output[table] = rows
        }
        return output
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
