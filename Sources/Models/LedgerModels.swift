import SwiftData
import Foundation

// CloudKit needs a default value or an optional type for every property and
// does not support unique attributes. `LedgerDataService` removes duplicates.

/// Fields shared by every ledger table.
protocol LedgerRowModel: PersistentModel where ID == String {
    var profileID: String { get set }
    var deletedAt: String? { get }
    var generation: UUID { get }
    /// When the row last changed, for choosing between two copies.
    var changedAt: Date { get }
    var syncUpdatedAt: Date { get }
}

extension LedgerRowModel {
    var changedAt: Date { syncUpdatedAt }
}

extension TransactionModel {
    var changedAt: Date { LedgerDate.timestamp(from: updatedAt) ?? syncUpdatedAt }
}

// MARK: - Profile

@Model
final class ProfileModel: LedgerProfile {
    var id: String = ""
    var fullName: String = ""
    var username: String = ""
    var usernameKey: String = ""
    var createdAt: String = ""
    var passwordHash: String = ""
    var generation: UUID = UUID()
    var updatedAt: Date = Date.now
    var syncUpdatedAt: Date = Date.now
    /// Set when this profile was combined into another one. The record stays
    /// so rows that arrive later from another device can follow it.
    var mergedIntoProfileID: String = ""

    init(id: String, fullName: String, username: String, usernameKey: String,
         createdAt: String, passwordHash: String, generation: UUID = UUID(), updatedAt: Date = .now, syncUpdatedAt: Date = .now) {
        self.id = id
        self.fullName = fullName
        self.username = username
        self.usernameKey = usernameKey
        self.createdAt = createdAt
        self.passwordHash = passwordHash
        self.generation = generation
        self.updatedAt = updatedAt
        self.syncUpdatedAt = syncUpdatedAt
    }
}

// MARK: - Transaction

@Model
final class TransactionModel: LedgerTransaction, LedgerRowModel {
    var id: String = ""
    var type: String = ""
    var title: String = ""
    var note: String = ""
    var amount: Decimal = 0
    var date: Date = Date.now
    var currency: String = ""
    var accountId: String = ""
    var categoryId: String?
    var subcategory: String?
    var payee: String?
    var tags: [String] = []
    var paymentMethod: String?
    var attachment: String?
    var time: String?
    var timezone: String?
    var createdAt: String = ""
    var updatedAt: String = ""
    var source: String?
    var deletedAt: String?
    /// Optional user-typed reference (bank, UPI or invoice number). Added in 1.5.0.
    var referenceId: String?
    var principalAmount: Decimal?
    var interestAmount: Decimal?
    var loanId: String?
    var transferId: String?
    var transferToAccountId: String?
    var relatedTransactionId: String?
    var generation: UUID = UUID()
    var syncUpdatedAt: Date = Date.now
    var profileID: String = ""

    init(id: String, type: String, title: String, note: String, amount: Decimal,
         date: Date, currency: String, accountId: String, categoryId: String? = nil,
         subcategory: String? = nil, payee: String? = nil, tags: [String] = [],
         paymentMethod: String? = nil, attachment: String? = nil, time: String? = nil,
         timezone: String? = nil, createdAt: String, updatedAt: String, source: String? = nil,
         deletedAt: String? = nil, referenceId: String? = nil, principalAmount: Decimal? = nil, interestAmount: Decimal? = nil,
         loanId: String? = nil, transferId: String? = nil,
         transferToAccountId: String? = nil, relatedTransactionId: String? = nil,
         generation: UUID = UUID(), syncUpdatedAt: Date = .now, profileID: String = "") {
        self.id = id
        self.type = type
        self.title = title
        self.note = note
        self.amount = amount
        self.date = date
        self.currency = currency
        self.accountId = accountId
        self.categoryId = categoryId
        self.subcategory = subcategory
        self.payee = payee
        self.tags = tags
        self.paymentMethod = paymentMethod
        self.attachment = attachment
        self.time = time
        self.timezone = timezone
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.source = source
        self.deletedAt = deletedAt
        self.referenceId = referenceId
        self.principalAmount = principalAmount
        self.interestAmount = interestAmount
        self.loanId = loanId
        self.transferId = transferId
        self.transferToAccountId = transferToAccountId
        self.relatedTransactionId = relatedTransactionId
        self.generation = generation
        self.syncUpdatedAt = syncUpdatedAt
        self.profileID = profileID
    }
}

// MARK: - Account

