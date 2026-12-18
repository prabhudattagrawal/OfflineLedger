import CloudKit
import CryptoKit
import Foundation

// MARK: - CloudKit container identifier

enum LedgerCloudKit {
    static let containerIdentifier = "iCloud.com.malhuwan.offlineledger"
    static let database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
    static let container = CKContainer(identifier: containerIdentifier)

    /// Deterministic CloudKit record name that stays unique when two profiles
    /// independently use the same local row id (for example default categories).
    static func recordID(recordType: RecordType, profileID: String, modelID: String) -> CKRecord.ID {
        let digest = SHA256.hash(data: Data(
            "\(recordType.rawValue)\u{0}\(profileID)\u{0}\(modelID)".utf8
        ))
        let name = Data(digest).map { String(format: "%02x", $0) }.joined().prefix(32)
        return CKRecord.ID(recordName: String(name))
    }

    // MARK: - Record types

    enum RecordType: String, CaseIterable {
        case profile = "Profile"
        case transaction = "Transaction"
        case account = "Account"
        case category = "Category"
        case categoryRule = "CategoryRule"
        case budget = "Budget"
        case emi = "Emi"
        case investment = "Investment"
        case recurring = "Recurring"
    }
}

// MARK: - CloudKit record field names

enum LedgerCKField {
    // Common
    static let id = "id"
    static let modelID = "modelID"
    static let profileID = "profileID"
    static let generation = "generation"
    static let syncUpdatedAt = "syncUpdatedAt"

    // Profile
    static let fullName = "fullName"
    static let username = "username"
    static let usernameKey = "usernameKey"
    static let createdAt = "createdAt"
    static let passwordHash = "passwordHash"

    // Transaction
    static let type = "type"
    static let title = "title"
    static let note = "note"
    static let amount = "amount"
    static let date = "date"
    static let currency = "currency"
    static let accountId = "accountId"
    static let categoryId = "categoryId"
    static let subcategory = "subcategory"
    static let payee = "payee"
    static let tags = "tags"
    static let paymentMethod = "paymentMethod"
    static let attachment = "attachment"
    static let time = "time"
    static let timezone = "timezone"
    static let source = "source"
    static let deletedAt = "deletedAt"
    static let updatedAt = "updatedAt"
    static let principalAmount = "principalAmount"
    static let interestAmount = "interestAmount"
    static let loanId = "loanId"
    static let transferId = "transferId"
    static let transferToAccountId = "transferToAccountId"
    static let relatedTransactionId = "relatedTransactionId"

    // Account
    static let name = "name"
    static let openingBalance = "openingBalance"
    static let openingDate = "openingDate"
    static let includeInNetWorth = "includeInNetWorth"
    static let archived = "archived"
    static let sortOrder = "sortOrder"

    // Category
    // (inherits common fields)

    // CategoryRule
    static let pattern = "pattern"
    static let matchType = "matchType"
    static let priority = "priority"
    static let enabled = "enabled"

    // Budget
    static let period = "period"
    static let rollover = "rollover"
    static let alertThresholds = "alertThresholds"

    // Emi
    static let lender = "lender"
    static let emi = "emi"
    static let balance = "balance"
    static let emiDueDay = "dueDay"
    static let rate = "rate"
    static let original = "original"
    static let tenureMonths = "tenureMonths"

    // Investment
    static let investmentType = "investmentType"
    static let category = "category"
    static let units = "units"
    static let cost = "cost"
    static let value = "value"
    static let investmentUpdated = "investmentUpdated"

    // Recurring
    static let frequency = "frequency"
    static let interval = "interval"
    static let recurringDueDay = "dueDay"
    static let startDate = "startDate"
    static let endDate = "endDate"
    static let lastPostedDate = "lastPostedDate"
}

// MARK: - Record conversion helpers

extension LedgerCloudKit {
    /// Create a CKRecord from a ProfileModel.
    static func record(from profile: any LedgerProfile) -> CKRecord {
        let record = CKRecord(recordType: RecordType.profile.rawValue,
                              recordID: recordID(recordType: .profile, profileID: profile.id, modelID: profile.id))
        record[LedgerCKField.profileID] = profile.id as NSString
        record[LedgerCKField.modelID] = profile.id as NSString
        record[LedgerCKField.fullName] = profile.fullName as NSString
        record[LedgerCKField.username] = profile.username as NSString
        record[LedgerCKField.usernameKey] = profile.usernameKey as NSString
        record[LedgerCKField.createdAt] = profile.createdAt as NSString
        record[LedgerCKField.passwordHash] = profile.passwordHash as NSString
        record[LedgerCKField.generation] = profile.generation.uuidString as NSString
        record[LedgerCKField.syncUpdatedAt] = profile.syncUpdatedAt as NSDate
        return record
    }

