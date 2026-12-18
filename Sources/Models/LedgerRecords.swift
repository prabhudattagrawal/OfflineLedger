import CoreFoundation
import Foundation

// MARK: - Error

enum LedgerStateError: LocalizedError, Equatable {
    case message(String)

    var errorDescription: String? {
        if case let .message(text) = self { return text }
        return "The ledger data is invalid."
    }
}

// MARK: - Schema

enum LedgerSchema {
    static let tables: [String] = [
        "transactions", "accounts", "categories", "categoryRules",
        "budgets", "emis", "investments", "recurring",
    ]

    enum Kind {
        case string
        case money
        case date
        case bool
        case int
        case float
        case stringList
        case intList
    }

    struct Field {
        let name: String
        let kind: Kind
    }

    static let fields: [String: [Field]] = [
        "transactions": [
            Field(name: "id", kind: .string),
            Field(name: "type", kind: .string),
            Field(name: "title", kind: .string),
            Field(name: "category", kind: .string),
            Field(name: "amount", kind: .money),
            Field(name: "date", kind: .date),
            Field(name: "note", kind: .string),
            Field(name: "loanId", kind: .string),
            Field(name: "accountId", kind: .string),
            Field(name: "transferToAccountId", kind: .string),
            Field(name: "transferId", kind: .string),
            Field(name: "relatedTransactionId", kind: .string),
            Field(name: "categoryId", kind: .string),
            Field(name: "currency", kind: .string),
            Field(name: "subcategory", kind: .string),
            Field(name: "payee", kind: .string),
            Field(name: "tags", kind: .stringList),
            Field(name: "paymentMethod", kind: .string),
            Field(name: "attachment", kind: .string),
            Field(name: "time", kind: .string),
            Field(name: "timezone", kind: .string),
            Field(name: "createdAt", kind: .string),
            Field(name: "updatedAt", kind: .string),
            Field(name: "source", kind: .string),
            Field(name: "deletedAt", kind: .string),
            Field(name: "referenceId", kind: .string),
            Field(name: "principalAmount", kind: .money),
            Field(name: "interestAmount", kind: .money),
        ],
        "accounts": [
            Field(name: "id", kind: .string),
            Field(name: "name", kind: .string),
            Field(name: "type", kind: .string),
            Field(name: "currency", kind: .string),
            Field(name: "openingBalance", kind: .money),
            Field(name: "openingDate", kind: .date),
            Field(name: "includeInNetWorth", kind: .bool),
            Field(name: "archived", kind: .bool),
            Field(name: "sortOrder", kind: .int),
            Field(name: "updatedAt", kind: .string),
            Field(name: "deletedAt", kind: .string),
        ],
        "categories": [
            Field(name: "id", kind: .string),
            Field(name: "name", kind: .string),
            Field(name: "type", kind: .string),
            Field(name: "archived", kind: .bool),
            Field(name: "sortOrder", kind: .int),
            Field(name: "updatedAt", kind: .string),
            Field(name: "deletedAt", kind: .string),
        ],
        "categoryRules": [
            Field(name: "id", kind: .string),
            Field(name: "pattern", kind: .string),
            Field(name: "matchType", kind: .string),
            Field(name: "categoryId", kind: .string),
            Field(name: "priority", kind: .int),
            Field(name: "enabled", kind: .bool),
            Field(name: "updatedAt", kind: .string),
            Field(name: "deletedAt", kind: .string),
        ],
        "budgets": [
            Field(name: "id", kind: .string),
            Field(name: "period", kind: .string),
            Field(name: "categoryId", kind: .string),
            Field(name: "amount", kind: .money),
            Field(name: "rollover", kind: .bool),
            Field(name: "alertThresholds", kind: .intList),
            Field(name: "updatedAt", kind: .string),
            Field(name: "deletedAt", kind: .string),
        ],
        "emis": [
            Field(name: "id", kind: .string),
            Field(name: "name", kind: .string),
            Field(name: "lender", kind: .string),
            Field(name: "emi", kind: .money),
            Field(name: "balance", kind: .money),
            Field(name: "dueDay", kind: .int),
            Field(name: "rate", kind: .float),
            Field(name: "original", kind: .money),
            Field(name: "tenureMonths", kind: .int),
            Field(name: "accountId", kind: .string),
            Field(name: "updatedAt", kind: .string),
            Field(name: "deletedAt", kind: .string),
        ],
        "investments": [
            Field(name: "id", kind: .string),
            Field(name: "type", kind: .string),
            Field(name: "title", kind: .string),
            Field(name: "name", kind: .string),
            Field(name: "category", kind: .string),
            Field(name: "kind", kind: .string),
            Field(name: "units", kind: .float),
            Field(name: "cost", kind: .money),
            Field(name: "value", kind: .money),
            Field(name: "amount", kind: .money),
            Field(name: "date", kind: .date),
            Field(name: "updated", kind: .string),
            Field(name: "note", kind: .string),
            Field(name: "accountId", kind: .string),
            Field(name: "transferId", kind: .string),
            Field(name: "updatedAt", kind: .string),
            Field(name: "deletedAt", kind: .string),
        ],
        "recurring": [
            Field(name: "id", kind: .string),
            Field(name: "title", kind: .string),
            Field(name: "type", kind: .string),
            Field(name: "categoryId", kind: .string),
            Field(name: "accountId", kind: .string),
            Field(name: "amount", kind: .money),
            Field(name: "frequency", kind: .string),
            Field(name: "interval", kind: .int),
            Field(name: "dueDay", kind: .int),
            Field(name: "startDate", kind: .date),
            Field(name: "endDate", kind: .date),
            Field(name: "enabled", kind: .bool),
            Field(name: "lastPostedDate", kind: .date),
            Field(name: "note", kind: .string),
            Field(name: "updatedAt", kind: .string),
            Field(name: "deletedAt", kind: .string),
        ],
    ]

