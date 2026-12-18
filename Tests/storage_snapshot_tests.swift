import Foundation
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
                usernameKey: "tester2", createdAt: "2026-12-18", passwordHash: ""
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
                usernameKey: "tester3", createdAt: "2026-12-19", passwordHash: ""
            )
            context.insert(recipient)
            try LedgerModelContainer.ensureDefaultCategories(for: recipient.id, in: context)
            try context.save()
            _ = try LedgerDataService.importSnapshot(
                into: context, profileID: recipient.id, data: snapshot, passphrase: passphrase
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
                into: context, profileID: recipient.id, data: snapshot, passphrase: passphrase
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

        print(failures == 0 ? "ALL STORAGE/SNAPSHOT TESTS PASSED" : "\(failures) FAILURE(S)")
        if failures > 0 { exit(1) }
    }
}