    /// Create a CKRecord from a TransactionModel.
    static func record(from transaction: any LedgerTransaction) -> CKRecord {
        let record = CKRecord(recordType: RecordType.transaction.rawValue,
                              recordID: recordID(recordType: .transaction, profileID: transaction.profileID, modelID: transaction.id))
        record[LedgerCKField.profileID] = transaction.profileID as NSString
        record[LedgerCKField.modelID] = transaction.id as NSString
        record[LedgerCKField.type] = transaction.type as NSString
        record[LedgerCKField.title] = transaction.title as NSString
        record[LedgerCKField.note] = transaction.note as NSString
        record[LedgerCKField.amount] = NSDecimalNumber(decimal: transaction.amount)
        record[LedgerCKField.date] = transaction.date as NSDate
        record[LedgerCKField.currency] = transaction.currency as NSString
        record[LedgerCKField.accountId] = transaction.accountId as NSString
        record[LedgerCKField.categoryId] = (transaction.categoryId ?? "") as NSString
        record[LedgerCKField.subcategory] = (transaction.subcategory ?? "") as NSString
        record[LedgerCKField.payee] = (transaction.payee ?? "") as NSString
        record[LedgerCKField.tags] = transaction.tags as [NSString]
        record[LedgerCKField.paymentMethod] = (transaction.paymentMethod ?? "") as NSString
        record[LedgerCKField.attachment] = (transaction.attachment ?? "") as NSString
        record[LedgerCKField.time] = (transaction.time ?? "") as NSString
        record[LedgerCKField.timezone] = (transaction.timezone ?? "") as NSString
        record[LedgerCKField.createdAt] = transaction.createdAt as NSString
        record[LedgerCKField.updatedAt] = transaction.updatedAt as NSString
        record[LedgerCKField.source] = (transaction.source ?? "") as NSString
        record[LedgerCKField.deletedAt] = (transaction.deletedAt ?? "") as NSString
        if let principal = transaction.principalAmount {
            record[LedgerCKField.principalAmount] = NSDecimalNumber(decimal: principal)
        }
        if let interest = transaction.interestAmount {
            record[LedgerCKField.interestAmount] = NSDecimalNumber(decimal: interest)
        }
        record[LedgerCKField.loanId] = (transaction.loanId ?? "") as NSString
        record[LedgerCKField.transferId] = (transaction.transferId ?? "") as NSString
        record[LedgerCKField.transferToAccountId] = (transaction.transferToAccountId ?? "") as NSString
        record[LedgerCKField.relatedTransactionId] = (transaction.relatedTransactionId ?? "") as NSString
        record[LedgerCKField.generation] = transaction.generation.uuidString as NSString
        record[LedgerCKField.syncUpdatedAt] = transaction.syncUpdatedAt as NSDate
        return record
    }

    /// Create a CKRecord from an AccountModel.
    static func record(from account: any LedgerAccount) -> CKRecord {
        let record = CKRecord(recordType: RecordType.account.rawValue,
                              recordID: recordID(recordType: .account, profileID: account.profileID, modelID: account.id))
        record[LedgerCKField.profileID] = account.profileID as NSString
        record[LedgerCKField.modelID] = account.id as NSString
        record[LedgerCKField.name] = account.name as NSString
        record[LedgerCKField.type] = account.type as NSString
        record[LedgerCKField.currency] = account.currency as NSString
        record[LedgerCKField.openingBalance] = NSDecimalNumber(decimal: account.openingBalance)
        record[LedgerCKField.openingDate] = account.openingDate as NSDate
        record[LedgerCKField.includeInNetWorth] = account.includeInNetWorth
        record[LedgerCKField.archived] = account.archived
        record[LedgerCKField.sortOrder] = account.sortOrder
        record[LedgerCKField.generation] = account.generation.uuidString as NSString
        record[LedgerCKField.syncUpdatedAt] = account.syncUpdatedAt as NSDate
        return record
    }