    static let validTransactionTypes: Set<String> = [
        "income", "expense", "emi", "investment", "transfer", "refund", "adjustment",
    ]

    static let validAccountTypes: Set<String> = [
        "cash", "savings", "current", "credit-card", "wallet",
        "investment", "loan", "custom",
    ]
}

// MARK: - Date helpers

enum LedgerDate {
    static let isoFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    static func string(from date: Date) -> String {
        isoFormatter.string(from: date)
    }

    /// Dates accepted for ledger entries: 1900-01-01 through 2100-12-31.
    static var supportedRange: ClosedRange<Date> {
        let calendar = Calendar(identifier: .gregorian)
        let lower = calendar.date(from: DateComponents(year: 1900, month: 1, day: 1))!
        let upper = calendar.date(from: DateComponents(year: 2100, month: 12, day: 31))!
        return lower...upper
    }

    static func startOfDay(from date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date {
        calendar.startOfDay(for: date)
    }

    /// Full ISO-8601 timestamp with fractional seconds, used for merge metadata
    /// and newly created profile records.
    static func timestampString(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func date(from string: String) -> Date? {
        guard let date = isoFormatter.date(from: string) else { return nil }
        return isoFormatter.string(from: date) == string ? date : nil
    }

    /// Parses the formats used across profile rows and snapshot timestamps.
    static func timestamp(from value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFractional.date(from: trimmed) { return date }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: trimmed) { return date }
        if let date = date(from: trimmed) { return date }
        for format in ["d MMM yyyy", "dd MMM yyyy", "MMM d, yyyy", "MMM dd, yyyy", "yyyy-MM-dd"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            formatter.isLenient = false
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }
}

// MARK: - Value helpers

enum LedgerValue {
    static func isBoolean(_ value: Any?) -> Bool {
        guard let value else { return false }
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID()
        }
        return value is Bool
    }

    static func bool(_ value: Any?) throws -> Bool {
        guard let value, !(value is NSNull) else {
            throw LedgerStateError.message("Value must be true or false.")
        }
        guard isBoolean(value), let number = value as? NSNumber else {
            throw LedgerStateError.message("Value must be true or false.")
        }
        return number.boolValue
    }

    static func number(_ value: Any?) throws -> Double {
        guard let value, !(value is NSNull), !isBoolean(value) else {
            throw LedgerStateError.message("Value must be numeric.")
        }
        if let number = value as? NSNumber {
            let result = number.doubleValue
            guard result.isFinite else { throw LedgerStateError.message("Value must be a finite number.") }
            return result
        }
        if let decimal = value as? Decimal {
            let result = NSDecimalNumber(decimal: decimal).doubleValue
            guard result.isFinite else { throw LedgerStateError.message("Value must be a finite number.") }
            return result
        }
        if let text = value as? String {
            guard let result = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  result.isFinite else {
                throw LedgerStateError.message("Value must be numeric.")
            }
            return result
        }
        throw LedgerStateError.message("Value must be numeric.")
    }

    static func int(_ value: Any?) throws -> Int {
        let result = try number(value)
        // Double(Int.max) rounds up to 2^63, so the upper bound must stay
        // strictly below it or Int(result) traps.
        guard result.isFinite,
              result == result.rounded(),
              result >= Double(Int.min), result < Double(Int.max) else {
            throw LedgerStateError.message("Value must be a whole number.")
        }
        return Int(result)
    }

    static func decimal(_ value: Any?) throws -> Decimal {
        guard let value, !(value is NSNull), !isBoolean(value) else {
            throw LedgerStateError.message("Value must be numeric.")
        }
        let decimal: Decimal
        if let number = value as? NSNumber {
            decimal = number.decimalValue
        } else if let decimalValue = value as? Decimal {
            decimal = decimalValue
        } else if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let parsed = Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX")) else {
                throw LedgerStateError.message("Value must be numeric.")
            }
            decimal = parsed
        } else {
            throw LedgerStateError.message("Value must be numeric.")
        }
        let number = NSDecimalNumber(decimal: decimal)
        guard number != .notANumber, number.doubleValue.isFinite else {
            throw LedgerStateError.message("Value must be a finite number.")
        }
        return decimal
    }
}

