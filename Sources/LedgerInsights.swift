import Foundation

// Calculations and row helpers shared by the Mac and iPhone screens.

// MARK: - Row value helpers

func isoDate(_ value: String) -> Date? { LedgerDate.date(from: value) }

func dateString(_ date: Date) -> String { LedgerDate.string(from: date) }

func dateStringValue(_ value: String?) -> Any {
    guard let value, !value.isEmpty else { return NSNull() }
    return value
}

func dateDisplay(_ value: Any?) -> String {
    guard let value = value as? String, let date = isoDate(value) else { return "—" }
    return date.formatted(.dateTime.month(.abbreviated).day().year())
}

func monthKey(_ value: Any?) -> String {
    String((value as? String ?? "").prefix(7))
}

func monthLabel(_ value: String) -> String {
    guard let date = isoDate(value + "-01") else { return value }
    return date.formatted(.dateTime.month(.abbreviated).year())
}

func string(_ value: Any?) -> String {
    guard let value, !(value is NSNull) else { return "" }
    // `as? Bool` also matches the numbers 0 and 1, so check for real booleans.
    if LedgerValue.isBoolean(value) { return bool(value) ? "true" : "false" }
    return String(describing: value)
}

func bool(_ value: Any?) -> Bool {
    if let value = value as? Bool { return value }
    if let value = value as? NSNumber { return value.boolValue }
    return false
}

func amount(_ value: Any?) -> Double {
    number(value) ?? 0
}

extension [String: Any] {
    /// Row ID for list identity.
    var ledgerID: String { string(self["id"]) }
}

// MARK: - Activity

extension LedgerStore {
    static let paymentMethods = ["Cash", "Card", "UPI", "Bank transfer", "Cheque", "Other"]
    static let entryTypes = ["income", "expense", "emi", "investment", "transfer", "refund", "adjustment"]

    /// Months that have entries, newest first.
    var activityMonths: [String] {
        Set(rows("transactions").map { monthKey($0["date"]) }).sorted(by: >)
    }

    /// Entries for the Activity screen, newest first. "all" turns a filter off.
    /// `payment` is "all" or a payment method; `subcategory` is typed text matched anywhere in the entry's subcategory, ignoring case; `from` and `to` are optional inclusive ISO dates.
    func activity(matching query: String, type: String, month: String,
                  payment: String = "all", subcategory: String = "",
                  from: String? = nil, to: String? = nil) -> [[String: Any]] {
        rows("transactions")
            .filter { type == "all" || string($0["type"]) == type }
            .filter { month == "all" || monthKey($0["date"]) == month }
            .filter { payment == "all" || string($0["paymentMethod"]).caseInsensitiveCompare(payment) == .orderedSame }
            .filter { sub in
                let wanted = subcategory.trimmingCharacters(in: .whitespacesAndNewlines)
                return wanted.isEmpty || string(sub["subcategory"]).localizedCaseInsensitiveContains(wanted)
            }
            .filter { from == nil || string($0["date"]) >= from! }
            .filter { to == nil || string($0["date"]) <= to! }
            .filter { record in
                query.isEmpty || ["title", "category", "subcategory", "payee", "note", "referenceId", "paymentMethod"].contains {
                    string(record[$0]).localizedCaseInsensitiveContains(query)
                }
            }
            .sorted { string($0["date"]) > string($1["date"]) }
    }
}

// MARK: - Overview

struct CashFlowPoint: Identifiable {
    let month: String
    let type: String
    let amount: Double
    var id: String { "\(month)-\(type)" }
}

struct CategoryTotal: Identifiable {
    let name: String
    let amount: Double
    let total: Double
    var id: String { name }
}

/// Everything the Overview screen shows for one month.
struct LedgerOverview {
    let month: Date
    /// Entries dated in `month`, newest first.
    let transactions: [[String: Any]]
    let income: Double
    let outflow: Double
    let cashFlow: [CashFlowPoint]
    let categoryTotals: [CategoryTotal]

    var net: Double { income - outflow }