    /// Create a CKRecord from a CategoryModel.
    static func record(from category: any LedgerCategory) -> CKRecord {
        let record = CKRecord(recordType: RecordType.category.rawValue,
                              recordID: recordID(recordType: .category, profileID: category.profileID, modelID: category.id))
        record[LedgerCKField.profileID] = category.profileID as NSString
        record[LedgerCKField.modelID] = category.id as NSString
        record[LedgerCKField.name] = category.name as NSString
        record[LedgerCKField.type] = category.type as NSString
        record[LedgerCKField.archived] = category.archived
        record[LedgerCKField.sortOrder] = category.sortOrder
        record[LedgerCKField.generation] = category.generation.uuidString as NSString
        record[LedgerCKField.syncUpdatedAt] = category.syncUpdatedAt as NSDate
        return record
    }

    /// Create a CKRecord from a CategoryRuleModel.
    static func record(from rule: any LedgerCategoryRule) -> CKRecord {
        let record = CKRecord(recordType: RecordType.categoryRule.rawValue,
                              recordID: recordID(recordType: .categoryRule, profileID: rule.profileID, modelID: rule.id))
        record[LedgerCKField.profileID] = rule.profileID as NSString
        record[LedgerCKField.modelID] = rule.id as NSString
        record[LedgerCKField.pattern] = rule.pattern as NSString
        record[LedgerCKField.matchType] = rule.matchType as NSString
        record[LedgerCKField.categoryId] = rule.categoryId as NSString
        record[LedgerCKField.priority] = rule.priority
        record[LedgerCKField.enabled] = rule.enabled
        record[LedgerCKField.generation] = rule.generation.uuidString as NSString
        record[LedgerCKField.syncUpdatedAt] = rule.syncUpdatedAt as NSDate
        return record
    }

    /// Create a CKRecord from a BudgetModel.
    static func record(from budget: any LedgerBudget) -> CKRecord {
        let record = CKRecord(recordType: RecordType.budget.rawValue,
                              recordID: recordID(recordType: .budget, profileID: budget.profileID, modelID: budget.id))
        record[LedgerCKField.profileID] = budget.profileID as NSString
        record[LedgerCKField.modelID] = budget.id as NSString
        record[LedgerCKField.period] = budget.period as NSString
        record[LedgerCKField.categoryId] = budget.categoryId as NSString
        record[LedgerCKField.amount] = NSDecimalNumber(decimal: budget.amount)
        record[LedgerCKField.rollover] = budget.rollover
        record[LedgerCKField.alertThresholds] = budget.alertThresholds.map { NSNumber(value: $0) }
        record[LedgerCKField.generation] = budget.generation.uuidString as NSString
        record[LedgerCKField.syncUpdatedAt] = budget.syncUpdatedAt as NSDate
        return record
    }

    /// Create a CKRecord from an EmiModel.
    static func record(from emi: any LedgerEmi) -> CKRecord {
        let record = CKRecord(recordType: RecordType.emi.rawValue,
                              recordID: recordID(recordType: .emi, profileID: emi.profileID, modelID: emi.id))
        record[LedgerCKField.profileID] = emi.profileID as NSString
        record[LedgerCKField.modelID] = emi.id as NSString
        record[LedgerCKField.name] = emi.name as NSString
        record[LedgerCKField.lender] = emi.lender as NSString
        record[LedgerCKField.emi] = NSDecimalNumber(decimal: emi.emi)
        record[LedgerCKField.balance] = NSDecimalNumber(decimal: emi.balance)
        record[LedgerCKField.emiDueDay] = emi.dueDay
        record[LedgerCKField.rate] = emi.rate
        record[LedgerCKField.original] = NSDecimalNumber(decimal: emi.original)
        record[LedgerCKField.tenureMonths] = emi.tenureMonths
        record[LedgerCKField.accountId] = emi.accountId as NSString
        record[LedgerCKField.generation] = emi.generation.uuidString as NSString
        record[LedgerCKField.syncUpdatedAt] = emi.syncUpdatedAt as NSDate
        return record
    }