// MARK: - Normalization and integrity

enum LedgerStateValidator {
    static let maximumTextLength = 2000

    /// A soft-deleted row kept only so the deletion reaches other devices.
    static func isTombstone(_ row: [String: Any]) -> Bool {
        stringValue(row["deletedAt"])?.isEmpty == false
    }

    static func isValidID(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 80 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || scalar.value == 95 || scalar.value == 45
        }
    }

    static func normalizeState(_ input: [String: [[String: Any]]]) throws -> [String: [[String: Any]]] {
        let result = try normalizeRecords(input)
        try validateIntegrity(result)
        return result
    }

    /// Normalizes each row on its own, without cross-record integrity checks.
    static func normalizeRecords(_ input: [String: [[String: Any]]]) throws -> [String: [[String: Any]]] {
        guard Set(input.keys) == Set(LedgerSchema.tables) else {
            throw LedgerStateError.message("A complete state snapshot is required.")
        }
        var result: [String: [[String: Any]]] = [:]
        for table in LedgerSchema.tables {
            let records = input[table] ?? []
            result[table] = try records.map { try normalizeRecord(table: table, source: $0) }
        }
        return result
    }

    static func normalizeRecord(table: String, source: [String: Any]) throws -> [String: Any] {
        guard let schema = LedgerSchema.fields[table] else {
            throw LedgerStateError.message("Unknown ledger table.")
        }
        guard let rawID = source["id"] as? String, isValidID(rawID) else {
            throw LedgerStateError.message("Each row must have a valid id.")
        }

        try precheck(table: table, source: source)

        var row: [String: Any] = [:]
        for field in schema {
            let value: Any
            if let raw = source[field.name] { value = raw } else { value = NSNull() }
            if value is NSNull {
                row[field.name] = NSNull()
                continue
            }
            switch field.kind {
            case .string:
                guard let text = value as? String else {
                    throw LedgerStateError.message("\(field.name) must be text.")
                }
                guard text.count <= maximumTextLength else {
                    throw LedgerStateError.message("\(field.name) is too long.")
                }
                row[field.name] = text
            case .money:
                row[field.name] = try normalizeMoney(field.name, value: value, table: table, source: source)
            case .date:
                if let date = value as? Date {
                    row[field.name] = LedgerDate.string(from: date)
                } else if let text = value as? String, let date = LedgerDate.date(from: text) {
                    row[field.name] = LedgerDate.string(from: date)
                } else {
                    throw LedgerStateError.message("\(field.name) must be an ISO date.")
                }
            case .bool:
                do {
                    row[field.name] = try LedgerValue.bool(value)
                } catch {
                    throw LedgerStateError.message("\(field.name) must be true or false.")
                }
            case .int:
                do {
                    let number = try LedgerValue.int(value)
                    guard number >= 0 else {
                        throw LedgerStateError.message("\(field.name) cannot be negative.")
                    }
                    row[field.name] = NSNumber(value: number)
                } catch let error as LedgerStateError {
                    if case let .message(text) = error {
                        if text.contains("cannot be negative") {
                            throw error
                        }
                        throw LedgerStateError.message("\(field.name) must be numeric.")
                    }
                    throw error
                }
            case .float:
                do {
                    let number = try LedgerValue.number(value)
                    guard number >= 0 else {
                        throw LedgerStateError.message("\(field.name) cannot be negative.")
                    }
                    row[field.name] = NSNumber(value: number)
                } catch let error as LedgerStateError {
                    if case let .message(text) = error {
                        if text.contains("cannot be negative") {
                            throw error
                        }
                        throw LedgerStateError.message("\(field.name) must be numeric.")
                    }
                    throw error
                }
            case .stringList:
                guard let values = value as? [Any], values.allSatisfy({ $0 is String }) else {
                    throw LedgerStateError.message("\(field.name) must be a list of text values.")
                }
                row[field.name] = values.compactMap { $0 as? String }
            case .intList:
                guard let values = value as? [Any] else {
                    throw LedgerStateError.message("\(field.name) must be a list of whole numbers.")
                }
                var ints: [Int] = []
                for item in values {
                    guard let number = item as? NSNumber, !LedgerValue.isBoolean(number),
                          number.doubleValue.isFinite,
                          number.doubleValue == number.doubleValue.rounded(),
                          number.doubleValue >= Double(Int.min),
                          number.doubleValue < Double(Int.max) else {
                        throw LedgerStateError.message("\(field.name) must be a list of whole numbers.")
                    }
                    ints.append(Int(number.doubleValue))
                }
                row[field.name] = ints
            }
        }

        if table == "accounts", let name = row["name"] as? String {
            row["name"] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if table == "categories", let name = row["name"] as? String {
            row["name"] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if table == "transactions", row["date"] is NSNull {
            throw LedgerStateError.message("Transaction date is required.")
        }
        if table == "budgets" {
            guard let amount = decimalFromAny(row["amount"]), amount > 0 else {
                throw LedgerStateError.message("Budget amount must be greater than zero.")
            }
        }
        try postcheck(table: table, row: row)
        return row
    }

    private static func normalizeMoney(_ field: String, value: Any, table: String,
                                       source: [String: Any]) throws -> NSDecimalNumber {
        var amount: Decimal
        var legacyNumeric = false
        do {
            if let number = value as? NSNumber, !LedgerValue.isBoolean(number) {
                amount = number.decimalValue
                legacyNumeric = true
            } else {
                amount = try LedgerValue.decimal(value)
            }
        } catch {
            throw LedgerStateError.message("\(field) must be numeric.")
        }
        let number = NSDecimalNumber(decimal: amount)
        guard abs(number.doubleValue) < 1e18 else {
            throw LedgerStateError.message("\(field) is too large.")
        }
        var scaled = amount * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        if rounded != scaled {
            // Older numeric JSON payloads can decode 8.03 as 8.029999999999999.
            // Accept only sub-micro-unit binary noise, never genuine 3dp values.
            let tolerance = Decimal(string: "0.000001")!
            if legacyNumeric && abs(scaled - rounded) <= tolerance {
                amount = rounded / 100
                scaled = rounded
            } else {
                throw LedgerStateError.message("\(field) cannot have more than two decimal places.")
            }
        }
        let normalized = NSDecimalNumber(decimal: amount)
        let signedAdjustment = table == "transactions" && field == "amount"
            && (source["type"] as? String) == "adjustment"
        if amount < 0 && !(table == "accounts" && field == "openingBalance") && !signedAdjustment {
            throw LedgerStateError.message("\(field) cannot be negative.")
        }
        return normalized
    }

    private static func precheck(table: String, source: [String: Any]) throws {
        switch table {
        case "transactions":
            guard let type = source["type"] as? String,
                  LedgerSchema.validTransactionTypes.contains(type) else {
                throw LedgerStateError.message("Transaction type is invalid.")
            }
        case "accounts":
            guard let openingDate = source["openingDate"], !(openingDate is NSNull),
                  !((openingDate as? String)?.isEmpty ?? false) else {
                throw LedgerStateError.message("Account opening date is required.")
            }
            guard let openingBalance = source["openingBalance"],
                  !(openingBalance is NSNull) else {
                throw LedgerStateError.message("Account opening balance is required.")
            }
            guard LedgerValue.isBoolean(source["includeInNetWorth"]),
                  LedgerValue.isBoolean(source["archived"]) else {
                throw LedgerStateError.message("Account inclusion and archive flags must be true or false.")
            }
            guard let type = source["type"] as? String,
                  LedgerSchema.validAccountTypes.contains(type) else {
                throw LedgerStateError.message("Account type is invalid.")
            }
            guard let currency = source["currency"] as? String,
                  currency.count == 3,
                  currency.unicodeScalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) else {
                throw LedgerStateError.message("Account currency must be a three-letter uppercase code.")
            }
            guard let name = source["name"] as? String,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LedgerStateError.message("Account name is required.")
            }
        case "categories":
            guard let name = source["name"] as? String,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LedgerStateError.message("Category name is required.")
            }
            guard let type = source["type"] as? String,
                  ["income", "expense", "investment"].contains(type) else {
                throw LedgerStateError.message("Category type is invalid.")
            }
        case "categoryRules":
            guard let matchType = source["matchType"] as? String,
                  ["contains", "startsWith", "regex"].contains(matchType) else {
                throw LedgerStateError.message("Category rule match type is invalid.")
            }
            guard let pattern = source["pattern"] as? String,
                  !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  pattern.count <= 200 else {
                throw LedgerStateError.message("Category rule pattern is required and limited to 200 characters.")
            }
            if matchType == "regex" {
                do {
                    _ = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
                } catch {
                    throw LedgerStateError.message("Category rule regular expression is invalid.")
                }
            }
        case "budgets":
            guard let period = source["period"] as? String,
                  period.count == 7,
                  period.unicodeScalars.enumerated().allSatisfy({ index, scalar in
                      if index == 4 { return scalar.value == 45 }
                      return scalar.value >= 48 && scalar.value <= 57
                  }),
                  let month = Int(period.suffix(2)), (1...12).contains(month) else {
                throw LedgerStateError.message("Budget period must use YYYY-MM.")
            }
            guard let rawAmount = source["amount"], !(rawAmount is NSNull),
                  let amount = try? LedgerValue.number(rawAmount), amount > 0 else {
                throw LedgerStateError.message("Budget amount must be greater than zero.")
            }
        case "recurring":
            guard let type = source["type"] as? String,
                  ["expense", "income", "emi", "investment"].contains(type) else {
                throw LedgerStateError.message("Recurring item type is invalid.")
            }
            guard let frequency = source["frequency"] as? String,
                  ["monthly", "weekly", "yearly"].contains(frequency) else {
                throw LedgerStateError.message("Recurring frequency is invalid.")
            }
            guard let rawInterval = source["interval"], !LedgerValue.isBoolean(rawInterval),
                  let interval = try? LedgerValue.int(rawInterval), (1...52).contains(interval) else {
                throw LedgerStateError.message("Recurring interval must be between 1 and 52.")
            }
            guard let rawAmount = source["amount"], !(rawAmount is NSNull),
                  let amount = try? LedgerValue.number(rawAmount), amount > 0 else {
                throw LedgerStateError.message("Recurring amount must be greater than zero.")
            }
            guard let start = source["startDate"], !(start is NSNull),
                  !((start as? String)?.isEmpty ?? false) else {
                throw LedgerStateError.message("Recurring start date is required.")
            }
            guard LedgerValue.isBoolean(source["enabled"]) else {
                throw LedgerStateError.message("Recurring enabled flag must be true or false.")
            }
            if frequency == "monthly" {
                guard let rawDueDay = source["dueDay"], !LedgerValue.isBoolean(rawDueDay),
                      let dueDay = try? LedgerValue.int(rawDueDay), (1...31).contains(dueDay) else {
                    throw LedgerStateError.message("Recurring due day must be between 1 and 31.")
                }
            }
            let startText = String(describing: start).prefix(10)
            let endRaw = source["endDate"]
            let endText: Substring
            if let endRaw, !(endRaw is NSNull), !((endRaw as? String)?.isEmpty ?? false) {
                endText = String(describing: endRaw).prefix(10)
            } else {
                endText = ""
            }
            if !endText.isEmpty && endText < startText {
                throw LedgerStateError.message("Recurring end date cannot be before its start date.")
            }
        default:
            break
        }
    }

    private static func postcheck(table: String, row: [String: Any]) throws {
        switch table {
        case "accounts":
            break
        case "categories":
            break
        case "emis":
            if let dueDay = intFromAny(row["dueDay"]), !(1...31).contains(dueDay) {
                throw LedgerStateError.message("Due day must be between 1 and 31.")
            }
        default:
            break
        }
    }

    // MARK: - Extracting normalized values

    static func stringValue(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        return value as? String
    }

    static func intFromAny(_ value: Any?) -> Int? {
        guard let value, !(value is NSNull) else { return nil }
        return try? LedgerValue.int(value)
    }

    static func doubleFromAny(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull) else { return nil }
        return try? LedgerValue.number(value)
    }

    static func decimalFromAny(_ value: Any?) -> Decimal? {
        guard let value, !(value is NSNull) else { return nil }
        if let number = value as? NSNumber, !LedgerValue.isBoolean(number) {
            return number.decimalValue
        }
        return try? LedgerValue.decimal(value)
    }

    static func intArray(_ value: Any?) -> [Int] {
        guard let values = value as? [Any] else { return [] }
        return values.compactMap { try? LedgerValue.int($0) }
    }

    static func stringArray(_ value: Any?) -> [String] {
        guard let values = value as? [Any] else { return [] }
        return values.compactMap { $0 as? String }
    }

    // MARK: - Integrity

    static func validateIntegrity(_ state: [String: [[String: Any]]]) throws {
        guard Set(state.keys) == Set(LedgerSchema.tables) else {
            throw LedgerStateError.message("A complete state snapshot is required.")
        }

        for table in LedgerSchema.tables {
            let rows = state[table] ?? []
            var ids = Set<String>()
            for row in rows {
                guard let id = row["id"] as? String else {
                    throw LedgerStateError.message("Each row must have a valid id.")
                }
                guard ids.insert(id).inserted else {
                    throw LedgerStateError.message("\(table.capitalized) IDs must be unique.")
                }
            }
        }

        // Deleted rows have no effect and cannot be referenced by live ones.
        func live(_ table: String) -> [[String: Any]] {
            (state[table] ?? []).filter { !isTombstone($0) }
        }

        var accountByID: [String: [String: Any]] = [:]
        for account in live("accounts") {
            guard let id = account["id"] as? String else { continue }
            accountByID[id] = account
        }
        var categoryByID: [String: [String: Any]] = [:]
        var categoryNames = Set<String>()
        for category in live("categories") {
            guard let id = category["id"] as? String,
                  let key = LedgerStateReconciler.categoryKey(category) else { continue }
            guard categoryNames.insert(key).inserted else {
                throw LedgerStateError.message("Category names must be unique within each type.")
            }
            categoryByID[id] = category
        }

        var transactionByID: [String: [String: Any]] = [:]
        for transaction in state["transactions"] ?? [] {
            guard let id = transaction["id"] as? String else { continue }
            transactionByID[id] = transaction
        }

        let loanIDs = Set(live("emis").compactMap { $0["id"] as? String })
        var refundTotals: [String: Decimal] = [:]
        for transaction in live("transactions") {
            guard let accountID = stringValue(transaction["accountId"]), !accountID.isEmpty,
                  let account = accountByID[accountID] else {
                throw LedgerStateError.message("Every transaction must reference an existing account.")
            }
            guard stringValue(transaction["currency"]) == (account["currency"] as? String) else {
                throw LedgerStateError.message("Transaction currency must match its account currency.")
            }
            guard let type = transaction["type"] as? String,
                  let amount = decimalFromAny(transaction["amount"]) else {
                throw LedgerStateError.message("Transaction amount is invalid.")
            }
            if type == "adjustment" {
                guard amount != 0 else {
                    throw LedgerStateError.message("Adjustment amount cannot be zero.")
                }
            } else {
                guard amount > 0 else {
                    throw LedgerStateError.message("Transaction amount must be greater than zero.")
                }
            }
            if let dateText = stringValue(transaction["date"]),
               let date = LedgerDate.date(from: dateText) {
                guard LedgerDate.supportedRange.contains(date) else {
                    throw LedgerStateError.message("Transaction date is outside the supported range.")
                }
            }
            let expectedCategoryType: String?
            switch type {
            case "income": expectedCategoryType = "income"
            case "investment": expectedCategoryType = "investment"
            case "expense", "emi", "refund": expectedCategoryType = "expense"
            default: expectedCategoryType = nil
            }
            if let expected = expectedCategoryType {
                guard let categoryID = stringValue(transaction["categoryId"]),
                      let category = categoryByID[categoryID],
                      (category["type"] as? String) == expected else {
                    throw LedgerStateError.message("Transaction category is missing or has the wrong type.")
                }
            }
            if type == "transfer" {
                guard let destinationID = stringValue(transaction["transferToAccountId"]),
                      let destination = accountByID[destinationID],
                      destinationID != accountID else {
                    throw LedgerStateError.message("Transfer must have two different existing accounts.")
                }
                guard (destination["currency"] as? String) == (account["currency"] as? String),
                      stringValue(transaction["currency"]) == (destination["currency"] as? String) else {
                    throw LedgerStateError.message("Transfers require matching account currencies.")
                }
                guard amount > 0 else {
                    throw LedgerStateError.message("Transfer amount must be greater than zero.")
                }
            } else if stringValue(transaction["transferToAccountId"])?.isEmpty == false {
                throw LedgerStateError.message("Only transfer transactions may have a destination account.")
            }
            if let transferID = stringValue(transaction["transferId"]), !transferID.isEmpty {
                guard let transfer = transactionByID[transferID],
                      (transfer["type"] as? String) == "transfer" else {
                    throw LedgerStateError.message("Transfer fee must reference an existing transfer.")
                }
                guard type == "expense",
                      (transfer["accountId"] as? String) == (transaction["accountId"] as? String) else {
                    throw LedgerStateError.message("Transfer fee must be an expense from the source account.")
                }
            }
            let relatedID = stringValue(transaction["relatedTransactionId"]) ?? ""
            if type == "refund" {
                guard !relatedID.isEmpty,
                      let original = transactionByID[relatedID],
                      ["expense", "emi"].contains(original["type"] as? String ?? "") else {
                    throw LedgerStateError.message("Refund must reference an existing expense.")
                }
                guard (original["accountId"] as? String) == accountID else {
                    throw LedgerStateError.message("Refund must be credited to the original account.")
                }
                guard (transaction["categoryId"] as? String) == (original["categoryId"] as? String) else {
                    throw LedgerStateError.message("Refund category must match the original expense.")
                }
                refundTotals[relatedID, default: 0] += amount
            } else if !relatedID.isEmpty {
                throw LedgerStateError.message("Only refund transactions may reference an original transaction.")
            }
            if let loanID = stringValue(transaction["loanId"]), !loanID.isEmpty {
                guard loanIDs.contains(loanID) else {
                    throw LedgerStateError.message("Transaction references a loan that does not exist.")
                }
            }
            let principal = decimalFromAny(transaction["principalAmount"])
            let interest = decimalFromAny(transaction["interestAmount"])
            if principal != nil || interest != nil {
                guard type == "emi" else {
                    throw LedgerStateError.message("Only EMI transactions may include principal and interest amounts.")
                }
                guard let principal, let interest else {
                    throw LedgerStateError.message("EMI transactions must include both principal and interest amounts.")
                }
                guard principal >= 0, interest >= 0 else {
                    throw LedgerStateError.message("EMI principal and interest cannot be negative.")
                }
                guard principal + interest == amount else {
                    throw LedgerStateError.message("EMI principal and interest must add up to the payment amount.")
                }
            }
        }

        for (originalID, refunded) in refundTotals {
            guard let originalAmount = decimalFromAny(transactionByID[originalID]?["amount"]),
                  refunded <= originalAmount else {
                throw LedgerStateError.message("Total refunds cannot exceed the original transaction amount.")
            }
        }

        for rule in live("categoryRules") {
            guard let categoryID = stringValue(rule["categoryId"]),
                  categoryByID[categoryID] != nil else {
                throw LedgerStateError.message("Category rule references a category that does not exist.")
            }
        }

        var budgetKeys = Set<String>()
        for budget in live("budgets") {
            let categoryID = stringValue(budget["categoryId"]) ?? ""
            if !categoryID.isEmpty {
                guard let category = categoryByID[categoryID],
                      (category["type"] as? String) == "expense" else {
                    throw LedgerStateError.message("Budget references a category that does not exist.")
                }
            }
            let key = (stringValue(budget["period"]) ?? "") + "\u{0}" + categoryID
            guard budgetKeys.insert(key).inserted else {
                throw LedgerStateError.message("Only one budget per category and month is allowed.")
            }
            for threshold in intArray(budget["alertThresholds"]) {
                guard (1...100).contains(threshold) else {
                    throw LedgerStateError.message("Budget alert thresholds must be between 1 and 100.")
                }
            }
        }

        let recurringCategoryTypes: [String: String] = [
            "expense": "expense",
            "emi": "expense",
            "income": "income",
            "investment": "investment",
        ]
        for item in live("recurring") {
            guard let accountID = stringValue(item["accountId"]), accountByID[accountID] != nil else {
                throw LedgerStateError.message("Recurring item references an account that does not exist.")
            }
            guard let categoryID = stringValue(item["categoryId"]),
                  let category = categoryByID[categoryID],
                  let type = item["type"] as? String,
                  let expectedType = recurringCategoryTypes[type],
                  (category["type"] as? String) == expectedType else {
                throw LedgerStateError.message("Recurring item category is missing or has the wrong type.")
            }
        }

        for loan in live("emis") {
            if let accountID = stringValue(loan["accountId"]), !accountID.isEmpty,
               accountByID[accountID] == nil {
                throw LedgerStateError.message("Loan references an account that does not exist.")
            }
        }

        for holding in live("investments") {
            if let accountID = stringValue(holding["accountId"]), !accountID.isEmpty,
               accountByID[accountID] == nil {
                throw LedgerStateError.message("Investment references an account that does not exist.")
            }
            if let transferID = stringValue(holding["transferId"]), !transferID.isEmpty {
                guard let transfer = transactionByID[transferID],
                      (transfer["type"] as? String) == "transfer" else {
                    throw LedgerStateError.message("Investment transfer link is invalid.")
                }
            }
        }
    }
}

