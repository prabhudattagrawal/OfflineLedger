import AppKit
import Charts
import CoreGraphics
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

extension Color {
    static let ledgerAccent = Color(nsColor: NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return dark
            ? NSColor(srgbRed: 0x00 / 255.0, green: 0xB8 / 255.0, blue: 0xBB / 255.0, alpha: 1)
            : NSColor(srgbRed: 0x00 / 255.0, green: 0x90 / 255.0, blue: 0x93 / 255.0, alpha: 1)
    })
}

private enum LedgerPage: String, CaseIterable, Identifiable {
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
}

private struct NavigateLedgerPageKey: EnvironmentKey {
    static let defaultValue: (LedgerPage) -> Void = { _ in }
}

private extension EnvironmentValues {
    var navigateLedgerPage: (LedgerPage) -> Void {
        get { self[NavigateLedgerPageKey.self] }
        set { self[NavigateLedgerPageKey.self] = newValue }
    }
}

struct LedgerRootView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var selection: LedgerPage? = .overview

    var body: some View {
        Group {
            if store.signedIn {
                NavigationSplitView {
                    List {
                        Section("Ledger") {
                            ForEach(LedgerPage.allCases) { page in
                                Button {
                                    selection = page
                                } label: {
                                    Label {
                                        Text(page.rawValue)
                                            .foregroundStyle(.primary)
                                    } icon: {
                                        Image(systemName: page.symbol)
                                            .foregroundStyle(Color.ledgerAccent)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .padding(.vertical, 5)
                                .padding(.horizontal, 4)
                                .background(
                                    selection == page
                                        ? Color.ledgerAccent.opacity(0.16)
                                        : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                            }
                        }
                    }
                    .listStyle(.sidebar)
                    .navigationTitle("Ledger")
                    .safeAreaInset(edge: .bottom) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(store.profile?["fullName"] as? String ?? "Profile")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(store.status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                    }
                } detail: {
                    pageBody
                .frame(minWidth: 980, minHeight: 680)
                .toolbar {
                    ToolbarItemGroup {
                                Button {
                                    Task { await store.load() }
                                } label: {
                                    Label("Reload", systemImage: "arrow.clockwise")
                                }
                                .disabled(store.isBusy)
                                Button {
                                    Task { await store.save() }
                                } label: {
                                    Label("Save", systemImage: "square.and.arrow.down")
                                }
                                .keyboardShortcut("s", modifiers: .command)
                        .disabled(store.isBusy)
                    }
                }
                }
            } else {
                SignInView()
                    .frame(minWidth: 420, minHeight: 520)
            }
        }
        .alert("Ledger", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
        .groupBoxStyle(LedgerCardStyle())
        .tint(.ledgerAccent)
        .onAppear { resizeWindow(signedIn: store.signedIn) }
        .onChange(of: store.signedIn) { signedIn in resizeWindow(signedIn: signedIn) }
        .environment(\.navigateLedgerPage) { page in selection = page }
    }

    private func resizeWindow(signedIn: Bool) {
        let size = signedIn
            ? NSSize(width: 1280, height: 850)
            : NSSize(width: 420, height: 520)
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
            window.setContentSize(size)
            window.center()
        }
    }

    @ViewBuilder
    private var pageBody: some View {
        switch selection ?? .overview {
        case .overview: OverviewView()
        case .activity: ActivityView()
        case .accounts: AccountView()
        case .categories: CategoryView()
        case .budgets: BudgetView()
        case .recurring: RecordListView(page: .recurring)
        case .loans: RecordListView(page: .loans)
        case .investments: RecordListView(page: .investments)
        case .settings: SettingsView()
        }
    }
}

private struct AccountView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var editor: EditorSelection?

    private var balances: [AccountBalance] {
        store.rows("accounts").map { account in
            let id = string(account["id"])
            var balance = amount(account["openingBalance"])
            for transaction in store.rows("transactions") {
                let transactionAmount = amount(transaction["amount"])
                if string(transaction["accountId"]) == id {
                    switch string(transaction["type"]) {
                    case "income", "refund": balance += transactionAmount
                    case "expense", "emi", "investment", "transfer": balance -= transactionAmount
                    case "adjustment": balance += transactionAmount
                    default: break
                    }
                }
                if string(transaction["type"]) == "transfer" && string(transaction["transferToAccountId"]) == id {
                    balance += transactionAmount
                }
            }
            return AccountBalance(
                name: string(account["name"]),
                type: string(account["type"]),
                balance: balance,
                record: account
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Accounts").font(.largeTitle.bold())
                    Text("Balances use opening amounts and linked account activity.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { editor = EditorSelection(table: .accounts, record: nil) } label: {
                    Label("Add account", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(24)
            List {
                ForEach(Array(balances.enumerated()), id: \.offset) { _, item in
                    HStack {
                        Image(systemName: "building.columns")
                            .foregroundStyle(Color.ledgerAccent)
                            .frame(width: 38, height: 38)
                            .background(Color.ledgerAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(.headline)
                            Text("\(item.type.capitalized) · \(string(item.record["currency"])) · Opening \(money(amount(item.record["openingBalance"])))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(money(item.balance)).font(.headline.monospacedDigit())
                        Button { editor = EditorSelection(table: .accounts, record: item.record) } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        if bool(item.record["archived"]) {
                            Button("Reopen") { Task { await setArchive(item.record, archived: false) } }
                                .buttonStyle(.borderless)
                        } else {
                            Button("Archive") { Task { await setArchive(item.record, archived: true) } }
                                .buttonStyle(.borderless)
                        }
                        Button(role: .destructive) {
                            Task { await store.delete(.accounts, id: string(item.record["id"])) }
                        } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                    .opacity(bool(item.record["archived"]) ? 0.55 : 1)
                    .padding(.vertical, 5)
                }
            }
            .listStyle(.inset)
            .padding(.horizontal, 5)
        }
        .sheet(item: $editor) { selection in
            NativeRecordEditor(selection: selection, store: store).environmentObject(store)
        }
    }

    private func setArchive(_ source: [String: Any], archived: Bool) async {
        var record = source
        record["archived"] = archived
        await store.update(.accounts, id: string(source["id"]), record: record)
    }
}

private struct CategoryView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var editor: EditorSelection?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Categories").font(.largeTitle.bold())
                    Text("Organize income, expenses, and investments.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { editor = EditorSelection(table: .categories, record: nil) } label: {
                    Label("Add category", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(24)
            List {
                ForEach(Array(store.rows("categories").enumerated()), id: \.offset) { _, record in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(string(record["name"])).font(.headline)
                            Text(string(record["type"]).capitalized).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(bool(record["archived"]) ? "Archived" : "")
                            .font(.caption).foregroundStyle(.secondary)
                        Button { editor = EditorSelection(table: .categories, record: record) } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        Button(bool(record["archived"]) ? "Reopen" : "Archive") {
                            Task {
                                var updated = record
                                updated["archived"] = !bool(record["archived"])
                                await store.update(.categories, id: string(record["id"]), record: updated)
                            }
                        }
                        .buttonStyle(.borderless)
                        Button(role: .destructive) {
                            Task { await store.delete(.categories, id: string(record["id"])) }
                        } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 5)
                }
            }
            .listStyle(.inset)
            .padding(.horizontal, 5)
        }
        .sheet(item: $editor) { selection in
            NativeRecordEditor(selection: selection, store: store).environmentObject(store)
        }
    }
}

private struct BudgetView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var editor: EditorSelection?
    @State private var month = String(dateString(.now).prefix(7))

    private var months: [String] {
        Array(Set(store.rows("budgets").compactMap { $0["period"] as? String } + [String(dateString(.now).prefix(7))]))
            .sorted(by: >)
    }
    private var progress: [BudgetProgress] {
        store.rows("budgets").filter { string($0["period"]) == month }.map { budget in
            let categoryID = string(budget["categoryId"])
            let category = store.rows("categories").first { string($0["id"]) == categoryID }
            let spent = store.rows("transactions").filter {
                monthKey($0["date"]) == month &&
                ["expense", "emi"].contains(string($0["type"])) &&
                (categoryID.isEmpty || string($0["categoryId"]) == categoryID)
            }.reduce(0) { $0 + amount($1["amount"]) }
            let limit = amount(budget["amount"])
            return BudgetProgress(
                id: string(budget["id"]),
                name: category.map { string($0["name"]) } ?? "Overall budget",
                spent: spent,
                limit: limit,
                progress: limit > 0 ? min(1.5, spent / limit) : 0
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Budgets").font(.largeTitle.bold())
                    Text("Compare monthly limits with expense and EMI activity.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Month", selection: $month) {
                    ForEach(months, id: \.self) { Text(monthLabel($0)).tag($0) }
                }
                .frame(width: 170)
                Button { editor = EditorSelection(table: .budgets, record: nil) } label: {
                    Label("Add budget", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(24)
            List {
                ForEach(progress) { item in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name).font(.headline)
                                Text("\(money(item.spent)) spent of \(money(item.limit))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(Int(item.progress * 100))%")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(item.progress >= 1 ? .red : .secondary)
                            if let record = store.rows("budgets").first(where: { string($0["id"]) == item.id }) {
                                Button { editor = EditorSelection(table: .budgets, record: record) } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.borderless)
                                Button(role: .destructive) {
                                    Task { await store.delete(.budgets, id: item.id) }
                                } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless)
                            }
                        }
                        ProgressView(value: min(1, item.progress))
                            .tint(item.progress >= 1 ? .red : Color.ledgerAccent)
                    }
                    .padding(.vertical, 7)
                }
                if progress.isEmpty {
                    Text("No budgets for \(monthLabel(month)). Add one to track spending.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 140)
                }
            }
            .listStyle(.inset)
            .padding(.horizontal, 5)
            }
            .sheet(item: $editor) { selection in
                NativeRecordEditor(selection: selection, store: store)
                    .environmentObject(store)
            }
    }
}

private struct SignInView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var createMode = false
    @State private var fullName = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            VStack(spacing: 7) {
                Text(createMode ? "Create your profile" : "Welcome to Ledger")
                    .font(.largeTitle.weight(.bold))
                Text("Your finance data stays on this Mac.")
                    .foregroundStyle(.secondary)
            }
            Form {
                if createMode {
                    TextField("Full name", text: $fullName)
                        .onSubmit { attempt() }
                }
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .autocorrectionDisabled()
                    .onSubmit { attempt() }
                SecureField("Password (Optional)", text: $password)
                    .textContentType(.password)
                    .onSubmit { attempt() }
                Button(createMode ? "Create profile" : "Sign in") {
                    attempt()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(store.isBusy || username.isEmpty || (createMode && fullName.isEmpty))
                .keyboardShortcut(.defaultAction)
                if let errorMessage = store.errorMessage {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("ledger-login-error")
                }
                if store.isBusy {
                    ProgressView(store.status)
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: 390, maxHeight: 220)
            Button(createMode ? "I already have a profile" : "Create a profile") {
                createMode.toggle()
                password = ""
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.ledgerAccent)
            Text("Without a password, anyone with access to this Mac can sign in.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Spacer(minLength: 0)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func attempt() {
        guard !store.isBusy && !username.isEmpty && (!createMode || !fullName.isEmpty) else { return }
        Task {
            if createMode {
                await store.createProfile(fullName: fullName, username: username, password: password)
            } else {
                await store.signIn(username: username, password: password)
            }
        }
    }
}

private struct OverviewView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now

    private var transactions: [[String: Any]] {
        store.rows("transactions").filter { monthKey($0["date"]) == monthKey(dateString(month)) }
            .sorted { string($0["date"]) > string($1["date"]) }
    }
    private var income: Double {
        transactions.filter { string($0["type"]) == "income" }
            .reduce(0) { $0 + amount($1["amount"]) }
    }
    private var expenses: Double {
        transactions.filter { ["expense", "emi", "refund"].contains(string($0["type"])) }
            .reduce(0) { $0 + (string($1["type"]) == "refund" ? -amount($1["amount"]) : amount($1["amount"])) }
    }
    private var monthLabel: String {
        month.formatted(.dateTime.month(.wide).year())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("OVERVIEW").font(.caption.weight(.bold)).tracking(1.5).foregroundStyle(.secondary)
                        Text("Your finances").font(.largeTitle.bold())
                    }
                    Spacer()
                    HStack(spacing: 12) {
                        Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                        Text(monthLabel).font(.headline).frame(minWidth: 150)
                        Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                    }
                    .buttonStyle(.bordered)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 18) {
                    MetricCard(title: "Income", value: money(income), symbol: "arrow.down.left", tint: .green)
                    MetricCard(title: "Outflow", value: money(expenses), symbol: "arrow.up.right", tint: .red)
                    MetricCard(title: "Net cash flow", value: money(income - expenses), symbol: "equal", tint: income >= expenses ? .green : .red)
                    MetricCard(title: "Investments", value: money(store.rows("investments").reduce(0) { $0 + amount($1["value"]) }), symbol: "chart.line.uptrend.xyaxis", tint: Color.ledgerAccent)
                }
                HStack(alignment: .top, spacing: 16) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Monthly cash flow").font(.headline)
                            Chart(chartData) { datum in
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
                    .frame(height: 324)
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Expense categories").font(.headline)
                            ForEach(categoryTotals, id: \.name) { item in
                                HStack {
                                    Text(item.name)
                                    Spacer()
                                    Text(money(item.amount)).monospacedDigit()
                                }
                                ProgressView(value: item.total > 0 ? item.amount / item.total : 0)
                                    .tint(Color.ledgerAccent)
                            }
                            if categoryTotals.isEmpty {
                                Label("No expenses", systemImage: "chart.pie")
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 120)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: 310)
                    .frame(height: 324)
                }
                HStack(alignment: .top, spacing: 16) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("Monthly activity").font(.headline)
                                    Text("\(transactions.count) entries · \(monthLabel)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("See all in Activity").font(.caption).foregroundStyle(.tint)
                            }
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(transactions.enumerated()), id: \.offset) { _, row in
                                        TransactionRow(record: row)
                                        Divider()
                                    }
                                }
                            }
                            .frame(height: 240)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 350)
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Upcoming EMIs").font(.headline)
                            ForEach(Array(store.rows("emis").enumerated()), id: \.offset) { _, loan in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(string(loan["name"])).font(.subheadline.weight(.semibold))
                                        Text("Due day \(string(loan["dueDay"]))").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(money(amount(loan["emi"]))).font(.subheadline.weight(.semibold))
                                }
                            }
                            if store.rows("emis").isEmpty {
                                Text("No loans recorded.").foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: 310)
                    .frame(height: 350)
                }
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 34)
        }
        .navigationTitle("Overview")
    }

    private var chartData: [CashFlowPoint] {
        (0..<6).reversed().flatMap { offset -> [CashFlowPoint] in
            guard let date = Calendar.current.date(byAdding: .month, value: -offset, to: month) else { return [] }
            let key = monthKey(dateString(date))
            let rows = store.rows("transactions").filter { monthKey($0["date"]) == key }
            let label = date.formatted(.dateTime.month(.abbreviated))
            let incoming = rows.filter { string($0["type"]) == "income" }.reduce(0) { $0 + amount($1["amount"]) }
            let outgoing = rows.filter { ["expense", "emi", "refund"].contains(string($0["type"])) }
                .reduce(0) { $0 + (string($1["type"]) == "refund" ? -amount($1["amount"]) : amount($1["amount"])) }
            return [CashFlowPoint(month: label, type: "Income", amount: incoming),
                    CashFlowPoint(month: label, type: "Outflow", amount: max(0, outgoing))]
        }
    }

    private var categoryTotals: [CategoryTotal] {
        let spending = transactions.filter { ["expense", "emi", "refund"].contains(string($0["type"])) }
        let groups = Dictionary(grouping: spending, by: { string($0["category"]) })
            .map { key, rows in
                CategoryTotal(name: key.isEmpty ? "Uncategorised" : key,
                              amount: rows.reduce(0) { $0 + (string($1["type"]) == "refund" ? -amount($1["amount"]) : amount($1["amount"])) },
                              total: max(1, expenses))
            }
            .filter { $0.amount > 0 }
            .sorted { $0.amount > $1.amount }
        return Array(groups.prefix(6))
    }

    private func shiftMonth(_ by: Int) {
        month = Calendar.current.date(byAdding: .month, value: by, to: month) ?? month
    }
}

