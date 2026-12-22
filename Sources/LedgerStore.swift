import Combine
import Foundation
import SwiftData
#if os(macOS)
import AppKit
#endif

enum LedgerTable: String, CaseIterable, Identifiable {
    case transactions
    case accounts
    case categories
    case categoryRules
    case budgets
    case emis
    case investments
    case recurring

    var id: String { rawValue }
}

@MainActor
final class LedgerStore: ObservableObject {
    @Published private(set) var tables: [String: [[String: Any]]] = [:]
    @Published private(set) var profile: [String: Any]?
    @Published private(set) var revision = ""
    @Published private(set) var isBusy = false
    @Published private(set) var status = "Sign in to Ledger"
    @Published var errorMessage: String?
    @Published var profileMismatchPrompt: String?

    #if os(macOS)
    private static let savedStatus = "Saved on this Mac"
    #else
    private static let savedStatus = "Saved on this iPhone"
    #endif

    var modelContext: ModelContext?
    var auth: AuthManager?
    /// Keeps the optional encrypted copy in a user-chosen folder (Mac only for now).
    weak var dataLocation: DataLocationManager?
    private var profileID: String?
    private var sessionObserver: AnyCancellable?
    private struct PendingSnapshotImport {
        let data: Data
        let filename: String
        let passphrase: String
    }
    private var pendingMismatchImport: PendingSnapshotImport?

    var signedIn: Bool {
        if let auth {
            return auth.isSignedIn && profile != nil && profileID == auth.currentProfileID
        }
        return profile != nil
    }

    func configure(modelContext: ModelContext?, auth: AuthManager?) {
        self.modelContext = modelContext
        self.auth = auth
        // AuthManager can end a session on its own (12-hour timer, scene-phase
        // check), so drop loaded data whenever the signed-in profile changes.
        sessionObserver = auth?.$currentProfileID.sink { [weak self] newID in
            MainActor.assumeIsolated {
                guard let self, let loaded = self.profileID, loaded != newID else { return }
                self.resetSessionState()
                if newID == nil { self.status = "Signed out" }
            }
        }
    }

    /// Clears everything that belongs to the previously loaded profile.
    private func resetSessionState() {
        profileID = nil
        profile = nil
        tables = [:]
        revision = ""
        errorMessage = nil
        pendingMismatchImport = nil
        profileMismatchPrompt = nil
    }

    func startup() async {
        guard let context = modelContext else {
            status = "Sign in to Ledger"
            return
        }
        do {
            try LedgerDataService.migrateLocalDataIfNeeded(in: context)
        } catch {
            status = "Could not prepare local ledger data"
            errorMessage = "Could not update local ledger data: \(error.localizedDescription)"
            return
        }
        if let id = auth?.currentProfileID, auth?.isSignedIn == true {
            do {
                try refreshState(profileID: id)
                status = Self.savedStatus
                dataLocation?.loadRecord()
            } catch {
                errorMessage = error.localizedDescription
            }
        } else {
            status = "Sign in to Ledger"
        }
    }

    // MARK: - Account/session operations

    func signIn(username: String, password: String) async {
        await perform("Signing in…") {
            guard let auth else { throw LedgerError.message("Sign in is unavailable.") }
            let profileModel = try await auth.signIn(username: username, password: password)
            try refreshState(profileID: profileModel.id)
            status = Self.savedStatus
            dataLocation?.sessionStarted(password: password)
        }
    }

    func createProfile(fullName: String, username: String, password: String) async {
        await perform("Creating profile…") {
            guard let auth else { throw LedgerError.message("Sign in is unavailable.") }
            let profileModel = try await auth.createProfile(fullName: fullName, username: username, password: password, enforcePolicy: true)
            try refreshState(profileID: profileModel.id)
            status = Self.savedStatus
            dataLocation?.sessionStarted(password: password)
            dataLocation?.offerSetup = true
        }
    }

    func load() async {
        await perform("Loading ledger…") {
            guard let id = activeProfileID else {
                throw LedgerError.message("Sign in to Ledger again.")
            }
            if let context = modelContext {
                try LedgerDataService.migrateLocalDataIfNeeded(in: context)
            }
            try refreshState(profileID: id)
            status = Self.savedStatus
        }
    }

