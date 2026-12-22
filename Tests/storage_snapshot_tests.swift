import CoreData
import CryptoKit
import Foundation
import SQLite3
import SwiftData

private var failures = 0

private func check(_ condition: Bool, _ message: String) {
    if condition {
        print("PASS: \(message)")
    } else {
        failures += 1
        print("FAIL: \(message)")
    }
}

private func checkThrows(_ message: String, file: StaticString = #file, line: UInt = #line,
                         _ body: () throws -> Void) {
    do {
        try body()
        failures += 1
        print("FAIL: \(message) (no error)")
    } catch {
        print("PASS: \(message)")
    }
}

private func rawState() -> [String: [[String: Any]]] {
    var state = Dictionary(uniqueKeysWithValues: LedgerSchema.tables.map { ($0, [[String: Any]]()) })
    state["accounts"] = [[
        "id": "acc1", "name": "Cash", "type": "cash", "currency": "INR",
        "openingBalance": 1000, "openingDate": "2026-01-01",
        "includeInNetWorth": true, "archived": false, "sortOrder": 0,
    ]]
    state["categories"] = [
        ["id": "cat-exp", "name": "Food", "type": "expense", "archived": false, "sortOrder": 0],
        ["id": "cat-inc", "name": "Salary", "type": "income", "archived": false, "sortOrder": 1],
    ]
    state["transactions"] = [[
        "id": "tx1", "type": "expense", "title": "Lunch", "category": "Food",
        "amount": 125.5, "date": "2026-01-02", "note": "team", "accountId": "acc1",
        "categoryId": "cat-exp", "currency": "INR", "payee": "Cafe", "tags": ["work"],
    ]]
    return state
}

private func accountRow(id: String = "acc1", name: String = "Cash",
                        type: String = "cash", currency: String = "INR",
                        openingBalance: Any = 1000, openingDate: String = "2026-01-01") -> [String: Any] {
    [
        "id": id, "name": name, "type": type, "currency": currency,
        "openingBalance": openingBalance, "openingDate": openingDate,
        "includeInNetWorth": true, "archived": false, "sortOrder": 0,
    ]
}

private func categoryRow(id: String = "cat-exp", name: String = "Food",
                         type: String = "expense") -> [String: Any] {
    ["id": id, "name": name, "type": type, "archived": false, "sortOrder": 0]
}

private func transactionRow(id: String = "tx1", type: String = "expense",
                            title: String = "Lunch", amount: Any = 125.5,
                            date: String = "2026-01-02", accountId: String = "acc1",
                            categoryId: String? = "cat-exp", currency: String = "INR",
                            extra: [String: Any] = [:]) -> [String: Any] {
    var row: [String: Any] = [
        "id": id, "type": type, "title": title, "category": "Food",
        "amount": amount, "date": date, "note": "", "accountId": accountId,
        "categoryId": categoryId ?? NSNull(), "currency": currency,
        "tags": [], "createdAt": "", "updatedAt": "",
    ]
    for (key, value) in extra { row[key] = value }
    return row
}

private func rowJSON(_ row: [String: Any]) -> String {
    let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
}

private func tableRows(_ tables: [String: [[String: Any]]], _ table: String) -> [[String: Any]] {
    tables[table] ?? []
}

// MARK: - Investment schemas shipped before the current one

/// M7 (1.4.7): the timestamp property was named `updated`.
enum SchemaM7 {
    @Model
    final class InvestmentModel {
        var id: String
        var type: String
        var title: String
        var name: String
        var category: String
        var kind: String
        var units: Double
        var cost: Decimal
        var value: Decimal
        var amount: Decimal
        var date: Date
        var updated: String
        var note: String?
        var accountId: String
        var transferId: String?
        var generation: UUID
        var syncUpdatedAt: Date
        var profileID: String = ""

        init(id: String, stamp: String, profileID: String) {
            self.id = id
            type = "investment"
            title = "Old fund"
            name = "Old fund"
            category = "Fund"
            kind = "Fund"
            units = 1
            cost = 10
            value = 11
            amount = 10
            date = Date(timeIntervalSince1970: 1_700_000_000)
            updated = stamp
            note = nil
            accountId = ""
            transferId = nil
            generation = UUID()
            syncUpdatedAt = .now
            self.profileID = profileID
        }
    }
}

/// M8 (be007aa): renamed to `investmentUpdated` with no migration hint.
enum SchemaM8 {
    @Model
    final class InvestmentModel {
        var id: String
        var type: String
        var title: String
        var name: String
        var category: String
        var kind: String
        var units: Double
        var cost: Decimal
        var value: Decimal
        var amount: Decimal
        var date: Date
        var investmentUpdated: String
        var note: String?
        var accountId: String
        var transferId: String?
        var generation: UUID
        var syncUpdatedAt: Date
        var profileID: String = ""

        init(id: String, stamp: String, profileID: String) {
            self.id = id
            type = "investment"
            title = "Old fund"
            name = "Old fund"
            category = "Fund"
            kind = "Fund"
            units = 1
            cost = 10
            value = 11
            amount = 10
            date = Date(timeIntervalSince1970: 1_700_000_000)
            investmentUpdated = stamp
            note = nil
            accountId = ""
            transferId = nil
            generation = UUID()
            syncUpdatedAt = .now
            self.profileID = profileID
        }
    }
}

/// Creates an on-disk store with an old investment schema, then opens it with
/// the current schema and returns the migrated investment rows.
@MainActor
private func migratedInvestments<M: PersistentModel>(
    from legacyModel: M.Type, makeRow: () -> M?, sql: String = ""
) throws -> [[String: Any]] {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("offlineledger-migration-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("LedgerStore.store")
    do {
        let oldSchema = Schema([
            ProfileModel.self, TransactionModel.self, AccountModel.self, CategoryModel.self,
            CategoryRuleModel.self, BudgetModel.self, EmiModel.self, legacyModel, RecurringModel.self,
        ])
        let old = try ModelContainer(for: oldSchema, configurations: [
            ModelConfiguration(schema: oldSchema, url: url, allowsSave: true, cloudKitDatabase: .none),
        ])
        old.mainContext.insert(ProfileModel(
            id: "p1", fullName: "Old", username: "old", usernameKey: "old",
            createdAt: "2026-12-01", passwordHash: ""
        ))
        if let row = makeRow() { old.mainContext.insert(row) }
        try old.mainContext.save()
    }
    if !sql.isEmpty {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        // SwiftData may still be closing the old store in the background.
        guard sqlite3_open(url.path, &database) == SQLITE_OK,
              sqlite3_busy_timeout(database, 10_000) == SQLITE_OK,
              sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw LedgerStateError.message(
                "Could not prepare the old store: \(String(cString: sqlite3_errmsg(database)))"
            )
        }
    }
    let schema = LedgerModelContainer.schema
    let current = try ModelContainer(for: schema, configurations: [
        ModelConfiguration(schema: schema, url: url, allowsSave: true, cloudKitDatabase: .none),
    ])
    try LedgerDataService.migrateLocalDataIfNeeded(in: current.mainContext)
    let tables = try LedgerDataService.loadTables(from: current.mainContext, profileID: "p1")
    return tableRows(tables, "investments")
}

// MARK: - iCloud preparation

@MainActor
private func signedInStore(_ username: String) async throws -> (LedgerStore, AuthManager, ModelContext, ModelContainer) {
    let container = try LedgerModelContainer.makeInMemoryContainer()
    let auth = AuthManager()
    auth.modelContext = container.mainContext
    _ = try await auth.createProfile(fullName: username, username: username, password: "")
    let store = LedgerStore()
    store.configure(modelContext: container.mainContext, auth: auth)
    await store.startup()
    return (store, auth, container.mainContext, container)
}

/// Opens a copy of a store written by the released 1.4.8 code (f51c46c).
@MainActor
private func oldStoreTest() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("offlineledger-fixture-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("LedgerStore.store")
    let fixtures = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Tests/fixtures")
    try FileManager.default.copyItem(at: fixtures.appendingPathComponent("LedgerStore-1.4.8.store"), to: url)

    let schema = LedgerModelContainer.schema
    let container = try ModelContainer(for: schema, configurations: [
        ModelConfiguration(schema: schema, url: url, allowsSave: true, cloudKitDatabase: .none),
    ])
    let context = container.mainContext
    let auth = AuthManager()
    auth.modelContext = context
    let store = LedgerStore()
    store.configure(modelContext: context, auth: auth)
    await store.startup()
    await store.signIn(username: "fixture", password: "")
    let counts = LedgerSchema.tables.map { store.rows($0).count }
    check(store.signedIn && counts == [2, 1, 12, 1, 1, 1, 1, 1], "a 1.4.8 store opens with every record")
    let account = store.rows("accounts").first ?? [:]
    let holding = store.rows("investments").first ?? [:]
    let first = store.rows("transactions").first { string($0["id"]) == "t1" } ?? [:]
    check((account["openingBalance"] as? NSDecimalNumber)?.decimalValue == Decimal(string: "1234.56")
            && (first["amount"] as? NSDecimalNumber)?.decimalValue == Decimal(string: "8.03")
            && (first["tags"] as? [String]) == ["one", "two"]
            && string(holding["updated"]) == "2026-12-01",
          "a 1.4.8 store keeps money, tags and investment dates")
    check(tableRows(store.tables, "transactions").contains {
        string($0["id"]) == "t3" && LedgerStateValidator.isTombstone($0)
    }, "a 1.4.8 store keeps deleted entries deleted")
    let moved = store.rows("transactions").first { string($0["id"]) == "t2" } ?? [:]
    check(string(moved["categoryId"]) == "default-groceries"
            && string(store.rows("budgets").first?["categoryId"]) == "default-groceries"
            && string(store.rows("categoryRules").first?["categoryId"]) == "default-groceries",
          "a duplicate starter category is merged and its records move")
    await store.upsert(.accounts, record: accountRow(id: "a2", name: "New"))
    check(store.errorMessage == nil && store.rows("accounts").count == 2, "an upgraded store saves changes")
}

@MainActor
private func duplicateCopyTest() async throws {
    let (store, auth, context, container) = try await signedInStore("copies")
    defer { _ = container }
    let profileID = auth.currentProfileID ?? ""
    func account(_ name: String, at time: TimeInterval, deleted: Bool = false, id: String = "a1") {
        let row = AccountModel(id: id, name: name, type: "cash", currency: "INR", openingBalance: 1,
                               openingDate: LedgerDate.date(from: "2026-12-01")!,
                               syncUpdatedAt: Date(timeIntervalSince1970: time), profileID: profileID)
        row.deletedAt = deleted ? "2026-12-01T00:00:00Z" : nil
        context.insert(row)
    }
    account("Older", at: 100)
    account("Newest", at: 300)
    account("Middle", at: 200)
    account("Live", at: 100, id: "a2")
    account("Deleted", at: 100, deleted: true, id: "a2")
    // The profile itself arrives twice, with a newer name.
    context.insert(ProfileModel(id: profileID, fullName: "Renamed", username: "copies", usernameKey: "copies",
                                createdAt: "2026-12-18", passwordHash: "",
                                updatedAt: .now.addingTimeInterval(60)))
    try context.save()
    await store.load()
    check(store.errorMessage == nil && store.rows("accounts").map { string($0["name"]) } == ["Newest"]
            && tableRows(store.tables, "accounts").count == 2,
          "one copy of each record is kept: the newest, or the deletion on a tie")
    check(try context.fetchCount(FetchDescriptor<ProfileModel>()) == 1
            && string(store.profile?["fullName"]) == "Renamed", "one copy of each profile is kept")

    // A starter category deleted here stays deleted when another device adds it.
    await store.delete(.categories, id: "default-health")
    context.insert(CategoryModel(id: "default-health", name: "Health", type: "expense",
                                 syncUpdatedAt: Date(timeIntervalSince1970: 0), profileID: profileID))
    try context.save()
    await store.load()
    check(store.rows("categories").count == 11, "newly added starter categories do not undo a deletion")
}

