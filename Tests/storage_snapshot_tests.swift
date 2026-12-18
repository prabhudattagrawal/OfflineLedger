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
                let tombstoneTime = "2026-12-18T09:00:00Z"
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

        print(failures == 0 ? "ALL STORAGE/SNAPSHOT TESTS PASSED" : "\(failures) FAILURE(S)")
        if failures > 0 { exit(1) }
    }
}