private struct CashFlowPoint: Identifiable {
    let month: String
    let type: String
    let amount: Double
    var id: String { "\(month)-\(type)" }
}

private struct CategoryTotal: Identifiable {
    let name: String
    let amount: Double
    let total: Double
    var id: String { name }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Spacer()
                    Image(systemName: symbol).foregroundStyle(tint)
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

private struct LedgerCardStyle: GroupBoxStyle {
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
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
    }
}

private struct TransactionRow: View {
    let record: [String: Any]
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(string(record["title"])).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("\(string(record["category"]).isEmpty ? type : string(record["category"])) · \(dateDisplay(record["date"]))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(amountText)
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(tint)
        }
        .padding(.vertical, 9)
    }

    private var type: String { string(record["type"]).capitalized }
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
        let value = money(abs(amount(record["amount"])))
        switch string(record["type"]) {
        case "income", "refund": return "+\(value)"
        case "adjustment": return amount(record["amount"]) >= 0 ? "+\(value)" : "−\(value)"
        default: return "−\(value)"
        }
    }
}

private struct ReceiptCaptureSheet: View {
    @EnvironmentObject private var store: LedgerStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigateLedgerPage) private var navigatePage
    @State private var merchant = ""
    @State private var description = ""
    @State private var amountText = ""
    @State private var receiptDate = ""
    @State private var accountID = ""
    @State private var categoryID = ""
    @State private var extractedText = ""
    @State private var status = "Choose one receipt image or a PDF of up to 3 pages (5 MB maximum)."
    @State private var isRecognizing = false
    @State private var receiptData: Data?
    @State private var receiptIsPDF = false
    @State private var transactionID = UUID().uuidString.lowercased()
    @State private var containsNonINRCurrency = false
    @State private var assumesINR = false

    private let maximumBytes = 5 * 1024 * 1024
    private let maximumPDFPages = 3

    private var accounts: [[String: Any]] {
        store.rows("accounts").filter {
            !bool($0["archived"]) && string($0["currency"]) == "INR"
        }
    }
    private var categories: [[String: Any]] {
        store.rows("categories").filter {
            !bool($0["archived"]) && string($0["type"]) == "expense"
        }
    }
    private var parsedAmount: Double? {
        Double(amountText.replacingOccurrences(of: ",", with: ""))
    }
    private var missingSetupMessage: String {
        switch (accounts.isEmpty, categories.isEmpty) {
        case (true, true):
            return "Add an INR account in Accounts and an expense category in Categories, then scan the receipt again."
        case (true, false):
            return "Add an INR account in Accounts, then scan the receipt again."
        case (false, true):
            return "Add an expense category in Categories, then scan the receipt again."
        case (false, false):
            return ""
        }
    }
    private var canSave: Bool {
        !isRecognizing &&
        !merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        isISODate(receiptDate) &&
        (parsedAmount ?? 0).isFinite && (parsedAmount ?? 0) > 0 &&
        accounts.contains { string($0["id"]) == accountID } &&
        categories.contains { string($0["id"]) == categoryID } &&
        !containsNonINRCurrency
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Scan receipt").font(.title2.bold())
                    Text("The first scan uses Apple Vision. If it cannot find an amount, Ledger automatically retries with Tesseract when available. You can also retry manually. The receipt file is not saved.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Divider()
            if extractedText.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        chooseReceipt()
                    } label: {
                        Label("Choose receipt…", systemImage: "doc.text.viewfinder")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRecognizing)
                    if receiptData != nil {
                        Button {
                            rescanWithTesseract()
                        } label: {
                            Label("Retry with Tesseract", systemImage: "arrow.clockwise")
                        }
                        .help("Rescan the same file with Tesseract OCR")
                        .disabled(isRecognizing || !ReceiptOCR.tesseractAvailable)
                    }
                }
            } else {
                Form {
                    if accounts.isEmpty || categories.isEmpty {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("This profile cannot save a receipt yet.", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                                Text(missingSetupMessage)
                                    .foregroundStyle(.secondary)
                                HStack {
                                    if accounts.isEmpty {
                                        Button("Open Accounts") { openPage(.accounts) }
                                    }
                                    if categories.isEmpty {
                                        Button("Open Categories") { openPage(.categories) }
                                    }
                                }
                            }
                        }
                    }
                    TextField("Merchant", text: $merchant)
                    TextField("Description", text: $description)
                    TextField("Total (INR)", text: $amountText)
                    TextField("Date (YYYY-MM-DD)", text: $receiptDate)
                    if assumesINR {
                        Text("No currency marker was recognized; this receipt is treated as INR. Verify the total.")
                            .foregroundStyle(.secondary)
                    }
                    Picker("Account (INR)", selection: $accountID) {
                        Text("Select account").tag("")
                        ForEach(Array(accounts.enumerated()), id: \.offset) { _, account in
                            Text(string(account["name"])).tag(string(account["id"]))
                        }
                    }
                    Picker("Expense category", selection: $categoryID) {
                        Text("Select category").tag("")
                        ForEach(Array(categories.enumerated()), id: \.offset) { _, category in
                            Text(string(category["name"])).tag(string(category["id"]))
                        }
                    }
                    if containsNonINRCurrency {
                        Text("This receipt appears to use a non-INR currency. Beta v1 accepts INR receipts only.")
                            .foregroundStyle(.red)
                    }
                    DisclosureGroup("OCR text") {
                        Text(extractedText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .formStyle(.grouped)
                HStack {
                    Button("Choose another…") { chooseReceipt() }
                        .disabled(isRecognizing)
                    Button {
                        rescanWithTesseract()
                    } label: {
                        Label("Retry with Tesseract", systemImage: "arrow.clockwise")
                    }
                    .labelStyle(.iconOnly)
                    .help("Rescan the same file with Tesseract OCR")
                    .accessibilityLabel("Retry with Tesseract")
                    .disabled(isRecognizing || receiptData == nil || !ReceiptOCR.tesseractAvailable)
                    Spacer()
                    Button("Save transaction") {
                        Task { await saveTransaction() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave || store.isBusy)
                    .keyboardShortcut(.defaultAction)
                }
            }
            if isRecognizing { ProgressView("Reading receipt on this Mac…") }
            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(22)
        .frame(minWidth: 560, minHeight: 520)
    }

    private func openPage(_ page: LedgerPage) {
        dismiss()
        navigatePage(page)
    }

    private func chooseReceipt() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        status = "Reading selected file in memory…"
        isRecognizing = true
        Task {
            do {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                guard let fileSize = values.fileSize, fileSize <= maximumBytes else {
                    throw ReceiptCaptureError.message("Receipt files must be 5 MB or smaller.")
                }
                let data = try Data(contentsOf: url)
                receiptData = data
                receiptIsPDF = url.pathExtension.lowercased() == "pdf"
                await scanReceipt(data: data, isPDF: receiptIsPDF, engine: .vision)
            } catch {
                status = error.localizedDescription
                isRecognizing = false
            }
        }
    }

    private func rescanWithTesseract() {
        guard let data = receiptData else { return }
        Task { await scanReceipt(data: data, isPDF: receiptIsPDF, engine: .tesseract) }
    }

    private func scanReceipt(data: Data, isPDF: Bool, engine: ReceiptEngine) async {
        isRecognizing = true
        let pageLimit = maximumPDFPages
        let categoryBeforeSuggestion = categoryID
        status = engine == .vision
            ? "Reading the selected file with Apple Vision in memory…"
            : "Rescanning the same file with Tesseract in memory…"
        do {
            let recognized = try await Task.detached(priority: .userInitiated) {
                try ReceiptOCR.read(data: data, isPDF: isPDF, maximumPDFPages: pageLimit, engine: engine)
            }.value
            var parsedFields = await store.extractReceiptFields(from: recognized.text)
            applySuggestions(from: recognized.text, parsedFields: parsedFields)
            var recognizedText = ["\(recognized.engines.joined(separator: " + ")):\n\(recognized.text)"]
            var enginesUsed = recognized.engines
            var retryFailureMessage: String?

            if engine == .vision,
               amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               ReceiptOCR.tesseractAvailable {
                status = "Amount not detected with Apple Vision; retrying with Tesseract…"
                do {
                    let retry = try await Task.detached(priority: .userInitiated) {
                        try ReceiptOCR.read(data: data, isPDF: isPDF, maximumPDFPages: pageLimit, engine: .tesseract)
                    }.value
                    let retryFields = await store.extractReceiptFields(from: retry.text)
                    for key in ["merchant", "description", "amount", "date"] {
                        let existing = parsedFields[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let fallback = retryFields[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if existing.isEmpty && !fallback.isEmpty {
                            parsedFields[key] = fallback
                        }
                    }
                    applySuggestions(
                        from: recognized.text + "\n\n" + retry.text,
                        parsedFields: parsedFields
                    )
                    recognizedText.append("Tesseract retry:\n\(retry.text)")
                    enginesUsed.append(contentsOf: retry.engines)
                } catch {
                    retryFailureMessage = error.localizedDescription
                }
            }

            extractedText = recognizedText.joined(separator: "\n\n")
            let engineName = enginesUsed.joined(separator: " + ")
            let amountMissing = amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let amountNote = amountMissing ? "Amount was not detected; enter it manually. " : ""
            let retryNote = retryFailureMessage.map { "Automatic Tesseract retry failed: \($0). " } ?? ""
            if let suggestion = await store.suggestCategory(
                merchant: merchant,
                description: description
            ), categoryID == categoryBeforeSuggestion,
               categories.contains(where: { string($0["id"]) == suggestion }) {
                categoryID = suggestion
                status = "\(retryNote)\(amountNote)Review and correct every field. Recognized with \(engineName) on this Mac; a category rule suggested a category. The source file was not retained."
            } else {
                status = "\(retryNote)\(amountNote)Review and correct every field before saving. Recognized with \(engineName) on this Mac. The source file was not retained."
            }
        } catch {
            status = error.localizedDescription
        }
        isRecognizing = false
    }

    private func applySuggestions(from text: String, parsedFields: [String: String]) {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        merchant = parsedFields["merchant"].flatMap { $0.isEmpty ? nil : $0 } ?? lines.first ?? ""

        let normalized = text.uppercased()
        containsNonINRCurrency = normalized.contains("USD") || normalized.contains("EUR")
            || normalized.contains("GBP") || text.contains("$") || text.contains("€") || text.contains("£")
        assumesINR = !containsNonINRCurrency
            && !normalized.contains("INR")
            && !text.contains("₹")
            && !normalized.contains("RS.")
            && !normalized.contains("RS ")

        let labeledDate = firstCapture(
            pattern: #"(?i)\binvoice\s*date\b\s*[:#-]?\s*(\d{1,4}[./-]\d{1,2}[./-]\d{2,4})"#,
            in: text
        ) ?? firstCapture(
            pattern: #"(?i)\border\s*date\b\s*[:#-]?\s*(\d{1,4}[./-]\d{1,2}[./-]\d{2,4})"#,
            in: text
        )
        if let suggestedDate = parsedFields["date"], isISODate(suggestedDate) {
            receiptDate = suggestedDate
        } else if let dateMatch = labeledDate, let parsed = parseReceiptDate(dateMatch) {
            receiptDate = parsed
        } else {
            receiptDate = ""
        }

        if let suggestedAmount = parsedFields["amount"],
           Double(suggestedAmount.replacingOccurrences(of: ",", with: "")) != nil {
            amountText = suggestedAmount
        } else {
            let amounts = lines.flatMap {
                allMatches(pattern: #"\d[\d,]*\.\d{2}"#, in: $0)
                    .compactMap { Double($0.replacingOccurrences(of: ",", with: "")) }
            }
            if let amount = amounts.last, amount > 0 {
                amountText = String(format: "%.2f", amount)
            } else {
                amountText = ""
            }
        }
        if let suggestedDescription = parsedFields["description"], !suggestedDescription.isEmpty {
            description = suggestedDescription
        } else {
            let detailLines = lines.filter {
                let lower = $0.lowercased()
                return !lower.contains("tax invoice") && !lower.contains("bill of supply")
                    && !lower.contains("cash memo") && !lower.contains("total")
                    && !lower.contains("amount due") && !lower.contains("invoice date")
                    && !lower.contains("order date") && !$0.localizedCaseInsensitiveContains("sold by")
            }
            description = detailLines.first(where: { $0 != merchant }) ?? ""
        }
    }

    private func parseReceiptDate(_ value: String) -> String? {
        for format in ["yyyy-MM-dd", "yyyy/MM/dd", "dd/MM/yyyy", "dd-MM-yyyy", "dd.MM.yyyy",
                       "MM/dd/yyyy", "dd/MM/yy", "dd-MM-yy", "dd.MM.yy", "MM/dd/yy"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_IN")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            formatter.isLenient = false
            if let date = formatter.date(from: value) { return dateString(date) }
        }
        return nil
    }

    private func isISODate(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }

    private func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return String(text[range])
    }

    private func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private func allMatches(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private func saveTransaction() async {
        guard canSave, let amount = parsedAmount else { return }
        guard let account = accounts.first(where: { string($0["id"]) == accountID }),
              let category = categories.first(where: { string($0["id"]) == categoryID }) else {
            status = "Choose a valid INR account and expense category."
            return
        }
        var row: [String: Any] = [
            "id": transactionID,
            "type": "expense",
            "title": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "category": string(category["name"]),
            "amount": amount,
            "date": receiptDate,
            "note": "",
            "loanId": NSNull(),
            "accountId": accountID,
            "transferToAccountId": NSNull(),
            "transferId": NSNull(),
            "relatedTransactionId": NSNull(),
            "categoryId": categoryID,
            "currency": string(account["currency"]),
            "subcategory": "",
            "payee": merchant.trimmingCharacters(in: .whitespacesAndNewlines),
            "tags": [String](),
            "paymentMethod": "",
            "attachment": NSNull(),
            "time": "",
            "timezone": TimeZone.current.identifier,
            "createdAt": ISO8601DateFormatter().string(from: .now),
            "updatedAt": ISO8601DateFormatter().string(from: .now),
            "source": "receipt",
            "deletedAt": NSNull(),
            "principalAmount": NSNull(),
            "interestAmount": NSNull(),
        ]
        // Keep the same id if a save must be retried during this review session.
        row["id"] = transactionID
        await store.upsert(.transactions, record: row)
        if store.errorMessage == nil {
            dismiss()
        } else {
            status = "The transaction was not confirmed as saved. Retry only after checking Activity."
        }
    }
}

private enum ReceiptCaptureError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case let .message(text) = self { return text }
        return "Could not read this receipt."
    }
}

private struct ReceiptRecognition {
    let text: String
    let engines: [String]
}

private enum ReceiptEngine {
    case vision
    case tesseract

    var label: String {
        switch self {
        case .vision: return "Apple Vision"
        case .tesseract: return "Tesseract"
        }
    }
}

private enum ReceiptOCR {
    static var tesseractAvailable: Bool {
        tesseractExecutable() != nil && tesseractDataDirectory() != nil
    }

    static func read(data: Data, isPDF: Bool, maximumPDFPages: Int,
                     engine: ReceiptEngine) throws -> ReceiptRecognition {
        if engine == .tesseract, !tesseractAvailable {
            throw ReceiptCaptureError.message("Tesseract OCR is not available in this build.")
        }
        var pageText: [String] = []
        if isPDF {
            guard let document = PDFDocument(data: data), document.pageCount > 0 else {
                throw ReceiptCaptureError.message("This PDF could not be opened.")
            }
            guard document.pageCount <= maximumPDFPages else {
                throw ReceiptCaptureError.message("Receipt PDFs may contain at most 3 pages.")
            }
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index),
                      let image = page.thumbnail(of: CGSize(width: 2200, height: 3000), for: .cropBox)
                        .cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    throw ReceiptCaptureError.message("A PDF page could not be rendered.")
                }
                pageText.append(try text(from: image, engine: engine))
            }
        } else {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(source) > 0,
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 3000,
                  ] as CFDictionary) else {
                throw ReceiptCaptureError.message("This image format could not be opened.")
            }
            pageText.append(try text(from: image, engine: engine))
        }
        let result = pageText.joined(separator: "\n\n")
        guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReceiptCaptureError.message("No readable text was found. Try retrying with Tesseract, another image, or enter the transaction manually.")
        }
        return ReceiptRecognition(text: result, engines: [engine.label])
    }

    private static func text(from image: CGImage, engine: ReceiptEngine) throws -> String {
        switch engine {
        case .vision:
            return try visionText(from: image)
        case .tesseract:
            guard let text = tesseractText(from: image) else {
                throw ReceiptCaptureError.message("Tesseract could not read this page.")
            }
            return text
        }
    }

    private static func visionText(from image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    private static func tesseractText(from image: CGImage) -> String? {
        guard let executable = tesseractExecutable(), let png = pngData(from: image) else {
            return nil
        }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = executable
        process.arguments = ["stdin", "stdout", "-l", "eng", "--psm", "3"]
        var environment = ProcessInfo.processInfo.environment
        if let tessdata = tesseractDataDirectory() {
            environment["TESSDATA_PREFIX"] = tessdata.path
        }
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let timeout = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        timeout.schedule(deadline: .now() + 25)
        timeout.setEventHandler {
            if process.isRunning { process.terminate() }
        }
        do {
            try process.run()
            timeout.resume()
            input.fileHandleForWriting.write(png)
            try? input.fileHandleForWriting.close()
            let recognized = output.fileHandleForReading.readDataToEndOfFile()
            _ = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            timeout.cancel()
            guard process.terminationStatus == 0,
                  let text = String(data: recognized, encoding: .utf8) else { return nil }
            return text
        } catch {
            timeout.cancel()
            if process.isRunning { process.terminate() }
            return nil
        }
    }

    private static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, "public.png" as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func tesseractExecutable() -> URL? {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("Tesseract/bin/tesseract"))
        }
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/tesseract"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/tesseract"))
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static func tesseractDataDirectory() -> URL? {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("Tesseract/tessdata"))
        }
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/share/tessdata"))
        candidates.append(URL(fileURLWithPath: "/usr/local/share/tessdata"))
        return candidates.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("eng.traineddata").path)
        }
    }
}

