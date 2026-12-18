import Foundation
import SwiftData

// MARK: - SwiftData bridge / snapshot service

@MainActor
enum LedgerDataService {
    // MARK: - Load

    static func loadTables(from context: ModelContext,
                           profileID: String) throws -> [String: [[String: Any]]] {
        let target = profileID
        let accounts = try context.fetch(FetchDescriptor<AccountModel>(
            predicate: #Predicate { $0.profileID == target }
        )).sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.id < $1.id
        }
        let categories = try context.fetch(FetchDescriptor<CategoryModel>(
            predicate: #Predicate { $0.profileID == target }
        )).sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.id < $1.id
        }
        let rules = try context.fetch(FetchDescriptor<CategoryRuleModel>(
            predicate: #Predicate { $0.profileID == target }
        )).sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.id < $1.id
        }
        let budgets = try context.fetch(FetchDescriptor<BudgetModel>(
            predicate: #Predicate { $0.profileID == target }
        )).sorted {
            if $0.period != $1.period { return $0.period > $1.period }
            if $0.categoryId != $1.categoryId { return $0.categoryId < $1.categoryId }
            return $0.id < $1.id
        }
        let loans = try context.fetch(FetchDescriptor<EmiModel>(
            predicate: #Predicate { $0.profileID == target }
        )).sorted {
            if $0.name != $1.name { return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return $0.id < $1.id
        }
        let investments = try context.fetch(FetchDescriptor<InvestmentModel>(
            predicate: #Predicate { $0.profileID == target }
        )).sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id < $1.id
        }
        let recurring = try context.fetch(FetchDescriptor<RecurringModel>(
            predicate: #Predicate { $0.profileID == target }
        )).sorted {
            if $0.title != $1.title { return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            return $0.id < $1.id
        }
        let transactions = try context.fetch(FetchDescriptor<TransactionModel>(
            predicate: #Predicate { $0.profileID == target }
        )).sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id < $1.id
        }

        // Keep tombstones (deletedAt) in exported/merged state so soft deletes
        // propagate between devices and dependent rows stay valid. UI views
        // filter tombstones through LedgerStore.rows and @Query filters.
        var categoryNames: [String: String] = [:]
        for category in categories where categoryNames[category.id] == nil {
            categoryNames[category.id] = category.name
        }

        return [
            "transactions": transactions.map { transactionRow($0, categoryNames: categoryNames) },
            "accounts": accounts.map(accountRow),
            "categories": categories.map(categoryRow),
            "categoryRules": rules.map(ruleRow),
            "budgets": budgets.map(budgetRow),
            "emis": loans.map(loanRow),
            "investments": investments.map(investmentRow),
            "recurring": recurring.map(recurringRow),
        ]
    }

    // MARK: - Export / import

    static func exportSnapshot(from context: ModelContext, profileID: String,
                               passphrase: String) throws -> Data {
        try migrateLocalDataIfNeeded(in: context)
        let tables = try loadTables(from: context, profileID: profileID)
        return try LedgerSnapshot.encrypt(tables: tables, profileID: profileID,
                                          passphrase: passphrase)
    }

    /// Export variant that runs PBKDF2 off the main actor for UI callers.
    static func exportSnapshotAsync(from context: ModelContext, profileID: String,
                                    passphrase: String) async throws -> Data {
        try migrateLocalDataIfNeeded(in: context)
        let tables = try loadTables(from: context, profileID: profileID)
        return try await LedgerSnapshot.encryptAsync(tables: tables, profileID: profileID,
                                                     passphrase: passphrase)
    }

    static func importSnapshot(into context: ModelContext, profileID: String,
                               data: Data, passphrase: String,
                               allowProfileMismatch: Bool = false) throws -> [String: Int] {
        let payload = try LedgerSnapshot.decryptPayload(data: data, passphrase: passphrase)
        return try importPayload(payload, into: context, profileID: profileID,
                                 allowProfileMismatch: allowProfileMismatch)
    }

    /// Import variant that runs PBKDF2 off the main actor for UI callers.
    static func importSnapshotAsync(into context: ModelContext, profileID: String,
                                    data: Data, passphrase: String,
                                    allowProfileMismatch: Bool = false) async throws -> [String: Int] {
        let payload = try await LedgerSnapshot.decryptPayloadAsync(data: data, passphrase: passphrase)
        return try importPayload(payload, into: context, profileID: profileID,
                                 allowProfileMismatch: allowProfileMismatch)
    }

    private static func importPayload(_ payload: LedgerSnapshot.Payload,
                                      into context: ModelContext, profileID: String,
                                      allowProfileMismatch: Bool) throws -> [String: Int] {
        if let sourceProfileID = payload.profileID,
           sourceProfileID != profileID,
           !allowProfileMismatch {
            throw LedgerSnapshotError.profileMismatch
        }
        try migrateLocalDataIfNeeded(in: context)
        let rawExisting = try loadTables(from: context, profileID: profileID)
        let existing = try LedgerStateValidator.normalizeState(rawExisting)
        let result = try LedgerSnapshot.merge(
            existing: existing,
            incoming: payload.tables,
            sourceProfileID: payload.profileID,
            targetProfileID: profileID
        )
        try persist(tables: result.tables, previous: existing, into: context, profileID: profileID)
        return result.counts
    }

    // MARK: - Validated insert (iPhone receipts)

    /// Saves a new transaction only if it passes ledger validation. Only the
    /// new row and the records it references are checked, so an unrelated
    /// older problem does not stop new entries.
    static func insertValidated(_ transaction: TransactionModel, into context: ModelContext) throws {
        let target = transaction.profileID
        let tables = try loadTables(from: context, profileID: target)
        let references: Set<String> = [transaction.accountId, transaction.categoryId ?? ""]
        var state = Dictionary(uniqueKeysWithValues: LedgerSchema.tables.map { ($0, [[String: Any]]()) })
        for table in ["accounts", "categories"] {
            state[table] = (tables[table] ?? []).filter { references.contains(string($0, "id")) }
        }
        state["transactions"] = [transactionRow(transaction, categoryNames: [:])]
        _ = try LedgerStateValidator.normalizeState(state)
        context.insert(transaction)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    // MARK: - Persist diff

    static func persist(tables: [String: [[String: Any]]],
                        previous: [String: [[String: Any]]],
                        into context: ModelContext,
                        profileID: String) throws {
        do {
            try persistChanges(tables: tables, previous: previous,
                               into: context, profileID: profileID)
        } catch {
            // Any fetch/apply failure before the final save must leave the
            // context as it was before this import/mutation began.
            if context.hasChanges { context.rollback() }
            throw error
        }
    }

    private static func persistChanges(tables: [String: [[String: Any]]],
                                       previous: [String: [[String: Any]]],
                                       into context: ModelContext,
                                       profileID: String) throws {
        let target = profileID

        // Accounts
        if canonicalTable(tables["accounts"] ?? []) != canonicalTable(previous["accounts"] ?? []) {
            let models = try context.fetch(FetchDescriptor<AccountModel>(
                predicate: #Predicate { $0.profileID == target }
            ))
            try syncTable(
                table: "accounts", oldRows: previous["accounts"] ?? [],
                newRows: tables["accounts"] ?? [], models: models,
                id: { $0.id },
                apply: { applyAccountRow($1, to: $0) },
                insert: { row in
                    let model = AccountModel(
                        id: string(row, "id"), name: string(row, "name"),
                        type: string(row, "type"), currency: string(row, "currency"),
                        openingBalance: decimal(row, "openingBalance"),
                        openingDate: dateValue(row, "openingDate"),
                        profileID: target
                    )
                    applyAccountRow(row, to: model)
                    return model
                },
                context: context
            )
        }

        // Categories
        if canonicalTable(tables["categories"] ?? []) != canonicalTable(previous["categories"] ?? []) {
            let models = try context.fetch(FetchDescriptor<CategoryModel>(
                predicate: #Predicate { $0.profileID == target }
            ))
            try syncTable(
                table: "categories", oldRows: previous["categories"] ?? [],
                newRows: tables["categories"] ?? [], models: models,
                id: { $0.id },
                apply: { applyCategoryRow($1, to: $0) },
                insert: { row in
                    let model = CategoryModel(
                        id: string(row, "id"), name: string(row, "name"),
                        type: string(row, "type"), profileID: target
                    )
                    applyCategoryRow(row, to: model)
                    return model
                },
                context: context
            )
        }

        // Category rules
        if canonicalTable(tables["categoryRules"] ?? []) != canonicalTable(previous["categoryRules"] ?? []) {
            let models = try context.fetch(FetchDescriptor<CategoryRuleModel>(
                predicate: #Predicate { $0.profileID == target }
            ))
            try syncTable(
                table: "categoryRules", oldRows: previous["categoryRules"] ?? [],
                newRows: tables["categoryRules"] ?? [], models: models,
                id: { $0.id },
                apply: { applyRuleRow($1, to: $0) },
                insert: { row in
                    let model = CategoryRuleModel(
                        id: string(row, "id"), pattern: string(row, "pattern"),
                        matchType: string(row, "matchType"),
                        categoryId: string(row, "categoryId"), profileID: target
                    )
                    applyRuleRow(row, to: model)
                    return model
                },
                context: context
            )
        }

        // Budgets
        if canonicalTable(tables["budgets"] ?? []) != canonicalTable(previous["budgets"] ?? []) {
            let models = try context.fetch(FetchDescriptor<BudgetModel>(
                predicate: #Predicate { $0.profileID == target }
            ))
            try syncTable(
                table: "budgets", oldRows: previous["budgets"] ?? [],
                newRows: tables["budgets"] ?? [], models: models,
                id: { $0.id },
                apply: { applyBudgetRow($1, to: $0) },
                insert: { row in
                    let model = BudgetModel(
                        id: string(row, "id"), period: string(row, "period"),
                        categoryId: optionalString(row, "categoryId") ?? "",
                        amount: decimal(row, "amount"), profileID: target
                    )
                    applyBudgetRow(row, to: model)
                    return model
                },
                context: context
            )
        }

        // Loans / EMIs
        if canonicalTable(tables["emis"] ?? []) != canonicalTable(previous["emis"] ?? []) {
            let models = try context.fetch(FetchDescriptor<EmiModel>(
                predicate: #Predicate { $0.profileID == target }
            ))
            try syncTable(
                table: "emis", oldRows: previous["emis"] ?? [],
                newRows: tables["emis"] ?? [], models: models,
                id: { $0.id },
                apply: { applyLoanRow($1, to: $0) },
                insert: { row in
                    let model = EmiModel(
                        id: string(row, "id"), name: string(row, "name"),
                        lender: string(row, "lender"), emi: decimal(row, "emi"),
                        balance: decimal(row, "balance"), dueDay: int(row, "dueDay"),
                        rate: double(row, "rate"), original: decimal(row, "original"),
                        tenureMonths: int(row, "tenureMonths"),
                        accountId: string(row, "accountId"), profileID: target
                    )
                    applyLoanRow(row, to: model)
                    return model
                },
                context: context
            )
        }

        // Investments
        if canonicalTable(tables["investments"] ?? []) != canonicalTable(previous["investments"] ?? []) {
            let models = try context.fetch(FetchDescriptor<InvestmentModel>(
                predicate: #Predicate { $0.profileID == target }
            ))
            try syncTable(
                table: "investments", oldRows: previous["investments"] ?? [],
                newRows: tables["investments"] ?? [], models: models,
                id: { $0.id },
                apply: { applyInvestmentRow($1, to: $0) },
                insert: { row in
                    let model = InvestmentModel(
                        id: string(row, "id"), type: string(row, "type"),
                        title: string(row, "title"), name: string(row, "name"),
                        category: string(row, "category"), kind: string(row, "kind"),
                        units: double(row, "units"), cost: decimal(row, "cost"),
                        value: decimal(row, "value"), amount: decimal(row, "amount"),
                        date: dateValue(row, "date"), updated: string(row, "updated"),
                        accountId: string(row, "accountId"), profileID: target
                    )
                    applyInvestmentRow(row, to: model)
                    return model
                },
                context: context
            )
        }

        // Recurring
        if canonicalTable(tables["recurring"] ?? []) != canonicalTable(previous["recurring"] ?? []) {
            let models = try context.fetch(FetchDescriptor<RecurringModel>(
                predicate: #Predicate { $0.profileID == target }
            ))
            try syncTable(
                table: "recurring", oldRows: previous["recurring"] ?? [],
                newRows: tables["recurring"] ?? [], models: models,
                id: { $0.id },
                apply: { applyRecurringRow($1, to: $0) },
                insert: { row in
                    let model = RecurringModel(
                        id: string(row, "id"), title: string(row, "title"),
                        type: string(row, "type"), categoryId: string(row, "categoryId"),
                        accountId: string(row, "accountId"), amount: decimal(row, "amount"),
                        frequency: string(row, "frequency"), interval: int(row, "interval"),
                        dueDay: int(row, "dueDay"), startDate: dateValue(row, "startDate"),
                        profileID: target
                    )
                    applyRecurringRow(row, to: model)
                    return model
                },
                context: context
            )
        }

        // Transactions
        if canonicalTable(tables["transactions"] ?? []) != canonicalTable(previous["transactions"] ?? []) {
            let models = try context.fetch(FetchDescriptor<TransactionModel>(
                predicate: #Predicate { $0.profileID == target }
            ))
            try syncTable(
                table: "transactions", oldRows: previous["transactions"] ?? [],
                newRows: tables["transactions"] ?? [], models: models,
                id: { $0.id },
                apply: { applyTransactionRow($1, to: $0) },
                insert: { row in
                    let model = TransactionModel(
                        id: string(row, "id"), type: string(row, "type"),
                        title: string(row, "title"), note: string(row, "note"),
                        amount: decimal(row, "amount"), date: dateValue(row, "date"),
                        currency: string(row, "currency"),
                        accountId: string(row, "accountId"),
                        createdAt: string(row, "createdAt"), updatedAt: string(row, "updatedAt"),
                        profileID: target
                    )
                    applyTransactionRow(row, to: model)
                    return model
                },
                context: context
            )
        }

        do {
            try context.save()
        } catch {
            context.rollback()
            throw LedgerStateError.message("Could not save ledger data: \(error.localizedDescription)")
        }
    }

    private static func ns(_ value: Any?) -> Any {
        if let value { return value }
        return NSNull()
    }

    private static func syncTable<M: PersistentModel>(
        table: String,
        oldRows: [[String: Any]],
        newRows: [[String: Any]],
        models: [M],
        id: (M) -> String,
        apply: (M, [String: Any]) -> Void,
        insert: ([String: Any]) -> M,
        context: ModelContext
    ) throws {
        var existingByID: [String: M] = [:]
        for model in models { existingByID[id(model)] = model }
        var oldByID: [String: [String: Any]] = [:]
        for row in oldRows {
            if let rowID = row["id"] as? String { oldByID[rowID] = row }
        }
        var newIDs = Set<String>()
        for row in newRows {
            guard let rowID = row["id"] as? String else { continue }
            newIDs.insert(rowID)
            let newCanonical = canonicalRow(row)
            if let existing = existingByID[rowID] {
                let oldCanonical = oldByID[rowID].map(canonicalRow) ?? ""
                if oldCanonical != newCanonical {
                    apply(existing, row)
                    setSyncDate(existing, from: row)
                }
            } else {
                let model = insert(row)
                context.insert(model)
                setSyncDate(model, from: row)
            }
        }
        for (existingID, model) in existingByID where !newIDs.contains(existingID) {
            context.delete(model)
        }
    }

    private static func setSyncDate<M: PersistentModel>(_ model: M, from row: [String: Any]) {
        let updatedAt = (row["updatedAt"] as? String)
            .flatMap { LedgerDate.timestamp(from: $0) } ?? .now
        switch model {
        case let transaction as TransactionModel:
            transaction.syncUpdatedAt = updatedAt
        case let account as AccountModel:
            account.syncUpdatedAt = updatedAt
        case let category as CategoryModel:
            category.syncUpdatedAt = updatedAt
        case let rule as CategoryRuleModel:
            rule.syncUpdatedAt = updatedAt
        case let budget as BudgetModel:
            budget.syncUpdatedAt = updatedAt
        case let loan as EmiModel:
            loan.syncUpdatedAt = updatedAt
        case let investment as InvestmentModel:
            investment.syncUpdatedAt = updatedAt
        case let recurring as RecurringModel:
            recurring.syncUpdatedAt = updatedAt
        default:
            break
        }
    }

    // MARK: - Legacy migration

    /// Assigns pre-isolation rows (empty profileID) to the oldest profile,
    /// removes duplicate copies, seeds default categories once per profile,
    /// and repairs rows so they can be exported/validated.
    /// While iCloud sync is on, an entry can arrive before its category, so
    /// pass `dataMayBePartial` to leave entries with an unknown category alone.
    static func migrateLocalDataIfNeeded(
        in context: ModelContext, dataMayBePartial: Bool = LedgerCloudSync.isActive
    ) throws {
        let allProfiles = try removeDuplicateProfiles(in: context)
        let mergedProfiles = mergeTargets(allProfiles)
        let profiles = allProfiles.filter { mergedProfiles[$0.id] == nil }.sorted { lhs, rhs in
            let leftDate = LedgerDate.timestamp(from: lhs.createdAt)
            let rightDate = LedgerDate.timestamp(from: rhs.createdAt)
            switch (leftDate, rightDate) {
            case let (left?, right?):
                let leftDay = LedgerDate.startOfDay(from: left)
                let rightDay = LedgerDate.startOfDay(from: right)
                if leftDay != rightDay { return leftDay < rightDay }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                break
            }
            if lhs.syncUpdatedAt != rhs.syncUpdatedAt {
                return lhs.syncUpdatedAt < rhs.syncUpdatedAt
            }
            return lhs.id < rhs.id
        }
        guard !profiles.isEmpty else { return }

        do {
            let target = profiles[0].id
            var changed = context.hasChanges
            try prepareRows(TransactionModel.self, defaultProfileID: target, mergedProfiles: mergedProfiles, changed: &changed, in: context)
            try prepareRows(AccountModel.self, defaultProfileID: target, mergedProfiles: mergedProfiles, changed: &changed, in: context)
            try prepareRows(CategoryModel.self, defaultProfileID: target, mergedProfiles: mergedProfiles, changed: &changed, in: context)
            try prepareRows(CategoryRuleModel.self, defaultProfileID: target, mergedProfiles: mergedProfiles, changed: &changed, in: context)
            try prepareRows(BudgetModel.self, defaultProfileID: target, mergedProfiles: mergedProfiles, changed: &changed, in: context)
            try prepareRows(EmiModel.self, defaultProfileID: target, mergedProfiles: mergedProfiles, changed: &changed, in: context)
            try prepareRows(InvestmentModel.self, defaultProfileID: target, mergedProfiles: mergedProfiles, changed: &changed, in: context)
            try prepareRows(RecurringModel.self, defaultProfileID: target, mergedProfiles: mergedProfiles, changed: &changed, in: context)

            for investment in try context.fetch(FetchDescriptor<InvestmentModel>())
            where !investment.migratedUpdated.isEmpty {
                if investment.investmentUpdated.isEmpty {
                    investment.investmentUpdated = investment.migratedUpdated
                }
                investment.migratedUpdated = ""
                changed = true
            }

            var seeded = false
            var profilesToMark: [String] = []
            for profile in profiles {
                if LedgerModelContainer.hasSeededDefaultCategories(for: profile.id) { continue }
                let profileID = profile.id
                let existing = try context.fetch(FetchDescriptor<CategoryModel>(
                    predicate: #Predicate { $0.profileID == profileID }
                ))
                if existing.isEmpty {
                    if try LedgerModelContainer.ensureDefaultCategories(for: profile.id, in: context) {
                        seeded = true
                    }
                }
                profilesToMark.append(profile.id)
            }

            for profile in profiles {
                let tables = try loadTables(from: context, profileID: profile.id)
                try persistChanges(tables: LedgerStateReconciler.reconcile(tables), previous: tables,
                                   into: context, profileID: profile.id)
            }

            var repaired = false
            for profile in profiles {
                let profileID = profile.id
                let categories = try context.fetch(FetchDescriptor<CategoryModel>(
                    predicate: #Predicate { $0.profileID == profileID }
                ))
                var categoriesByID: [String: CategoryModel] = [:]
                var categoriesByType: [String: [CategoryModel]] = [:]
                for category in categories {
                    categoriesByID[category.id] = category
                    if (category.deletedAt ?? "").isEmpty {
                        categoriesByType[category.type, default: []].append(category)
                    }
                }
                let transactions = try context.fetch(FetchDescriptor<TransactionModel>(
                    predicate: #Predicate { $0.profileID == profileID }
                ))
                // Tombstones are not validated; repairing one would only bump
                // its timestamp.
                for transaction in transactions where (transaction.deletedAt ?? "").isEmpty {
                    guard let expectedType = categoryType(forTransactionType: transaction.type) else { continue }
                    if let categoryID = transaction.categoryId,
                       let category = categoriesByID[categoryID],
                       category.type == expectedType {
                        continue
                    }
                    if dataMayBePartial, let categoryID = transaction.categoryId, !categoryID.isEmpty,
                       categoriesByID[categoryID] == nil {
                        continue
                    }
                    let category = try fallbackCategory(
                        type: expectedType,
                        profileID: profile.id,
                        existingByID: categoriesByID,
                        byType: &categoriesByType,
                        context: context
                    )
                    transaction.categoryId = category.id
                    let now = Date()
                    transaction.updatedAt = LedgerDate.timestampString(from: now)
                    transaction.syncUpdatedAt = now
                    repaired = true
                }
            }

            if changed || seeded || repaired {
                try context.save()
            }
            for profileID in profilesToMark {
                LedgerModelContainer.markDefaultCategoriesSeeded(for: profileID)
            }
        } catch {
            if context.hasChanges { context.rollback() }
            throw error
        }
    }

    // MARK: - Duplicate copies

    /// Keeps one copy of each profile ID and returns the remaining profiles.
    private static func removeDuplicateProfiles(in context: ModelContext) throws -> [ProfileModel] {
        var kept: [String: ProfileModel] = [:]
        for profile in try context.fetch(FetchDescriptor<ProfileModel>()) {
            guard let other = kept[profile.id] else {
                kept[profile.id] = profile
                continue
            }
            let wins = profile.updatedAt != other.updatedAt
                ? profile.updatedAt > other.updatedAt
                : profile.generation.uuidString > other.generation.uuidString
            context.delete(wins ? other : profile)
            if wins { kept[profile.id] = profile }
        }
        return Array(kept.values)
    }

    /// Maps each combined profile to the profile that now holds its rows.
    private static func mergeTargets(_ profiles: [ProfileModel]) -> [String: String] {
        let next = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0.mergedIntoProfileID) })
            .filter { !$0.value.isEmpty }
        var targets: [String: String] = [:]
        for id in next.keys {
            var visited: Set<String> = [id]
            var target = id
            while let following = next[target], visited.insert(following).inserted { target = following }
            if next[target] == nil { targets[id] = target }
        }
        return targets
    }

    /// Moves rows to the right profile and keeps one copy of each row ID. The
    /// newest copy wins, then a deletion, then the larger generation, so every
    /// device keeps the same one.
    private static func prepareRows<M: LedgerRowModel>(
        _ type: M.Type, defaultProfileID: String, mergedProfiles: [String: String],
        changed: inout Bool, in context: ModelContext
    ) throws {
        func rank(_ row: M) -> (Date, Int, String) {
            (row.changedAt, (row.deletedAt ?? "").isEmpty ? 0 : 1, row.generation.uuidString)
        }
        var kept: [String: M] = [:]
        for row in try context.fetch(FetchDescriptor<M>()) {
            let owner = row.profileID.isEmpty ? defaultProfileID : (mergedProfiles[row.profileID] ?? row.profileID)
            if owner != row.profileID {
                row.profileID = owner
                changed = true
            }
            let key = owner + "\u{0}" + row.id
            guard let other = kept[key] else {
                kept[key] = row
                continue
            }
            let wins = rank(row) > rank(other)
            context.delete(wins ? other : row)
            if wins { kept[key] = row }
            changed = true
        }
    }

    /// Combines profiles that have the same username. Call this only after the
    /// person has shown they can open every one of them.
    static func mergeProfiles(_ profiles: [ProfileModel], in context: ModelContext) throws -> ProfileModel {
        let ordered = profiles.sorted {
            let left = LedgerDate.timestamp(from: $0.createdAt) ?? .distantFuture
            let right = LedgerDate.timestamp(from: $1.createdAt) ?? .distantFuture
            return left != right ? left < right : $0.id < $1.id
        }
        guard let target = ordered.first else {
            throw LedgerStateError.message("There is no profile to open.")
        }
        guard ordered.count > 1 else { return target }
        // Never drop a password: use the newest one that is set.
        let protected = ordered.filter { !$0.passwordHash.isEmpty }
        if let newest = protected.max(by: { $0.updatedAt < $1.updatedAt }) {
            target.passwordHash = newest.passwordHash
        }
        let now = Date()
        target.updatedAt = now
        for profile in ordered.dropFirst() {
            profile.mergedIntoProfileID = target.id
            profile.updatedAt = now
        }
        try migrateLocalDataIfNeeded(in: context)
        return target
    }

    private static func categoryType(forTransactionType type: String) -> String? {
        switch type {
        case "income": return "income"
        case "investment": return "investment"
        case "expense", "emi", "refund": return "expense"
        default: return nil
        }
    }

    private static func fallbackCategory(type: String, profileID: String,
                                         existingByID: [String: CategoryModel],
                                         byType: inout [String: [CategoryModel]],
                                         context: ModelContext) throws -> CategoryModel {
        let candidates = (byType[type] ?? []).sorted {
            if $0.archived != $1.archived { return !$0.archived }
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.id < $1.id
        }
        let preferredID: String
        let preferredName: String
        switch type {
        case "income":
            preferredID = "default-other-income"; preferredName = "Other Income"
        case "investment":
            preferredID = "default-investments"; preferredName = "Investments"
        default:
            preferredID = "default-other-expense"; preferredName = "Other Expense"
        }
        if let preferred = candidates.first(where: { $0.id == preferredID || $0.name == preferredName }) {
            return preferred
        }
        if let first = candidates.first {
            return first
        }
        let id = existingByID[preferredID] == nil ? preferredID : UUID().uuidString.lowercased()
        let maxSort = (byType.values.flatMap { $0 }.map(\.sortOrder).max() ?? -1) + 1
        let created = CategoryModel(
            id: id, name: preferredName, type: type,
            sortOrder: maxSort, profileID: profileID
        )
        context.insert(created)
        byType[type, default: []].append(created)
        return created
    }

    // MARK: - Row builders

    private static func transactionRow(_ model: TransactionModel,
                                       categoryNames: [String: String]) -> [String: Any] {
        let categoryName: String
        if let categoryID = model.categoryId, let name = categoryNames[categoryID] {
            categoryName = name
        } else if model.type == "adjustment" {
            categoryName = "Adjustment"
        } else {
            categoryName = ""
        }
        return [
            "id": model.id,
            "type": model.type,
            "title": model.title,
            "category": categoryName,
            "amount": NSDecimalNumber(decimal: model.amount),
            "date": LedgerDate.string(from: model.date),
            "note": model.note,
            "loanId": ns(model.loanId),
            "accountId": model.accountId,
            "transferToAccountId": ns(model.transferToAccountId),
            "transferId": ns(model.transferId),
            "relatedTransactionId": ns(model.relatedTransactionId),
            "categoryId": ns(model.categoryId),
            "currency": model.currency,
            "subcategory": ns(model.subcategory),
            "payee": ns(model.payee),
            "referenceId": ns(model.referenceId),
            "tags": model.tags,
            "paymentMethod": ns(model.paymentMethod),
            "attachment": ns(model.attachment),
            "time": ns(model.time),
            "timezone": ns(model.timezone),
            "createdAt": model.createdAt,
            "updatedAt": model.updatedAt,
            "source": ns(model.source),
            "deletedAt": ns(model.deletedAt),
            "principalAmount": ns(model.principalAmount.map { NSDecimalNumber(decimal: $0) }),
            "interestAmount": ns(model.interestAmount.map { NSDecimalNumber(decimal: $0) }),
        ]
    }

    private static func accountRow(_ model: AccountModel) -> [String: Any] {
        [
            "id": model.id,
            "name": model.name,
            "type": normalizedAccountType(model.type),
            "currency": model.currency,
            "openingBalance": NSDecimalNumber(decimal: model.openingBalance),
            "openingDate": LedgerDate.string(from: model.openingDate),
            "includeInNetWorth": model.includeInNetWorth,
            "archived": model.archived,
            "sortOrder": Int(model.sortOrder),
            "updatedAt": LedgerDate.timestampString(from: model.syncUpdatedAt),
            "deletedAt": ns(model.deletedAt),
        ]
    }

    private static func categoryRow(_ model: CategoryModel) -> [String: Any] {
        [
            "id": model.id,
            "name": model.name,
            "type": model.type,
            "archived": model.archived,
            "sortOrder": Int(model.sortOrder),
            "updatedAt": LedgerDate.timestampString(from: model.syncUpdatedAt),
            "deletedAt": ns(model.deletedAt),
        ]
    }

    private static func ruleRow(_ model: CategoryRuleModel) -> [String: Any] {
        [
            "id": model.id,
            "pattern": model.pattern,
            "matchType": model.matchType,
            "categoryId": model.categoryId,
            "priority": model.priority,
            "enabled": model.enabled,
            "updatedAt": LedgerDate.timestampString(from: model.syncUpdatedAt),
            "deletedAt": ns(model.deletedAt),
        ]
    }

    private static func budgetRow(_ model: BudgetModel) -> [String: Any] {
        [
            "id": model.id,
            "period": model.period,
            "categoryId": model.categoryId.isEmpty ? NSNull() : model.categoryId,
            "amount": NSDecimalNumber(decimal: model.amount),
            "rollover": model.rollover,
            "alertThresholds": model.alertThresholds,
            "updatedAt": LedgerDate.timestampString(from: model.syncUpdatedAt),
            "deletedAt": ns(model.deletedAt),
        ]
    }

    private static func loanRow(_ model: EmiModel) -> [String: Any] {
        [
            "id": model.id,
            "name": model.name,
            "lender": model.lender,
            "emi": NSDecimalNumber(decimal: model.emi),
            "balance": NSDecimalNumber(decimal: model.balance),
            "dueDay": model.dueDay,
            "rate": model.rate,
            "original": NSDecimalNumber(decimal: model.original),
            "tenureMonths": model.tenureMonths,
            "accountId": model.accountId,
            "updatedAt": LedgerDate.timestampString(from: model.syncUpdatedAt),
            "deletedAt": ns(model.deletedAt),
        ]
    }

    private static func investmentRow(_ model: InvestmentModel) -> [String: Any] {
        [
            "id": model.id,
            "type": model.type,
            "title": model.title,
            "name": model.name,
            "category": model.category,
            "kind": model.kind,
            "units": model.units,
            "cost": NSDecimalNumber(decimal: model.cost),
            "value": NSDecimalNumber(decimal: model.value),
            "amount": NSDecimalNumber(decimal: model.amount),
            "date": LedgerDate.string(from: model.date),
            "updated": model.investmentUpdated,
            "note": ns(model.note),
            "accountId": model.accountId,
            "transferId": ns(model.transferId),
            "updatedAt": LedgerDate.timestampString(from: model.syncUpdatedAt),
            "deletedAt": ns(model.deletedAt),
        ]
    }

    private static func recurringRow(_ model: RecurringModel) -> [String: Any] {
        [
            "id": model.id,
            "title": model.title,
            "type": model.type,
            "categoryId": model.categoryId,
            "accountId": model.accountId,
            "amount": NSDecimalNumber(decimal: model.amount),
            "frequency": model.frequency,
            "interval": model.interval,
            "dueDay": model.dueDay,
            "startDate": LedgerDate.string(from: model.startDate),
            "endDate": ns(model.endDate.map { LedgerDate.string(from: $0) }),
            "enabled": model.enabled,
            "lastPostedDate": ns(model.lastPostedDate.map { LedgerDate.string(from: $0) }),
            "note": ns(model.note),
            "updatedAt": LedgerDate.timestampString(from: model.syncUpdatedAt),
            "deletedAt": ns(model.deletedAt),
        ]
    }

    private static func normalizedAccountType(_ raw: String) -> String {
        if LedgerSchema.validAccountTypes.contains(raw) { return raw }
        switch raw.lowercased() {
        case "cash": return "cash"
        case "bank", "savings": return "savings"
        case "current": return "current"
        case "credit card", "credit-card", "creditcard": return "credit-card"
        case "wallet": return "wallet"
        case "investment": return "investment"
        case "loan": return "loan"
        default: return "custom"
        }
    }

    // MARK: - Apply rows to models

    private static func applyTransactionRow(_ row: [String: Any], to model: TransactionModel) {
        model.type = string(row, "type")
        model.title = string(row, "title")
        model.note = string(row, "note")
        model.amount = decimal(row, "amount")
        model.date = dateValue(row, "date")
        model.currency = string(row, "currency")
        model.accountId = string(row, "accountId")
        model.categoryId = optionalString(row, "categoryId")
        model.subcategory = optionalString(row, "subcategory")
        model.payee = optionalString(row, "payee")
        model.referenceId = optionalString(row, "referenceId")
        model.tags = stringArray(row, "tags")
        model.paymentMethod = optionalString(row, "paymentMethod")
        model.attachment = optionalString(row, "attachment")
        model.time = optionalString(row, "time")
        model.timezone = optionalString(row, "timezone")
        model.createdAt = string(row, "createdAt")
        model.updatedAt = string(row, "updatedAt")
        model.source = optionalString(row, "source")
        model.deletedAt = optionalString(row, "deletedAt")
        model.principalAmount = optionalDecimal(row, "principalAmount")
        model.interestAmount = optionalDecimal(row, "interestAmount")
        model.loanId = optionalString(row, "loanId")
        model.transferId = optionalString(row, "transferId")
        model.transferToAccountId = optionalString(row, "transferToAccountId")
        model.relatedTransactionId = optionalString(row, "relatedTransactionId")
    }

    private static func applyAccountRow(_ row: [String: Any], to model: AccountModel) {
        model.name = string(row, "name")
        model.type = normalizedAccountType(string(row, "type"))
        model.currency = string(row, "currency")
        model.openingBalance = decimal(row, "openingBalance")
        model.openingDate = dateValue(row, "openingDate")
        model.includeInNetWorth = bool(row, "includeInNetWorth")
        model.archived = bool(row, "archived")
        model.sortOrder = Int64(int(row, "sortOrder"))
        model.deletedAt = optionalString(row, "deletedAt")
    }

    private static func applyCategoryRow(_ row: [String: Any], to model: CategoryModel) {
        model.name = string(row, "name")
        model.type = string(row, "type")
        model.archived = bool(row, "archived")
        model.sortOrder = Int64(int(row, "sortOrder"))
        model.deletedAt = optionalString(row, "deletedAt")
    }

    private static func applyRuleRow(_ row: [String: Any], to model: CategoryRuleModel) {
        model.pattern = string(row, "pattern")
        model.matchType = string(row, "matchType")
        model.categoryId = string(row, "categoryId")
        model.priority = int(row, "priority")
        model.enabled = bool(row, "enabled")
        model.deletedAt = optionalString(row, "deletedAt")
    }

    private static func applyBudgetRow(_ row: [String: Any], to model: BudgetModel) {
        model.period = string(row, "period")
        model.categoryId = optionalString(row, "categoryId") ?? ""
        model.amount = decimal(row, "amount")
        model.rollover = bool(row, "rollover")
        model.alertThresholds = intArray(row, "alertThresholds")
        model.deletedAt = optionalString(row, "deletedAt")
    }

    private static func applyLoanRow(_ row: [String: Any], to model: EmiModel) {
        model.name = string(row, "name")
        model.lender = string(row, "lender")
        model.emi = decimal(row, "emi")
        model.balance = decimal(row, "balance")
        model.dueDay = int(row, "dueDay")
        model.rate = double(row, "rate")
        model.original = decimal(row, "original")
        model.tenureMonths = int(row, "tenureMonths")
        model.accountId = string(row, "accountId")
        model.deletedAt = optionalString(row, "deletedAt")
    }

    private static func applyInvestmentRow(_ row: [String: Any], to model: InvestmentModel) {
        model.type = string(row, "type")
        model.title = string(row, "title")
        model.name = string(row, "name")
        model.category = string(row, "category")
        model.kind = string(row, "kind")
        model.units = double(row, "units")
        model.cost = decimal(row, "cost")
        model.value = decimal(row, "value")
        model.amount = decimal(row, "amount")
        model.date = dateValue(row, "date")
        model.investmentUpdated = string(row, "updated")
        model.note = optionalString(row, "note")
        model.accountId = string(row, "accountId")
        model.transferId = optionalString(row, "transferId")
        model.deletedAt = optionalString(row, "deletedAt")
    }

    private static func applyRecurringRow(_ row: [String: Any], to model: RecurringModel) {
        model.title = string(row, "title")
        model.type = string(row, "type")
        model.categoryId = string(row, "categoryId")
        model.accountId = string(row, "accountId")
        model.amount = decimal(row, "amount")
        model.frequency = string(row, "frequency")
        model.interval = int(row, "interval")
        model.dueDay = int(row, "dueDay")
        model.startDate = dateValue(row, "startDate")
        model.endDate = optionalDate(row, "endDate")
        model.enabled = bool(row, "enabled")
        model.lastPostedDate = optionalDate(row, "lastPostedDate")
        model.note = optionalString(row, "note")
        model.deletedAt = optionalString(row, "deletedAt")
    }

    // MARK: - Value extraction

    private static func string(_ row: [String: Any], _ key: String) -> String {
        (row[key] as? String) ?? ""
    }

    private static func optionalString(_ row: [String: Any], _ key: String) -> String? {
        guard let value = row[key], !(value is NSNull) else { return nil }
        return value as? String
    }

    private static func decimal(_ row: [String: Any], _ key: String) -> Decimal {
        LedgerStateValidator.decimalFromAny(row[key]) ?? 0
    }

    private static func optionalDecimal(_ row: [String: Any], _ key: String) -> Decimal? {
        guard let value = row[key], !(value is NSNull) else { return nil }
        return LedgerStateValidator.decimalFromAny(value)
    }

    private static func double(_ row: [String: Any], _ key: String) -> Double {
        LedgerStateValidator.doubleFromAny(row[key]) ?? 0
    }

    private static func int(_ row: [String: Any], _ key: String) -> Int {
        LedgerStateValidator.intFromAny(row[key]) ?? 0
    }

    private static func bool(_ row: [String: Any], _ key: String) -> Bool {
        guard let value = row[key], !(value is NSNull) else { return false }
        return (try? LedgerValue.bool(value)) ?? false
    }

    private static func intArray(_ row: [String: Any], _ key: String) -> [Int] {
        LedgerStateValidator.intArray(row[key])
    }

    private static func stringArray(_ row: [String: Any], _ key: String) -> [String] {
        LedgerStateValidator.stringArray(row[key])
    }

    private static func dateValue(_ row: [String: Any], _ key: String) -> Date {
        if let text = optionalString(row, key), let date = LedgerDate.date(from: text) {
            return date
        }
        return Date(timeIntervalSince1970: 0)
    }

    private static func optionalDate(_ row: [String: Any], _ key: String) -> Date? {
        guard let text = optionalString(row, key), !text.isEmpty else { return nil }
        return LedgerDate.date(from: text)
    }

    // MARK: - Canonical comparison

    private static func canonicalTable(_ rows: [[String: Any]]) -> String {
        let sorted = rows.sorted { lhs, rhs in
            (lhs["id"] as? String ?? "") < (rhs["id"] as? String ?? "")
        }
        return sorted.map(canonicalRow).joined(separator: "\n")
    }

    private static func canonicalRow(_ row: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return String(describing: row)
        }
        return text
    }
}
