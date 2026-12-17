#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif
import Darwin
import Foundation
import Combine
import Security
import UniformTypeIdentifiers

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
    @Published private(set) var status = "Connect to Ledger"
    @Published var errorMessage: String?
    var signedIn: Bool { profile != nil }

    private var profileID: String?

    func startup() async {
        do {
            #if os(macOS)
            let python = try Self.privateRuntime().python
            if !FileManager.default.isExecutableFile(atPath: python.path) {
                let launcher = Bundle.main.resourceURL!.appendingPathComponent("setup-private-runtime.sh")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = [launcher.path]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    throw LedgerError.message("Could not prepare Ledger’s private data engine. Check internet access and retry.")
                }
            }
            _ = try Self.bridge(["action": "profiles"])
            _ = try? Self.bridge(["action": "maintenance"])
            #else
            // iOS: no Python bridge; use CloudKit sync instead
            status = "Sign in to Ledger"
            #endif
            status = "Sign in to Ledger"
        } catch {
            #if os(iOS)
            // On iOS, bridge errors are expected - use CloudKit instead
            status = "Sign in to Ledger"
            #else
            errorMessage = error.localizedDescription
            #endif
        }
    }

    func signIn(username: String, password: String) async {
        await perform("Signing in…") {
            let result = try Self.bridge([
                "action": "signin",
                "username": username.trimmingCharacters(in: .whitespacesAndNewlines),
                "password": password,
            ])
            profileID = result["profileID"] as? String
            try loadState()
        }
    }

    func createProfile(fullName: String, username: String, password: String) async {
        await perform("Creating profile…") {
            let result = try Self.bridge([
                "action": "create",
                "fullName": fullName.trimmingCharacters(in: .whitespacesAndNewlines),
                "username": username.trimmingCharacters(in: .whitespacesAndNewlines),
                "password": password,
            ])
            profileID = result["profileID"] as? String
            try loadState()
        }
    }

    func load() async {
        await perform("Loading data…") {
            try loadState()
        }
    }

    private func loadState() throws {
        guard let profileID else { throw LedgerError.message("Sign in to Ledger again.") }
        let response = try Self.bridge(["action": "state", "profileID": profileID])
        guard let data = response["data"] as? [String: [[String: Any]]] else {
            throw LedgerError.message("Ledger returned an invalid data snapshot.")
        }
        tables = data
        profile = response["profile"] as? [String: Any]
        revision = response["revision"] as? String ?? ""
        status = "Saved to iCloud Drive"
    }

    func save() async {
        guard signedIn else { return }
        await perform("Saving…") {
            guard let profileID else { throw LedgerError.message("Sign in to Ledger again.") }
            let response = try Self.bridge([
                "action": "save",
                "profileID": profileID,
                "revision": revision,
                "data": tables,
            ])
            revision = response["revision"] as? String ?? revision
            status = "Saved to iCloud Drive"
        }
    }

    func add(_ table: LedgerTable, record: [String: Any]) async {
        await upsert(table, record: record)
    }

    func suggestCategory(merchant: String, description: String) async -> String? {
        guard let profileID else { return nil }
        return await Task.detached(priority: .utility) {
            guard let result = try? Self.bridge([
                "action": "categorize",
                "profileID": profileID,
                "merchant": merchant,
                "description": description,
            ]) else { return nil }
            return result["categoryID"] as? String
        }.value
    }

    func extractReceiptFields(from text: String) async -> [String: String] {
        await Task.detached(priority: .utility) {
            guard let result = try? Self.bridge([
                "action": "receiptFields",
                "text": text,
            ]) else { return [:] }
            return result.reduce(into: [String: String]()) { fields, item in
                if let value = item.value as? String {
                    fields[item.key] = value
                }
            }
        }.value
    }

    func upsert(_ table: LedgerTable, record: [String: Any]) async {
        let id = record["id"] as? String ?? UUID().uuidString.lowercased()
        if var rows = tables[table.rawValue],
           let index = rows.firstIndex(where: { ($0["id"] as? String) == id }) {
            rows[index] = record
            tables[table.rawValue] = rows
        } else {
            tables[table.rawValue, default: []].append(record)
        }
        await save()
    }

    func update(_ table: LedgerTable, id: String, record: [String: Any]) async {
        guard var rows = tables[table.rawValue],
              let index = rows.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
        rows[index] = record
        tables[table.rawValue] = rows
        await save()
    }

    func delete(_ table: LedgerTable, id: String) async {
        if table == .accounts,
           rows("transactions").contains(where: {
               ($0["accountId"] as? String) == id || ($0["transferToAccountId"] as? String) == id
           }) || rows("emis").contains(where: { ($0["accountId"] as? String) == id })
            || rows("investments").contains(where: { ($0["accountId"] as? String) == id }) {
            errorMessage = "This account is linked to ledger records. Archive it instead."
            return
        }
        if table == .categories,
           rows("transactions").contains(where: { ($0["categoryId"] as? String) == id })
            || rows("recurring").contains(where: { ($0["categoryId"] as? String) == id })
            || rows("budgets").contains(where: { ($0["categoryId"] as? String) == id })
            || rows("categoryRules").contains(where: { ($0["categoryId"] as? String) == id }) {
            errorMessage = "This category is linked to ledger records. Archive it instead."
            return
        }
        if table == .emis, rows("transactions").contains(where: { ($0["loanId"] as? String) == id }) {
            errorMessage = "This loan has linked EMI payments and cannot be deleted."
            return
        }
        if table == .investments, rows("transactions").contains(where: { ($0["transferId"] as? String) == id }) {
            errorMessage = "This investment has a linked funding transfer and cannot be deleted."
            return
        }
        if table == .transactions {
            let plan = deletionPlan(for: id)
            guard plan.allowed else {
                errorMessage = plan.message
                return
            }
            tables["transactions"] = rows("transactions").filter {
                !plan.removedIDs.contains($0["id"] as? String ?? "")
            }
            if let loanID = plan.loanID,
               let balance = plan.restoredLoanBalance,
               var loans = tables["emis"],
               let index = loans.firstIndex(where: { ($0["id"] as? String) == loanID }) {
                loans[index]["balance"] = balance
                tables["emis"] = loans
            }
        } else {
            tables[table.rawValue] = rows(table.rawValue).filter {
                ($0["id"] as? String) != id
            }
        }
        await save()
    }

    func rows(_ table: String) -> [[String: Any]] {
        tables[table] ?? []
    }

    func signOut() async {
        profileID = nil
        tables = [:]
        profile = nil
        revision = ""
        status = "Signed out"
    }

    func changePassword(current: String, new: String) async {
        guard profile?["username"] is String else { return }
        await perform("Updating password…") {
            guard let profileID else { throw LedgerError.message("Sign in to Ledger again.") }
            _ = try Self.bridge([
                "action": "password",
                "profileID": profileID,
                "currentPassword": current,
                "newPassword": new,
            ])
            status = "Password updated"
        }
    }

    func export(table: String? = nil) async {
        do {
            guard let profileID else { throw LedgerError.message("Sign in to Ledger again.") }
            let response = try Self.bridge(["action": "export", "profileID": profileID, "table": table ?? ""])
            guard let encoded = response["data"] as? String,
                  let data = Data(base64Encoded: encoded) else {
                throw LedgerError.message("Ledger returned an invalid export.")
            }
            #if os(macOS)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = response["filename"] as? String ?? "ledger-export.zip"
            panel.allowedContentTypes = [.data, .zip]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
            #else
            // iOS: export to Files app - stub for now, save to Documents
            let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let url = documentsDir.appendingPathComponent(response["filename"] as? String ?? "ledger-export.zip")
            try data.write(to: url, options: .atomic)
            #endif
            status = "Export saved"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importFiles() async {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.data, .zip]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        await perform("Importing…") {
            guard let profileID else { throw LedgerError.message("Sign in to Ledger again.") }
            let files = try panel.urls.map { url -> [String: String] in
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                return ["name": url.lastPathComponent, "data": try Data(contentsOf: url).base64EncodedString()]
            }
            let result = try Self.bridge(["action": "import", "profileID": profileID, "files": files])
            try loadState()
            let imported = (result["imported"] as? [String: Int] ?? [:])
                .sorted { $0.key < $1.key }
                .map { "\($0.key): \($0.value)" }
                .joined(separator: ", ")
            status = "Imported \(imported)"
        }
        #else
        // iOS: import from Files app - stub for now
        status = "Import not yet available on iOS"
        #endif
    }

    func replaceTable(_ table: String, rows: [[String: Any]]) async {
        tables[table] = rows
        await save()
    }

    func rowsForEditor(_ table: String) -> [[String: Any]] { rows(table) }

    func saveRecurringPost(transactions: [[String: Any]], recurring: [[String: Any]]) async {
        tables["transactions"] = transactions
        tables["recurring"] = recurring
        await save()
    }

    nonisolated private static func privateRuntime() throws -> (python: URL, sitePackages: URL) {
        guard let resources = Bundle.main.resourceURL else {
            throw LedgerError.message("Ledger’s private data engine is missing. Reinstall the native app and open it again.")
        }
        let versions = resources.appendingPathComponent("Python3.framework/Versions")
        let available = (try? FileManager.default.contentsOfDirectory(atPath: versions.path)) ?? []
        guard let version = available.first(where: {
            FileManager.default.isExecutableFile(
                atPath: versions.appendingPathComponent($0).appendingPathComponent("bin/python3").path)
        }) else {
            throw LedgerError.message("Ledger’s private data engine is missing. Reinstall the native app and open it again.")
        }
        let python = versions.appendingPathComponent(version).appendingPathComponent("bin/python3")
        return (python, resources.appendingPathComponent("Runtime/site-packages"))
    }

    nonisolated private static func bridge(_ payload: [String: Any]) throws -> [String: Any] {
        #if os(macOS)
        let runtimePaths = try privateRuntime()
        guard let resources = Bundle.main.resourceURL else {
            throw LedgerError.message("Ledger’s private data engine is missing. Reinstall the native app and open it again.")
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let support = home.appendingPathComponent("Library/Application Support/Ledger")
        let iCloudData = home.appendingPathComponent(
            "Library/Mobile Documents/com~apple~CloudDocs/Ledger/Data"
        )
        let localBackups = support.appendingPathComponent("Backups")
        let python = runtimePaths.python
        let runtime = resources.appendingPathComponent("LedgerRuntime")
        let script = resources.appendingPathComponent("native-bridge.py")
        guard FileManager.default.isExecutableFile(atPath: python.path),
              FileManager.default.fileExists(atPath: runtime.appendingPathComponent("server.py").path),
              FileManager.default.isReadableFile(atPath: script.path) else {
            throw LedgerError.message("Ledger’s private data engine is missing. Reinstall the native app and open it again.")
        }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = python
        process.arguments = [script.path]
        process.environment = ProcessInfo.processInfo.environment.merging([
            "LEDGER_RUNTIME": runtime.path,
            "PYTHONPATH": runtimePaths.sitePackages.path,
            "PYTHONHOME": python.deletingLastPathComponent().deletingLastPathComponent().path,
            "LEDGER_DATA_DIR": iCloudData.path,
            "LEDGER_BACKUP_DIR": localBackups.path,
        ]) { _, replacement in replacement }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let timeout = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timeout.schedule(deadline: .now() + 30)
        timeout.setEventHandler {
            if process.isRunning {
                process.terminate()
            }
        }
        do {
            try process.run()
            timeout.resume()
            let request = try JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed, .sortedKeys])
            input.fileHandleForWriting.write(request)
            input.fileHandleForWriting.write(Data([0x0A]))
            try? input.fileHandleForWriting.close()
            let responseData = output.fileHandleForReading.readDataToEndOfFile()
            let errorData = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            timeout.cancel()
            guard process.terminationStatus == 0,
                  let envelope = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
                let detail = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                throw LedgerError.message(detail?.isEmpty == false ? detail! : "Ledger’s private data engine failed.")
            }
            guard envelope["ok"] as? Bool == true else {
                throw LedgerError.message(envelope["error"] as? String ?? "Ledger operation failed.")
            }
            return envelope["result"] as? [String: Any] ?? [:]
        } catch let error as LedgerError {
            timeout.cancel()
            throw error
        } catch {
            timeout.cancel()
            throw LedgerError.message("Could not run Ledger’s private data engine: \(error.localizedDescription)")
        }
        #else
        // iOS: bridge not yet implemented - use CloudKit sync instead
        throw LedgerError.message("iOS bridge not yet implemented.")
        #endif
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

    private struct DeletionPlan {
        var allowed: Bool
        var message: String
        var removedIDs: Set<String> = []
        var loanID: String?
        var restoredLoanBalance: Double?
    }

    private func deletionPlan(for id: String) -> DeletionPlan {
        let transactions = rows("transactions")
        guard let item = transactions.first(where: { ($0["id"] as? String) == id }) else {
            return DeletionPlan(allowed: false, message: "Entry not found.")
        }
        if rows("investments").contains(where: { ($0["transferId"] as? String) == id }) {
            return DeletionPlan(
                allowed: false,
                message: "This transfer funds an investment. Update the investment before deleting it."
            )
        }
        if transactions.contains(where: { ($0["relatedTransactionId"] as? String) == id }) {
            return DeletionPlan(
                allowed: false,
                message: "Delete linked refunds first, then delete this entry."
            )
        }
        let fees = transactions.filter {
            ($0["type"] as? String) == "expense" && ($0["transferId"] as? String) == id
        }
        var plan = DeletionPlan(
            allowed: true,
            message: "",
            removedIDs: Set([id] + fees.compactMap { $0["id"] as? String }
            )
        )
        if item["type"] as? String == "emi",
           let loanID = item["loanId"] as? String,
           let principal = number(item["principalAmount"]),
           let loan = rows("emis").first(where: { ($0["id"] as? String) == loanID }),
           let balance = number(loan["balance"]) {
            plan.loanID = loanID
            plan.restoredLoanBalance = ((balance + principal) * 100).rounded() / 100
        }
        return plan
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