private struct ActivityView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var query = ""
    @State private var typeFilter = "all"
    @State private var monthFilter = "all"
    @State private var editor: EditorSelection?
    @State private var pageLimit = 100
    @State private var pendingDelete: [String: Any]?
    @State private var confirmDelete = false
    @State private var receiptCapture = false

    private var months: [String] {
        Array(Set(store.rows("transactions").compactMap { $0["date"] as? String }.map(monthKey)))
            .sorted(by: >)
    }
    private var filtered: [[String: Any]] {
        store.rows("transactions")
            .filter { typeFilter == "all" || string($0["type"]) == typeFilter }
            .filter { monthFilter == "all" || monthKey($0["date"]) == monthFilter }
            .filter { record in
                query.isEmpty || ["title", "category", "payee", "note"].contains {
                    string(record[$0]).localizedCaseInsensitiveContains(query)
                }
            }
            .sorted { string($0["date"]) > string($1["date"]) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Activity").font(.largeTitle.bold())
                    Text("Search, filter, add, edit, or remove ledger entries.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { editor = EditorSelection(table: .transactions, record: nil) } label: {
                    Label("Add entry", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                Button {
                    receiptCapture = true
                } label: {
                    Label("Scan receipt", systemImage: "doc.text.viewfinder")
                }
                .buttonStyle(.bordered)
                .disabled(store.isBusy)
            }
            .padding(24)
            HStack {
                TextField("Search descriptions, payees, tags…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                Picker("Type", selection: $typeFilter) {
                    Text("All types").tag("all")
                    ForEach(["income", "expense", "emi", "investment", "transfer", "refund", "adjustment"], id: \.self) {
                        Text($0.capitalized).tag($0)
                    }
                }
                Picker("Month", selection: $monthFilter) {
                    Text("All dates").tag("all")
                    ForEach(months, id: \.self) { Text(monthLabel($0)).tag($0) }
                }
                Spacer()
                Text("\(filtered.count) entries").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
            List {
                ForEach(Array(filtered.prefix(pageLimit).enumerated()), id: \.offset) { _, record in
                    HStack {
                        TransactionRow(record: record)
                        Button("Edit") {
                            editor = EditorSelection(table: .transactions, record: record)
                        }
                        .buttonStyle(.borderless)
                        Button(role: .destructive) {
                            pendingDelete = record
                            confirmDelete = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                if filtered.count > pageLimit {
                    Button("Load 100 more") { pageLimit += 100 }
                        .frame(maxWidth: .infinity)
                        .buttonStyle(.borderless)
                }
            }
            .listStyle(.inset)
            .padding(.horizontal, 5)
        }
        .sheet(item: $editor) { selection in
            NativeRecordEditor(selection: selection, store: store)
                .environmentObject(store)
        }
        .sheet(isPresented: $receiptCapture) {
            ReceiptCaptureSheet()
                .environmentObject(store)
        }
        .confirmationDialog("Delete this entry?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let pendingDelete else { return }
                Task { await store.delete(.transactions, id: string(pendingDelete["id"])) }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Linked refunds, transfers, investments, or loan payments may block deletion.")
        }
    }
}

private struct RecordListView: View {
    @EnvironmentObject private var store: LedgerStore
    let page: LedgerPage
    @State private var editor: EditorSelection?
    @State private var query = ""
    @State private var pendingDelete: [String: Any]?
    @State private var confirmDelete = false

    private var table: LedgerTable { page.table ?? .transactions }
    private var rows: [[String: Any]] {
        let all = store.rows(table.rawValue)
        guard !query.isEmpty else { return all }
        return all.filter { record in
            record.values.contains { value in
                if let text = value as? String { return text.localizedCaseInsensitiveContains(query) }
                return false
            }
        }
    }
    private var title: String { page.rawValue }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.largeTitle.bold())
                    Text(description).foregroundStyle(.secondary)
                }
                Spacer()
                if page == .recurring {
                    Button("Post due now") { Task { await store.postDueRecurring() } }
                        .buttonStyle(.bordered)
                }
                Button { editor = EditorSelection(table: table, record: nil) } label: {
                    Label("Add \(addLabel)", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(24)
            HStack {
                TextField("Search \(title.lowercased())", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 340)
                Spacer()
                Text("\(rows.count) items").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            List {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, record in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(recordTitle(record)).font(.headline)
                            Text(recordSubtitle(record)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(recordValue(record)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        Button { editor = EditorSelection(table: table, record: record) } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        Button(role: .destructive) {
                            pendingDelete = record
                            confirmDelete = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 5)
                }
            }
            .listStyle(.inset)
        }
        .sheet(item: $editor) { selection in
            NativeRecordEditor(selection: selection, store: store)
                .environmentObject(store)
        }
        .confirmationDialog("Delete this item?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let pendingDelete else { return }
                Task { await store.delete(table, id: string(pendingDelete["id"])) }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Linked records may block deletion. Archive accounts and categories when possible.")
        }
    }

    private var addLabel: String {
        switch page {
        case .loans: "loan"
        case .investments: "investment"
        case .categories: "category"
        case .budgets: "budget"
        case .recurring: "item"
        default: "account"
        }
    }

    private var description: String {
        switch page {
        case .accounts: "Balances derive from opening amounts and linked transactions."
        case .categories: "Manage categories and automatic categorisation rules."
        case .budgets: "Set monthly limits and review spending."
        case .recurring: "Manage schedules and post due entries."
        case .loans: "Track loan balances and EMI payments."
        case .investments: "Track holdings and value."
        default: ""
        }
    }

    private func recordTitle(_ record: [String: Any]) -> String {
        switch page {
        case .investments: return record["title"] as? String ?? record["name"] as? String ?? "Investment"
        case .budgets:
            let categoryID = string(record["categoryId"])
            return categoryID.isEmpty ? "Overall budget · \(string(record["period"]))" : "\(categoryName(categoryID)) · \(string(record["period"]))"
        default:
            return ["name", "title", "pattern", "period"].compactMap { record[$0] as? String }.first ?? "Ledger item"
        }
    }
    private func recordSubtitle(_ record: [String: Any]) -> String {
        let bits = ["type", "category", "frequency", "lender"].compactMap { record[$0] as? String }.filter { !$0.isEmpty }
        return bits.joined(separator: " · ")
    }
    private func recordValue(_ record: [String: Any]) -> String {
        for key in ["amount", "emi", "value", "balance", "openingBalance"] {
            if let value = number(record[key]) { return money(value) }
        }
        return ""
    }
    private func categoryName(_ id: String) -> String {
        store.rows("categories").first { string($0["id"]) == id }.map { string($0["name"]) } ?? "Category"
    }
}

private struct SettingsView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var editor: EditorSelection?
    @State private var insightsMonth = String(dateString(.now).prefix(7))

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Settings").font(.largeTitle.bold())
                    Text("Data health, imports, exports, and profile security.")
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190))], spacing: 12) {
                    HealthCard(title: "Encrypted format", value: "Parquet", note: "AES-256-GCM snapshots")
                    HealthCard(title: "Transactions", value: "\(store.rows("transactions").count)", note: "Current profile")
                    HealthCard(title: "Accounts", value: "\(store.rows("accounts").count)", note: "Active and archived")
                    HealthCard(title: "Profile", value: store.profile?["username"] as? String ?? "—", note: store.status)
                }
                GroupBox("Data transfer") {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Ledger imports and exports use Parquet files only.")
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Export full ledger…") { Task { await store.export() } }
                                .buttonStyle(.borderedProminent)
                            Menu("Export one table") {
                                ForEach(LedgerTable.allCases) { table in
                                    Button(table.rawValue) { Task { await store.export(table: table.rawValue) } }
                                }
                            }
                            .menuStyle(.borderedButton)
                            Button("Import files…") { Task { await store.importFiles() } }
                                .buttonStyle(.bordered)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                GroupBox("Category rules") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Rules assign categories to matching descriptions.")
                            .foregroundStyle(.secondary)
                        ForEach(Array(store.rows("categoryRules").enumerated()), id: \.offset) { _, rule in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(string(rule["pattern"])).font(.subheadline.weight(.semibold))
                                    Text("\(string(rule["matchType"])) · \(categoryName(string(rule["categoryId"]))) · priority \(string(rule["priority"]))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    editor = EditorSelection(table: .categoryRules, record: rule)
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.borderless)
                                Text(bool(rule["enabled"]) ? "Enabled" : "Paused")
                                    .font(.caption).foregroundStyle(bool(rule["enabled"]) ? .green : .secondary)
                                Button(role: .destructive) {
                                    Task { await store.delete(.categoryRules, id: string(rule["id"])) }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        Button("Add category rule…") {
                            editor = EditorSelection(table: .categoryRules, record: nil)
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                GroupBox("Budget progress") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("Budget month", selection: $insightsMonth) {
                            ForEach(budgetMonths, id: \.self) { Text(monthLabel($0)).tag($0) }
                        }
                        ForEach(budgetProgress, id: \.id) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).font(.subheadline.weight(.semibold))
                                    Text("\(money(item.spent)) spent of \(money(item.limit))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(Int(item.progress * 100))%")
                                    .font(.caption.monospacedDigit()).foregroundStyle(item.progress >= 1 ? .red : .secondary)
                            }
                            ProgressView(value: item.progress).tint(item.progress >= 1 ? .red : Color.ledgerAccent)
                        }
                        if budgetProgress.isEmpty {
                            Text("No budgets for this month.").foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                GroupBox("Account balances") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(accountBalances.enumerated()), id: \.offset) { _, item in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name).font(.subheadline.weight(.semibold))
                                    Text(item.type).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(money(item.balance)).font(.subheadline.monospacedDigit())
                            }
                        }
                        if accountBalances.isEmpty {
                            Text("No accounts recorded.").foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                GroupBox("Optional profile password") {
                    VStack(alignment: .leading, spacing: 12) {
                        SecureField("Current password (if set)", text: $currentPassword)
                            .textFieldStyle(.roundedBorder)
                        SecureField("New password (blank removes it)", text: $newPassword)
                            .textFieldStyle(.roundedBorder)
                        Button("Update password") {
                            Task {
                                await store.changePassword(current: currentPassword, new: newPassword)
                                currentPassword = ""
                                newPassword = ""
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: 480, alignment: .leading)
                    .padding(.vertical, 6)
                }
                HStack {
                    Button("Save now") { Task { await store.save() } }
                        .buttonStyle(.borderedProminent)
                    Button("Sign out", role: .destructive) { Task { await store.signOut() } }
                        .buttonStyle(.bordered)
                }
            }
            .padding(28)
        }
        .sheet(item: $editor) { selection in
            NativeRecordEditor(selection: selection, store: store)
                .environmentObject(store)
        }
    }

    private func categoryName(_ id: String) -> String {
        store.rows("categories").first { string($0["id"]) == id }.map { string($0["name"]) } ?? "Missing category"
    }

    private var budgetMonths: [String] {
        Array(Set(store.rows("budgets").compactMap { $0["period"] as? String } + [String(dateString(.now).prefix(7))]))
            .sorted(by: >)
    }

    private var budgetProgress: [BudgetProgress] {
        store.rows("budgets")
            .filter { string($0["period"]) == insightsMonth }
            .map { budget in
                let categoryID = string(budget["categoryId"])
                let category = store.rows("categories").first { string($0["id"]) == categoryID }
                let spent = store.rows("transactions")
                    .filter {
                        monthKey($0["date"]) == insightsMonth &&
                        ["expense", "emi"].contains(string($0["type"])) &&
                        (categoryID.isEmpty || string($0["categoryId"]) == categoryID)
                    }
                    .reduce(0) { $0 + amount($1["amount"]) }
                let limit = amount(budget["amount"])
                return BudgetProgress(
                    id: string(budget["id"]),
                    name: category.map { string($0["name"]) } ?? "Overall budget",
                    spent: spent,
                    limit: limit,
                    progress: limit > 0 ? min(1.5, spent / limit) : 0
                )
            }
    }

    private var accountBalances: [AccountBalance] {
        store.rows("accounts").map { account in
            let accountID = string(account["id"])
            var balance = amount(account["openingBalance"])
            for transaction in store.rows("transactions") where string(transaction["accountId"]) == accountID {
                let amount = amount(transaction["amount"])
                switch string(transaction["type"]) {
                case "income", "refund": balance += amount
                case "expense", "emi", "investment": balance -= amount
                case "adjustment": balance += amount
                case "transfer": balance -= amount
                default: break
                }
            }
            for transaction in store.rows("transactions") where
                string(transaction["type"]) == "transfer" && string(transaction["transferToAccountId"]) == accountID {
                balance += amount(transaction["amount"])
            }
            return AccountBalance(name: string(account["name"]), type: string(account["type"]), balance: balance)
        }
    }
}