// MARK: - Category suggestion

enum LedgerCategorySuggestion {
    static func suggest(merchant: String, description: String,
                        tables: [String: [[String: Any]]]) -> String? {
        let merchantText = merchant
        let descriptionText = description
        guard merchantText.count + descriptionText.count <= 4000 else { return nil }
        let text = (merchantText + "\n" + descriptionText).lowercased()

        var categories: [String: [String: Any]] = [:]
        for category in tables["categories"] ?? [] where !LedgerStateValidator.isTombstone(category) {
            let archived = (try? LedgerValue.bool(category["archived"])) ?? false
            if (category["type"] as? String) == "expense" && !archived,
               let id = category["id"] as? String {
                categories[id] = category
            }
        }

        let rules = (tables["categoryRules"] ?? []).compactMap { rule -> (priority: Int, id: String, rule: [String: Any])? in
            guard !LedgerStateValidator.isTombstone(rule),
                  let enabled = try? LedgerValue.bool(rule["enabled"]), enabled,
                  let matchType = rule["matchType"] as? String,
                  ["contains", "startsWith", "regex"].contains(matchType),
                  let categoryID = rule["categoryId"] as? String,
                  categories[categoryID] != nil,
                  let id = rule["id"] as? String else { return nil }
            let priority = (try? LedgerValue.int(rule["priority"])) ?? 0
            return (priority, id, rule)
        }.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return lhs.id < rhs.id
        }

