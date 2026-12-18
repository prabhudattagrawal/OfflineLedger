import Charts
import SwiftUI

// Views used by both the Mac and the iPhone app.

extension Color {
    #if os(macOS)
    static let ledgerAccent = Color(nsColor: NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return dark
            ? NSColor(srgbRed: 0x00 / 255.0, green: 0xB8 / 255.0, blue: 0xBB / 255.0, alpha: 1)
            : NSColor(srgbRed: 0x00 / 255.0, green: 0x90 / 255.0, blue: 0x93 / 255.0, alpha: 1)
    })
    #else
    static let ledgerAccent = Color.accentColor
    #endif
}

func money(_ value: Double, currency: String = "INR") -> String {
    ledgerMoney(Decimal(value), currencyCode: currency.isEmpty ? "INR" : currency)
}

// MARK: - Sections

enum LedgerPage: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case activity = "Activity"
    case accounts = "Accounts"
    case categories = "Categories"
    case budgets = "Budgets"
    case recurring = "Recurring"
    case loans = "Loans"
    case investments = "Investments"
    case settings = "Settings"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .activity: "list.bullet.rectangle"
        case .accounts: "building.columns"
        case .categories: "tag"
        case .budgets: "chart.pie"
        case .recurring: "arrow.clockwise"
        case .loans: "house"
        case .investments: "chart.line.uptrend.xyaxis"
        case .settings: "gearshape"
        }
    }
    var table: LedgerTable? {
        switch self {
        case .activity: .transactions
        case .accounts: .accounts
        case .categories: .categories
        case .budgets: .budgets
        case .recurring: .recurring
        case .loans: .emis
        case .investments: .investments
        default: nil
        }
    }

    var addLabel: String {
        switch self {
        case .activity: "entry"
        case .loans: "loan"
        case .investments: "investment"
        case .categories: "category"
        case .budgets: "budget"
        case .recurring: "item"
        default: "account"
        }
    }

    var description: String {
        switch self {
        case .accounts: "Balances derive from opening amounts and linked transactions."
        case .categories: "Manage categories and automatic categorisation rules."
        case .budgets: "Set monthly limits and review spending."
        case .recurring: "Manage schedules and post due entries."
        case .loans: "Track loan balances and EMI payments."
        case .investments: "Track holdings and value."
        default: ""
        }
    }
}

// MARK: - Record summaries (recurring, loans, investments)

func recordTitle(_ record: [String: Any]) -> String {
    ["name", "title"].map { string(record[$0]) }.first { !$0.isEmpty } ?? "Ledger item"
}

func recordSubtitle(_ record: [String: Any]) -> String {
    ["type", "category", "frequency", "lender"].compactMap { key in
        let value = string(record[key])
        guard !value.isEmpty else { return nil }
        return key == "type" || key == "frequency" ? optionLabel(value) : value
    }.joined(separator: " · ")
}

func recordValue(_ record: [String: Any], in table: LedgerTable) -> String {
    switch table {
    case .emis: money(amount(record["emi"]))
    case .investments: money(amount(record["value"]))
    default: money(amount(record["amount"]))
    }
}

// MARK: - Cards

struct MetricCard: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Spacer()
                    Image(systemName: symbol).foregroundStyle(tint).frame(height: 18)
                }
                Text(value).font(.title2.bold()).monospacedDigit()
                    .minimumScaleFactor(0.75).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 57, alignment: .top)
        } label: {
            Text(title).foregroundStyle(.secondary)
        }
    }
}

struct LedgerCardStyle: GroupBoxStyle {
    private var cardBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            configuration.label
                .font(.headline)
                .padding(.horizontal, 22)
                .padding(.top, 21)
            configuration.content
                .padding(.horizontal, 22)
                .padding(.vertical, 19)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
    }
}