@Model
final class AccountModel: LedgerAccount, LedgerRowModel {
    var id: String = ""
    var name: String = ""
    var type: String = ""
    var currency: String = ""
    var openingBalance: Decimal = 0
    var openingDate: Date = Date.now
    var includeInNetWorth: Bool = true
    var archived: Bool = false
    var sortOrder: Int64 = 0
    var generation: UUID = UUID()
    var syncUpdatedAt: Date = Date.now
    var deletedAt: String?
    var profileID: String = ""

    init(id: String, name: String, type: String, currency: String, openingBalance: Decimal,
         openingDate: Date, includeInNetWorth: Bool = true, archived: Bool = false,
         sortOrder: Int64 = 0, generation: UUID = UUID(), syncUpdatedAt: Date = .now,
         profileID: String = "") {
        self.id = id
        self.name = name
        self.type = type
        self.currency = currency
        self.openingBalance = openingBalance
        self.openingDate = openingDate
        self.includeInNetWorth = includeInNetWorth
        self.archived = archived
        self.sortOrder = sortOrder
        self.generation = generation
        self.syncUpdatedAt = syncUpdatedAt
        self.profileID = profileID
    }
}

// MARK: - Category

@Model
final class CategoryModel: LedgerCategory, LedgerRowModel {
    var id: String = ""
    var name: String = ""
    var type: String = ""
    var archived: Bool = false
    var sortOrder: Int64 = 0
    var generation: UUID = UUID()
    var syncUpdatedAt: Date = Date.now
    var deletedAt: String?
    var profileID: String = ""

    init(id: String, name: String, type: String, archived: Bool = false,
         sortOrder: Int64 = 0, generation: UUID = UUID(), syncUpdatedAt: Date = .now,
         profileID: String = "") {
        self.id = id
        self.name = name
        self.type = type
        self.archived = archived
        self.sortOrder = sortOrder
        self.generation = generation
        self.syncUpdatedAt = syncUpdatedAt
        self.profileID = profileID
    }
}

// MARK: - CategoryRule

@Model
final class CategoryRuleModel: LedgerCategoryRule, LedgerRowModel {
    var id: String = ""
    var pattern: String = ""
    var matchType: String = ""
    var categoryId: String = ""
    var priority: Int = 0
    var enabled: Bool = true
    var generation: UUID = UUID()
    var syncUpdatedAt: Date = Date.now
    var deletedAt: String?
    var profileID: String = ""

    init(id: String, pattern: String, matchType: String, categoryId: String,
         priority: Int = 0, enabled: Bool = true, generation: UUID = UUID(),
         syncUpdatedAt: Date = .now, profileID: String = "") {
        self.id = id
        self.pattern = pattern
        self.matchType = matchType
        self.categoryId = categoryId
        self.priority = priority
        self.enabled = enabled
        self.generation = generation
        self.syncUpdatedAt = syncUpdatedAt
        self.profileID = profileID
    }
}

// MARK: - Budget

@Model
final class BudgetModel: LedgerBudget, LedgerRowModel {
    var id: String = ""
    var period: String = ""
    var categoryId: String = ""
    var amount: Decimal = 0
    var rollover: Bool = false
    var alertThresholds: [Int] = []
    var generation: UUID = UUID()
    var syncUpdatedAt: Date = Date.now
    var deletedAt: String?
    var profileID: String = ""

    init(id: String, period: String, categoryId: String, amount: Decimal,
         rollover: Bool = false, alertThresholds: [Int] = [], generation: UUID = UUID(),
         syncUpdatedAt: Date = .now, profileID: String = "") {
        self.id = id
        self.period = period
        self.categoryId = categoryId
        self.amount = amount
        self.rollover = rollover
        self.alertThresholds = alertThresholds
        self.generation = generation
        self.syncUpdatedAt = syncUpdatedAt
        self.profileID = profileID
    }
}

// MARK: - Emi

@Model
final class EmiModel: LedgerEmi, LedgerRowModel {
    var id: String = ""
    var name: String = ""
    var lender: String = ""
    var emi: Decimal = 0
    var balance: Decimal = 0
    var dueDay: Int = 0
    var rate: Double = 0
    var original: Decimal = 0
    var tenureMonths: Int = 0
    var accountId: String = ""
    var generation: UUID = UUID()
    var syncUpdatedAt: Date = Date.now
    var deletedAt: String?
    var profileID: String = ""