        for entry in rules {
            let rule = entry.rule
            guard let rawPattern = rule["pattern"] as? String, !rawPattern.isEmpty else { continue }
            let matchType = rule["matchType"] as? String ?? ""
            let matched: Bool
            switch matchType {
            case "contains":
                matched = text.contains(rawPattern.lowercased())
            case "startsWith":
                matched = text.hasPrefix(rawPattern.lowercased())
            case "regex":
                guard rawPattern.count <= 200,
                      let regex = try? NSRegularExpression(pattern: rawPattern, options: [.caseInsensitive]) else {
                    matched = false
                    break
                }
                let range = NSRange(text.startIndex..., in: text)
                matched = regex.firstMatch(in: text, options: [], range: range) != nil
            default:
                matched = false
            }
            if matched, let categoryID = rule["categoryId"] as? String,
               categories[categoryID] != nil {
                return categoryID
            }
        }
        return nil
    }
}

// MARK: - Native receipt field extraction

enum LedgerReceiptExtractor {
    static func extract(from text: String) -> [String: String] {
        guard text.count <= 100_000 else { return [:] }
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let merchant = extractMerchant(from: lines)
        let dateText = extractDate(from: text)
        let total = extractTotal(from: lines)
        let description = extractDescription(from: lines)

        return [
            "merchant": merchant,
            "description": description,
            "amount": total.map { String(format: "%.2f", $0) } ?? "",
            "date": dateText,
        ]
    }