struct CashFlowCard: View {
    let points: [CashFlowPoint]

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text("Monthly cash flow").font(.headline)
                Chart(points) { datum in
                    BarMark(
                        x: .value("Month", datum.month),
                        y: .value("Amount", datum.amount)
                    )
                    .foregroundStyle(by: .value("Type", datum.type))
                    .position(by: .value("Type", datum.type))
                }
                .chartForegroundStyleScale(["Income": Color.green, "Outflow": Color.red])
                .frame(height: 236)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ExpenseCategoriesCard: View {
    let totals: [CategoryTotal]

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text("Expense categories").font(.headline)
                ForEach(totals) { item in
                    HStack {
                        Text(item.name)
                        Spacer()
                        Text(money(item.amount)).monospacedDigit()
                    }
                    ProgressView(value: min(1, item.total > 0 ? item.amount / item.total : 0))
                        .tint(Color.ledgerAccent)
                }
                if totals.isEmpty {
                    Label("No expenses", systemImage: "chart.pie")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct UpcomingEMIsCard: View {
    let loans: [[String: Any]]

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text("Upcoming EMIs").font(.headline)
                ForEach(Array(loans.enumerated()), id: \.offset) { _, loan in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(string(loan["name"])).font(.subheadline.weight(.semibold))
                            Text("Due day \(string(loan["dueDay"]))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(money(amount(loan["emi"]))).font(.subheadline.weight(.semibold))
                    }
                }
                if loans.isEmpty {
                    Text("No loans recorded.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Recurring entries that are due or about to be, and budgets near or past their limit.
struct RemindersCard: View {
    @EnvironmentObject private var store: LedgerStore
    let month: String
    @State private var postedCount: Int?

    var body: some View {
        let reminders = store.recurringReminders()
        let alerts = store.budgetAlerts(month: month)
        if !reminders.isEmpty || !alerts.isEmpty || postedCount != nil { card(reminders, alerts) }
    }

    private func card(_ reminders: [RecurringReminder], _ alerts: [BudgetAlert]) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Reminders", systemImage: "bell.badge").font(.headline)
                    Spacer()
                    if reminders.contains(where: \.isDue) {
                        Button("Post due now") {
                            Task {
                                let count = await store.postDueRecurring()
                                if count > 0 { postedCount = count }
                            }
                        }
                        .disabled(store.isBusy)
                    }
                }
                if let count = postedCount {
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("\(entryCountLabel(count)) added to Activity.").font(.subheadline)
                        Spacer()
                        Button("Dismiss") { postedCount = nil }
                    }
                }
                ForEach(reminders) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: item.isDue ? "exclamationmark.circle.fill" : "clock")
                            .foregroundStyle(item.isDue ? .orange : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.subheadline.weight(.semibold))
                            Text(Self.dueText(item)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(money(item.amount)).font(.subheadline.monospacedDigit())
                    }
                }
                ForEach(alerts) { alert in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: alert.isOver ? "exclamationmark.triangle.fill" : "exclamationmark.triangle")
                            .foregroundStyle(alert.isOver ? .red : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(alert.name).font(.subheadline.weight(.semibold))
                            Text(alert.isOver
                                 ? "Over budget: \(money(alert.spent)) of \(money(alert.limit))"
                                 : "\(alert.percent)% used: \(money(alert.spent)) of \(money(alert.limit))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func dueText(_ item: RecurringReminder) -> String {
        let date = dateDisplay(item.due)
        switch item.daysAway {
        case ..<0:
            let late = item.pendingCount > 1 ? "\(item.pendingCount) entries overdue since" : "Overdue since"
            return "\(late) \(date)"
        case 0: return "Due today"
        case 1: return "Due tomorrow"
        default: return "Due in \(item.daysAway) days, \(date)"
        }
    }
}

struct BudgetProgressRow: View {
    let item: BudgetProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.headline)
                    Text("\(money(item.spent)) spent of \(money(item.limit))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Int(item.progress * 100))%")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(item.progress >= 1 ? .red : (item.progress >= 0.8 ? .orange : .secondary))
            }
            ProgressView(value: min(1, item.progress))
                .tint(item.progress >= 1 ? .red : (item.progress >= 0.8 ? .orange : Color.ledgerAccent))
        }
    }
}

struct LedgerEntryRow: View {
    let record: [String: Any]
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(string(record["title"])).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("\(categoryLine) · \(dateDisplay(record["date"]))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if !string(record["referenceId"]).isEmpty {
                    Text("Ref \(string(record["referenceId"]))")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(amountText)
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(tint)
        }
        .padding(.vertical, 9)
    }

    private var type: String { optionLabel(string(record["type"])) }
    /// "Category" or "Category › Subcategory".
    private var categoryLine: String {
        let category = string(record["category"]).isEmpty ? type : string(record["category"])
        let sub = string(record["subcategory"]).trimmingCharacters(in: .whitespaces)
        return sub.isEmpty ? category : "\(category) › \(sub)"
    }
    private var tint: Color {
        switch string(record["type"]) {
        case "income", "refund": .green
        case "adjustment": amount(record["amount"]) >= 0 ? .green : .orange
        default: .red
        }
    }
    private var icon: String {
        switch string(record["type"]) {
        case "income": "arrow.down.left"
        case "transfer": "arrow.left.arrow.right"
        case "refund": "arrow.uturn.backward"
        case "investment": "chart.line.uptrend.xyaxis"
        default: "arrow.up.right"
        }
    }
    private var amountText: String {
        let value = money(abs(amount(record["amount"])), currency: string(record["currency"]))
        switch string(record["type"]) {
        case "income", "refund": return "+\(value)"
        case "adjustment": return amount(record["amount"]) >= 0 ? "+\(value)" : "−\(value)"
        default: return "−\(value)"
        }
    }
}