    init(month: Date, transactions all: [[String: Any]]) {
        self.month = month
        let byMonth = Dictionary(grouping: all) { monthKey($0["date"]) }
        let current = (byMonth[monthKey(dateString(month))] ?? [])
            .sorted { string($0["date"]) > string($1["date"]) }
        transactions = current
        income = Self.income(current)
        let outflow = Self.outflow(current)
        self.outflow = outflow
        cashFlow = (0..<6).reversed().flatMap { offset -> [CashFlowPoint] in
            guard let date = Calendar.current.date(byAdding: .month, value: -offset, to: month) else { return [] }
            let rows = byMonth[monthKey(dateString(date))] ?? []
            let label = date.formatted(.dateTime.month(.abbreviated))
            return [CashFlowPoint(month: label, type: "Income", amount: Self.income(rows)),
                    CashFlowPoint(month: label, type: "Outflow", amount: max(0, Self.outflow(rows)))]
        }
        let spending = current.filter(Self.isSpending)
        categoryTotals = Array(Dictionary(grouping: spending) { string($0["category"]) }
            .map { key, rows in
                CategoryTotal(name: key.isEmpty ? "Uncategorised" : key,
                              amount: Self.outflow(rows), total: max(1, outflow))
            }
            .filter { $0.amount > 0 }
            .sorted { $0.amount > $1.amount }
            .prefix(6))
    }

    private static func isSpending(_ row: [String: Any]) -> Bool {
        ["expense", "emi", "refund"].contains(string(row["type"]))
    }

    private static func income(_ rows: [[String: Any]]) -> Double {
        rows.filter { string($0["type"]) == "income" }.reduce(0) { $0 + amount($1["amount"]) }
    }

    /// Expenses and EMI payments, less refunds.
    private static func outflow(_ rows: [[String: Any]]) -> Double {
        rows.filter(isSpending).reduce(0) {
            $0 + (string($1["type"]) == "refund" ? -amount($1["amount"]) : amount($1["amount"]))
        }
    }
}

// MARK: - Balances and budgets

struct AccountBalance: Identifiable {
    let record: [String: Any]
    let balance: Decimal

    var id: String { string(record["id"]) }
    var name: String { string(record["name"]) }
    var type: String { string(record["type"]) }
    var currency: String { string(record["currency"]) }
    var archived: Bool { bool(record["archived"]) }
}

struct BudgetProgress: Identifiable {
    let id: String
    let name: String
    let spent: Double
    let limit: Double
    let progress: Double
}

extension LedgerStore {
    var accountBalances: [AccountBalance] {
        func decimal(_ value: Any?) -> Decimal { LedgerStateValidator.decimalFromAny(value) ?? 0 }
        var changes: [String: Decimal] = [:]
        for transaction in rows("transactions") {
            let value = decimal(transaction["amount"])
            let accountID = string(transaction["accountId"])
            switch string(transaction["type"]) {
            case "income", "refund", "adjustment":
                changes[accountID, default: 0] += value
            case "expense", "emi", "investment":
                changes[accountID, default: 0] -= value
            case "transfer":
                changes[accountID, default: 0] -= value
                changes[string(transaction["transferToAccountId"]), default: 0] += value
            default:
                break
            }
        }
        return rows("accounts").map {
            AccountBalance(record: $0, balance: decimal($0["openingBalance"]) + (changes[string($0["id"])] ?? 0))
        }
    }

    /// Open accounts included in net worth, totalled per currency.
    var netWorthByCurrency: [(currency: String, total: Decimal)] {
        var totals: [String: Decimal] = [:]
        for item in accountBalances where !item.archived && bool(item.record["includeInNetWorth"]) {
            totals[item.currency, default: 0] += item.balance
        }
        return totals.sorted { $0.key < $1.key }.map { (currency: $0.key, total: $0.value) }
    }

    /// Months that have a budget, plus the current month, newest first.
    var budgetMonths: [String] {
        Set(rows("budgets").map { string($0["period"]) } + [monthKey(dateString(.now))]).sorted(by: >)
    }

    func budgetProgress(month: String) -> [BudgetProgress] {
        let spending = rows("transactions").filter {
            monthKey($0["date"]) == month && ["expense", "emi"].contains(string($0["type"]))
        }
        return rows("budgets").filter { string($0["period"]) == month }.map { budget in
            let categoryID = string(budget["categoryId"])
            let spent = spending
                .filter { categoryID.isEmpty || string($0["categoryId"]) == categoryID }
                .reduce(0) { $0 + amount($1["amount"]) }
            let limit = amount(budget["amount"])
            return BudgetProgress(
                id: string(budget["id"]),
                name: categoryID.isEmpty ? "Overall budget" : categoryName(categoryID),
                spent: spent,
                limit: limit,
                progress: limit > 0 ? min(1.5, spent / limit) : 0
            )
        }
    }

    func categoryName(_ id: String) -> String {
        rows("categories").first { string($0["id"]) == id }.map { string($0["name"]) } ?? "Missing category"
    }

    func setArchived(_ table: LedgerTable, record: [String: Any], archived: Bool) async {
        await update(table, id: string(record["id"]), record: ["archived": archived])
    }
}

// MARK: - Budget alerts