    /// Create a CKRecord from an InvestmentModel.
    static func record(from investment: any LedgerInvestment) -> CKRecord {
        let record = CKRecord(recordType: RecordType.investment.rawValue,
                              recordID: recordID(recordType: .investment, profileID: investment.profileID, modelID: investment.id))
        record[LedgerCKField.profileID] = investment.profileID as NSString
        record[LedgerCKField.modelID] = investment.id as NSString
        record[LedgerCKField.investmentType] = investment.type as NSString
        record[LedgerCKField.title] = investment.title as NSString
        record[LedgerCKField.name] = investment.name as NSString
        record[LedgerCKField.category] = investment.category as NSString
        record[LedgerCKField.units] = investment.units
        record[LedgerCKField.cost] = NSDecimalNumber(decimal: investment.cost)
        record[LedgerCKField.value] = NSDecimalNumber(decimal: investment.value)
        record[LedgerCKField.investmentUpdated] = investment.investmentUpdated as NSString
        record[LedgerCKField.accountId] = investment.accountId as NSString
        record[LedgerCKField.transferId] = (investment.transferId ?? "") as NSString
        record[LedgerCKField.generation] = investment.generation.uuidString as NSString
        record[LedgerCKField.syncUpdatedAt] = investment.syncUpdatedAt as NSDate
        return record
    }

    /// Create a CKRecord from a RecurringModel.
    static func record(from recurring: any LedgerRecurring) -> CKRecord {
        let record = CKRecord(recordType: RecordType.recurring.rawValue,
                              recordID: recordID(recordType: .recurring, profileID: recurring.profileID, modelID: recurring.id))
        record[LedgerCKField.profileID] = recurring.profileID as NSString
        record[LedgerCKField.modelID] = recurring.id as NSString
        record[LedgerCKField.title] = recurring.title as NSString
        record[LedgerCKField.type] = recurring.type as NSString
        record[LedgerCKField.categoryId] = recurring.categoryId as NSString
        record[LedgerCKField.accountId] = recurring.accountId as NSString
        record[LedgerCKField.amount] = NSDecimalNumber(decimal: recurring.amount)
        record[LedgerCKField.frequency] = recurring.frequency as NSString
        record[LedgerCKField.interval] = recurring.interval
        record[LedgerCKField.recurringDueDay] = recurring.dueDay
        record[LedgerCKField.startDate] = recurring.startDate as NSDate
        record[LedgerCKField.endDate] = recurring.endDate as NSDate?
        record[LedgerCKField.enabled] = recurring.enabled
        record[LedgerCKField.lastPostedDate] = recurring.lastPostedDate as NSDate?
        record[LedgerCKField.generation] = recurring.generation.uuidString as NSString
        record[LedgerCKField.syncUpdatedAt] = recurring.syncUpdatedAt as NSDate
        return record
    }
}

// MARK: - CloudKit record → model conversion