@MainActor
private func sameUsernameTest() async throws {
    let container = try LedgerModelContainer.makeInMemoryContainer()
    let context = container.mainContext
    let auth = AuthManager()
    auth.modelContext = context
    func addProfile(_ id: String, _ username: String, created: String, password: String) throws {
        context.insert(ProfileModel(id: id, fullName: id, username: username, usernameKey: username,
                                    createdAt: created, passwordHash: password.isEmpty ? "" : try AuthPassword.hash(password)))
        try LedgerModelContainer.ensureDefaultCategories(for: id, in: context)
        addAccount(id + "-account", to: id)
        try context.save()
    }
    func addAccount(_ id: String, to profileID: String) {
        context.insert(AccountModel(id: id, name: id, type: "cash", currency: "INR", openingBalance: 1,
                                    openingDate: LedgerDate.date(from: "2026-12-01")!, profileID: profileID))
    }
    func accounts(_ id: String) throws -> Set<String> {
        Set(tableRows(try LedgerDataService.loadTables(from: context, profileID: id), "accounts").map { string($0["id"]) })
    }
    defer { UserDefaults.standard.removeObject(forKey: AuthManager.loginLockoutDefaultsKey) }

    try addProfile("phone", "same", created: "2026-12-02T10:00:00Z", password: "password123")
    try addProfile("mac", "same", created: "2026-12-01T10:00:00Z", password: "password123")
    let merged = try await auth.signIn(username: "same", password: "password123")
    let mergedCategories = tableRows(try LedgerDataService.loadTables(from: context, profileID: "mac"), "categories")
    check(try merged.id == "mac" && accounts("mac") == ["mac-account", "phone-account"]
            && accounts("phone").isEmpty && mergedCategories.count == 12,
          "profiles with the same username and password are combined at sign-in")
    addAccount("late", to: "phone")
    try context.save()
    try LedgerDataService.migrateLocalDataIfNeeded(in: context)
    check(try accounts("mac").contains("late"), "rows that arrive later follow the combined profile")
    let again = try await auth.signIn(username: "same", password: "password123")
    check(again.id == "mac", "the combined profile still signs in")

    try addProfile("one", "split", created: "2026-12-01", password: "password-one")
    try addProfile("two", "split", created: "2026-12-02", password: "password-two")
    let second = try await auth.signIn(username: "split", password: "password-two")
    check(try second.id == "two" && accounts("two") == ["two-account"] && accounts("one") == ["one-account"],
          "profiles with different passwords are never combined")

    try addProfile("open", "mixed", created: "2026-12-01", password: "")
    try addProfile("locked", "mixed", created: "2026-12-02", password: "password123")
    var rejected = false
    do { _ = try await auth.signIn(username: "mixed", password: "wrong-password") } catch { rejected = true }
    check(try rejected && accounts("open") == ["open-account"], "a wrong password opens neither profile")
    let mixed = try await auth.signIn(username: "mixed", password: "password123")
    check(try mixed.id == "open" && !mixed.passwordHash.isEmpty && accounts("open").count == 2,
          "combining with an open profile keeps the password")
}

@MainActor
private func softDeleteTest() async throws {
    let (store, auth, context, container) = try await signedInStore("deletes")
    defer { _ = container }
    let profileID = auth.currentProfileID ?? ""
    let food = "default-food-dining"
    await store.upsert(.accounts, record: accountRow(id: "a1", name: "Cash"))
    await store.upsert(.categories, record: categoryRow(id: "pets", name: "Pets"))
    let records: [(LedgerTable, [String: Any])] = [
        (.categoryRules, ["id": "r1", "pattern": "vet", "matchType": "contains", "categoryId": food,
                          "priority": 1, "enabled": true]),
        (.budgets, ["id": "b1", "period": "2026-12", "categoryId": food, "amount": 400,
                    "rollover": false, "alertThresholds": [80]]),
        (.emis, ["id": "l1", "name": "Loan", "lender": "Bank", "emi": 500, "balance": 100, "dueDay": 5,
                 "rate": 9.5, "original": 120, "tenureMonths": 24, "accountId": "a1"]),
        (.investments, ["id": "i1", "type": "investment", "title": "Fund", "name": "Fund", "category": "Fund",
                        "kind": "Fund", "units": 1, "cost": 10, "value": 11, "amount": 10, "date": "2026-12-01",
                        "updated": "2026-12-01", "accountId": "a1"]),
        (.recurring, ["id": "q1", "title": "Rent", "type": "expense", "categoryId": food, "accountId": "a1",
                      "amount": 10, "frequency": "monthly", "interval": 1, "dueDay": 1,
                      "startDate": "2026-12-01", "enabled": true]),
    ]
    for (table, record) in records { await store.upsert(table, record: record) }
    check(store.errorMessage == nil, "soft-delete fixture saves")
    func export() throws -> Data {
        try LedgerDataService.exportSnapshot(from: context, profileID: profileID, passphrase: "passphrase")
    }
    func payloadVersion(_ data: Data) throws -> Int? {
        let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let key = try LedgerCrypto.deriveKEK(
            password: "passphrase", salt: Data(base64Encoded: string(envelope["salt"])) ?? Data(),
            iterations: LedgerSnapshot.iterations)
        let sealed = Data(base64Encoded: string(envelope["ciphertext"])) ?? Data()
        let plain = try LedgerCrypto.decrypt(sealed, with: key, aad: LedgerSnapshot.aad)
        return (try JSONSerialization.jsonObject(with: plain) as? [String: Any])?["version"] as? Int
    }
    let before = try export()
    check(try payloadVersion(before) == 1, "a snapshot without new deletions still opens in older versions")

    await store.delete(.accounts, id: "a1")
    check(store.errorMessage?.contains("linked") == true, "a linked account still cannot be deleted")
    for (table, record) in records { await store.delete(table, id: string(record["id"])) }
    check(store.errorMessage == nil, "records in every table can be deleted")
    await store.delete(.categories, id: "pets")
    await store.delete(.accounts, id: "a1")
    let deleted = records.map { ($0.0, string($0.1["id"])) } + [(.categories, "pets"), (.accounts, "a1")]
    func allDeleted(_ store: LedgerStore) -> Bool {
        deleted.allSatisfy { table, id in
            !store.rows(table.rawValue).contains { string($0["id"]) == id }
                && tableRows(store.tables, table.rawValue).contains {
                    string($0["id"]) == id && LedgerStateValidator.isTombstone($0)
                }
        }
    }
    check(store.errorMessage == nil && allDeleted(store), "every table hides deleted records and keeps the deletion")
    await store.delete(.budgets, id: "b1")
    check(store.errorMessage == "Entry not found.", "a record cannot be deleted twice")

    _ = await store.importSnapshot(data: before, filename: "old", passphrase: "passphrase")
    check(store.errorMessage == nil && allDeleted(store), "an older snapshot brings nothing back")
    let after = try export()
    check(try payloadVersion(after) == 2, "a snapshot with new deletions is marked as version 2")
    let (phone, _, _, phoneContainer) = try await signedInStore("phone")
    defer { _ = phoneContainer }
    for data in [before, after] {
        _ = await phone.importSnapshot(data: data, filename: "x", passphrase: "passphrase", allowProfileMismatch: true)
    }
    check(phone.errorMessage == nil && allDeleted(phone), "deletions in every table reach the other device")

    // The same name and month can be used again after a deletion.
    await store.upsert(.categories, record: categoryRow(id: "pets-2", name: "Pets"))
    await store.upsert(.budgets, record: ["id": "b2", "period": "2026-12", "categoryId": food, "amount": 500,
                                          "rollover": false, "alertThresholds": [Int]()])
    check(store.errorMessage == nil, "a deleted name or budget month can be used again")
    _ = await phone.importSnapshot(data: before, filename: "x", passphrase: "passphrase", allowProfileMismatch: true)
    _ = await phone.importSnapshot(data: try export(), filename: "x", passphrase: "passphrase",
                                   allowProfileMismatch: true)
    check(phone.errorMessage == nil && phone.rows("budgets").map { string($0["id"]) } == ["b2"]
            && phone.rows("categories").contains { string($0["id"]) == "pets-2" },
          "a replacement reaches the other device")

    // Posting recurring entries must not drop recurring items deleted earlier.
    await store.upsert(.accounts, record: accountRow(id: "a3", name: "Bank"))
    await store.upsert(.recurring, record: ["id": "q2", "title": "Gym", "type": "expense", "categoryId": food,
                                            "accountId": "a3", "amount": 10, "frequency": "yearly", "interval": 1,
                                            "dueDay": 1, "startDate": "2026-12-01", "enabled": true])
    let posted = await store.postDueRecurring()
    check(posted == 1 && allDeleted(store), "posting recurring entries keeps deleted ones deleted")

    // A recurring entry whose category is gone is left unposted, not marked as done.
    await store.upsert(.recurring, record: ["id": "q3", "title": "Ghost", "type": "expense", "categoryId": "ghost-category",
                                            "accountId": "a3", "amount": 5, "frequency": "yearly", "interval": 1,
                                            "dueDay": 1, "startDate": "2026-12-02", "enabled": true])
    if store.rows("recurring").contains(where: { string($0["id"]) == "q3" }) {
        _ = await store.postDueRecurring()
        let ghost = store.rows("recurring").first { string($0["id"]) == "q3" }
        check(string(ghost?["lastPostedDate"]).isEmpty
                && !store.rows("transactions").contains { string($0["title"]) == "Ghost" },
              "a recurring entry with a missing category is not marked as posted")
    }
    await store.delete(.accounts, id: "a3")
    check(store.errorMessage?.contains("linked") == true, "an account used by a recurring item cannot be deleted")
}