    init(id: String, name: String, lender: String, emi: Decimal, balance: Decimal,
         dueDay: Int, rate: Double, original: Decimal, tenureMonths: Int,
         accountId: String, generation: UUID = UUID(), syncUpdatedAt: Date = .now,
         profileID: String = "") {
        self.id = id
        self.name = name
        self.lender = lender
        self.emi = emi
        self.balance = balance
        self.dueDay = dueDay
        self.rate = rate
        self.original = original
        self.tenureMonths = tenureMonths
        self.accountId = accountId
        self.generation = generation
        self.syncUpdatedAt = syncUpdatedAt
        self.profileID = profileID
    }
}

// MARK: - Investment

@Model
final class InvestmentModel: LedgerInvestment, LedgerRowModel {
    var id: String = ""
    var type: String = ""
    var title: String = ""
    var name: String = ""
    var category: String = ""
    var kind: String = ""
    var units: Double = 0
    var cost: Decimal = 0
    var value: Decimal = 0
    var amount: Decimal = 0
    var date: Date = Date.now
    // SwiftData's generated persistence code crashes for a property named
    // `updated`; the snapshot row key remains `updated` for compatibility.
    // `originalName` lets stores created before the rename migrate in place.
    @Attribute(originalName: "updated") var investmentUpdated: String = ""
    // Stores written by the first 1.4.8 build used the new name without a
    // rename hint, so migration puts their value here instead.
    // `migrateLocalDataIfNeeded` moves it to `investmentUpdated`.
    @Attribute(originalName: "investmentUpdated") var migratedUpdated: String = ""
    var note: String?
    var accountId: String = ""
    var transferId: String?
    var generation: UUID = UUID()
    var syncUpdatedAt: Date = Date.now
    var deletedAt: String?
    var profileID: String = ""

    init(id: String, type: String, title: String, name: String, category: String,
         kind: String, units: Double, cost: Decimal, value: Decimal, amount: Decimal,
         date: Date, updated: String, note: String? = nil, accountId: String,
         transferId: String? = nil, generation: UUID = UUID(),
         syncUpdatedAt: Date = .now, profileID: String = "") {
        self.id = id
        self.type = type
        self.title = title
        self.name = name
        self.category = category
        self.kind = kind
        self.units = units
        self.cost = cost
        self.value = value
        self.amount = amount
        self.date = date
        self.investmentUpdated = updated
        self.note = note
        self.accountId = accountId
        self.transferId = transferId
        self.generation = generation
        self.syncUpdatedAt = syncUpdatedAt
        self.profileID = profileID
    }
}

// MARK: - Recurring

@Model
final class RecurringModel: LedgerRecurring, LedgerRowModel {
    var id: String = ""
    var title: String = ""
    var type: String = ""
    var categoryId: String = ""
    var accountId: String = ""
    var amount: Decimal = 0
    var frequency: String = ""
    var interval: Int = 0
    var dueDay: Int = 0
    var startDate: Date = Date.now
    var endDate: Date?
    var enabled: Bool = true
    var lastPostedDate: Date?
    var note: String?
    var generation: UUID = UUID()
    var syncUpdatedAt: Date = Date.now
    var deletedAt: String?
    var profileID: String = ""

    init(id: String, title: String, type: String, categoryId: String, accountId: String,
         amount: Decimal, frequency: String, interval: Int, dueDay: Int,
         startDate: Date, endDate: Date? = nil, enabled: Bool = true,
         lastPostedDate: Date? = nil, note: String? = nil,
         generation: UUID = UUID(), syncUpdatedAt: Date = .now,
         profileID: String = "") {
        self.id = id
        self.title = title
        self.type = type
        self.categoryId = categoryId
        self.accountId = accountId
        self.amount = amount
        self.frequency = frequency
        self.interval = interval
        self.dueDay = dueDay
        self.startDate = startDate
        self.endDate = endDate
        self.enabled = enabled
        self.lastPostedDate = lastPostedDate
        self.note = note
        self.generation = generation
        self.syncUpdatedAt = syncUpdatedAt
        self.profileID = profileID
    }
}

// MARK: - Model container helper

enum LedgerModelContainer {
    static var schema: Schema {
        Schema([
            ProfileModel.self,
            TransactionModel.self,
            AccountModel.self,
            CategoryModel.self,
            CategoryRuleModel.self,
            BudgetModel.self,
            EmiModel.self,
            InvestmentModel.self,
            RecurringModel.self,
        ])
    }

    private static var storeURL: URL {
        let storeDir = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/OfflineLedger", isDirectory: true)
        try? FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        return storeDir.appendingPathComponent("LedgerStore.store")
    }