extension LedgerCloudKit {
    /// Create a ProfileModel from a CKRecord.
    static func profile(from record: CKRecord) -> ProfileModel? {
        guard let fullName = record[LedgerCKField.fullName] as? String,
              let username = record[LedgerCKField.username] as? String,
              let usernameKey = record[LedgerCKField.usernameKey] as? String,
              let createdAt = record[LedgerCKField.createdAt] as? String,
              let passwordHash = record[LedgerCKField.passwordHash] as? String,
              let generationStr = record[LedgerCKField.generation] as? String,
              let generation = UUID(uuidString: generationStr),
              let syncUpdatedAt = (record[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? else {
            return nil
        }
        return ProfileModel(
            id: record[LedgerCKField.modelID] as? String ?? record.recordID.recordName,
            fullName: fullName,
            username: username,
            usernameKey: usernameKey,
            createdAt: createdAt,
            passwordHash: passwordHash,
            generation: generation,
            updatedAt: syncUpdatedAt,
            syncUpdatedAt: syncUpdatedAt
        )
    }

    /// Create a TransactionModel from a CKRecord.
    static func transaction(from record: CKRecord) -> TransactionModel? {
        guard let type = record[LedgerCKField.type] as? String,
              let title = record[LedgerCKField.title] as? String,
              let amount = (record[LedgerCKField.amount] as? NSDecimalNumber)?.decimalValue,
              let date = (record[LedgerCKField.date] as? NSDate) as Date?,
              let currency = record[LedgerCKField.currency] as? String,
              let accountId = record[LedgerCKField.accountId] as? String,
              let generationStr = record[LedgerCKField.generation] as? String,
              let generation = UUID(uuidString: generationStr),
              let syncUpdatedAt = (record[LedgerCKField.syncUpdatedAt] as? NSDate) as Date?,
              let updatedAt = record[LedgerCKField.updatedAt] as? String else {
            return nil
        }
        return TransactionModel(
            id: record[LedgerCKField.modelID] as? String ?? record.recordID.recordName,
            type: type,
            title: title,
            note: record[LedgerCKField.note] as? String ?? "",
            amount: amount,
            date: date,
            currency: currency,
            accountId: accountId,
            categoryId: record[LedgerCKField.categoryId] as? String,
            subcategory: record[LedgerCKField.subcategory] as? String,
            payee: record[LedgerCKField.payee] as? String,
            tags: (record[LedgerCKField.tags] as? [NSString])?.map { String($0) } ?? [],
            paymentMethod: record[LedgerCKField.paymentMethod] as? String,
            attachment: record[LedgerCKField.attachment] as? String,
            time: record[LedgerCKField.time] as? String,
            timezone: record[LedgerCKField.timezone] as? String,
            createdAt: record[LedgerCKField.createdAt] as? String ?? "",
            updatedAt: updatedAt,
            source: record[LedgerCKField.source] as? String,
            deletedAt: record[LedgerCKField.deletedAt] as? String,
            principalAmount: (record[LedgerCKField.principalAmount] as? NSDecimalNumber)?.decimalValue,
            interestAmount: (record[LedgerCKField.interestAmount] as? NSDecimalNumber)?.decimalValue,
            loanId: record[LedgerCKField.loanId] as? String,
            transferId: record[LedgerCKField.transferId] as? String,
            transferToAccountId: record[LedgerCKField.transferToAccountId] as? String,
            relatedTransactionId: record[LedgerCKField.relatedTransactionId] as? String,
            generation: generation,
            syncUpdatedAt: syncUpdatedAt,
            profileID: record[LedgerCKField.profileID] as? String ?? ""
        )
    }

    /// Create an AccountModel from a CKRecord.
    static func account(from record: CKRecord) -> AccountModel? {
        guard let name = record[LedgerCKField.name] as? String,
              let type = record[LedgerCKField.type] as? String,
              let currency = record[LedgerCKField.currency] as? String,
              let openingBalance = (record[LedgerCKField.openingBalance] as? NSDecimalNumber)?.decimalValue,
              let openingDate = (record[LedgerCKField.openingDate] as? NSDate) as Date?,
              let generationStr = record[LedgerCKField.generation] as? String,
              let generation = UUID(uuidString: generationStr),
              let syncUpdatedAt = (record[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? else {
            return nil
        }
        return AccountModel(
            id: record[LedgerCKField.modelID] as? String ?? record.recordID.recordName,
            name: name,
            type: type,
            currency: currency,
            openingBalance: openingBalance,
            openingDate: openingDate,
            includeInNetWorth: record[LedgerCKField.includeInNetWorth] as? Bool ?? true,
            archived: record[LedgerCKField.archived] as? Bool ?? false,
            sortOrder: record[LedgerCKField.sortOrder] as? Int64 ?? 0,
            generation: generation,
            syncUpdatedAt: syncUpdatedAt,
            profileID: record[LedgerCKField.profileID] as? String ?? ""
        )
    }

    /// Create a CategoryModel from a CKRecord.
    static func category(from record: CKRecord) -> CategoryModel? {
        guard let name = record[LedgerCKField.name] as? String,
              let type = record[LedgerCKField.type] as? String,
              let generationStr = record[LedgerCKField.generation] as? String,
              let generation = UUID(uuidString: generationStr),
              let syncUpdatedAt = (record[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? else {
            return nil
        }
        return CategoryModel(
            id: record[LedgerCKField.modelID] as? String ?? record.recordID.recordName,
            name: name,
            type: type,
            archived: record[LedgerCKField.archived] as? Bool ?? false,
            sortOrder: record[LedgerCKField.sortOrder] as? Int64 ?? 0,
            generation: generation,
            syncUpdatedAt: syncUpdatedAt,
            profileID: record[LedgerCKField.profileID] as? String ?? ""
        )
    }

    /// Create a CategoryRuleModel from a CKRecord.
    static func categoryRule(from record: CKRecord) -> CategoryRuleModel? {
        guard let pattern = record[LedgerCKField.pattern] as? String,
              let matchType = record[LedgerCKField.matchType] as? String,
              let categoryId = record[LedgerCKField.categoryId] as? String,
              let generationStr = record[LedgerCKField.generation] as? String,
              let generation = UUID(uuidString: generationStr),
              let syncUpdatedAt = (record[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? else {
            return nil
        }
        return CategoryRuleModel(
            id: record[LedgerCKField.modelID] as? String ?? record.recordID.recordName,
            pattern: pattern,
            matchType: matchType,
            categoryId: categoryId,
            priority: record[LedgerCKField.priority] as? Int ?? 0,
            enabled: record[LedgerCKField.enabled] as? Bool ?? true,
            generation: generation,
            syncUpdatedAt: syncUpdatedAt,
            profileID: record[LedgerCKField.profileID] as? String ?? ""
        )
    }

    /// Create a BudgetModel from a CKRecord.
    static func budget(from record: CKRecord) -> BudgetModel? {
        guard let period = record[LedgerCKField.period] as? String,
              let categoryId = record[LedgerCKField.categoryId] as? String,
              let amount = (record[LedgerCKField.amount] as? NSDecimalNumber)?.decimalValue,
              let generationStr = record[LedgerCKField.generation] as? String,
              let generation = UUID(uuidString: generationStr),
              let syncUpdatedAt = (record[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? else {
            return nil
        }
        let thresholds = (record[LedgerCKField.alertThresholds] as? [NSNumber])?.map { $0.intValue } ?? []
        return BudgetModel(
            id: record[LedgerCKField.modelID] as? String ?? record.recordID.recordName,
            period: period,
            categoryId: categoryId,
            amount: amount,
            rollover: record[LedgerCKField.rollover] as? Bool ?? false,
            alertThresholds: thresholds,
            generation: generation,
            syncUpdatedAt: syncUpdatedAt,
            profileID: record[LedgerCKField.profileID] as? String ?? ""
        )
    }

    /// Create an EmiModel from a CKRecord.
    static func emi(from record: CKRecord) -> EmiModel? {
        guard let name = record[LedgerCKField.name] as? String,
              let lender = record[LedgerCKField.lender] as? String,
              let emi = (record[LedgerCKField.emi] as? NSDecimalNumber)?.decimalValue,
              let balance = (record[LedgerCKField.balance] as? NSDecimalNumber)?.decimalValue,
              let generationStr = record[LedgerCKField.generation] as? String,
              let generation = UUID(uuidString: generationStr),
              let syncUpdatedAt = (record[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? else {
            return nil
        }
        return EmiModel(
            id: record[LedgerCKField.modelID] as? String ?? record.recordID.recordName,
            name: name,
            lender: lender,
            emi: emi,
            balance: balance,
            dueDay: record[LedgerCKField.emiDueDay] as? Int ?? 1,
            rate: record[LedgerCKField.rate] as? Double ?? 0,
            original: (record[LedgerCKField.original] as? NSDecimalNumber)?.decimalValue ?? 0,
            tenureMonths: record[LedgerCKField.tenureMonths] as? Int ?? 1,
            accountId: record[LedgerCKField.accountId] as? String ?? "",
            generation: generation,
            syncUpdatedAt: syncUpdatedAt,
            profileID: record[LedgerCKField.profileID] as? String ?? ""
        )
    }

    /// Create an InvestmentModel from a CKRecord.
    static func investment(from record: CKRecord) -> InvestmentModel? {
        guard let type = record[LedgerCKField.investmentType] as? String,
              let title = record[LedgerCKField.title] as? String,
              let name = record[LedgerCKField.name] as? String,
              let category = record[LedgerCKField.category] as? String,
              let kind = record[LedgerCKField.investmentType] as? String,
              let cost = (record[LedgerCKField.cost] as? NSDecimalNumber)?.decimalValue,
              let value = (record[LedgerCKField.value] as? NSDecimalNumber)?.decimalValue,
              let updated = record[LedgerCKField.investmentUpdated] as? String,
              let generationStr = record[LedgerCKField.generation] as? String,
              let generation = UUID(uuidString: generationStr),
              let syncUpdatedAt = (record[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? else {
            return nil
        }
        return InvestmentModel(
            id: record[LedgerCKField.modelID] as? String ?? record.recordID.recordName,
            type: type,
            title: title,
            name: name,
            category: category,
            kind: kind,
            units: record[LedgerCKField.units] as? Double ?? 0,
            cost: cost,
            value: value,
            amount: (record[LedgerCKField.value] as? NSDecimalNumber)?.decimalValue ?? 0,
            date: (record[LedgerCKField.date] as? NSDate) as Date? ?? .now,
            updated: updated,
            note: record[LedgerCKField.note] as? String,
            accountId: record[LedgerCKField.accountId] as? String ?? "",
            transferId: record[LedgerCKField.transferId] as? String,
            generation: generation,
            syncUpdatedAt: syncUpdatedAt,
            profileID: record[LedgerCKField.profileID] as? String ?? ""
        )
    }

    /// Create a RecurringModel from a CKRecord.
    static func recurring(from record: CKRecord) -> RecurringModel? {
        guard let title = record[LedgerCKField.title] as? String,
              let type = record[LedgerCKField.type] as? String,
              let categoryId = record[LedgerCKField.categoryId] as? String,
              let accountId = record[LedgerCKField.accountId] as? String,
              let amount = (record[LedgerCKField.amount] as? NSDecimalNumber)?.decimalValue,
              let frequency = record[LedgerCKField.frequency] as? String,
              let generationStr = record[LedgerCKField.generation] as? String,
              let generation = UUID(uuidString: generationStr),
              let syncUpdatedAt = (record[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? else {
            return nil
        }
        return RecurringModel(
            id: record[LedgerCKField.modelID] as? String ?? record.recordID.recordName,
            title: title,
            type: type,
            categoryId: categoryId,
            accountId: accountId,
            amount: amount,
            frequency: frequency,
            interval: record[LedgerCKField.interval] as? Int ?? 1,
            dueDay: record[LedgerCKField.recurringDueDay] as? Int ?? 1,
            startDate: (record[LedgerCKField.startDate] as? NSDate) as Date? ?? .now,
            endDate: record[LedgerCKField.endDate] as? Date,
            enabled: record[LedgerCKField.enabled] as? Bool ?? true,
            lastPostedDate: record[LedgerCKField.lastPostedDate] as? Date,
            note: record[LedgerCKField.note] as? String,
            generation: generation,
            syncUpdatedAt: syncUpdatedAt,
            profileID: record[LedgerCKField.profileID] as? String ?? ""
        )
    }
}

// MARK: - Sync error

enum LedgerSyncError: Error {
    case cloudKitNotAvailable
    case recordConversionFailed
    case saveFailed(Error)
    case fetchFailed(Error)
    case conflictUnresolved
}

// MARK: - Protocols for record conversion (protocol-oriented to avoid coupling)

protocol LedgerProfile {
    var id: String { get }
    var fullName: String { get }
    var username: String { get }
    var usernameKey: String { get }
    var createdAt: String { get }
    var passwordHash: String { get }
    var generation: UUID { get }
    var syncUpdatedAt: Date { get }
}

protocol LedgerTransaction {
    var id: String { get }
    var type: String { get }
    var title: String { get }
    var note: String { get }
    var amount: Decimal { get }
    var date: Date { get }
    var currency: String { get }
    var accountId: String { get }
    var categoryId: String? { get }
    var subcategory: String? { get }
    var payee: String? { get }
    var tags: [String] { get }
    var paymentMethod: String? { get }
    var attachment: String? { get }
    var time: String? { get }
    var timezone: String? { get }
    var createdAt: String { get }
    var updatedAt: String { get }
    var source: String? { get }
    var deletedAt: String? { get }
    var principalAmount: Decimal? { get }
    var interestAmount: Decimal? { get }
    var loanId: String? { get }
    var transferId: String? { get }
    var transferToAccountId: String? { get }
    var relatedTransactionId: String? { get }
    var generation: UUID { get }
    var syncUpdatedAt: Date { get }
    var profileID: String { get }
}

protocol LedgerAccount {
    var id: String { get }
    var name: String { get }
    var type: String { get }
    var currency: String { get }
    var openingBalance: Decimal { get }
    var openingDate: Date { get }
    var includeInNetWorth: Bool { get }
    var archived: Bool { get }
    var sortOrder: Int64 { get }
    var generation: UUID { get }
    var syncUpdatedAt: Date { get }
    var profileID: String { get }
}

protocol LedgerCategory {
    var id: String { get }
    var name: String { get }
    var type: String { get }
    var archived: Bool { get }
    var sortOrder: Int64 { get }
    var generation: UUID { get }
    var syncUpdatedAt: Date { get }
    var profileID: String { get }
}

protocol LedgerCategoryRule {
    var id: String { get }
    var pattern: String { get }
    var matchType: String { get }
    var categoryId: String { get }
    var priority: Int { get }
    var enabled: Bool { get }
    var generation: UUID { get }
    var syncUpdatedAt: Date { get }
    var profileID: String { get }
}

protocol LedgerBudget {
    var id: String { get }
    var period: String { get }
    var categoryId: String { get }
    var amount: Decimal { get }
    var rollover: Bool { get }
    var alertThresholds: [Int] { get }
    var generation: UUID { get }
    var syncUpdatedAt: Date { get }
    var profileID: String { get }
}

protocol LedgerEmi {
    var id: String { get }
    var name: String { get }
    var lender: String { get }
    var emi: Decimal { get }
    var balance: Decimal { get }
    var dueDay: Int { get }
    var rate: Double { get }
    var original: Decimal { get }
    var tenureMonths: Int { get }
    var accountId: String { get }
    var generation: UUID { get }
    var syncUpdatedAt: Date { get }
    var profileID: String { get }
}

protocol LedgerInvestment {
    var id: String { get }
    var type: String { get }
    var title: String { get }
    var name: String { get }
    var category: String { get }
    var units: Double { get }
    var cost: Decimal { get }
    var value: Decimal { get }
    var investmentUpdated: String { get }
    var accountId: String { get }
    var transferId: String? { get }
    var generation: UUID { get }
    var syncUpdatedAt: Date { get }
    var profileID: String { get }
}

protocol LedgerRecurring {
    var id: String { get }
    var title: String { get }
    var type: String { get }
    var categoryId: String { get }
    var accountId: String { get }
    var amount: Decimal { get }
    var frequency: String { get }
    var interval: Int { get }
    var dueDay: Int { get }
    var startDate: Date { get }
    var endDate: Date? { get }
    var enabled: Bool { get }
    var lastPostedDate: Date? { get }
    var generation: UUID { get }
    var syncUpdatedAt: Date { get }
    var profileID: String { get }
}

// MARK: - Sync engine

@MainActor
final class LedgerSyncEngine {
    static let shared = LedgerSyncEngine()
    private let database: CKDatabase
    private var isSyncing = false

    private init() {
        self.database = LedgerCloudKit.database
    }

    /// Check if CloudKit is available on this device.
    var isAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    /// Save a batch of records to CloudKit.
    func saveRecords(_ records: [CKRecord]) async throws {
        guard isAvailable else { throw LedgerSyncError.cloudKitNotAvailable }
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            let modified = try await database.modifyRecords(saving: records, deleting: [])
            _ = modified
        } catch {
            throw LedgerSyncError.saveFailed(error)
        }
    }

    /// Fetch changes from CloudKit since the given server change token.
    /// Token is the max syncUpdatedAt of previously fetched records.
    /// Uses NSPredicate on syncUpdatedAt for incremental sync.
    /// Fetch changes from CloudKit since the given date token.
    /// Token is the max syncUpdatedAt of previously fetched records.
    func fetchChanges(since token: Date?) async throws -> (records: [CKRecord], token: Date?) {
        guard isAvailable else { throw LedgerSyncError.cloudKitNotAvailable }

        var allRecords: [CKRecord] = []
        var maxDate: Date? = token

        for recordType in LedgerCloudKit.RecordType.allCases {
            var predicate: NSPredicate
            if let sinceDate = maxDate {
                predicate = NSPredicate(format: "%K > %@", LedgerCKField.syncUpdatedAt, sinceDate as NSDate)
            } else {
                predicate = NSPredicate(value: true)
            }
            let query = CKQuery(recordType: recordType.rawValue, predicate: predicate)
            let (matchResults, _) = try await database.records(matching: query)
            for (_, result) in matchResults {
                if case .success(let record) = result {
                    allRecords.append(record)
                    if let date = record[LedgerCKField.syncUpdatedAt] as? Date {
                        if maxDate == nil || date > maxDate! {
                            maxDate = date
                        }
                    }
                }
            }
        }
        return (allRecords, maxDate)
    }

    /// Resolve a conflict between local and remote records using generation timestamp.
    /// Returns the record that should win (last-write-wins by syncUpdatedAt).
    static func resolveConflict(local: CKRecord, remote: CKRecord) -> CKRecord {
        let localDate = (local[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? ?? .distantPast
        let remoteDate = (remote[LedgerCKField.syncUpdatedAt] as? NSDate) as Date? ?? .distantPast
        return remoteDate > localDate ? remote : local
    }
}
