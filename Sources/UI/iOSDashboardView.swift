import SwiftUI

// iPhone screens. Each Mac sidebar section has a matching screen here, built on
// the same LedgerStore, calculations, and record editor.

// MARK: - Root tabs

struct iOSLedgerView: View {
    private enum Section: Hashable { case overview, activity, more }

    @EnvironmentObject private var store: LedgerStore
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var dataLocation: DataLocationManager
    @State private var section: Section = .overview

    var body: some View {
        TabView(selection: $section) {
            Tab("Overview", systemImage: LedgerPage.overview.symbol, value: Section.overview) {
                NavigationStack { iOSOverviewView(showActivity: { section = .activity }) }
            }
            Tab("Activity", systemImage: LedgerPage.activity.symbol, value: Section.activity) {
                NavigationStack { iOSActivityView() }
            }
            Tab("More", systemImage: "ellipsis", value: Section.more) {
                NavigationStack { iOSMoreView() }
            }
        }
        .task(id: auth.currentProfileID) {
            if auth.isSignedIn { await store.load() }
        }
        .task(id: dataLocation.offerSetup) {
            guard dataLocation.offerSetup, auth.isSignedIn else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            dataLocation.offerSetup = false
            dataLocation.showSetup = true
        }
        .sheet(isPresented: $dataLocation.showSetup) {
            iOSDataLocationSetupSheet().environmentObject(dataLocation)
        }
        .alert("Ledger", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }
}

private struct iOSMoreView: View {
    var body: some View {
        List {
            link(.accounts) { iOSAccountsView() }
            link(.categories) { iOSCategoriesView() }
            link(.budgets) { iOSBudgetsView() }
            link(.recurring) { iOSRecordListView(page: .recurring, table: .recurring) }
            link(.loans) { iOSRecordListView(page: .loans, table: .emis) }
            link(.investments) { iOSRecordListView(page: .investments, table: .investments) }
            link(.settings) { iOSSettingsView() }
        }
        .navigationTitle("More")
    }

    private func link(_ page: LedgerPage, @ViewBuilder destination: () -> some View) -> some View {
        NavigationLink(destination: destination) {
            Label(page.rawValue, systemImage: page.symbol)
        }
    }
}

// MARK: - Shared list behaviour

private extension View {
    func editorSheet(_ editor: Binding<EditorSelection?>, store: LedgerStore) -> some View {
        sheet(item: editor) { selection in
            NativeRecordEditor(selection: selection, store: store)
        }
    }