// MARK: - Record editor

struct EditorSelection: Identifiable {
    let id = UUID()
    let table: LedgerTable
    let record: [String: Any]?
}

enum NativeFieldKind {
    case text, amount, date, choice, toggle, tags, integer, decimal
}

struct NativeChoice: Identifiable {
    let id: String
    let title: String
}

struct NativeField: Identifiable {
    let id: String
    let title: String
    let kind: NativeFieldKind
    var choices: [NativeChoice] = []
    var required = false
}

struct NativeRecordEditor: View {
    @EnvironmentObject private var store: LedgerStore
    @Environment(\.dismiss) private var dismiss
    let selection: EditorSelection
    @State private var values: [String: String]
    @State private var validationError: String?
    @State private var duplicateMessage: String?

    init(selection: EditorSelection, store: LedgerStore) {
        self.selection = selection
        _values = State(initialValue: Self.initialValues(selection, store: store))
    }

    private var title: String {
        selection.record == nil ? "Add \(tableLabel)" : "Edit \(tableLabel)"
    }

    var body: some View {
        platformBody
            .onChange(of: values["type"]) { _, _ in selectMatchingCategory() }
            .alert("Could Not Save", isPresented: Binding(
                get: { validationError != nil },
                set: { if !$0 { validationError = nil } }
            )) {
                Button("OK", role: .cancel) { validationError = nil }
            } message: {
                Text(validationError ?? "")
            }
            .alert("Possible Duplicate", isPresented: Binding(
                get: { duplicateMessage != nil },
                set: { if !$0 { duplicateMessage = nil } }
            )) {
                Button("Save Anyway") { Task { await saveRecord(allowDuplicate: true) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(duplicateMessage ?? "")
            }
    }

    #if os(macOS)
    private var platformBody: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.title2.bold())
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { Task { await saveRecord() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
            Divider()
            form.formStyle(.grouped)
        }
        .frame(minWidth: 480, minHeight: 520)
    }
    #else
    private var platformBody: some View {
        NavigationStack {
            form
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { Task { await saveRecord() } }
                            .disabled(store.isBusy)
                    }
                }
        }
    }
    #endif

    private var form: some View {
        Form {
            ForEach(fields) { field in
                fieldView(field)
            }
        }
    }

    /// Category choices depend on the entry type, so replace a category that
    /// no longer fits when the type changes.
    private func selectMatchingCategory() {
        guard let choices = fields.first(where: { $0.id == "categoryId" })?.choices,
              !choices.contains(where: { $0.id == values["categoryId"] }) else { return }
        values["categoryId"] = choices.first?.id ?? ""
    }

    private var tableLabel: String {
        switch selection.table {
        case .transactions: values["type"].map(optionLabel) ?? "entry"
        case .accounts: "Account"
        case .categories: "Category"
        case .categoryRules: "Rule"
        case .budgets: "Budget"
        case .emis: "Loan"
        case .investments: "Investment"
        case .recurring: "Recurring Entry"
        }
    }

    private var fields: [NativeField] {
        switch selection.table {
        case .transactions: transactionFields
        case .accounts: [
            NativeField(id: "name", title: "Account name", kind: .text, required: true),
            NativeField(id: "type", title: "Account type", kind: .choice, choices: choices(["cash", "savings", "current", "credit-card", "wallet", "investment", "loan", "custom"])),
            NativeField(id: "currency", title: "Currency code", kind: .text, required: true),
            NativeField(id: "openingBalance", title: "Opening balance", kind: .amount, required: true),
            NativeField(id: "openingDate", title: "Opening date", kind: .date, required: true),
            NativeField(id: "includeInNetWorth", title: "Include in net worth", kind: .toggle),
            NativeField(id: "archived", title: "Archived", kind: .toggle),
        ]
        case .categories: [
            NativeField(id: "name", title: "Category name", kind: .text, required: true),
            NativeField(id: "type", title: "Category type", kind: .choice, choices: choices(["expense", "income", "investment"])),
            NativeField(id: "archived", title: "Archived", kind: .toggle),
        ]
        case .categoryRules: [
            NativeField(id: "pattern", title: "Match pattern", kind: .text, required: true),
            NativeField(id: "matchType", title: "Match type", kind: .choice, choices: choices(["contains", "startsWith", "regex"])),
            NativeField(id: "categoryId", title: "Category", kind: .choice, choices: categoryChoices(type: nil)),
            NativeField(id: "priority", title: "Priority", kind: .integer),
            NativeField(id: "enabled", title: "Enabled", kind: .toggle),
        ]
        case .budgets: [
            NativeField(id: "period", title: "Month (YYYY-MM)", kind: .text, required: true),
            NativeField(id: "categoryId", title: "Category", kind: .choice, choices: [NativeChoice(id: "", title: "Overall budget")] + categoryChoices(type: "expense")),
            NativeField(id: "amount", title: "Budget amount", kind: .amount, required: true),
            NativeField(id: "rollover", title: "Rollover unused", kind: .toggle),
            NativeField(id: "alertThresholds", title: "Alert thresholds (comma-separated)", kind: .tags),
        ]
        case .emis: [
            NativeField(id: "name", title: "Loan name", kind: .text, required: true),
            NativeField(id: "lender", title: "Lender", kind: .text),
            NativeField(id: "emi", title: "Monthly EMI", kind: .amount, required: true),
            NativeField(id: "balance", title: "Outstanding balance", kind: .amount, required: true),
            NativeField(id: "dueDay", title: "Due day", kind: .integer),
            NativeField(id: "rate", title: "Annual interest rate (%)", kind: .decimal),
            NativeField(id: "original", title: "Original amount", kind: .amount),
            NativeField(id: "tenureMonths", title: "Tenure (months)", kind: .integer),
            NativeField(id: "accountId", title: "Payment account", kind: .choice, choices: accountChoices),
        ]
        case .investments: [
            NativeField(id: "title", title: "Investment name", kind: .text, required: true),
            NativeField(id: "category", title: "Asset type", kind: .choice, choices: choices(["Index fund", "Stocks", "Mutual fund", "Retirement", "Fixed income", "Cash", "Other"])),
            NativeField(id: "units", title: "Units", kind: .decimal),
            NativeField(id: "cost", title: "Amount invested", kind: .amount, required: true),
            NativeField(id: "value", title: "Current value", kind: .amount, required: true),
            NativeField(id: "date", title: "Purchase/update date", kind: .date, required: true),
            NativeField(id: "note", title: "Note", kind: .text),
            NativeField(id: "accountId", title: "Funding account", kind: .choice, choices: accountChoices),
        ]
        case .recurring: [
            NativeField(id: "title", title: "Description", kind: .text, required: true),
            NativeField(id: "type", title: "Entry type", kind: .choice, choices: choices(["expense", "income", "emi", "investment"])),
            NativeField(id: "amount", title: "Amount", kind: .amount, required: true),
            NativeField(id: "categoryId", title: "Category", kind: .choice, choices: categoryChoices(type: recurringCategoryType)),
            NativeField(id: "accountId", title: "Account", kind: .choice, choices: accountChoices),
            NativeField(id: "frequency", title: "Frequency", kind: .choice, choices: choices(["weekly", "monthly", "yearly"])),
            NativeField(id: "interval", title: "Repeat interval", kind: .integer),
            NativeField(id: "dueDay", title: "Due day of month", kind: .integer),
            NativeField(id: "startDate", title: "Start date", kind: .date, required: true),
            NativeField(id: "endDate", title: "End date", kind: .date),
            NativeField(id: "enabled", title: "Enabled", kind: .toggle),
            NativeField(id: "note", title: "Note", kind: .text),
        ]
        }
    }

    private var transactionFields: [NativeField] {
        let type = values["type"] ?? "expense"
        let categoryType = type == "income" ? "income" : (type == "investment" ? "investment" : "expense")
        var result = [
            NativeField(id: "type", title: "Entry type", kind: .choice, choices: choices(["expense", "income", "emi", "investment", "transfer", "refund", "adjustment"])),
            NativeField(id: "title", title: "Description", kind: .text, required: true),
            NativeField(id: "amount", title: "Amount", kind: .amount, required: true),
        ]
        if !["transfer", "adjustment"].contains(type) {
            result.append(NativeField(id: "categoryId", title: "Category", kind: .choice, choices: categoryChoices(type: categoryType)))
        }
        result.append(NativeField(id: "date", title: "Date", kind: .date, required: true))
        result.append(NativeField(id: "accountId", title: "Account", kind: .choice, choices: accountChoices))
        if type == "transfer" {
            result.append(NativeField(id: "transferToAccountId", title: "To account", kind: .choice, choices: accountChoices.filter { $0.id != values["accountId"] }))
        }
        if type == "refund" {
            result.append(NativeField(id: "relatedTransactionId", title: "Original expense", kind: .choice, choices: refundChoices))
        }
        if type == "emi" {
            result.append(NativeField(id: "loanId", title: "Loan", kind: .choice, choices: loanChoices))
            result += [
                NativeField(id: "principalAmount", title: "Principal portion", kind: .amount),
                NativeField(id: "interestAmount", title: "Interest portion", kind: .amount),
            ]
        }
        if ["income", "expense"].contains(type) {
            result.append(NativeField(id: "subcategory", title: "Subcategory", kind: .text))
            result.append(NativeField(id: "referenceId", title: "Reference ID", kind: .text))
        }
        result += [
            NativeField(id: "payee", title: "Payee / merchant", kind: .text),
            NativeField(id: "paymentMethod", title: "Payment method", kind: .choice, choices: choices(["", "Cash", "Card", "UPI", "Bank transfer", "Cheque", "Other"])),
            NativeField(id: "tags", title: "Tags (comma-separated)", kind: .tags),
            NativeField(id: "time", title: "Time (HH:mm)", kind: .text),
            NativeField(id: "note", title: "Note", kind: .text),
        ]
        return result
    }

    private var recurringCategoryType: String? {
        switch values["type"] {
        case "income": "income"
        case "investment": "investment"
        default: "expense"
        }
    }
    private var accountChoices: [NativeChoice] {
        store.rows("accounts")
            .filter { !bool($0["archived"]) }
            .map { NativeChoice(id: string($0["id"]), title: "\(string($0["name"])) · \(string($0["currency"]))") }
    }
    private var refundChoices: [NativeChoice] {
        store.rows("transactions")
            .filter { ["expense", "emi"].contains(string($0["type"])) }
            .map { NativeChoice(id: string($0["id"]), title: "\(string($0["title"])) · \(money(amount($0["amount"])))") }
    }
    private var loanChoices: [NativeChoice] {
        store.rows("emis").map { NativeChoice(id: string($0["id"]), title: string($0["name"])) }
    }

    private func categoryChoices(type: String?) -> [NativeChoice] {
        store.rows("categories")
            .filter { !bool($0["archived"]) && (type == nil || string($0["type"]) == type) }
            .map { NativeChoice(id: string($0["id"]), title: string($0["name"])) }
    }
    private func choices(_ values: [String]) -> [NativeChoice] {
        values.map { NativeChoice(id: $0, title: optionLabel($0)) }
    }

    @ViewBuilder
    private func fieldView(_ field: NativeField) -> some View {
        switch field.kind {
        case .choice:
            let selected = values[field.id] ?? ""
            Picker(field.title, selection: binding(field.id)) {
                if !field.choices.contains(where: { $0.id == selected }) {
                    Text("Select").tag(selected)
                }
                ForEach(field.choices) { choice in Text(choice.title).tag(choice.id) }
            }
        case .toggle:
            Toggle(field.title, isOn: Binding(
                get: { values[field.id] == "true" },
                set: { values[field.id] = $0 ? "true" : "false" }
            ))
        case .date:
            if !field.required {
                Toggle("Set \(field.title.lowercased())", isOn: Binding(
                    get: { !(values[field.id] ?? "").isEmpty },
                    set: { values[field.id] = $0 ? dateString(.now) : "" }
                ))
            }
            if field.required || !(values[field.id] ?? "").isEmpty {
                DatePicker(field.title, selection: dateBinding(field.id),
                           in: LedgerDate.supportedRange, displayedComponents: .date)
            }
        case .amount, .decimal, .integer, .tags, .text:
            textField(field)
        }
    }

    @ViewBuilder
    private func textField(_ field: NativeField) -> some View {
        #if os(macOS)
        TextField(field.title, text: binding(field.id))
        #else
        // iOS hides a field's title once it has text, so show it as a label.
        // The long "(comma-separated)" hint moves to the placeholder so the
        // label fits on a phone; units such as "(months)" stay in the label.
        let longHint = " (comma-separated)"
        let isList = field.title.hasSuffix(longHint)
        let prompt = isList ? "Comma-separated" : (field.required ? "Required" : "Optional")
        LabeledContent(isList ? String(field.title.dropLast(longHint.count)) : field.title) {
            TextField(prompt, text: binding(field.id))
                .noAutocapitalization()
                .multilineTextAlignment(.trailing)
                .keyboardType([.amount, .decimal, .integer].contains(field.kind) ? .numbersAndPunctuation : .default)
                .accessibilityLabel(field.title)
        }
        #endif
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(
            get: { values[key] ?? "" },
            set: { values[key] = String($0.prefix(LedgerStateValidator.maximumTextLength)) }
        )
    }

    private func dateBinding(_ key: String) -> Binding<Date> {
        Binding(
            get: { isoDate(values[key] ?? "") ?? .now },
            set: { values[key] = dateString($0) }
        )
    }

    private func saveRecord(allowDuplicate: Bool = false) async {
        guard fields.filter(\.required).allSatisfy({ !(values[$0.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }) else {
            validationError = "Fill all required fields."
            return
        }
        var record = selection.record ?? [:]
        if record["id"] == nil { record["id"] = UUID().uuidString.lowercased() }
        for field in fields {
            let text = values[field.id] ?? ""
            switch field.kind {
            case .toggle: record[field.id] = text == "true"
            case .amount:
                let cleaned = text.replacingOccurrences(of: ",", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.isEmpty {
                    record[field.id] = 0
                } else if let decimal = ledgerParseDecimal(cleaned) {
                    record[field.id] = NSDecimalNumber(decimal: decimal)
                } else {
                    // Let validation report the exact invalid/more-than-2dp value.
                    record[field.id] = cleaned
                }
            case .decimal:
                let cleaned = text.replacingOccurrences(of: ",", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.isEmpty {
                    record[field.id] = 0
                } else if let decimal = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) {
                    record[field.id] = NSDecimalNumber(decimal: decimal)
                } else {
                    record[field.id] = cleaned
                }
            case .integer: record[field.id] = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            case .tags:
                if field.id == "alertThresholds" {
                    record[field.id] = text.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                } else {
                    record[field.id] = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                }
            case .date, .text, .choice:
            record[field.id] = text.isEmpty ? NSNull() : text
            }
        }
        switch selection.table {
        case .accounts:
            record["openingDate"] = values["openingDate"] ?? dateString(.now)
        case .transactions:
            record["date"] = values["date"] ?? dateString(.now)
        case .investments:
            record["date"] = values["date"] ?? dateString(.now)
        case .recurring:
            record["startDate"] = values["startDate"] ?? dateString(.now)
            record["endDate"] = dateStringValue(values["endDate"])
        case .categories, .categoryRules, .budgets, .emis:
            break
        }
        if selection.table == .budgets, (values["categoryId"] ?? "").isEmpty {
            record["categoryId"] = NSNull()
        }
        if selection.table == .transactions {
            record["date"] = values["date"] ?? dateString(.now)
            let account = store.rows("accounts").first { ($0["id"] as? String) == values["accountId"] }
            record["currency"] = account?["currency"] ?? "INR"
            let category = store.rows("categories").first { ($0["id"] as? String) == values["categoryId"] }
            record["category"] = category?["name"] ?? (values["type"] == "adjustment" ? "Adjustment" : "")
            record["categoryId"] = values["categoryId"].flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
            record["tags"] = (values["tags"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            record["paymentMethod"] = values["paymentMethod"] == "Not set" ? "" : values["paymentMethod"] ?? ""
            record["accountId"] = values["accountId"].flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
            let type = values["type"] ?? "expense"
            let reference = (values["referenceId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if ["income", "expense"].contains(type) {
                record["subcategory"] = String((values["subcategory"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(LedgerStateValidator.maximumTextLength))
            }
            record["referenceId"] = ["income", "expense"].contains(type) && !reference.isEmpty ? reference : NSNull()
            record["transferToAccountId"] = type == "transfer"
                ? values["transferToAccountId"].flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
                : NSNull()
            record["relatedTransactionId"] = type == "refund"
                ? values["relatedTransactionId"].flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
                : NSNull()
            record["loanId"] = type == "emi"
                ? values["loanId"].flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
                : NSNull()
            if type != "emi" {
                record["principalAmount"] = NSNull()
                record["interestAmount"] = NSNull()
            }
            if type != "expense" {
                record["transferId"] = NSNull()
            }
            if type == "transfer" {
                // The form shows no category for transfers, so store none.
                record["category"] = "Transfer"
                record["categoryId"] = NSNull()
            }
            if type == "adjustment" {
                let rawAmount = (record["amount"] as? NSNumber)?.decimalValue
                    ?? LedgerStateValidator.decimalFromAny(record["amount"])
                    ?? 0
                let magnitude = rawAmount < 0 ? -rawAmount : rawAmount
                let isNegative = (values["amount"] ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("-")
                record["amount"] = NSDecimalNumber(decimal: isNegative ? -magnitude : magnitude)
                record["category"] = "Adjustment"
                record["categoryId"] = NSNull()
            }
            record["source"] = record["source"] ?? "manual"
            record["createdAt"] = record["createdAt"] ?? LedgerDate.timestampString(from: .now)
            record["updatedAt"] = LedgerDate.timestampString(from: .now)
        }
        if selection.table == .investments {
            record["name"] = values["title"] ?? ""
            record["kind"] = values["category"] ?? "Other"
            record["type"] = "investment"
            record["amount"] = record["cost"] ?? NSDecimalNumber(value: 0)
            record["updated"] = values["date"] ?? dateString(.now)
            record["accountId"] = values["accountId"].flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
        }
        if selection.table == .recurring {
            record["interval"] = Int(values["interval"] ?? "1") ?? 1
            record["dueDay"] = Int(values["dueDay"] ?? "1") ?? 1
            record["enabled"] = values["enabled"] == "true"
            record["lastPostedDate"] = selection.record?["lastPostedDate"] ?? NSNull()
            record["accountId"] = values["accountId"].flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
            record["categoryId"] = values["categoryId"].flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
        }
        if selection.table == .accounts, record["sortOrder"] == nil {
            record["sortOrder"] = store.rows("accounts").count
        }
        if selection.table == .categories, record["sortOrder"] == nil {
            record["sortOrder"] = store.rows("categories").count
        }
        if selection.table == .accounts {
            let cleaned = (values["openingBalance"] ?? "")
                .replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty {
                record["openingBalance"] = 0
            } else if let decimal = ledgerParseDecimal(cleaned) {
                record["openingBalance"] = NSDecimalNumber(decimal: decimal)
            } else {
                record["openingBalance"] = cleaned
            }
            record["includeInNetWorth"] = values["includeInNetWorth"] == "true"
            record["archived"] = values["archived"] == "true"
        }
        if selection.table == .categories {
            record["archived"] = values["archived"] == "true"
        }
        if selection.table == .categoryRules {
            record["priority"] = Int(values["priority"] ?? "0") ?? 0
            record["enabled"] = values["enabled"] == "true"
        }
        if selection.table == .budgets {
            record["rollover"] = values["rollover"] == "true"
            record["alertThresholds"] = (values["alertThresholds"] ?? "")
                .split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        if selection.table == .emis {
            record["dueDay"] = Int(values["dueDay"] ?? "1") ?? 1
            record["tenureMonths"] = Int(values["tenureMonths"] ?? "0") ?? 0
            record["accountId"] = values["accountId"].flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
        }
        if selection.table == .transactions, !allowDuplicate,
           let match = store.duplicateEntries(for: record).first {
            duplicateMessage = "\(money(amount(match["amount"]), currency: string(match["currency"]))) with reference "
                + "\(string(match["referenceId"])) is already saved as \"\(string(match["title"]))\" on "
                + "\(dateDisplay(match["date"])). Save this entry anyway?"
            return
        }
        if selection.record == nil {
            await store.upsert(selection.table, record: record)
        } else {
            await store.update(selection.table, id: string(selection.record?["id"]), record: record)
        }
        if let message = store.errorMessage {
            // Show the error over this sheet instead of behind it.
            store.errorMessage = nil
            validationError = message
        } else {
            dismiss()
        }
    }

    private static func initialValues(_ selection: EditorSelection, store: LedgerStore) -> [String: String] {
        let record = selection.record ?? [:]
        func value(_ key: String, _ fallback: String = "") -> String {
            guard let raw = record[key], !(raw is NSNull) else { return fallback }
            if let date = raw as? Date { return dateString(date) }
            return string(raw)
        }
        switch selection.table {
        case .transactions:
            let type = value("type", "expense")
            let categoryType = type == "income" ? "income" : (type == "investment" ? "investment" : "expense")
            let defaultCategory = store.rows("categories").first {
                !bool($0["archived"]) && string($0["type"]) == categoryType
            }.map { string($0["id"]) } ?? ""
            let defaultAccount = store.rows("accounts").first { !bool($0["archived"]) }.map { string($0["id"]) } ?? ""
            let tagValue = (record["tags"] as? [String])?.joined(separator: ", ") ?? value("tags")
            return [
                "type": type, "title": value("title"), "amount": value("amount"),
                "categoryId": value("categoryId", defaultCategory), "date": value("date", dateString(.now)),
                "accountId": value("accountId", defaultAccount),
                "transferToAccountId": value("transferToAccountId"),
                "relatedTransactionId": value("relatedTransactionId"), "loanId": value("loanId"),
                "principalAmount": value("principalAmount"), "interestAmount": value("interestAmount"),
                "payee": value("payee"), "referenceId": value("referenceId"), "subcategory": value("subcategory"), "paymentMethod": value("paymentMethod"),
                "tags": tagValue, "time": value("time"), "note": value("note"),
            ]
        case .accounts:
            return ["name": value("name"), "type": value("type", "savings"), "currency": value("currency", "INR"),
                    "openingBalance": value("openingBalance", "0"), "openingDate": value("openingDate", dateString(.now)),
                    "includeInNetWorth": value("includeInNetWorth", "true"), "archived": value("archived", "false")]
        case .categories:
            return ["name": value("name"), "type": value("type", "expense"), "archived": value("archived", "false")]
        case .categoryRules:
            let defaultCategory = store.rows("categories").first { !bool($0["archived"]) }.map { string($0["id"]) } ?? ""
            return ["pattern": value("pattern"), "matchType": value("matchType", "contains"),
                    "categoryId": value("categoryId", defaultCategory),
                    "priority": value("priority", "0"), "enabled": value("enabled", "true")]
        case .budgets:
            let period = String(dateString(.now).prefix(7))
            let thresholds = (record["alertThresholds"] as? [Int])?.map(String.init).joined(separator: ",") ?? "50,80,100"
            return ["period": value("period", period), "categoryId": value("categoryId", ""),
                    "amount": value("amount"), "rollover": value("rollover", "false"),
                    "alertThresholds": value("alertThresholds", thresholds)]
        case .emis:
            let defaultAccount = store.rows("accounts").first { !bool($0["archived"]) }.map { string($0["id"]) } ?? ""
            return ["name": value("name"), "lender": value("lender"), "emi": value("emi"),
                    "balance": value("balance"), "dueDay": value("dueDay", "1"), "rate": value("rate", "0"),
                    "original": value("original", "0"), "tenureMonths": value("tenureMonths", "0"),
                    "accountId": value("accountId", defaultAccount)]
        case .investments:
            let defaultAccount = store.rows("accounts").first { !bool($0["archived"]) }.map { string($0["id"]) } ?? ""
            return ["title": value("title", value("name")), "category": value("category", value("kind", "Index fund")),
                    "units": value("units", "1"), "cost": value("cost"), "value": value("value"),
                    "date": value("date", dateString(.now)), "note": value("note"),
                    "accountId": value("accountId", defaultAccount)]
        case .recurring:
            let defaultCategory = store.rows("categories").first { !bool($0["archived"]) && string($0["type"]) == "expense" }.map { string($0["id"]) } ?? ""
            let defaultAccount = store.rows("accounts").first { !bool($0["archived"]) }.map { string($0["id"]) } ?? ""
            return ["title": value("title"), "type": value("type", "expense"), "amount": value("amount"),
                    "categoryId": value("categoryId", defaultCategory),
                    "accountId": value("accountId", defaultAccount),
                    "frequency": value("frequency", "monthly"), "interval": value("interval", "1"),
                    "dueDay": value("dueDay", "1"), "startDate": value("startDate", dateString(.now)),
                    "endDate": value("endDate"), "lastPostedDate": value("lastPostedDate"),
                    "enabled": value("enabled", "true"), "note": value("note")]
        }
    }
}