@MainActor
private func cloudImportTest() async throws {
    let (store, auth, context, container) = try await signedInStore("cloud")
    defer { _ = container }
    let profileID = auth.currentProfileID ?? ""
    check(!LedgerCloudSync.isSupportedBuild && !LedgerCloudSync.isActive, "sync stays off in an unsigned build")

    // An entry can arrive from another device before its category does.
    context.insert(TransactionModel(id: "early", type: "expense", title: "Vet", note: "", amount: 5,
                                    date: LedgerDate.date(from: "2026-12-01")!, currency: "INR", accountId: "a1",
                                    categoryId: "pets", createdAt: "2026-12-01T00:00:00Z",
                                    updatedAt: "2026-12-01T00:00:00Z", profileID: profileID))
    try context.save()
    func early() throws -> TransactionModel? {
        try context.fetch(FetchDescriptor<TransactionModel>()).first { $0.id == "early" }
    }
    try LedgerDataService.migrateLocalDataIfNeeded(in: context, dataMayBePartial: true)
    check(try early()?.categoryId == "pets" && early()?.updatedAt == "2026-12-01T00:00:00Z",
          "an entry that arrives before its category is left alone")
    context.insert(CategoryModel(id: "pets", name: "Pets", type: "expense", profileID: profileID))
    context.insert(AccountModel(id: "a1", name: "Cash", type: "cash", currency: "INR", openingBalance: 1,
                                openingDate: LedgerDate.date(from: "2026-12-01")!, profileID: profileID))
    try context.save()
    await store.reloadAfterCloudImport()
    check(store.errorMessage == nil && store.rows("accounts").count == 1
            && string(store.rows("transactions").first?["categoryId"]) == "pets",
          "data from another device appears without signing in again")

    let other = ProfileModel(id: "other", fullName: "Other", username: "cloud", usernameKey: "cloud",
                             createdAt: "2026-12-01", passwordHash: "")
    context.insert(other)
    try context.fetch(FetchDescriptor<ProfileModel>()).first { $0.id == profileID }?.mergedIntoProfileID = "other"
    try context.save()
    await store.reloadAfterCloudImport()
    check(!auth.isSignedIn && store.errorMessage?.contains("combined") == true,
          "a profile combined on another device asks to sign in again")
    let reopened = try await auth.signIn(username: "cloud", password: "")
    check(try reopened.id == "other" && (LedgerDataService.loadTables(from: context, profileID: "other")["accounts"]?.count) == 1,
          "signing in again opens the combined profile with its data")
}

private func reconcileTest() throws {
    var state = try LedgerStateValidator.normalizeState(rawState())
    let old = "2026-12-01T00:00:00Z", new = "2026-12-02T00:00:00Z"
    func category(_ id: String, _ name: String, deleted: Bool = false) -> [String: Any] {
        categoryRow(id: id, name: name).merging(["updatedAt": old, "deletedAt": deleted ? new : NSNull()]) { $1 }
    }
    state["accounts"] = [accountRow().merging(["deletedAt": new, "updatedAt": new]) { $1 }]
    state["categories"] = [
        category("b-food", "Food"), category("default-food-dining", " FOOD "), category("a-food", "food"),
        category("gone-food", "Food", deleted: true), category("travel", "Travel", deleted: true),
    ]
    state["transactions"] = [
        transactionRow(id: "t1", categoryId: "a-food"), transactionRow(id: "t2", categoryId: "gone-food"),
        transactionRow(id: "t3", categoryId: "travel"),
    ]
    func budget(_ id: String, _ category: String, _ stamp: String) -> [String: Any] {
        ["id": id, "period": "2026-12", "categoryId": category, "amount": 100, "rollover": false,
         "alertThresholds": [Int](), "updatedAt": stamp]
    }
    state["budgets"] = [budget("x1", "a-food", old), budget("x2", "b-food", new)]

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let result = LedgerStateReconciler.reconcile(state, now: now)
    func live(_ table: String) -> Set<String> {
        Set(tableRows(result, table).filter { !LedgerStateValidator.isTombstone($0) }.map { string($0["id"]) })
    }
    check(live("categories") == ["default-food-dining", "travel"], "duplicate categories merge into the starter one")
    check(tableRows(result, "transactions").map { string($0["categoryId"]) }
            == ["default-food-dining", "default-food-dining", "travel"],
          "entries move from merged and deleted duplicates to the kept category")
    check(live("accounts") == ["acc1"], "an account deleted elsewhere returns while entries still use it")
    check(live("budgets") == ["x2"], "the newest of two budgets for one month is kept")
    check((try? LedgerStateValidator.normalizeState(result)) != nil, "the repaired ledger is valid")

    func canonical(_ tables: [String: [[String: Any]]]) -> [String] {
        LedgerSchema.tables.flatMap { tableRows(tables, $0).map(rowJSON).sorted() }
    }
    let reversed = LedgerStateReconciler.reconcile(state.mapValues { $0.reversed() }, now: now)
    check(canonical(reversed) == canonical(result), "two devices reach the same result in any order")
    check(canonical(LedgerStateReconciler.reconcile(result)) == canonical(result), "repairing again changes nothing")
}