    private static func modelConfiguration(
        _ database: ModelConfiguration.CloudKitDatabase
    ) -> ModelConfiguration {
        ModelConfiguration(schema: schema, url: storeURL, allowsSave: true, cloudKitDatabase: database)
    }

    @MainActor
    static func makeModelContainer() throws -> ModelContainer {
        LedgerCloudSync.isActive = false
        LedgerCloudSync.startError = nil
        if LedgerCloudSync.isSupportedBuild {
            do {
                try backUpStoreBeforeFirstSync()
                let container = try ModelContainer(for: schema, configurations: [
                    modelConfiguration(.private(LedgerCloudKit.containerIdentifier)),
                ])
                LedgerCloudSync.isActive = true
                return container
            } catch {
                // Keep the ledger usable on this device.
                LedgerCloudSync.startError = error.localizedDescription
            }
        }
        return try ModelContainer(for: schema, configurations: [modelConfiguration(.none)])
    }

    /// Keeps one copy of the ledger from before it was first synced, because
    /// iCloud removes synced data from a device that signs out.
    private static func backUpStoreBeforeFirstSync() throws {
        let files = FileManager.default
        let folder = storeURL.deletingLastPathComponent()
            .appendingPathComponent("Before iCloud sync", isDirectory: true)
        guard files.fileExists(atPath: storeURL.path), !files.fileExists(atPath: folder.path) else { return }
        let partial = folder.appendingPathExtension("partial")
        try? files.removeItem(at: partial)
        try files.createDirectory(at: partial, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] where files.fileExists(atPath: storeURL.path + suffix) {
            try files.copyItem(
                at: URL(fileURLWithPath: storeURL.path + suffix),
                to: partial.appendingPathComponent(storeURL.lastPathComponent + suffix)
            )
        }
        try files.moveItem(at: partial, to: folder)
    }

    /// In-memory container for local verification scripts and tests.
    @MainActor
    static func makeInMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// Seeds the default categories for one profile. Existing profiles without
    /// categories (including profiles created before per-profile isolation)
    /// receive their own copy instead of sharing global rows.
    @MainActor
    @discardableResult
    static func ensureDefaultCategories(for profileID: String, in context: ModelContext) throws -> Bool {
        guard !profileID.isEmpty else { return false }
        let target = profileID
        let existing = try context.fetch(FetchDescriptor<CategoryModel>(
            predicate: #Predicate { $0.profileID == target }
        ))
        guard existing.isEmpty else { return false }
        for (index, item) in defaultCategories.enumerated() {
            context.insert(CategoryModel(
                id: item.id,
                name: item.name,
                type: item.type,
                sortOrder: Int64(index),
                // Starter rows count as oldest, so a device that adds them
                // later cannot undo a rename or delete made on another one.
                syncUpdatedAt: Date(timeIntervalSince1970: 0),
                profileID: profileID
            ))
        }
        return true
    }

    private static let seededDefaultsKey = "ledger.defaultCategoriesSeededProfileIDs"

    static func markDefaultCategoriesSeeded(for profileID: String) {
        guard !profileID.isEmpty else { return }
        var ids = Set(UserDefaults.standard.stringArray(forKey: seededDefaultsKey) ?? [])
        guard ids.insert(profileID).inserted else { return }
        UserDefaults.standard.set(Array(ids).sorted(), forKey: seededDefaultsKey)
    }

    static func hasSeededDefaultCategories(for profileID: String) -> Bool {
        let ids = Set(UserDefaults.standard.stringArray(forKey: seededDefaultsKey) ?? [])
        return ids.contains(profileID)
    }

    /// Stable IDs let encrypted snapshots merge default categories across
    /// profiles instead of duplicating them under new random identifiers.
    private static let defaultCategories: [(id: String, name: String, type: String)] = [
        ("default-food-dining", "Food & Dining", "expense"),
        ("default-groceries", "Groceries", "expense"),
        ("default-transport", "Transport", "expense"),
        ("default-bills-utilities", "Bills & Utilities", "expense"),
        ("default-shopping", "Shopping", "expense"),
        ("default-health", "Health", "expense"),
        ("default-entertainment", "Entertainment", "expense"),
        ("default-other-expense", "Other Expense", "expense"),
        ("default-salary", "Salary", "income"),
        ("default-interest", "Interest", "income"),
        ("default-refund", "Refund", "income"),
        ("default-other-income", "Other Income", "income"),
    ]
}