struct BudgetAlert: Identifiable {
    let id: String
    let name: String
    let spent: Double
    let limit: Double
    /// Whole percent of the limit spent.
    let percent: Int
    /// The highest alert threshold the spending has reached.
    let threshold: Int
    var isOver: Bool { spent > limit }
}

extension LedgerStore {
    /// Budgets for `month` whose spending has reached one of their alert
    /// thresholds (80% and 100% when a budget sets none), worst first.
    func budgetAlerts(month: String) -> [BudgetAlert] {
        let budgets = Dictionary(rows("budgets").map { (string($0["id"]), $0) }, uniquingKeysWith: { first, _ in first })
        return budgetProgress(month: month).compactMap { item in
            guard item.limit > 0 else { return nil }
            let percent = Int((item.spent / item.limit * 100).rounded(.down))
            let configured = (budgets[item.id]?["alertThresholds"] as? [Int]) ?? []
            let thresholds = configured.isEmpty ? [80, 100] : configured
            guard let reached = thresholds.filter({ $0 > 0 && percent >= $0 }).max() else { return nil }
            return BudgetAlert(id: item.id, name: item.name, spent: item.spent, limit: item.limit,
                               percent: percent, threshold: reached)
        }
        .sorted { ($0.percent, $0.name) > ($1.percent, $1.name) }
    }
}

// MARK: - Duplicate check