    private static func extractMerchant(from lines: [String]) -> String {
        if lines.first?.lowercased() == "amazon.in" { return "Amazon.in" }
        for line in lines.prefix(8) {
            let lower = line.lowercased()
            if lower == "amazon.in" { continue }
            if matches(#"tax invoice|bill of supply|cash memo|original for recipient"#, in: line, caseInsensitive: true) {
                continue
            }
            if matches(#"^(sold by|billing address|shipping address|order number|invoice number)\b"#, in: line, caseInsensitive: true) {
                continue
            }
            return line
        }
        return ""
    }

    private static func extractDate(from text: String) -> String {
        for label in [#"invoice\s*date"#, #"order\s*date"#] {
            let pattern = #"(?i)\b"# + label + #"\b\s*[:#-]?\s*(\d{1,4}[./-]\d{1,2}[./-]\d{2,4})"#
            guard let raw = firstCapture(pattern: pattern, in: text) else { continue }
            for format in [
                "dd.MM.yyyy", "d.M.yyyy", "dd/MM/yyyy", "d/M/yyyy", "dd-MM-yyyy", "d-M-yyyy",
                "yyyy-MM-dd", "yyyy/MM/dd",
                "dd.MM.yy", "d.M.yy", "dd/MM/yy", "d/M/yy", "dd-MM-yy", "d-M-yy",
            ] {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = format
                formatter.isLenient = false
                if let date = formatter.date(from: raw) {
                    let output = DateFormatter()
                    output.locale = Locale(identifier: "en_US_POSIX")
                    output.calendar = Calendar(identifier: .gregorian)
                    output.timeZone = TimeZone(secondsFromGMT: 0)
                    output.dateFormat = "yyyy-MM-dd"
                    return output.string(from: date)
                }
            }
        }
        return ""
    }