private struct BudgetProgress: Identifiable {
    let id: String
    let name: String
    let spent: Double
    let limit: Double
    let progress: Double
}

private struct AccountBalance {
    let name: String
    let type: String
    let balance: Double
    var record: [String: Any] = [:]
}

private struct HealthCard: View {
    let title: String
    let value: String
    let note: String
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.title2.bold())
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct EditorSelection: Identifiable {
    let id = UUID()
    let table: LedgerTable
    let record: [String: Any]?
}

private enum NativeFieldKind {
    case text, amount, date, choice, toggle, tags, integer, decimal
}

private struct NativeChoice: Identifiable {
    let id: String
    let title: String
}

private struct NativeField: Identifiable {
    let id: String
    let title: String
    let kind: NativeFieldKind
    var choices: [NativeChoice] = []
    var required = false
}

private struct NativeRecordEditor: View {
    @EnvironmentObject private var store: LedgerStore
    @Environment(\.dismiss) private var dismiss
    let selection: EditorSelection
    @State private var values: [String: String]
    @State private var validationError: String?

    init(selection: EditorSelection, store: LedgerStore) {
        self.selection = selection
        _values = State(initialValue: Self.initialValues(selection, store: store))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(selection.record == nil ? "Add \(tableLabel)" : "Edit \(tableLabel)")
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
            Form {
                ForEach(fields) { field in
                    fieldView(field)
                }
                if let validationError {
                    Text(validationError).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 480, minHeight: 520)
    }

    private var tableLabel: String {
        switch selection.table {
        case .transactions: values["type"]?.capitalized ?? "entry"
        case .emis: "loan"
        case .categoryRules: "rule"
        default: selection.table.rawValue.dropLast().capitalized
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
        values.map { NativeChoice(id: $0, title: $0.isEmpty ? "Not set" : $0.capitalized) }
    }

    @ViewBuilder
    private func fieldView(_ field: NativeField) -> some View {
        switch field.kind {
        case .choice:
            Picker(field.title, selection: binding(field.id)) {
                ForEach(field.choices) { choice in Text(choice.title).tag(choice.id) }
            }
        case .toggle:
            Toggle(field.title, isOn: Binding(
                get: { values[field.id] == "true" },
                set: { values[field.id] = $0 ? "true" : "false" }
            ))
        case .date:
            DatePicker(field.title, selection: dateBinding(field.id), displayedComponents: .date)
        case .amount, .decimal, .integer:
            TextField(field.title, text: binding(field.id))
                .monospacedDigit()
        case .tags, .text:
            TextField(field.title, text: binding(field.id))
        }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }

    private func dateBinding(_ key: String) -> Binding<Date> {
        Binding(
            get: { isoDate(values[key] ?? "") ?? .now },
            set: { values[key] = dateString($0) }
        )
    }

    private func saveRecord() async {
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
            case .amount, .decimal: record[field.id] = Double(text.replacingOccurrences(of: ",", with: "")) ?? 0
            case .integer: record[field.id] = Int(text) ?? 0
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
            if type == "adjustment" {
                record["amount"] = abs(amount(record["amount"])) * ((values["amount"] ?? "").hasPrefix("-") ? -1 : 1)
                record["category"] = "Adjustment"
                record["categoryId"] = NSNull()
            }
            record["source"] = record["source"] ?? "manual"
            record["createdAt"] = record["createdAt"] ?? ISO8601DateFormatter().string(from: .now)
            record["updatedAt"] = ISO8601DateFormatter().string(from: .now)
        }
        if selection.table == .investments {
            record["name"] = values["title"] ?? ""
            record["kind"] = values["category"] ?? "Other"
            record["type"] = "investment"
            record["amount"] = number(record["cost"]) ?? 0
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
            record["openingBalance"] = Double(values["openingBalance"] ?? "") ?? 0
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
        if selection.record == nil {
            await store.upsert(selection.table, record: record)
        } else {
            await store.update(selection.table, id: string(selection.record?["id"]), record: record)
        }
        if store.errorMessage == nil { dismiss() }
    }

    private static func initialValues(_ selection: EditorSelection, store: LedgerStore) -> [String: String] {
        let record = selection.record ?? [:]
        func value(_ key: String, _ fallback: String = "") -> String {
            guard let raw = record[key], !(raw is NSNull) else { return fallback }
            if let bool = raw as? Bool { return bool ? "true" : "false" }
            if let date = raw as? Date { return dateString(date) }
            return String(describing: raw)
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
                "payee": value("payee"), "paymentMethod": value("paymentMethod"),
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

extension LedgerStore {
    func postDueRecurring() async {
        let today = dateString(.now)
        var transactions = rows("transactions")
        var recurring = rows("recurring")
        var posted = 0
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
                if !transactions.contains(where: { string($0["id"]) == generatedID }),
                   let account = rows("accounts").first(where: { string($0["id"]) == string(item["accountId"]) }),
                   let category = rows("categories").first(where: { string($0["id"]) == string(item["categoryId"]) }) {
                    transactions.append([
                        "id": generatedID, "type": item["type"] ?? "expense", "title": item["title"] ?? "",
                        "category": category["name"] ?? "", "categoryId": item["categoryId"] ?? NSNull(),
                        "amount": item["amount"] ?? 0, "date": due, "note": item["note"] ?? "",
                        "accountId": item["accountId"] ?? "", "currency": account["currency"] ?? "INR",
                        "loanId": NSNull(), "transferToAccountId": NSNull(), "transferId": NSNull(),
                        "relatedTransactionId": NSNull(), "subcategory": "", "payee": "", "tags": [String](),
                        "paymentMethod": "", "attachment": NSNull(), "time": "", "timezone": TimeZone.current.identifier,
                        "createdAt": ISO8601DateFormatter().string(from: .now), "updatedAt": ISO8601DateFormatter().string(from: .now),
                        "source": "recurring", "deletedAt": NSNull(), "principalAmount": NSNull(), "interestAmount": NSNull(),
                    ])
                    posted += 1
                }
                recurring[index]["lastPostedDate"] = due
                due = nextDate(due, frequency: frequency, interval: interval, dueDay: Int(number(item["dueDay"]) ?? 1))
                count += 1
            }
        }
        guard posted > 0 else {
            errorMessage = "No recurring entries are due."
            return
        }
        await saveRecurringPost(transactions: transactions, recurring: recurring)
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

private func isoDate(_ value: String) -> Date? {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.date(from: value)
}

private func dateString(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

private func dateStringValue(_ value: String?) -> Any {
    guard let value, !value.isEmpty else { return NSNull() }
    return value
}

private func dateDisplay(_ value: Any?) -> String {
    guard let value = value as? String, let date = isoDate(value) else { return "—" }
    return date.formatted(.dateTime.month(.abbreviated).day().year())
}

private func monthKey(_ value: Any?) -> String {
    String((value as? String ?? "").prefix(7))
}

private func monthLabel(_ value: String) -> String {
    guard let date = isoDate(value + "-01") else { return value }
    return date.formatted(.dateTime.month(.abbreviated).year())
}

private func string(_ value: Any?) -> String {
    guard let value, !(value is NSNull) else { return "" }
    if let bool = value as? Bool { return bool ? "true" : "false" }
    return String(describing: value)
}

private func bool(_ value: Any?) -> Bool {
    if let value = value as? Bool { return value }
    if let value = value as? NSNumber { return value.boolValue }
    return false
}

private func amount(_ value: Any?) -> Double {
    number(value) ?? 0
}

private func money(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.locale = Locale(identifier: "en_IN")
    formatter.currencyCode = "INR"
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2
    return formatter.string(from: NSNumber(value: value)) ?? "₹0.00"
}