extension LedgerStore {
    /// Live entries that have the same amount and reference ID as `record`
    /// (ignoring case and surrounding spaces). Empty when `record` has no
    /// reference ID. The entry itself is never a match.
    func duplicateEntries(for record: [String: Any]) -> [[String: Any]] {
        let reference = string(record["referenceId"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reference.isEmpty, let value = LedgerStateValidator.decimalFromAny(record["amount"]) else { return [] }
        let ownID = string(record["id"])
        return rows("transactions").filter { other in
            string(other["id"]) != ownID
                && string(other["referenceId"]).trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(reference) == .orderedSame
                && LedgerStateValidator.decimalFromAny(other["amount"]) == value
        }
    }
}

// MARK: - Recurring entries

extension LedgerStore {
    /// Posts every due recurring entry and returns how many were saved.
    @discardableResult
    func postDueRecurring() async -> Int {
        let today = dateString(.now)
        // Include tombstones: a deleted recurring entry must not be posted again.
        var knownIDs = Set((tables["transactions"] ?? []).map { string($0["id"]) })
        var newTransactions: [[String: Any]] = []
        var skippedForMissingLinks = false
        var recurring = rows("recurring")
        for index in recurring.indices where bool(recurring[index]["enabled"]) {
            let item = recurring[index]
            let itemID = string(item["id"])
            let start = string(item["startDate"])
            guard !start.isEmpty else { continue }
            let frequency = string(item["frequency"])
            let interval = max(1, Int(number(item["interval"]) ?? 1))
            var due = string(item["lastPostedDate"]).isEmpty ? start : nextDate(
                string(item["lastPostedDate"]), frequency: frequency, interval: interval,
                dueDay: Int(number(item["dueDay"]) ?? 1)
            )
            var count = 0
            while due <= today && count < 120 {
                if let endDate = item["endDate"] as? String, !endDate.isEmpty, due > endDate { break }
                let generatedID = "rec-\(itemID)-\(due)"
                if !knownIDs.contains(generatedID) {
                    // Without its account and category the entry cannot be posted. Leave it
                    // unposted (not marked as done) so it is not lost silently.
                    guard let account = rows("accounts").first(where: { string($0["id"]) == string(item["accountId"]) }),
                          let category = rows("categories").first(where: { string($0["id"]) == string(item["categoryId"]) }) else {
                        skippedForMissingLinks = true
                        break
                    }
                    knownIDs.insert(generatedID)
                    newTransactions.append([
                        "id": generatedID, "type": item["type"] ?? "expense", "title": item["title"] ?? "",
                        "category": category["name"] ?? "", "categoryId": item["categoryId"] ?? NSNull(),
                        "amount": item["amount"] ?? 0, "date": due, "note": item["note"] ?? "",
                        "accountId": item["accountId"] ?? "", "currency": account["currency"] ?? "INR",
                        "loanId": NSNull(), "transferToAccountId": NSNull(), "transferId": NSNull(),
                        "relatedTransactionId": NSNull(), "subcategory": "", "payee": "", "referenceId": NSNull(), "tags": [String](),
                        "paymentMethod": "", "attachment": NSNull(), "time": "", "timezone": TimeZone.current.identifier,
                        "createdAt": LedgerDate.timestampString(from: .now), "updatedAt": LedgerDate.timestampString(from: .now),
                        "source": "recurring", "deletedAt": NSNull(), "principalAmount": NSNull(), "interestAmount": NSNull(),
                    ])
                }
                recurring[index]["lastPostedDate"] = due
                due = nextDate(due, frequency: frequency, interval: interval, dueDay: Int(number(item["dueDay"]) ?? 1))
                count += 1
            }
        }
        guard !newTransactions.isEmpty else {
            errorMessage = skippedForMissingLinks
                ? "A recurring entry could not be posted because its account or category is missing. Edit it and try again."
                : "No recurring entries are due."
            return 0
        }
        await saveRecurringPost(newTransactions: newTransactions, recurring: recurring)
        if skippedForMissingLinks {
            errorMessage = "Some recurring entries were not posted because their account or category is missing."
        }
        let savedIDs = Set(rows("transactions").map { string($0["id"]) })
        return newTransactions.filter { savedIDs.contains(string($0["id"])) }.count
    }
}


// MARK: - Recurring reminders

struct RecurringReminder: Identifiable {
    let id: String
    let title: String
    let amount: Double
    let type: String
    /// The earliest date not yet posted.
    let due: String
    /// Calendar days from today to `due`; negative when late.
    let daysAway: Int
    /// Occurrences dated today or earlier that are not posted yet.
    let pendingCount: Int
    var isDue: Bool { daysAway <= 0 }
}

extension LedgerStore {
    /// Enabled recurring entries that are due, or fall due within `lookaheadDays`.
    /// Due entries come first, then by date.
    func recurringReminders(today: String = dateString(.now), lookaheadDays: Int = 7) -> [RecurringReminder] {
        guard let todayDate = isoDate(today) else { return [] }
        let knownIDs = Set((tables["transactions"] ?? []).map { string($0["id"]) })
        var result: [RecurringReminder] = []
        for item in rows("recurring") where bool(item["enabled"]) {
            let itemID = string(item["id"])
            let start = string(item["startDate"])
            guard !start.isEmpty else { continue }
            let frequency = string(item["frequency"])
            let interval = max(1, Int(number(item["interval"]) ?? 1))
            let dueDay = Int(number(item["dueDay"]) ?? 1)
            let endDate = string(item["endDate"])
            var due = string(item["lastPostedDate"]).isEmpty ? start
                : nextDate(string(item["lastPostedDate"]), frequency: frequency, interval: interval, dueDay: dueDay)
            var pending = 0
            var first: String?
            var steps = 0
            while steps < 120 {
                steps += 1
                if !endDate.isEmpty, due > endDate { break }
                let posted = knownIDs.contains("rec-\(itemID)-\(due)")
                if due <= today {
                    if !posted { pending += 1; first = first ?? due }
                } else {
                    if first == nil, !posted { first = due }
                    break
                }
                let next = nextDate(due, frequency: frequency, interval: interval, dueDay: dueDay)
                if next == due { break }
                due = next
            }
            guard let firstDue = first, let dueDate = isoDate(firstDue) else { continue }
            let days = Calendar.current.dateComponents([.day], from: todayDate, to: dueDate).day ?? 0
            guard days <= lookaheadDays else { continue }
            result.append(RecurringReminder(id: itemID, title: string(item["title"]), amount: amount(item["amount"]),
                                            type: string(item["type"]), due: firstDue, daysAway: days,
                                            pendingCount: pending))
        }
        return result.sorted { ($0.due, $0.title) < ($1.due, $1.title) }
    }
}

private func nextDate(_ value: String, frequency: String, interval: Int, dueDay: Int) -> String {
    guard let date = isoDate(value) else { return value }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let component: Calendar.Component = frequency == "weekly" ? .day : (frequency == "yearly" ? .year : .month)
    let amount = frequency == "weekly" ? interval * 7 : interval
    guard let shifted = calendar.date(byAdding: component, value: amount, to: date) else { return value }
    if frequency == "monthly", let range = calendar.range(of: .day, in: .month, for: shifted) {
        var components = calendar.dateComponents([.year, .month], from: shifted)
        components.day = min(max(1, dueDay), range.count)
        return dateString(calendar.date(from: components) ?? shifted)
    }
    return dateString(shifted)
}

/// The on-screen name of a stored option such as an entry or account type.
func optionLabel(_ value: String) -> String {
    switch value {
    case "": "Not set"
    case "emi", "EMI": "EMI"
    case "UPI": "UPI"
    case "startsWith": "Starts with"
    case "credit-card": "Credit card"
    default: value.capitalized
    }
}

func entryCountLabel(_ count: Int) -> String {
    count == 1 ? "1 entry" : "\(count) entries"
}

func itemCountLabel(_ count: Int) -> String {
    count == 1 ? "1 item" : "\(count) items"
}