    private static func extractTotal(from lines: [String]) -> Double? {
        var labeled: [(priority: Int, index: Int, amount: Double)] = []
        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            let priority: Int
            if matches(#"\binvoice\s*value\b"#, in: lower, caseInsensitive: false) {
                priority = 4
            } else if matches(#"\b(grand\s+total|amount\s+payable|net\s+payable)\b"#, in: lower, caseInsensitive: false) {
                priority = 3
            } else if matches(#"\btotal\b"#, in: lower, caseInsensitive: false)
                        && !matches(#"\b(subtotal|tax\s+total)\b"#, in: lower, caseInsensitive: false) {
                priority = 2
            } else {
                continue
            }
            var candidates = amounts(in: line)
            if candidates.isEmpty, index + 1 < lines.count {
                candidates = amounts(in: lines[index + 1])
            }
            if let last = candidates.last {
                labeled.append((priority, index, last))
            }
        }
        if let winner = labeled.max(by: { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.index < rhs.index
        }) {
            return winner.amount
        }
        let all = lines.flatMap { amounts(in: $0) }
        return all.last
    }

    private static func extractDescription(from lines: [String]) -> String {
        guard let headerIndex = lines.firstIndex(where: { line in
            matches(#"\bdescription\b"#, in: line, caseInsensitive: true)
                && !matches(#"tax invoice|bill of supply"#, in: line, caseInsensitive: true)
        }) else { return "" }
        var itemLines: [String] = []
        for line in lines[(headerIndex + 1)...] {
            if matches(#"\b(total|amount in words|invoice value)\b"#, in: line, caseInsensitive: true) {
                break
            }
            if matches(#"\b(hsn|gst registration|payment transaction|authorized signatory)\b"#, in: line, caseInsensitive: true) {
                continue
            }
            var processed = line
            if let range = firstRange(pattern: #"(?i)₹|\bINR\b"#, in: processed) {
                processed = String(processed[..<range.lowerBound])
            }
            processed = replacing(pattern: #"^\s*\d+\s+"#, in: processed, with: "")
            guard !processed.isEmpty else { continue }
            if fullMatch(pattern: #"[\d\s.,%|/-]+"#, in: processed) { continue }
            itemLines.append(processed)
        }
        return itemLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func amounts(in line: String) -> [Double] {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?<!\d)(?:₹\s*)?(\d{1,3}(?:,\d{3})+|\d+)\.(\d{2})(?!\d)"#
        ) else { return [] }
        let ns = line as NSString
        return regex.matches(in: line, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges >= 3 else { return nil }
            let whole = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
            let fraction = ns.substring(with: match.range(at: 2))
            return Double(whole + "." + fraction)
        }
    }

    private static func matches(_ pattern: String, in text: String, caseInsensitive: Bool) -> Bool {
        firstRange(pattern: pattern, in: text, caseInsensitive: caseInsensitive) != nil
    }

    private static func firstRange(pattern: String, in text: String, caseInsensitive: Bool = true) -> Range<String.Index>? {
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return range
    }

    private static func fullMatch(pattern: String, in text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        guard let match = regex.firstMatch(in: text, range: range) else { return false }
        return match.range == range
    }

    private static func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func replacing(pattern: String, in text: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }
}