@main
struct StorageSnapshotTests {
    @MainActor
    static func main() async {
        // MARK: Validation / normalization

        do {
            let normalized = try LedgerStateValidator.normalizeState(rawState())
            check(tableRows(normalized, "accounts").first?["openingBalance"] is NSDecimalNumber,
                  "normalizeState converts money to decimal")
            check(tableRows(normalized, "transactions").first?["date"] as? String == "2026-01-02",
                  "normalizeState keeps ISO dates")

            var bad = rawState()
            bad["accounts"] = [accountRow(id: "bad\n")]
            checkThrows("reject id with newline") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["accounts"] = [accountRow(currency: "inr")]
            checkThrows("reject lowercase account currency") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["accounts"] = [accountRow(type: "bank")]
            checkThrows("reject unknown account type") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["transactions"] = [transactionRow(amount: -10)]
            checkThrows("reject negative expense amount") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["transactions"] = [transactionRow(type: "adjustment", amount: -10, categoryId: nil)]
            check((try? LedgerStateValidator.normalizeState(bad)) != nil,
                  "allow negative adjustment amount")
            bad = rawState()
            bad["transactions"] = [transactionRow(amount: 1.234)]
            checkThrows("reject money with more than two decimals") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["transactions"] = [transactionRow(categoryId: nil)]
            checkThrows("reject uncategorized expense") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["transactions"] = [transactionRow(categoryId: "cat-inc")]
            checkThrows("reject expense using income category") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["transactions"] = [transactionRow(id: "tx2", type: "transfer", categoryId: nil,
                                                  extra: ["transferToAccountId": "acc1"])]
            checkThrows("reject transfer to same account") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["transactions"] = [transactionRow(id: "tx2", type: "refund", categoryId: "cat-exp")]
            checkThrows("reject refund without original transaction") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["categories"] = [
                categoryRow(id: "cat-exp", name: "Food", type: "expense"),
                categoryRow(id: "cat-exp-2", name: " food ", type: "expense"),
            ]
            checkThrows("reject duplicate category names case-insensitively") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["budgets"] = [
                ["id": "b1", "period": "2026-13", "categoryId": "cat-exp", "amount": 100,
                 "rollover": false, "alertThresholds": [50]],
            ]
            checkThrows("reject invalid budget period") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            bad = rawState()
            bad["budgets"] = [
                ["id": "b1", "period": "2026-01", "categoryId": "cat-exp", "amount": 100,
                 "rollover": false, "alertThresholds": [50]],
                ["id": "b2", "period": "2026-01", "categoryId": "cat-exp", "amount": 200,
                 "rollover": false, "alertThresholds": []],
            ]
            checkThrows("reject duplicate budget per period/category") {
                _ = try LedgerStateValidator.normalizeState(bad)
            }
            let suggestion = LedgerCategorySuggestion.suggest(
                merchant: "Cafe", description: "",
                tables: try LedgerStateValidator.normalizeState(rawState())
            )
            check(suggestion == nil, "category suggestion with no rules returns nil")
            let receipt = LedgerReceiptExtractor.extract(from: "Cafe\nInvoice Date: 02/01/2026\nTotal 125.50")
            check(receipt["merchant"] == "Cafe" && receipt["amount"] == "125.50"
                    && receipt["date"] == "2026-01-02",
                  "receipt extractor finds merchant, date and total")
        } catch {
            failures += 1
            print("FAIL: validation setup threw \(error)")
        }

        // MARK: Auth, store facade, mapping and delete guards

        do {
            let container = try LedgerModelContainer.makeInMemoryContainer()
            let context = container.mainContext
            let auth = AuthManager()
            auth.modelContext = context
            let profile = try await auth.createProfile(fullName: "Test User",
                                                       username: "tester",
                                                       password: "password123")
            let profileID = profile.id
            let seeded = try context.fetch(FetchDescriptor<CategoryModel>(
                predicate: #Predicate { $0.profileID == profileID }
            ))
            check(seeded.count == 12, "profile creation seeds 12 default categories")

            let store = LedgerStore()
            store.configure(modelContext: context, auth: auth)
            await store.startup()
            check(store.signedIn && store.rows("accounts").isEmpty, "store loads signed-in profile")

            await store.upsert(.accounts, record: [
                "name": "Wallet", "type": "cash", "currency": "INR",
                "openingBalance": 1234.56, "openingDate": "2026-12-18",
                "includeInNetWorth": true, "archived": false, "sortOrder": 0,
            ])
            check(store.errorMessage == nil && store.rows("accounts").count == 1,
                  "store upsert account persists to SwiftData")
            let account = store.rows("accounts").first ?? [:]
            let accountID = account["id"] as? String ?? ""
            check((account["openingBalance"] as? NSDecimalNumber)?.decimalValue == Decimal(string: "1234.56"),
                  "money round-trips through Decimal")
            check(account["openingDate"] as? String == "2026-12-18",
                  "date round-trips as ISO string")

            let expenseCategoryID = seeded.first { $0.type == "expense" }?.id ?? ""
            await store.upsert(.transactions, record: transactionRow(
                id: "tx-store", title: "Lunch", amount: 125.50, accountId: accountID,
                categoryId: expenseCategoryID,
                extra: ["note": "with team", "payee": "Cafe", "tags": ["work"],
                        "referenceId": "UPI-4821937",
                        "createdAt": "2026-12-18T10:00:00Z", "updatedAt": "2026-12-18T10:00:00Z"]
            ))
            check(store.errorMessage == nil && store.rows("transactions").count == 1,
                  "store upsert transaction persists")
            let tx = store.rows("transactions").first ?? [:]
            check(tx["note"] as? String == "with team" && tx["payee"] as? String == "Cafe"
                    && (tx["tags"] as? [String]) == ["work"],
                  "optional transaction fields map correctly")
            check((tx["amount"] as? NSDecimalNumber)?.decimalValue == Decimal(string: "125.5"),
                  "transaction amount maps correctly")
            check(tx["referenceId"] as? String == "UPI-4821937",
                  "reference ID round-trips through SwiftData")
            check(store.activity(matching: "upi-4821", type: "all", month: "all").count == 1
                    && store.activity(matching: "nomatch", type: "all", month: "all").isEmpty,
                  "activity search matches the reference ID")
            check(store.activity(matching: "", type: "all", month: "all", payment: "Cash").isEmpty
                    && store.activity(matching: "", type: "all", month: "all", payment: "all",
                                      from: "2026-12-18", to: "2026-12-18").count <= 1
                    && store.activity(matching: "", type: "all", month: "all", from: "2999-01-01").isEmpty,
                  "activity filters by payment method and date range")
            check(tx["category"] as? String == seeded.first { $0.id == expenseCategoryID }?.name,
                  "transaction row exposes category name")

            await store.delete(.accounts, id: accountID)
            check(store.errorMessage?.contains("linked") == true && store.rows("accounts").count == 1,
                  "account delete guard blocks linked account")

            // Reopen the persisted rows through a fresh context.
            let freshContext = ModelContext(container)
            let reloaded = try LedgerDataService.loadTables(from: freshContext, profileID: profile.id)
            check(tableRows(reloaded, "accounts").count == 1
                    && tableRows(reloaded, "transactions").count == 1,
                  "rows reload from SwiftData")

            // Soft-delete / delete transaction and restore linked EMI balance.
            await store.delete(.transactions, id: "tx-store")
            check(store.errorMessage == nil && store.rows("transactions").isEmpty,
                  "unlinked transaction deletes")

            await store.upsert(.emis, record: [
                "name": "Car loan", "lender": "Bank", "emi": 500, "balance": 10000,
                "dueDay": 5, "rate": 9.5, "original": 12000, "tenureMonths": 24,
                "accountId": accountID,
            ])
            let loanID = store.rows("emis").first?["id"] as? String ?? ""
            await store.upsert(.transactions, record: transactionRow(
                id: "tx-emi", type: "emi", title: "EMI", amount: 500, accountId: accountID,
                categoryId: expenseCategoryID,
                extra: ["loanId": loanID, "principalAmount": 400, "interestAmount": 100]
            ))
            check(store.errorMessage == nil, "EMI transaction persists")
            await store.delete(.transactions, id: "tx-emi")
            let restored = store.rows("emis").first?["balance"] as? NSNumber
            check(store.errorMessage == nil && restored?.doubleValue == 10400,
                  "deleting EMI payment restores loan balance by principal")

            // Per-profile isolation (same row IDs allowed in separate profiles).
            let second = ProfileModel(
                id: "profile-two", fullName: "Second", username: "tester2",
                usernameKey: "tester2", createdAt: "2099-01-01", passwordHash: ""
            )
            context.insert(second)
            try LedgerModelContainer.ensureDefaultCategories(for: second.id, in: context)
            try context.save()
            let secondBefore = try LedgerDataService.loadTables(from: context, profileID: second.id)
            let firstBefore = try LedgerDataService.loadTables(from: context, profileID: profile.id)
            check(tableRows(secondBefore, "accounts").isEmpty
                    && tableRows(secondBefore, "categories").count == 12
                    && tableRows(firstBefore, "accounts").count == 1,
                  "profiles are isolated")
            var secondTables = try LedgerStateValidator.normalizeState(secondBefore)
            var secondAccounts = tableRows(secondTables, "accounts")
            secondAccounts.append(try LedgerStateValidator.normalizeRecord(
                table: "accounts", source: accountRow(id: accountID, name: "Other wallet")
            ))
            secondTables["accounts"] = secondAccounts
            try LedgerDataService.persist(tables: secondTables, previous: secondBefore,
                                          into: context, profileID: second.id)
            let secondAfter = try LedgerDataService.loadTables(from: context, profileID: second.id)
            let firstAfter = try LedgerDataService.loadTables(from: context, profileID: profile.id)
            check(tableRows(secondAfter, "accounts").count == 1
                    && (tableRows(secondAfter, "accounts").first?["name"] as? String) == "Other wallet"
                    && (tableRows(firstAfter, "accounts").first?["name"] as? String) == "Wallet",
                  "same row ID can exist in two profiles without leaking")

            // Legacy rows with empty profileID are claimed by the oldest profile.
            let legacy = AccountModel(
                id: "legacy-account", name: "Legacy", type: "cash", currency: "INR",
                openingBalance: 50, openingDate: Date(timeIntervalSince1970: 0),
                profileID: ""
            )
            context.insert(legacy)
            try context.save()
            try LedgerDataService.migrateLocalDataIfNeeded(in: context)
            let legacyProfileID = legacy.profileID
            check(legacyProfileID == profile.id, "legacy row is claimed by the oldest profile")

            // MARK: Encrypted snapshot round-trip / tamper / merge

            await store.upsert(.transactions, record: transactionRow(
                id: "tx-snap", title: "Snapshot row", amount: 20.25, accountId: accountID,
                categoryId: expenseCategoryID,
                extra: ["createdAt": "2026-12-18T11:00:00Z", "updatedAt": "2026-12-18T11:00:00Z"]
            ))
            check(store.errorMessage == nil, "snapshot fixture transaction persists")

            let passphrase = "correct horse battery"
            let snapshot = try LedgerDataService.exportSnapshot(
                from: context, profileID: profile.id, passphrase: passphrase
            )
            let decoded = try LedgerSnapshot.decrypt(data: snapshot, passphrase: passphrase)
            let original = try LedgerDataService.loadTables(from: context, profileID: profile.id)
            let normalizedOriginal = try LedgerStateValidator.normalizeState(original)
            check(rowJSON(tableRows(decoded, "accounts").first ?? [:]) ==
                    rowJSON(tableRows(normalizedOriginal, "accounts").first ?? [:]),
                  "snapshot decrypt restores account row")
            check(rowJSON(tableRows(decoded, "categories").first ?? [:]) ==
                    rowJSON(tableRows(normalizedOriginal, "categories").first ?? [:]),
                  "snapshot decrypt restores category rows")

            checkThrows("wrong passphrase is rejected") {
                _ = try LedgerSnapshot.decrypt(data: snapshot, passphrase: "wrong horse battery")
            }
            checkThrows("short passphrase is rejected") {
                _ = try LedgerSnapshot.encrypt(tables: normalizedOriginal, profileID: profile.id,
                                               passphrase: "short")
            }
            var envelope = try JSONSerialization.jsonObject(with: snapshot) as? [String: Any] ?? [:]
            if let encoded = envelope["ciphertext"] as? String,
               var bytes = Data(base64Encoded: encoded) {
                let index = bytes.index(bytes.startIndex, offsetBy: bytes.count / 2)
                bytes[index] ^= 0x01
                envelope["ciphertext"] = bytes.base64EncodedString()
                let tampered = try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
                checkThrows("tampered ciphertext is rejected") {
                    _ = try LedgerSnapshot.decrypt(data: tampered, passphrase: passphrase)
                }
            } else {
                failures += 1
                print("FAIL: snapshot envelope did not contain base64 ciphertext")
            }
            var wrongFormat = try JSONSerialization.jsonObject(with: snapshot) as? [String: Any] ?? [:]
            wrongFormat["format"] = "NOT-LEDGER"
            let wrongFormatData = try JSONSerialization.data(withJSONObject: wrongFormat)
            checkThrows("unknown snapshot format is rejected") {
                _ = try LedgerSnapshot.decrypt(data: wrongFormatData, passphrase: passphrase)
            }
            checkThrows("plain JSON is not accepted as a snapshot") {
                _ = try LedgerSnapshot.decrypt(data: Data("{\"tables\":{}}".utf8), passphrase: passphrase)
            }

            // Merge into a fresh profile (with seeded default categories).
            let recipient = ProfileModel(
                id: "profile-three", fullName: "Recipient", username: "tester3",
                usernameKey: "tester3", createdAt: "2099-01-02", passwordHash: ""
            )
            context.insert(recipient)
            try LedgerModelContainer.ensureDefaultCategories(for: recipient.id, in: context)
            try context.save()
            _ = try LedgerDataService.importSnapshot(
                into: context, profileID: recipient.id, data: snapshot, passphrase: passphrase,
                allowProfileMismatch: true
            )
            let imported = try LedgerDataService.loadTables(from: context, profileID: recipient.id)
            check(tableRows(imported, "accounts").count == 2
                    && tableRows(imported, "accounts").contains {
                        ($0["name"] as? String) == "Wallet"
                    },
                  "snapshot import merges accounts into new profile")
            check(tableRows(imported, "categories").count == 12,
                  "snapshot import merges deterministic default categories without duplicates")
            check(tableRows(imported, "transactions").contains {
                ($0["id"] as? String) == "tx-snap"
            }, "snapshot import brings transaction rows")

            // Importing the same snapshot again should be a no-op merge.
            let counts = try LedgerDataService.importSnapshot(
                into: context, profileID: recipient.id, data: snapshot, passphrase: passphrase,
                allowProfileMismatch: true
            )
            check(counts.values.reduce(0, +) == 0, "re-importing the same snapshot makes no changes")

            // Deterministic merge: newer updatedAt wins regardless of merge order.
            var existingMerge = try LedgerStateValidator.normalizeState(rawState())
            var incomingMerge = existingMerge
            existingMerge["transactions"] = [
                try LedgerStateValidator.normalizeRecord(
                    table: "transactions",
                    source: transactionRow(title: "Old", extra: ["updatedAt": "2026-01-01T00:00:00Z"])
                ),
            ]
            incomingMerge["transactions"] = [
                try LedgerStateValidator.normalizeRecord(
                    table: "transactions",
                    source: transactionRow(title: "New", extra: ["updatedAt": "2026-02-01T00:00:00Z"])
                ),
            ]
            let forward = try LedgerSnapshot.merge(existing: existingMerge, incoming: incomingMerge)
            let reverse = try LedgerSnapshot.merge(existing: incomingMerge, incoming: existingMerge)
            check((forward.tables["transactions"]?.first?["title"] as? String) == "New"
                    && (reverse.tables["transactions"]?.first?["title"] as? String) == "New",
                  "newer updatedAt wins deterministically in both merge directions")

            // MARK: Reviewer regression coverage

            do {
                // Money values survive JSON round-trips without binary-fraction artifacts.
                let moneyCases: [(Any, String)] = [
                    (8.03, "8.03"),
                    (0.01, "0.01"),
                    ("123456789012345.67", "123456789012345.67"),
                    ("-12.34", "-12.34"),
                ]
                for (index, moneyCase) in moneyCases.enumerated() {
                    let raw = moneyCase.0
                    let expected = moneyCase.1
                    let row = try LedgerStateValidator.normalizeRecord(
                        table: "transactions",
                        source: transactionRow(id: "money-\(index)", type: raw is String ? "adjustment" : "expense",
                                               amount: raw, categoryId: raw is String ? nil : "cat-exp")
                    )
                    guard let amount = row["amount"] as? NSDecimalNumber else {
                        failures += 1
                        print("FAIL: money value \(expected) did not normalize to a decimal")
                        continue
                    }
                    check(amount.decimalValue == Decimal(string: expected),
                          "money value \(expected) round-trips exactly")
                }
                checkThrows("reject 1e18 money value") {
                    _ = try LedgerStateValidator.normalizeRecord(
                        table: "transactions",
                        source: transactionRow(id: "money-huge", amount: 1_000_000_000_000_000_000)
                    )
                }

                // Whole-number parsing stays strictly below Int.max.
                checkThrows("reject 2^63 as a whole number") {
                    _ = try LedgerValue.int(9_223_372_036_854_775_808.0)
                }
                let nearMax = Double(Int.max - 4096)
                let nearMaxInt = try? LedgerValue.int(nearMax)
                check(nearMaxInt == 9_223_372_036_854_771_712,
                      "large whole number near Int.max is accepted")
                checkThrows("reject 2^63 in an int list") {
                    _ = try LedgerStateValidator.normalizeRecord(table: "budgets", source: [
                        "id": "budget-int-list", "period": "2026-01", "categoryId": NSNull(),
                        "amount": 100, "rollover": false,
                        "alertThresholds": [9_223_372_036_854_775_808.0],
                    ])
                }

                // Regex category rules are applied by the suggestion engine.
                var regexTables = try LedgerStateValidator.normalizeState(rawState())
                regexTables["categoryRules"] = [[
                    "id": "rule-regex", "pattern": #"^cafe\s+\d+$"#, "matchType": "regex",
                    "categoryId": "cat-exp", "priority": 1, "enabled": true,
                ]]
                check(LedgerCategorySuggestion.suggest(
                    merchant: "Cafe 42", description: "", tables: regexTables
                ) == "cat-exp", "regex category rule matches suggestion text")

                // Soft deletes stay present for snapshots while UI-facing rows hide them.
                let softDeleted = TransactionModel(
                    id: "soft-deleted-expense", type: "expense", title: "Deleted lunch",
                    note: "", amount: Decimal(string: "12.34")!, date: LedgerDate.date(from: "2026-12-18")!,
                    currency: "INR", accountId: accountID, categoryId: expenseCategoryID,
                    createdAt: "2026-12-18T10:00:00Z", updatedAt: "2026-12-18T12:00:00Z",
                    source: "test", deletedAt: "2026-12-18T12:00:00Z", profileID: profile.id
                )
                context.insert(softDeleted)
                try context.save()
                await store.load()
                check(!store.rows("transactions").contains { ($0["id"] as? String) == "soft-deleted-expense" },
                      "store rows hide soft-deleted transactions")
                let withTombstone = try LedgerDataService.loadTables(from: context, profileID: profile.id)
                check(tableRows(withTombstone, "transactions").contains {
                    ($0["id"] as? String) == "soft-deleted-expense"
                        && !((($0["deletedAt"] as? String) ?? "").isEmpty)
                }, "loadTables keeps tombstones for export and merge")

                // Legacy uncategorized receipt transactions are repaired on export.
                let legacyReceipt = TransactionModel(
                    id: "legacy-receipt", type: "expense", title: "Legacy receipt",
                    note: "", amount: Decimal(string: "250")!, date: LedgerDate.date(from: "2026-12-18")!,
                    currency: "INR", accountId: accountID, categoryId: nil,
                    createdAt: "2026-12-18T10:00:00Z", updatedAt: "2026-12-18T10:00:00Z",
                    source: "receipt", deletedAt: nil, profileID: profile.id
                )
                context.insert(legacyReceipt)
                try context.save()
                _ = try LedgerDataService.exportSnapshot(
                    from: context, profileID: profile.id, passphrase: passphrase
                )
                let repaired = try context.fetch(FetchDescriptor<TransactionModel>(
                    predicate: #Predicate { $0.id == "legacy-receipt" }
                )).first
                let repairedCategoryID = repaired?.categoryId ?? ""
                let currentProfileID = profile.id
                let repairedCategories = try context.fetch(FetchDescriptor<CategoryModel>(
                    predicate: #Predicate { $0.profileID == currentProfileID }
                ))
                check(repairedCategories.contains {
                    $0.id == repairedCategoryID && $0.type == "expense"
                }, "legacy uncategorized receipt gets a matching expense category")

                // A profile that intentionally has zero categories is not re-seeded.
                let zeroID = "zero-category-profile"
                if try context.fetch(FetchDescriptor<ProfileModel>(
                    predicate: #Predicate { $0.id == zeroID }
                )).isEmpty {
                    let zero = ProfileModel(
                        id: zeroID, fullName: "Zero", username: "zerocat",
                        usernameKey: "zerocat", createdAt: "2026-12-20", passwordHash: ""
                    )
                    context.insert(zero)
                    try LedgerModelContainer.ensureDefaultCategories(for: zeroID, in: context)
                    try context.save()
                }
                try LedgerDataService.migrateLocalDataIfNeeded(in: context)
                for category in try context.fetch(FetchDescriptor<CategoryModel>(
                    predicate: #Predicate { $0.profileID == zeroID }
                )) {
                    context.delete(category)
                }
                try context.save()
                try LedgerDataService.migrateLocalDataIfNeeded(in: context)
                let zeroAfter = try context.fetch(FetchDescriptor<CategoryModel>(
                    predicate: #Predicate { $0.profileID == zeroID }
                ))
                check(zeroAfter.isEmpty, "deleting all categories is not undone by migration")

                // Cross-profile category and budget natural-key conflicts resolve locally.
                var conflictExisting = try LedgerStateValidator.normalizeState(rawState())
                conflictExisting["categories"] = [
                    categoryRow(id: "target-food", name: "Food", type: "expense"),
                    categoryRow(id: "target-salary", name: "Salary", type: "income"),
                ]
                conflictExisting["transactions"] = [
                    try LedgerStateValidator.normalizeRecord(
                        table: "transactions", source: transactionRow(categoryId: "target-food")
                    ),
                ]
                conflictExisting["budgets"] = [[
                    "id": "target-budget", "period": "2026-01", "categoryId": "target-food",
                    "amount": 100, "rollover": false, "alertThresholds": [50],
                ]]
                var conflictIncoming = try LedgerStateValidator.normalizeState(rawState())
                conflictIncoming["categories"] = [
                    categoryRow(id: "source-food", name: " food ", type: "expense"),
                    categoryRow(id: "source-salary", name: "SALARY", type: "income"),
                ]
                conflictIncoming["transactions"] = [
                    try LedgerStateValidator.normalizeRecord(
                        table: "transactions", source: transactionRow(id: "tx-source", categoryId: "source-food")
                    ),
                ]
                conflictIncoming["budgets"] = [[
                    "id": "source-budget", "period": "2026-01", "categoryId": "source-food",
                    "amount": 200, "rollover": false, "alertThresholds": [],
                ]]
                let conflict = try LedgerSnapshot.merge(
                    existing: conflictExisting, incoming: conflictIncoming,
                    sourceProfileID: "source-profile", targetProfileID: "target-profile"
                )
                check(!tableRows(conflict.tables, "categories").contains {
                    ($0["id"] as? String) == "source-food" || ($0["id"] as? String) == "source-salary"
                }, "cross-profile duplicate categories are merged by natural key")
                check((tableRows(conflict.tables, "transactions").first?["categoryId"] as? String) == "target-food",
                      "cross-profile transaction category reference is remapped")
                check((tableRows(conflict.tables, "budgets").first?["amount"] as? NSDecimalNumber)?.decimalValue
                        == Decimal(string: "100"),
                      "cross-profile duplicate budget keeps the local row")

                // A budget with the same ID still merges by timestamp.
                var sameBudgetExisting = try LedgerStateValidator.normalizeState(rawState())
                sameBudgetExisting["budgets"] = [[
                    "id": "shared-budget", "period": "2026-01", "categoryId": "cat-exp",
                    "amount": 100, "rollover": false, "alertThresholds": [],
                    "updatedAt": "2026-01-01T00:00:00Z",
                ]]
                var sameBudgetIncoming = sameBudgetExisting
                sameBudgetIncoming["budgets"] = [[
                    "id": "shared-budget", "period": "2026-01", "categoryId": "cat-exp",
                    "amount": 200, "rollover": false, "alertThresholds": [],
                    "updatedAt": "2026-02-01T00:00:00Z",
                ]]
                let sameBudget = try LedgerSnapshot.merge(existing: sameBudgetExisting, incoming: sameBudgetIncoming)
                check((tableRows(sameBudget.tables, "budgets").first?["amount"] as? NSDecimalNumber)?.decimalValue
                        == Decimal(string: "200"),
                      "same-ID budget merges by newer timestamp")

                // Untimestamped conflicts deterministically keep the local row.
                var tieExisting = try LedgerStateValidator.normalizeState(rawState())
                tieExisting["accounts"] = [accountRow(id: "acc1", name: "Local", openingBalance: 100)]
                var tieIncoming = try LedgerStateValidator.normalizeState(rawState())
                tieIncoming["accounts"] = [accountRow(id: "acc1", name: "Remote", openingBalance: 200)]
                let tie = try LedgerSnapshot.merge(existing: tieExisting, incoming: tieIncoming)
                check((tableRows(tie.tables, "accounts").first?["name"] as? String) == "Local"
                        && (tableRows(tie.tables, "accounts").first?["openingBalance"] as? NSDecimalNumber)?.decimalValue
                        == Decimal(string: "100"),
                      "untimestamped conflict keeps local row")

                // Timestamped conflicts win in both directions.
                var timestampExisting = try LedgerStateValidator.normalizeState(rawState())
                var oldAccount = accountRow(
                    id: "acc1", name: "Old", openingBalance: 100,
                    openingDate: "2026-01-01"
                )
                oldAccount["updatedAt"] = "2026-01-01T00:00:00Z"
                timestampExisting["accounts"] = [oldAccount]
                var newAccount = accountRow(
                    id: "acc1", name: "New", openingBalance: 200,
                    openingDate: "2026-01-01"
                )
                newAccount["updatedAt"] = "2026-02-01T00:00:00Z"
                var timestampIncoming = timestampExisting
                timestampIncoming["accounts"] = [newAccount]
                let timestampForward = try LedgerSnapshot.merge(existing: timestampExisting, incoming: timestampIncoming)
                let timestampReverse = try LedgerSnapshot.merge(existing: timestampIncoming, incoming: timestampExisting)
                check((tableRows(timestampForward.tables, "accounts").first?["name"] as? String) == "New"
                        && (tableRows(timestampReverse.tables, "accounts").first?["name"] as? String) == "New",
                      "timestamped conflict wins in both merge directions")

                // Snapshot envelope fields are fixed and tamper-evident.
                let tamperedFields: [(String, Any)] = [
                    ("iterations", 310_001), ("kdf", "bcrypt"), ("version", 2),
                ]
                for (field, value) in tamperedFields {
                    var modified = try JSONSerialization.jsonObject(with: snapshot) as? [String: Any] ?? [:]
                    modified[field] = value
                    let modifiedData = try JSONSerialization.data(withJSONObject: modified)
                    checkThrows("snapshot \(field) tamper is rejected") {
                        _ = try LedgerSnapshot.decrypt(data: modifiedData, passphrase: passphrase)
                    }
                }
                var shortSalt = try JSONSerialization.jsonObject(with: snapshot) as? [String: Any] ?? [:]
                shortSalt["salt"] = "AA=="
                let shortSaltData = try JSONSerialization.data(withJSONObject: shortSalt)
                checkThrows("short snapshot salt is rejected") {
                    _ = try LedgerSnapshot.decrypt(data: shortSaltData, passphrase: passphrase)
                }

                // Password-derived data-key wrappers round-trip and reject tampering.
                let dataKey = LedgerCrypto.makeDataKey()
                let wrapper = try LedgerCrypto.wrapDataKey(dataKey, password: "wrapper password",
                                                            profileId: profile.id)
                let unwrappedKey = try LedgerCrypto.unwrapDataKey(wrapper, password: "wrapper password")
                check(unwrappedKey.rawBytes == dataKey.rawBytes, "data key wrapper round-trips")
                var attackerWrapper = wrapper
                attackerWrapper["iterations"] = "2000000"
                checkThrows("wrapper with attacker iterations is rejected") {
                    _ = try LedgerCrypto.unwrapDataKey(attackerWrapper, password: "wrapper password")
                }
                var wrongWrapperPassword = false
                do {
                    _ = try LedgerCrypto.unwrapDataKey(wrapper, password: "wrong wrapper password")
                } catch {
                    wrongWrapperPassword = true
                }
                check(wrongWrapperPassword, "wrong wrapper password is rejected")
            } catch {
                failures += 1
                print("FAIL: reviewer regression setup threw \(error)")
            }

            // MARK: Mac ↔ iPhone integration across independent stores

            do {
                let macContainer = try LedgerModelContainer.makeInMemoryContainer()
                let macContext = macContainer.mainContext
                let macAuth = AuthManager()
                macAuth.modelContext = macContext
                let macProfile = try await macAuth.createProfile(
                    fullName: "Mac User", username: "macuser", password: "password123"
                )
                let macStore = LedgerStore()
                macStore.configure(modelContext: macContext, auth: macAuth)
                await macStore.startup()

                await macStore.upsert(.accounts, record: accountRow(
                    id: "mac-account", name: "Mac Cash", openingBalance: "1234.56"
                ))
                await macStore.upsert(.accounts, record: accountRow(
                    id: "mac-second-account", name: "Mac Savings", type: "savings", openingBalance: 0
                ))
                let macExpenseCategory = macStore.rows("categories").first {
                    ($0["type"] as? String) == "expense"
                }?["id"] as? String ?? ""
                await macStore.upsert(.categories, record: [
                    "id": "mac-investment-category", "name": "Investments", "type": "investment",
                    "archived": false, "sortOrder": 99,
                ])
                await macStore.upsert(.categoryRules, record: [
                    "id": "mac-rule", "pattern": "Coffee", "matchType": "contains",
                    "categoryId": macExpenseCategory, "priority": 1, "enabled": true,
                ])
                await macStore.upsert(.budgets, record: [
                    "id": "mac-budget", "period": "2026-12", "categoryId": macExpenseCategory,
                    "amount": 500, "rollover": false, "alertThresholds": [75],
                ])
                await macStore.upsert(.emis, record: [
                    "id": "mac-loan", "name": "Mac loan", "lender": "Bank", "emi": 500,
                    "balance": 10_000, "dueDay": 5, "rate": 9.5, "original": 12_000,
                    "tenureMonths": 24, "accountId": "mac-account",
                ])
                await macStore.upsert(.transactions, record: transactionRow(
                    id: "mac-expense", title: "Coffee", amount: 8.03, accountId: "mac-account",
                    categoryId: macExpenseCategory,
                    extra: ["createdAt": "2026-12-18T08:00:00Z", "updatedAt": "2026-12-18T08:00:00Z"]
                ))
                await macStore.upsert(.transactions, record: transactionRow(
                    id: "mac-transfer", type: "transfer", title: "Transfer", amount: 100,
                    accountId: "mac-account", categoryId: nil,
                    extra: ["transferToAccountId": "mac-second-account",
                            "createdAt": "2026-12-18T08:01:00Z", "updatedAt": "2026-12-18T08:01:00Z"]
                ))
                await macStore.upsert(.transactions, record: transactionRow(
                    id: "mac-fee", type: "expense", title: "Transfer fee", amount: 2,
                    accountId: "mac-account", categoryId: macExpenseCategory,
                    extra: ["transferId": "mac-transfer",
                            "createdAt": "2026-12-18T08:01:30Z", "updatedAt": "2026-12-18T08:01:30Z"]
                ))
                await macStore.upsert(.transactions, record: transactionRow(
                    id: "mac-investment-tx", type: "investment", title: "Investment", amount: 1000,
                    accountId: "mac-account", categoryId: "mac-investment-category",
                    extra: ["createdAt": "2026-12-18T08:02:00Z", "updatedAt": "2026-12-18T08:02:00Z"]
                ))
                await macStore.upsert(.transactions, record: transactionRow(
                    id: "mac-emi", type: "emi", title: "Loan payment", amount: 500,
                    accountId: "mac-account", categoryId: macExpenseCategory,
                    extra: ["loanId": "mac-loan", "principalAmount": 400, "interestAmount": 100,
                            "createdAt": "2026-12-18T08:03:00Z", "updatedAt": "2026-12-18T08:03:00Z"]
                ))
                await macStore.upsert(.investments, record: [
                    "id": "mac-holding", "type": "investment", "title": "Index fund",
                    "name": "Index fund", "category": "Index fund", "kind": "Index fund",
                    "units": 1.5, "cost": 1000, "value": 1100, "amount": 1000,
                    "date": "2026-12-18", "updated": "2026-12-18", "accountId": "mac-account",
                    "transferId": "mac-transfer",
                ])
                await macStore.upsert(.recurring, record: [
                    "id": "mac-recurring", "title": "Rent", "type": "expense",
                    "categoryId": macExpenseCategory, "accountId": "mac-account",
                    "amount": 100, "frequency": "monthly", "interval": 1, "dueDay": 1,
                    "startDate": "2026-12-01", "enabled": true,
                ])
                check(macStore.errorMessage == nil, "Mac integration fixture saves cleanly")
                check(macStore.rows("transactions").count == 5
                        && macStore.rows("categories").count == 13
                        && macStore.rows("accounts").count == 2,
                      "Mac integration fixture contains all tables")

                let integrationPassphrase = "integration passphrase"
                let integrationSnapshot = try await LedgerDataService.exportSnapshotAsync(
                    from: macContext, profileID: macProfile.id, passphrase: integrationPassphrase
                )

                let phoneContainer = try LedgerModelContainer.makeInMemoryContainer()
                let phoneContext = phoneContainer.mainContext
                let phoneAuth = AuthManager()
                phoneAuth.modelContext = phoneContext
                let phoneProfile = try await phoneAuth.createProfile(
                    fullName: "iPhone User", username: "iphoneuser", password: "password123"
                )
                let phoneStore = LedgerStore()
                phoneStore.configure(modelContext: phoneContext, auth: phoneAuth)
                await phoneStore.startup()

                checkThrows("cross-profile snapshot requires explicit confirmation") {
                    _ = try LedgerDataService.importSnapshot(
                        into: phoneContext, profileID: phoneProfile.id,
                        data: integrationSnapshot, passphrase: integrationPassphrase
                    )
                }
                _ = try await LedgerDataService.importSnapshotAsync(
                    into: phoneContext, profileID: phoneProfile.id,
                    data: integrationSnapshot, passphrase: integrationPassphrase,
                    allowProfileMismatch: true
                )
                await phoneStore.load()
                let phoneTables = try LedgerDataService.loadTables(
                    from: phoneContext, profileID: phoneProfile.id
                )
                check(tableRows(phoneTables, "accounts").count == 2
                        && tableRows(phoneTables, "categories").count == 13
                        && tableRows(phoneTables, "transactions").count == 5
                        && tableRows(phoneTables, "budgets").count == 1
                        && tableRows(phoneTables, "categoryRules").count == 1
                        && tableRows(phoneTables, "emis").count == 1
                        && tableRows(phoneTables, "investments").count == 1
                        && tableRows(phoneTables, "recurring").count == 1,
                      "iPhone store imports every Mac table")
                let phoneExpense = tableRows(phoneTables, "transactions").first {
                    ($0["id"] as? String) == "mac-expense"
                }
                check((phoneExpense?["amount"] as? NSDecimalNumber)?.decimalValue == Decimal(string: "8.03")
                        && (tableRows(phoneTables, "accounts").first {
                            ($0["id"] as? String) == "mac-account"
                        }?["openingBalance"] as? NSDecimalNumber)?.decimalValue == Decimal(string: "1234.56"),
                      "iPhone snapshot preserves exact decimal money")

                // Edit on the iPhone, export, and import back to the Mac. The
                // row-level updatedAt must carry the edit across devices.
                var phoneAccount = phoneStore.rows("accounts").first {
                    ($0["id"] as? String) == "mac-account"
                } ?? [:]
                phoneAccount["name"] = "Edited on iPhone"
                await phoneStore.upsert(.accounts, record: phoneAccount)
                check(phoneStore.errorMessage == nil, "iPhone account edit saves")
                let phoneSnapshot = try await LedgerDataService.exportSnapshotAsync(
                    from: phoneContext, profileID: phoneProfile.id, passphrase: integrationPassphrase
                )
                _ = try await LedgerDataService.importSnapshotAsync(
                    into: macContext, profileID: macProfile.id,
                    data: phoneSnapshot, passphrase: integrationPassphrase,
                    allowProfileMismatch: true
                )
                let macAfterPhoneEdit = try LedgerDataService.loadTables(
                    from: macContext, profileID: macProfile.id
                )
                check((tableRows(macAfterPhoneEdit, "accounts").first {
                    ($0["id"] as? String) == "mac-account"
                }?["name"] as? String) == "Edited on iPhone",
                      "Mac receives newer iPhone edit")

                // Soft-delete on the iPhone and verify the tombstone reaches the Mac.
                let phoneEMIs = try phoneContext.fetch(FetchDescriptor<TransactionModel>(
                    predicate: #Predicate { $0.id == "mac-emi" }
                ))
                let tombstoneTime = LedgerDate.timestampString(from: .now)
                for transaction in phoneEMIs {
                    transaction.deletedAt = tombstoneTime
                    transaction.updatedAt = tombstoneTime
                    transaction.syncUpdatedAt = Date()
                }
                try phoneContext.save()
                let tombstoneSnapshot = try await LedgerDataService.exportSnapshotAsync(
                    from: phoneContext, profileID: phoneProfile.id, passphrase: integrationPassphrase
                )
                _ = try await LedgerDataService.importSnapshotAsync(
                    into: macContext, profileID: macProfile.id,
                    data: tombstoneSnapshot, passphrase: integrationPassphrase,
                    allowProfileMismatch: true
                )
                let macAfterTombstone = try LedgerDataService.loadTables(
                    from: macContext, profileID: macProfile.id
                )
                check(tableRows(macAfterTombstone, "transactions").contains {
                    ($0["id"] as? String) == "mac-emi"
                        && ((($0["deletedAt"] as? String) ?? "").isEmpty == false)
                }, "iPhone soft-delete tombstone reaches Mac")
            } catch {
                failures += 1
                print("FAIL: Mac-iPhone integration test threw \(error)")
            }

            // MARK: Password change

            try await auth.changePassword(current: "password123", new: "newpassword456")
            auth.signOut()
            var rejectedOld = false
            do {
                _ = try await auth.signIn(username: "tester", password: "password123")
            } catch {
                rejectedOld = true
            }
            check(rejectedOld, "old password is rejected after change")
            let signedIn = try await auth.signIn(username: "tester", password: "newpassword456")
            check(signedIn.id == profile.id, "new password signs in")
            auth.signOut()

            // MARK: On-disk reopen persistence

            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("offlineledger-test-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }
            let storeURL = tempDir.appendingPathComponent("LedgerStore.store")
            let config = ModelConfiguration(
                schema: LedgerModelContainer.schema, url: storeURL,
                allowsSave: true, cloudKitDatabase: .none
            )
            do {
                let diskContainer = try ModelContainer(for: LedgerModelContainer.schema,
                                                       configurations: [config])
                let diskContext = diskContainer.mainContext
                let diskProfile = ProfileModel(
                    id: "disk-profile", fullName: "Disk", username: "disk",
                    usernameKey: "disk", createdAt: "2026-12-18", passwordHash: ""
                )
                diskContext.insert(diskProfile)
                try LedgerModelContainer.ensureDefaultCategories(for: diskProfile.id, in: diskContext)
                try diskContext.save()
                var diskTables = try LedgerDataService.loadTables(from: diskContext, profileID: diskProfile.id)
                var diskAccounts = tableRows(diskTables, "accounts")
                diskAccounts.append(try LedgerStateValidator.normalizeRecord(
                    table: "accounts", source: accountRow(id: "disk-acc", name: "Disk Cash")
                ))
                diskTables["accounts"] = diskAccounts
                try LedgerDataService.persist(tables: diskTables,
                                              previous: try LedgerDataService.loadTables(from: diskContext, profileID: diskProfile.id),
                                              into: diskContext, profileID: diskProfile.id)
                if diskContext.hasChanges { try diskContext.save() }
            }
            do {
                let reopened = try ModelContainer(for: LedgerModelContainer.schema,
                                                  configurations: [config])
                let tables = try LedgerDataService.loadTables(from: reopened.mainContext,
                                                              profileID: "disk-profile")
                check(tableRows(tables, "accounts").contains { ($0["id"] as? String) == "disk-acc" },
                      "SwiftData rows survive closing and reopening the store")
            }
        } catch {
            failures += 1
            print("FAIL: store test threw \(error)")
        }

        // MARK: Persistent login lockout

        do {
            let container = try LedgerModelContainer.makeInMemoryContainer()
            let auth = AuthManager()
            auth.modelContext = container.mainContext
            _ = try await auth.createProfile(fullName: "Lock User", username: "lockuser",
                                             password: "password123")
            for _ in 0..<5 {
                do {
                    _ = try await auth.signIn(username: "lockuser", password: "wrong-password")
                } catch {
                    // Expected: wrong password.
                }
            }
            let relaunched = AuthManager()
            relaunched.modelContext = container.mainContext
            check(relaunched.isLocked(usernameKey: "lockuser"),
                  "login lockout survives an app relaunch")
            UserDefaults.standard.removeObject(forKey: AuthManager.loginLockoutDefaultsKey)
        } catch {
            failures += 1
            print("FAIL: login lockout test threw \(error)")
        }

        // MARK: Code-review regressions

        do {
            let container = try LedgerModelContainer.makeInMemoryContainer()
            let context = container.mainContext
            let auth = AuthManager()
            auth.modelContext = context
            let alice = try await auth.createProfile(fullName: "Alice", username: "alice", password: "")
            let store = LedgerStore()
            store.configure(modelContext: context, auth: auth)
            await store.startup()
            let food = "default-food-dining"
            func storedRow(_ id: String) -> [String: Any]? {
                tableRows(store.tables, "transactions").first { ($0["id"] as? String) == id }
            }

            await store.upsert(.accounts, record: accountRow(id: "a1", name: "Cash"))
            await store.upsert(.accounts, record: accountRow(id: "a2", name: "Savings", type: "savings"))
            await store.upsert(.emis, record: [
                "id": "loan1", "name": "Loan", "lender": "Bank", "emi": 500, "balance": 10_000,
                "dueDay": 5, "rate": 9.5, "original": 12_000, "tenureMonths": 24, "accountId": "a1",
            ])
            await store.upsert(.transactions, record: transactionRow(
                id: "emi1", type: "emi", amount: 500, accountId: "a1", categoryId: food,
                extra: ["loanId": "loan1", "principalAmount": 400, "interestAmount": 100]
            ))
            await store.upsert(.transactions, record: transactionRow(
                id: "tr1", type: "transfer", amount: 100, accountId: "a1", categoryId: nil,
                extra: ["transferToAccountId": "a2"]
            ))
            await store.upsert(.transactions, record: transactionRow(
                id: "fee1", amount: 2, accountId: "a1", categoryId: food, extra: ["transferId": "tr1"]
            ))
            check(store.errorMessage == nil, "regression fixture saves")

            // Mac deletes are tombstones that survive importing an older snapshot.
            let beforeDelete = try LedgerDataService.exportSnapshot(
                from: context, profileID: alice.id, passphrase: "passphrase"
            )
            await store.delete(.transactions, id: "emi1")
            await store.delete(.transactions, id: "tr1")
            check(store.errorMessage == nil && store.rows("transactions").isEmpty
                    && ["emi1", "tr1", "fee1"].allSatisfy { id in
                        storedRow(id).map(LedgerStateValidator.isTombstone) == true
                    }, "Mac delete keeps tombstones for the entry and its transfer fee")
            func loanBalance() -> Decimal? {
                (store.rows("emis").first?["balance"] as? NSDecimalNumber)?.decimalValue
            }
            check(loanBalance() == 10_400, "Mac delete restores the EMI principal")
            let reimported = await store.importSnapshot(
                data: beforeDelete, filename: "old", passphrase: "passphrase"
            )
            check(reimported && store.rows("transactions").isEmpty && loanBalance() == 10_400,
                  "older snapshot does not bring deleted entries back")
            await store.delete(.transactions, id: "emi1")
            check(store.errorMessage == "Entry not found." && loanBalance() == 10_400,
                  "deleting a tombstone again does not restore principal twice")
            await store.delete(.emis, id: "loan1")
            check(store.errorMessage == nil && store.rows("emis").isEmpty,
                  "a loan whose payments are all deleted can be deleted")
            check((try? LedgerDataService.exportSnapshot(
                from: context, profileID: alice.id, passphrase: "passphrase")) != nil,
                  "snapshot still exports after the tombstone's loan is gone")

            // Refund totals ignore deleted refunds, but still cap live ones.
            func refund(_ id: String) -> [String: Any] {
                transactionRow(id: id, type: "refund", amount: 100, accountId: "a1", categoryId: food,
                               extra: ["relatedTransactionId": "buy1"])
            }
            await store.upsert(.transactions, record: transactionRow(
                id: "buy1", amount: 100, accountId: "a1", categoryId: food
            ))
            await store.upsert(.transactions, record: refund("ref1"))
            await store.delete(.transactions, id: "buy1")
            check(store.errorMessage?.contains("refunds first") == true, "live refund blocks delete")
            await store.delete(.transactions, id: "ref1")
            await store.upsert(.transactions, record: refund("ref2"))
            check(store.errorMessage == nil, "deleted refund no longer counts toward the refund total")
            await store.upsert(.transactions, record: refund("ref3"))
            check(store.errorMessage?.contains("Total refunds") == true, "live refunds are still capped")

            // Recurring posts keep tombstones and do not repost deleted entries.
            let posted = transactionRow(id: "rec-r1-2026-12-01", amount: 50, accountId: "a1", categoryId: food)
            await store.saveRecurringPost(newTransactions: [posted], recurring: [])
            check(store.rows("transactions").contains { ($0["id"] as? String) == "rec-r1-2026-12-01" },
                  "recurring entry posts")
            await store.delete(.transactions, id: "rec-r1-2026-12-01")
            let next = transactionRow(id: "rec-r1-2026-12-08", amount: 50, accountId: "a1", categoryId: food)
            await store.saveRecurringPost(newTransactions: [posted, next], recurring: [])
            check(store.errorMessage == nil
                    && storedRow("rec-r1-2026-12-01").map(LedgerStateValidator.isTombstone) == true
                    && storedRow("emi1") != nil
                    && storedRow("rec-r1-2026-12-08").map(LedgerStateValidator.isTombstone) == false,
                  "posting recurring entries keeps tombstones and skips deleted ones")

            // iPhone entry forms reject rows that would break snapshot export.
            func phoneEntry(_ id: String, title: String = "Tea", date: Date = .now,
                            category: String = "default-food-dining") -> TransactionModel {
                TransactionModel(id: id, type: "expense", title: title, note: "", amount: 10, date: date,
                                 currency: "INR", accountId: "a1", categoryId: category,
                                 createdAt: "", updatedAt: "", profileID: alice.id)
            }
            let farFuture = LedgerDate.date(from: "2206-01-01")!
            checkThrows("iPhone entry rejects an out-of-range date") {
                try LedgerDataService.insertValidated(phoneEntry("bad1", date: farFuture), into: context)
            }
            checkThrows("iPhone entry rejects over-long text") {
                try LedgerDataService.insertValidated(
                    phoneEntry("bad2", title: String(repeating: "x", count: 2001)), into: context)
            }
            checkThrows("iPhone entry rejects an unknown category") {
                try LedgerDataService.insertValidated(phoneEntry("bad3", category: "nope"), into: context)
            }
            try LedgerDataService.insertValidated(
                phoneEntry("last-day", date: LedgerDate.supportedRange.upperBound), into: context)
            await store.load()
            check(storedRow("last-day") != nil
                    && !tableRows(store.tables, "transactions").contains {
                        (($0["id"] as? String) ?? "").hasPrefix("bad")
                    }, "only valid iPhone entries are saved")

            // Session expiry clears the store; profiles never share loaded data.
            let aliceSnapshot = try LedgerDataService.exportSnapshot(
                from: context, profileID: alice.id, passphrase: "passphrase"
            )
            auth.sessionStart = .distantPast
            auth.enforceSessionValidity()
            check(!store.signedIn && store.profile == nil && store.tables.isEmpty,
                  "session expiry clears loaded ledger data")
            let bob = try await auth.createProfile(fullName: "Bob", username: "bob", password: "")
            check(store.tables.isEmpty && !store.signedIn, "new profile never sees the old profile's data")
            await store.upsert(.accounts, record: accountRow(id: "x1", name: "Too early"))
            let bobAccounts = tableRows(
                try LedgerDataService.loadTables(from: context, profileID: bob.id), "accounts")
            check(store.errorMessage != nil && bobAccounts.isEmpty,
                  "changes are refused until the signed-in profile is loaded")
            await store.load()
            check(store.signedIn && store.rows("accounts").isEmpty, "new profile loads its own data")
            _ = try await auth.signIn(username: "alice", password: "")
            check(store.tables.isEmpty, "switching profiles directly clears the store")
            _ = try await auth.signIn(username: "bob", password: "")
            await store.load()

            // Import Anyway works whether the alert closes before or after it.
            var imported = await store.importSnapshot(
                data: aliceSnapshot, filename: "a", passphrase: "passphrase")
            check(!imported && store.profileMismatchPrompt != nil, "other profile's snapshot asks first")
            store.cancelProfileMismatchImport()
            await store.confirmProfileMismatchImport()
            check(store.rows("accounts").isEmpty, "Cancel discards the pending import")
            imported = await store.importSnapshot(
                data: aliceSnapshot, filename: "a", passphrase: "passphrase")
            store.dismissProfileMismatchPrompt()
            await store.confirmProfileMismatchImport()
            check(!imported && store.errorMessage == nil && store.rows("accounts").count == 2
                    && store.profileMismatchPrompt == nil,
                  "Import Anyway imports after the alert has closed")
        } catch {
            failures += 1
            print("FAIL: review regression test threw \(error)")
        }

        // MARK: Shared Mac/iPhone screen calculations

        do {
            let container = try LedgerModelContainer.makeInMemoryContainer()
            let auth = AuthManager()
            auth.modelContext = container.mainContext
            let profile = try await auth.createProfile(fullName: "Screens", username: "screens", password: "")
            let store = LedgerStore()
            store.configure(modelContext: container.mainContext, auth: auth)
            await store.startup()
            let food = "default-food-dining"
            let groceries = "default-groceries"

            await store.upsert(.accounts, record: accountRow(id: "a1", name: "Cash", openingBalance: 1000))
            await store.upsert(.accounts, record: accountRow(id: "a2", name: "Savings", type: "savings", openingBalance: 0))
            let entries: [[String: Any]] = [
                transactionRow(id: "in1", type: "income", title: "Pay", amount: 500, date: "2026-12-05",
                               accountId: "a1", categoryId: "default-salary"),
                transactionRow(id: "ex1", title: "Dinner", amount: 200, date: "2026-12-06",
                               accountId: "a1", categoryId: food),
                transactionRow(id: "ex2", title: "Veg", amount: 50.25, date: "2026-12-07",
                               accountId: "a1", categoryId: groceries),
                transactionRow(id: "rf1", type: "refund", title: "Dinner refund", amount: 80, date: "2026-12-08",
                               accountId: "a1", categoryId: food, extra: ["relatedTransactionId": "ex1"]),
                transactionRow(id: "tr1", type: "transfer", title: "Save", amount: 100, date: "2026-12-09",
                               accountId: "a1", categoryId: nil, extra: ["transferToAccountId": "a2"]),
                transactionRow(id: "ex0", title: "Old", amount: 30, date: "2026-11-20",
                               accountId: "a1", categoryId: food),
                transactionRow(id: "gone", title: "Deleted", amount: 999, date: "2026-12-10",
                               accountId: "a1", categoryId: food),
            ]
            for entry in entries { await store.upsert(.transactions, record: entry) }
            await store.delete(.transactions, id: "gone")
            check(store.errorMessage == nil, "screen fixture saves")

            let overview = LedgerOverview(month: isoDate("2026-12-01")!, transactions: store.rows("transactions"))
            check(overview.income == 500 && overview.outflow == 170.25 && overview.net == 329.75,
                  "overview totals subtract refunds and ignore transfers and deleted entries")
            check(overview.transactions.map { string($0["id"]) } == ["tr1", "rf1", "ex2", "ex1", "in1"],
                  "overview activity lists the month newest first")
            check(overview.categoryTotals.map(\.amount) == [120, 50.25]
                    && overview.categoryTotals.first?.name == "Food & Dining",
                  "overview ranks net spending by category")
            check(overview.cashFlow.count == 12
                    && overview.cashFlow.suffix(4).map(\.amount) == [0, 30, 500, 170.25],
                  "overview cash flow covers six months")

            let balances = Dictionary(uniqueKeysWithValues: store.accountBalances.map { ($0.id, $0.balance) })
            check(balances["a1"] == Decimal(string: "1199.75") && balances["a2"] == 100,
                  "account balances apply every entry type")
            await store.setArchived(.accounts, record: ["id": "a2"], archived: true)
            check(store.netWorthByCurrency.first?.total == Decimal(string: "1199.75"),
                  "total balance leaves out archived accounts")

            await store.upsert(.budgets, record: [
                "id": "b1", "period": "2026-12", "categoryId": food, "amount": 400,
                "rollover": false, "alertThresholds": [80],
            ])
            let budget = store.budgetProgress(month: "2026-12").first
            check(budget?.spent == 200 && budget?.progress == 0.5 && budget?.name == "Food & Dining",
                  "budget progress uses the month's category spending")
            check(store.budgetAlerts(month: "2026-12").isEmpty, "a budget under its threshold raises no alert")
            await store.update(.budgets, id: "b1", record: ["amount": 220])
            var alert = store.budgetAlerts(month: "2026-12").first
            check(alert?.percent == 90 && alert?.threshold == 80 && alert?.isOver == false,
                  "a budget past its 80% threshold raises an alert")
            await store.update(.budgets, id: "b1", record: ["amount": 150])
            alert = store.budgetAlerts(month: "2026-12").first
            check(alert?.isOver == true && alert?.threshold == 80,
                  "a budget past its limit is flagged over")
            await store.update(.budgets, id: "b1", record: ["amount": 400])
            check(store.budgetAlerts(month: "2026-12").isEmpty, "alerts follow the budget back under its threshold")

            // Duplicate check: same amount and reference ID.
            await store.upsert(.transactions, record: transactionRow(
                id: "ref1", title: "Rent", amount: 100, date: "2026-12-11", accountId: "a1", categoryId: food,
                extra: ["referenceId": "UPI-1"]))
            func candidate(_ id: String, _ amount: Any, _ ref: Any) -> [String: Any] {
                ["id": id, "amount": amount, "referenceId": ref]
            }
            check(store.duplicateEntries(for: candidate("new", NSDecimalNumber(value: 100), " upi-1 ")).count == 1,
                  "same amount and reference ID is a duplicate, ignoring case and spaces")
            check(store.duplicateEntries(for: candidate("new", "100.00", "UPI-1")).count == 1,
                  "a typed amount matches")
            check(store.duplicateEntries(for: candidate("new", 101, "UPI-1")).isEmpty
                    && store.duplicateEntries(for: candidate("new", 100, "UPI-2")).isEmpty
                    && store.duplicateEntries(for: candidate("new", 100, NSNull())).isEmpty
                    && store.duplicateEntries(for: candidate("ref1", 100, "UPI-1")).isEmpty,
                  "a different amount, other reference, no reference, or the entry itself is no duplicate")
            await store.delete(.transactions, id: "ref1")
            check(store.duplicateEntries(for: candidate("new", 100, "UPI-1")).isEmpty,
                  "a deleted entry is not a duplicate")

            check(store.activity(matching: "dinner", type: "all", month: "all").count == 2
                    && store.activity(matching: "", type: "refund", month: "all").count == 1
                    && store.activity(matching: "", type: "all", month: "2026-11").count == 1,
                  "activity search and filters")
            await store.upsert(.transactions, record: transactionRow(
                id: "sub1", title: "Flat", amount: 1, date: "2026-12-12", accountId: "a1", categoryId: food,
                extra: ["subcategory": "Rent"]))
            check(store.activity(matching: "", type: "all", month: "all", subcategory: " ren ").map { string($0["id"]) } == ["sub1"]
                    && store.activity(matching: "", type: "all", month: "all", subcategory: "RENT").count == 1
                    && store.activity(matching: "rent", type: "all", month: "all").count == 1
                    && store.activity(matching: "", type: "all", month: "all", subcategory: "Other").isEmpty
                    && store.activity(matching: "", type: "all", month: "all", subcategory: "").count > 1,
                  "subcategory is searched and filtered by typed text")
            await store.delete(.transactions, id: "sub1")
            check(string(NSDecimalNumber(value: 0)) == "0" && string(NSDecimalNumber(value: 1)) == "1"
                    && string(true) == "true", "amounts of 0 and 1 are not shown as true or false")

            // Post due now, through the same code both apps call.
            let start = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
            await store.upsert(.recurring, record: [
                "id": "r1", "title": "Weekly", "type": "expense", "categoryId": food, "accountId": "a1",
                "amount": 10, "frequency": "weekly", "interval": 1, "dueDay": 1,
                "startDate": dateString(start), "enabled": true,
            ])
            let late = store.recurringReminders().first { $0.id == "r1" }
            check(late?.isDue == true && late?.pendingCount == 2 && late?.due == dateString(start),
                  "a due recurring entry is flagged with its overdue count")
            await store.postDueRecurring()
            let next = store.recurringReminders().first { $0.id == "r1" }
            check(next?.isDue == false && next?.daysAway == 7 && next?.pendingCount == 0
                    && store.recurringReminders(lookaheadDays: 3).isEmpty,
                  "after posting, the next occurrence is an upcoming reminder within the lookahead")
            let posted = store.rows("transactions").filter { string($0["id"]).hasPrefix("rec-r1-") }
            check(store.errorMessage == nil && posted.count == 2, "due recurring entries post")
            await store.delete(.transactions, id: string(posted.first?["id"]))
            var schedule = store.rows("recurring").first ?? [:]
            schedule["lastPostedDate"] = NSNull()
            await store.update(.recurring, id: "r1", record: schedule)
            await store.postDueRecurring()
            check(store.rows("transactions").filter { string($0["id"]).hasPrefix("rec-r1-") }.count == 1
                    && tableRows(store.tables, "transactions").contains { string($0["id"]) == "gone" },
                  "posting again neither restores deleted entries nor drops tombstones")

            // An invalid row saved by an older iPhone build can still be removed.
            container.mainContext.insert(TransactionModel(
                id: "old-bad", type: "expense", title: "Bad year", note: "", amount: 5,
                date: LedgerDate.date(from: "2206-01-01")!, currency: "INR", accountId: "a1",
                categoryId: food, createdAt: "", updatedAt: "", profileID: profile.id
            ))
            try container.mainContext.save()
            await store.load()
            await store.delete(.transactions, id: "old-bad")
            check(store.errorMessage == nil
                    && !store.rows("transactions").contains { string($0["id"]) == "old-bad" },
                  "an out-of-range entry from an older version can be deleted")
        } catch {
            failures += 1
            print("FAIL: screen calculation test threw \(error)")
        }

        // MARK: Investment property rename

        do {
            let m8 = try migratedInvestments(from: SchemaM8.InvestmentModel.self) {
                SchemaM8.InvestmentModel(id: "i8", stamp: "2026-12-02", profileID: "p1")
            }
            check(m8.first?["updated"] as? String == "2026-12-02", "M8 store opens and keeps investment dates")
            // SwiftData itself crashes when saving a property named `updated`,
            // so the M7 row is written to the old store with SQLite.
            let m7 = try migratedInvestments(from: SchemaM7.InvestmentModel.self, makeRow: { nil }, sql: """
                INSERT INTO ZINVESTMENTMODEL (Z_PK, Z_ENT, Z_OPT, ZID, ZTYPE, ZTITLE, ZNAME, ZCATEGORY,
                    ZKIND, ZUNITS, ZCOST, ZVALUE, ZAMOUNT, ZDATE, ZUPDATED, ZACCOUNTID, ZPROFILEID,
                    ZSYNCUPDATEDAT, ZGENERATION)
                SELECT 1, Z_ENT, 1, 'i7', 'investment', 'Old fund', 'Old fund', 'Fund', 'Fund', 1, 10, 11,
                    10, 0, '2026-12-01', '', 'p1', 0, randomblob(16)
                FROM Z_PRIMARYKEY WHERE Z_NAME = 'InvestmentModel';
                UPDATE Z_PRIMARYKEY SET Z_MAX = 1 WHERE Z_NAME = 'InvestmentModel';
                """)
            check(m7.first?["updated"] as? String == "2026-12-01", "M7 store migrates investment dates")
        } catch {
            failures += 1
            print("FAIL: investment migration test threw \(error)")
        }

        // MARK: iCloud preparation

        do {
            let models: [any PersistentModel.Type] = [
                ProfileModel.self, TransactionModel.self, AccountModel.self, CategoryModel.self,
                CategoryRuleModel.self, BudgetModel.self, EmiModel.self, InvestmentModel.self, RecurringModel.self,
            ]
            let entities = NSManagedObjectModel.makeManagedObjectModel(for: models)?.entities ?? []
            check(entities.count == 9 && entities.allSatisfy { entity in
                entity.uniquenessConstraints.isEmpty
                    && entity.attributesByName.values.allSatisfy { $0.isOptional || $0.defaultValue != nil }
                    && entity.relationshipsByName.values.allSatisfy(\.isOptional)
            }, "every model follows the CloudKit schema rules")
            check(LedgerSchema.tables.allSatisfy { table in
                LedgerSchema.fields[table]?.contains { $0.name == "deletedAt" } == true
            }, "every table stores deletions")

            try await oldStoreTest()
            try await duplicateCopyTest()
            try await sameUsernameTest()
            try await softDeleteTest()
            try reconcileTest()
            try await cloudImportTest()
        } catch {
            failures += 1
            print("FAIL: iCloud preparation test threw \(error)")
        }

        print(failures == 0 ? "ALL STORAGE/SNAPSHOT TESTS PASSED" : "\(failures) FAILURE(S)")
        if failures > 0 { exit(1) }
    }
}