    /// Shows data that arrived from another device.
    func reloadAfterCloudImport() async {
        while isBusy {
            try? await Task.sleep(for: .milliseconds(300))
        }
        guard let context = modelContext else { return }
        do {
            try LedgerDataService.migrateLocalDataIfNeeded(in: context)
            guard let id = activeProfileID else { return }
            let combined = try context.fetch(FetchDescriptor<ProfileModel>(
                predicate: #Predicate { $0.id == id }
            )).contains { !$0.mergedIntoProfileID.isEmpty }
            if combined {
                auth?.signOut()
                errorMessage = "This profile was combined with another one that has the same username. Sign in again."
            } else {
                try refreshState(profileID: id)
            }
        } catch {
            errorMessage = "Could not load changes from iCloud: \(error.localizedDescription)"
        }
    }

    func save() async {
        guard signedIn else { return }
        await perform("Saving…") {
            guard let context = modelContext else {
                throw LedgerError.message("Sign in to Ledger again.")
            }
            do {
                try context.save()
            } catch {
                context.rollback()
                throw LedgerError.message("Could not save ledger data: \(error.localizedDescription)")
            }
            status = Self.savedStatus
        }
    }

    func signOut() async {
        await dataLocation?.prepareSignOut()
        auth?.signOut()
        resetSessionState()
        status = "Signed out"
    }

    func changePassword(current: String, new: String) async {
        await perform("Updating password…") {
            guard let auth else { throw LedgerError.message("Sign in to Ledger again.") }
            try await auth.changePassword(current: current, new: new, enforcePolicy: true)
            if let id = auth.currentProfileID {
                try refreshState(profileID: id)
            }
            status = "Password updated"
            await dataLocation?.passwordChanged(to: new)
        }
    }

    // MARK: - Native receipt/category helpers

    func suggestCategory(merchant: String, description: String) async -> String? {
        guard activeProfileID != nil else { return nil }
        return LedgerCategorySuggestion.suggest(
            merchant: merchant,
            description: description,
            tables: tables
        )
    }

    func extractReceiptFields(from text: String) async -> [String: String] {
        await Task.detached(priority: .utility) {
            LedgerReceiptExtractor.extract(from: text)
        }.value
    }

    // MARK: - Dictionary facade

    func rows(_ table: String) -> [[String: Any]] {
        (tables[table] ?? []).filter { !LedgerStateValidator.isTombstone($0) }
    }

    func rowsForEditor(_ table: String) -> [[String: Any]] {
        rows(table)
    }

    func add(_ table: LedgerTable, record: [String: Any]) async {
        await upsert(table, record: record)
    }