    /// Tap to edit; swipe to delete or, where supported, archive.
    func recordActions(_ record: [String: Any], table: LedgerTable, store: LedgerStore,
                       editor: Binding<EditorSelection?>, pendingDelete: Binding<PendingDelete?>,
                       canArchive: Bool = false) -> some View {
        let archived = bool(record["archived"])
        return Button {
            editor.wrappedValue = EditorSelection(table: table, record: record)
        } label: {
            self.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the editor")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // Not a destructive role: that removes the row before it is confirmed.
            Button {
                pendingDelete.wrappedValue = PendingDelete(table: table, recordID: string(record["id"]))
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
            if canArchive {
                Button {
                    Task { await store.setArchived(table, record: record, archived: !archived) }
                } label: {
                    Label(archived ? "Reopen" : "Archive", systemImage: archived ? "tray.and.arrow.up" : "archivebox")
                }
                .tint(.orange)
            }
        }
    }

    func deleteConfirmation(_ pending: Binding<PendingDelete?>, store: LedgerStore) -> some View {
        alert("Delete this item?", isPresented: Binding(
            get: { pending.wrappedValue != nil },
            set: { if !$0 { pending.wrappedValue = nil } }
        ), presenting: pending.wrappedValue) { item in
            Button("Delete", role: .destructive) {
                Task { await store.delete(item.table, id: item.recordID) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Linked records may block deletion. Archive accounts and categories when possible.")
        }
    }
}

private struct PendingDelete {
    let table: LedgerTable
    let recordID: String
}

private struct AddButton: View {
    let page: LedgerPage
    let table: LedgerTable
    @Binding var editor: EditorSelection?

    var body: some View {
        Button { editor = EditorSelection(table: table, record: nil) } label: {
            Label("Add \(page.addLabel)", systemImage: "plus")
        }
    }
}

// MARK: - Overview

private struct iOSOverviewView: View {
    @EnvironmentObject private var store: LedgerStore
    let showActivity: () -> Void
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var editor: EditorSelection?
    @State private var scanning = false

    private let recentLimit = 10

    var body: some View {
        let overview = LedgerOverview(month: month, transactions: store.rows("transactions"))
        ScrollView {
            VStack(spacing: 16) {
                monthPicker
                RemindersCard(month: monthKey(dateString(month)))
                netWorthCard
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                    MetricCard(title: "Income", value: money(overview.income), symbol: "arrow.down.left", tint: .green)
                    MetricCard(title: "Outflow", value: money(overview.outflow), symbol: "arrow.up.right", tint: .red)
                    MetricCard(title: "Net cash flow", value: money(overview.net), symbol: "equal",
                               tint: overview.net >= 0 ? .green : .red)
                    MetricCard(title: "Investments",
                               value: money(store.rows("investments").reduce(0) { $0 + amount($1["value"]) }),
                               symbol: "chart.line.uptrend.xyaxis", tint: .ledgerAccent)
                }
                CashFlowCard(points: overview.cashFlow)
                ExpenseCategoriesCard(totals: overview.categoryTotals)
                activityCard(overview)
                UpcomingEMIsCard(loans: store.rows("emis"))
            }
            .padding()
        }
        .groupBoxStyle(LedgerCardStyle())
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Overview")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { editor = EditorSelection(table: .transactions, record: nil) } label: {
                        Label("Add entry", systemImage: "plus.circle")
                    }
                    .disabled(store.rows("accounts").isEmpty)
                    Button { scanning = true } label: {
                        Label("Scan receipt", systemImage: "doc.text.viewfinder")
                    }
                    .disabled(store.rows("accounts").isEmpty)
                    Button { editor = EditorSelection(table: .accounts, record: nil) } label: {
                        Label("Add account", systemImage: LedgerPage.accounts.symbol)
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        }
        .editorSheet($editor, store: store)
        .sheet(isPresented: $scanning) { ReceiptCameraView() }
    }

    private var monthPicker: some View {
        HStack {
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous month")
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(.headline)
                .frame(maxWidth: .infinity)
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Next month")
        }
        .buttonStyle(.bordered)
    }

    private var netWorthCard: some View {
        GroupBox("Total balance") {
            VStack(alignment: .leading, spacing: 6) {
                let totals = store.netWorthByCurrency
                if totals.isEmpty {
                    Text(money(0)).font(.largeTitle.bold()).monospacedDigit()
                }
                ForEach(totals, id: \.currency) { entry in
                    Text(ledgerMoney(entry.total, currencyCode: entry.currency))
                        .font(.largeTitle.bold()).monospacedDigit()
                        .minimumScaleFactor(0.6).lineLimit(1)
                }
                if store.rows("accounts").isEmpty {
                    Text("Create an account first, then add entries or scan receipts.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Add account") { editor = EditorSelection(table: .accounts, record: nil) }
                        .buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func activityCard(_ overview: LedgerOverview) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Monthly activity").font(.headline)
                        Text("\(overview.transactions.count) entries · \(month.formatted(.dateTime.month(.wide).year()))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("See all", action: showActivity).font(.subheadline)
                }
                ForEach(Array(overview.transactions.prefix(recentLimit).enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider() }
                    LedgerEntryRow(record: row)
                }
                if overview.transactions.isEmpty {
                    Text("No entries this month.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func shiftMonth(_ by: Int) {
        month = Calendar.current.date(byAdding: .month, value: by, to: month) ?? month
    }
}

// MARK: - Activity

private struct iOSActivityView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var query = ""
    @State private var typeFilter = "all"
    @State private var monthFilter = "all"
    @State private var paymentFilter = "all"
    @State private var subcategoryFilter = ""
    @State private var filterSubcategory = false
    @State private var useRange = false
    @State private var fromDate = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var toDate = Date.now
    @State private var editor: EditorSelection?
    @State private var pendingDelete: PendingDelete?
    @State private var scanning = false

    var body: some View {
        let entries = store.activity(matching: query, type: typeFilter, month: monthFilter, payment: paymentFilter, subcategory: filterSubcategory ? subcategoryFilter : "",
                                     from: useRange ? dateString(fromDate) : nil, to: useRange ? dateString(toDate) : nil)
        List {
            if filterSubcategory {
                Section("Subcategory") {
                    TextField("Type a subcategory", text: $subcategoryFilter)
                        .noAutocapitalization()
                }
            }
            if useRange {
                Section("Date range") {
                    DatePicker("From", selection: $fromDate, in: LedgerDate.supportedRange, displayedComponents: .date)
                    DatePicker("To", selection: $toDate, in: LedgerDate.supportedRange, displayedComponents: .date)
                }
            }
            Section {
                ForEach(entries, id: \.ledgerID) { record in
                    LedgerEntryRow(record: record)
                        .recordActions(record, table: .transactions, store: store,
                                       editor: $editor, pendingDelete: $pendingDelete)
                }
                if entries.isEmpty {
                    Text(store.rows("transactions").isEmpty ? "No entries yet." : "No entries match.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(entryCountLabel(entries.count))
            }
        }
        .navigationTitle("Activity")
        .searchable(text: $query, prompt: "Search descriptions, subcategories, payees, notes")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker("Type", selection: $typeFilter) {
                        Text("All types").tag("all")
                        ForEach(LedgerStore.entryTypes, id: \.self) { Text(optionLabel($0)).tag($0) }
                    }
                    Picker("Month", selection: $monthFilter) {
                        Text("All dates").tag("all")
                        ForEach(store.activityMonths, id: \.self) { Text(monthLabel($0)).tag($0) }
                    }
                    Picker("Payment", selection: $paymentFilter) {
                        Text("All payments").tag("all")
                        ForEach(LedgerStore.paymentMethods, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Subcategory", isOn: $filterSubcategory)
                    Toggle("Date range", isOn: $useRange)
                } label: {
                    Label("Filter", systemImage: typeFilter == "all" && monthFilter == "all" && paymentFilter == "all" && !filterSubcategory && !useRange
                          ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                }
                .pickerStyle(.menu)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { scanning = true } label: { Label("Scan receipt", systemImage: "doc.text.viewfinder") }
                    .disabled(store.rows("accounts").isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                AddButton(page: .activity, table: .transactions, editor: $editor)
                    .disabled(store.rows("accounts").isEmpty)
            }
        }
        .editorSheet($editor, store: store)
        .sheet(isPresented: $scanning) { ReceiptCameraView() }
        .deleteConfirmation($pendingDelete, store: store)
    }
}

// MARK: - Accounts

struct iOSAccountsView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var editor: EditorSelection?
    @State private var pendingDelete: PendingDelete?

    var body: some View {
        List {
            ForEach(store.accountBalances) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.headline)
                        Text("\(optionLabel(item.type)) · Opening \(money(amount(item.record["openingBalance"]), currency: item.currency))\(item.archived ? " · Archived" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(ledgerMoney(item.balance, currencyCode: item.currency))
                        .font(.headline.monospacedDigit())
                }
                .opacity(item.archived ? 0.55 : 1)
                .recordActions(item.record, table: .accounts, store: store,
                               editor: $editor, pendingDelete: $pendingDelete, canArchive: true)
            }
            if store.rows("accounts").isEmpty {
                Text("No accounts yet. Add one to start recording entries.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Accounts")
        .toolbar { AddButton(page: .accounts, table: .accounts, editor: $editor) }
        .editorSheet($editor, store: store)
        .deleteConfirmation($pendingDelete, store: store)
    }
}

// MARK: - Categories

private struct iOSCategoriesView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var editor: EditorSelection?
    @State private var pendingDelete: PendingDelete?

    var body: some View {
        List {
            ForEach(store.rows("categories"), id: \.ledgerID) { record in
                let archived = bool(record["archived"])
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(string(record["name"])).font(.headline)
                        Text(optionLabel(string(record["type"]))).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if archived { Text("Archived").font(.caption).foregroundStyle(.secondary) }
                }
                .opacity(archived ? 0.55 : 1)
                .recordActions(record, table: .categories, store: store,
                               editor: $editor, pendingDelete: $pendingDelete, canArchive: true)
            }
        }
        .navigationTitle("Categories")
        .toolbar { AddButton(page: .categories, table: .categories, editor: $editor) }
        .editorSheet($editor, store: store)
        .deleteConfirmation($pendingDelete, store: store)
    }
}

// MARK: - Category rules

struct iOSCategoryRulesView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var editor: EditorSelection?
    @State private var pendingDelete: PendingDelete?

    var body: some View {
        List {
            Section {
                ForEach(store.rows("categoryRules"), id: \.ledgerID) { rule in
                    let enabled = bool(rule["enabled"])
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(string(rule["pattern"])).font(.headline)
                            Text("\(string(rule["matchType"])) · \(store.categoryName(string(rule["categoryId"]))) · priority \(string(rule["priority"]))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(enabled ? "Enabled" : "Paused")
                            .font(.caption).foregroundStyle(enabled ? .green : .secondary)
                    }
                    .recordActions(rule, table: .categoryRules, store: store,
                                   editor: $editor, pendingDelete: $pendingDelete)
                }
            } footer: {
                Text("Rules assign categories to matching receipt descriptions.")
            }
        }
        .navigationTitle("Category rules")
        .toolbar {
            Button { editor = EditorSelection(table: .categoryRules, record: nil) } label: {
                Label("Add category rule", systemImage: "plus")
            }
        }
        .editorSheet($editor, store: store)
        .deleteConfirmation($pendingDelete, store: store)
    }
}

// MARK: - Budgets

struct iOSBudgetsView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var editor: EditorSelection?
    @State private var pendingDelete: PendingDelete?
    @State private var month = monthKey(dateString(.now))

    var body: some View {
        let progress = store.budgetProgress(month: month)
        List {
            Section {
                Picker("Month", selection: $month) {
                    ForEach(store.budgetMonths, id: \.self) { Text(monthLabel($0)).tag($0) }
                }
            }
            Section {
                ForEach(progress) { item in
                    if let record = store.rows("budgets").first(where: { string($0["id"]) == item.id }) {
                        BudgetProgressRow(item: item)
                            .recordActions(record, table: .budgets, store: store,
                                           editor: $editor, pendingDelete: $pendingDelete)
                    }
                }
                if progress.isEmpty {
                    Text("No budgets for \(monthLabel(month)). Add one to track spending.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Budgets")
        .toolbar { AddButton(page: .budgets, table: .budgets, editor: $editor) }
        .editorSheet($editor, store: store)
        .deleteConfirmation($pendingDelete, store: store)
    }
}

// MARK: - Recurring, loans, investments

private struct iOSRecordListView: View {
    @EnvironmentObject private var store: LedgerStore
    let page: LedgerPage
    let table: LedgerTable
    @State private var postedCount: Int?
    @State private var query = ""
    @State private var editor: EditorSelection?
    @State private var pendingDelete: PendingDelete?

    private var records: [[String: Any]] {
        let all = store.rows(table.rawValue)
        guard !query.isEmpty else { return all }
        return all.filter { (recordTitle($0) + "\n" + recordSubtitle($0)).localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if page == .recurring {
                Button("Post due now") {
                    Task {
                        let count = await store.postDueRecurring()
                        if count > 0 { postedCount = count }
                    }
                }
                .disabled(store.isBusy)
            }
            Section {
                ForEach(records, id: \.ledgerID) { record in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(recordTitle(record)).font(.headline)
                            if !recordSubtitle(record).isEmpty {
                                Text(recordSubtitle(record)).font(.caption).foregroundStyle(.secondary)
                            }
                            if table == .emis {
                                Text("Balance \(money(amount(record["balance"]))) · due day \(string(record["dueDay"]))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(recordValue(record, in: table)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    .recordActions(record, table: table, store: store,
                                   editor: $editor, pendingDelete: $pendingDelete)
                }
            } header: {
                Text(itemCountLabel(records.count))
            } footer: {
                Text(page.description)
            }
        }
        .alert("Recurring Entries Posted", isPresented: Binding(
            get: { postedCount != nil }, set: { if !$0 { postedCount = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text("\(entryCountLabel(postedCount ?? 0)) added to Activity.")
        }
        .navigationTitle(page.rawValue)
        .searchable(text: $query, prompt: "Search \(page.rawValue.lowercased())")
        .toolbar { AddButton(page: page, table: table, editor: $editor) }
        .editorSheet($editor, store: store)
        .deleteConfirmation($pendingDelete, store: store)
    }
}