    func upsert(_ table: LedgerTable, record: [String: Any]) async {
        var incoming = record
        let id = (incoming["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? UUID().uuidString.lowercased()
        incoming["id"] = id
        await mutate("Saving…") { state in
            var rows = state[table.rawValue] ?? []
            var merged: [String: Any] = [:]
            if let index = rows.firstIndex(where: { ($0["id"] as? String) == id }) {
                merged = rows[index]
                rows.remove(at: index)
            }
            for (key, value) in incoming { merged[key] = value }
            merged["id"] = id
            // Saving a row that another device deleted brings it back.
            merged["deletedAt"] = incoming["deletedAt"] ?? NSNull()
            rows.append(merged)
            state[table.rawValue] = rows.sorted { stringID($0) < stringID($1) }
        }
    }

    func update(_ table: LedgerTable, id: String, record: [String: Any]) async {
        await mutate("Saving…") { state in
            guard var rows = state[table.rawValue],
                  let index = rows.firstIndex(where: {
                      ($0["id"] as? String) == id && !LedgerStateValidator.isTombstone($0)
                  }) else {
                throw LedgerError.message("Entry not found.")
            }
            var merged = rows[index]
            for (key, value) in record { merged[key] = value }
            merged["id"] = id
            rows[index] = merged
            state[table.rawValue] = rows
        }
    }

    /// Appends newly generated recurring entries. Existing rows, including
    /// tombstones, are never replaced, so a deleted entry is not posted again.
    func saveRecurringPost(newTransactions: [[String: Any]], recurring: [[String: Any]]) async {
        await mutate("Posting recurring entries…") { state in
            var transactions = state["transactions"] ?? []
            let existingIDs = Set(transactions.map(stringID))
            transactions += newTransactions.filter { !existingIDs.contains(stringID($0)) }
            state["transactions"] = transactions
            let updated = Dictionary(recurring.map { (stringID($0), $0) }, uniquingKeysWith: { _, last in last })
            state["recurring"] = (state["recurring"] ?? []).map { updated[stringID($0)] ?? $0 }
        }
    }

    func delete(_ table: LedgerTable, id: String) async {
        await mutate("Deleting…") { state in
            // Only live rows block deleting the records they point to.
            let live = state.mapValues { $0.filter { !LedgerStateValidator.isTombstone($0) } }
            let transactions = live["transactions"] ?? []
            if table == .accounts {
                if transactions.contains(where: {
                    ($0["accountId"] as? String) == id || ($0["transferToAccountId"] as? String) == id
                }) || (live["emis"] ?? []).contains(where: { ($0["accountId"] as? String) == id })
                    || (live["investments"] ?? []).contains(where: { ($0["accountId"] as? String) == id })
                    || (live["recurring"] ?? []).contains(where: { ($0["accountId"] as? String) == id }) {
                    throw LedgerError.message("This account is linked to ledger records. Archive it instead.")
                }
            }
            if table == .categories {
                if transactions.contains(where: { ($0["categoryId"] as? String) == id })
                    || (live["recurring"] ?? []).contains(where: { ($0["categoryId"] as? String) == id })
                    || (live["budgets"] ?? []).contains(where: { ($0["categoryId"] as? String) == id })
                    || (live["categoryRules"] ?? []).contains(where: { ($0["categoryId"] as? String) == id }) {
                    throw LedgerError.message("This category is linked to ledger records. Archive it instead.")
                }
            }
            if table == .emis, transactions.contains(where: { ($0["loanId"] as? String) == id }) {
                throw LedgerError.message("This loan has linked EMI payments and cannot be deleted.")
            }
            if table == .investments, transactions.contains(where: { ($0["transferId"] as? String) == id }) {
                throw LedgerError.message("This investment has a linked funding transfer and cannot be deleted.")
            }

            if table == .transactions {
                let plan = try deletionPlan(for: id, live: live)
                markDeleted(plan.removedIDs, in: .transactions, state: &state)
                if let loanID = plan.loanID, let balance = plan.restoredLoanBalance,
                   var loans = state["emis"],
                   let index = loans.firstIndex(where: { ($0["id"] as? String) == loanID }) {
                    loans[index]["balance"] = NSDecimalNumber(decimal: balance)
                    state["emis"] = loans
                }
            } else {
                guard (live[table.rawValue] ?? []).contains(where: { stringID($0) == id }) else {
                    throw LedgerError.message("Entry not found.")
                }
                markDeleted([id], in: table, state: &state)
            }
        }
    }

    /// Soft-deletes rows. Removing them completely would let them return from
    /// another device or snapshot that still has them.
    private func markDeleted(_ ids: Set<String>, in table: LedgerTable,
                             state: inout [String: [[String: Any]]]) {
        let deletedAt = LedgerDate.timestampString(from: .now)
        state[table.rawValue] = (state[table.rawValue] ?? []).map { row in
            guard ids.contains(stringID(row)) else { return row }
            var tombstone = row
            tombstone["deletedAt"] = deletedAt
            tombstone["updatedAt"] = deletedAt
            return tombstone
        }
    }

    private struct DeletionPlan {
        var removedIDs: Set<String> = []
        var loanID: String?
        var restoredLoanBalance: Decimal?
    }

    private func deletionPlan(for id: String, live: [String: [[String: Any]]]) throws -> DeletionPlan {
        let transactions = live["transactions"] ?? []
        guard let item = transactions.first(where: { ($0["id"] as? String) == id }) else {
            throw LedgerError.message("Entry not found.")
        }
        if (live["investments"] ?? []).contains(where: { ($0["transferId"] as? String) == id }) {
            throw LedgerError.message("This transfer funds an investment. Update the investment before deleting it.")
        }
        if transactions.contains(where: { ($0["relatedTransactionId"] as? String) == id }) {
            throw LedgerError.message("Delete linked refunds first, then delete this entry.")
        }
        let fees = transactions.filter {
            ($0["type"] as? String) == "expense" && ($0["transferId"] as? String) == id
        }
        let removed = [id] + fees.compactMap { $0["id"] as? String }
        var plan = DeletionPlan(removedIDs: Set(removed))
        if (item["type"] as? String) == "emi",
           let loanID = item["loanId"] as? String,
           let principal = LedgerStateValidator.decimalFromAny(item["principalAmount"]),
           let loan = (live["emis"] ?? []).first(where: { ($0["id"] as? String) == loanID }),
           let balance = LedgerStateValidator.decimalFromAny(loan["balance"]) {
            var sum = balance + principal
            var rounded = Decimal()
            NSDecimalRound(&rounded, &sum, 2, .plain)
            plan.loanID = loanID
            plan.restoredLoanBalance = rounded
        }
        return plan
    }

    // MARK: - Snapshot export/import

    @discardableResult
    func exportSnapshot(passphrase: String) async -> Bool {
        guard !isBusy else {
            errorMessage = "Ledger is already finishing another request. Wait briefly and try again."
            return false
        }
        isBusy = true
        errorMessage = nil
        status = "Preparing encrypted snapshot…"
        defer { isBusy = false }
        do {
            guard let context = modelContext,
                  let auth, auth.enforceSessionValidity(),
                  let id = auth.currentProfileID else {
                throw LedgerError.message("Sign in to Ledger again.")
            }
            let data = try await LedgerDataService.exportSnapshotAsync(
                from: context, profileID: id, passphrase: passphrase
            )
            guard activeProfileID == id else {
                throw LedgerError.message("Sign in to Ledger again.")
            }
            #if os(macOS)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = LedgerSnapshot.suggestedFilename()
            panel.allowedContentTypes = [.data]
            guard panel.runModal() == .OK, let url = panel.url else {
                status = "Export cancelled"
                return false
            }
            try data.write(to: url, options: .atomic)
            status = "Encrypted snapshot saved"
            return true
            #else
            _ = data
            throw LedgerError.message("Use the iOS Settings export button.")
            #endif
        } catch {
            status = "Action failed"
            errorMessage = error.localizedDescription
            return false
        }
    }

    #if os(macOS)
    @discardableResult
    func importSnapshotFromPanel(passphrase: String) async -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else {
            status = "Import cancelled"
            return false
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            return await importSnapshot(data: data, filename: url.lastPathComponent, passphrase: passphrase)
        } catch {
            errorMessage = "Could not read the selected snapshot: \(error.localizedDescription)"
            return false
        }
    }
    #endif

    @discardableResult
    func importSnapshot(data: Data, filename: String, passphrase: String,
                        allowProfileMismatch: Bool = false) async -> Bool {
        guard !isBusy else {
            errorMessage = "Ledger is already finishing another request. Wait briefly and try again."
            return false
        }
        isBusy = true
        errorMessage = nil
        status = "Importing encrypted snapshot…"
        defer { isBusy = false }
        do {
            guard let context = modelContext,
                  let auth, auth.enforceSessionValidity(),
                  let id = auth.currentProfileID else {
                throw LedgerError.message("Sign in to Ledger again.")
            }
            let counts = try await LedgerDataService.importSnapshotAsync(
                into: context, profileID: id, data: data, passphrase: passphrase,
                allowProfileMismatch: allowProfileMismatch
            )
            try refreshState(profileID: id)
            let summary = counts.keys.sorted().compactMap { key -> String? in
                guard let value = counts[key], value > 0 else { return nil }
                return "\(key): \(value)"
            }.joined(separator: ", ")
            status = summary.isEmpty
                ? "Snapshot merged; no new changes"
                : "Imported \(summary)"
            return true
        } catch LedgerSnapshotError.profileMismatch {
            pendingMismatchImport = PendingSnapshotImport(
                data: data, filename: filename, passphrase: passphrase
            )
            profileMismatchPrompt = "This snapshot was exported from a different profile. Import it into the signed-in profile anyway? Matching records merge by newest timestamp; categories match by type and name."
            status = "Import needs confirmation"
            return false
        } catch {
            status = "Action failed"
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Hides the prompt only. SwiftUI closes the alert around the same time as
    /// it runs the chosen button, so the pending import must outlive this call;
    /// the Import Anyway and Cancel buttons decide what happens to it.
    func dismissProfileMismatchPrompt() {
        profileMismatchPrompt = nil
    }

    func confirmProfileMismatchImport() async {
        guard let pending = pendingMismatchImport else { return }
        pendingMismatchImport = nil
        profileMismatchPrompt = nil
        _ = await importSnapshot(
            data: pending.data, filename: pending.filename,
            passphrase: pending.passphrase, allowProfileMismatch: true
        )
    }

    func cancelProfileMismatchImport() {
        pendingMismatchImport = nil
        profileMismatchPrompt = nil
        if status == "Import needs confirmation" { status = "Import cancelled" }
    }

    // MARK: - Core mutation

    private func mutate(_ message: String, _ transform: (inout [String: [[String: Any]]]) throws -> Void) async {
        guard !isBusy else {
            errorMessage = "Ledger is already finishing another request. Wait briefly and try again."
            return
        }
        isBusy = true
        errorMessage = nil
        status = message
        defer { isBusy = false }
        do {
            guard let context = modelContext, let id = activeProfileID else {
                throw LedgerError.message("Sign in to Ledger again.")
            }
            // Never write one profile's loaded tables into another profile.
            guard profileID == id else {
                throw LedgerError.message("The signed-in profile changed. Reload the ledger and try again.")
            }
            // Integrity is checked on the result, not here, so an entry that
            // breaks a rule can still be corrected or deleted.
            var state = try LedgerStateValidator.normalizeRecords(tables)
            let previous = state
            try transform(&state)
            let normalized = try LedgerStateValidator.normalizeState(state)
            let stamped = stampChanges(normalized, previous: previous)
            try LedgerDataService.persist(
                tables: stamped, previous: previous, into: context, profileID: id
            )
            try refreshState(profileID: id)
            status = Self.savedStatus
        } catch {
            status = "Last change not saved"
            errorMessage = error.localizedDescription
        }
    }

    private func perform(_ message: String, operation: () async throws -> Void) async {
        guard !isBusy else {
            errorMessage = "Ledger is already finishing another request. Wait briefly and try again."
            return
        }
        isBusy = true
        errorMessage = nil
        status = message
        defer { isBusy = false }
        do {
            try await operation()
        } catch {
            status = "Action failed"
            errorMessage = error.localizedDescription
        }
    }

    private var activeProfileID: String? {
        guard let auth, auth.isSignedIn else { return nil }
        return auth.currentProfileID
    }

    /// Stamps merge metadata only on rows that were added or whose content changed.
    private func stampChanges(_ tables: [String: [[String: Any]]],
                              previous: [String: [[String: Any]]]) -> [String: [[String: Any]]] {
        let now = LedgerDate.timestampString(from: .now)
        var result = tables
        for table in LedgerSchema.tables {
            var previousByID: [String: [String: Any]] = [:]
            for row in previous[table] ?? [] {
                if let id = row["id"] as? String { previousByID[id] = row }
            }
            var rows = result[table] ?? []
            for index in rows.indices {
                let id = rows[index]["id"] as? String ?? ""
                if let old = previousByID[id], sameContent(old, rows[index]) {
                    if let oldUpdatedAt = old["updatedAt"] {
                        rows[index]["updatedAt"] = oldUpdatedAt
                    }
                } else {
                    rows[index]["updatedAt"] = now
                }
            }
            result[table] = rows
        }
        return result
    }

    private func sameContent(_ lhs: [String: Any], _ rhs: [String: Any]) -> Bool {
        var left = lhs
        var right = rhs
        left.removeValue(forKey: "updatedAt")
        right.removeValue(forKey: "updatedAt")
        guard let leftData = try? JSONSerialization.data(withJSONObject: left, options: [.sortedKeys]),
              let rightData = try? JSONSerialization.data(withJSONObject: right, options: [.sortedKeys]) else {
            return false
        }
        return leftData == rightData
    }

    private func refreshState(profileID id: String) throws {
        guard let context = modelContext else {
            throw LedgerError.message("Sign in to Ledger again.")
        }
        // The session may have ended or switched while async work was running.
        guard activeProfileID == id else {
            throw LedgerError.message("Sign in to Ledger again.")
        }
        let target = id
        let profiles = try context.fetch(FetchDescriptor<ProfileModel>(
            predicate: #Predicate { $0.id == target }
        ))
        guard let profileModel = profiles.first(where: { $0.mergedIntoProfileID.isEmpty }) else {
            throw LedgerError.message("Sign in to Ledger again.")
        }
        profileID = profileModel.id
        profile = [
            "id": profileModel.id,
            "fullName": profileModel.fullName,
            "username": profileModel.username,
            "hasPassword": !profileModel.passwordHash.isEmpty,
        ]
        tables = try LedgerDataService.loadTables(from: context, profileID: profileModel.id)
        revision = LedgerDate.timestampString(from: .now)
    }

    private func stringID(_ row: [String: Any]) -> String {
        row["id"] as? String ?? ""
    }
}

private enum LedgerError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        if case let .message(value) = self { return value }
        return "Ledger request failed."
    }
}

func number(_ value: Any?) -> Double? {
    if let number = value as? NSNumber { return number.doubleValue }
    if let string = value as? String { return Double(string) }
    return nil
}
