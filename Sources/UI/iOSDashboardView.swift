import SwiftUI
import SwiftData

// MARK: - iOS Dashboard view (main screen when signed in)

struct iOSDashboardView: View {
    @EnvironmentObject private var auth: AuthManager
    @Query(sort: \AccountModel.name) private var accounts: [AccountModel]
    @Query(sort: \TransactionModel.date, order: .reverse) private var transactions: [TransactionModel]
    @Query private var profiles: [ProfileModel]

    @State private var activeSheet: Sheet?

    private enum Sheet: String, Identifiable {
        case addAccount, addTransaction, scanner, settings

        var id: String { rawValue }
    }

    private struct CurrencyTotal: Identifiable {
        let currency: String
        let total: Decimal
        var id: String { currency }
    }

    private var profile: ProfileModel? {
        guard let id = auth.currentProfileID else { return nil }
        return profiles.first { $0.id == id }
    }

    private var profileID: String { auth.currentProfileID ?? "" }

    private var profileAccounts: [AccountModel] {
        accounts.filter { $0.profileID == profileID }
    }

    private var activeTransactions: [TransactionModel] {
        transactions.filter { $0.profileID == profileID && $0.deletedAt == nil }
    }

    private var displayName: String {
        guard let profile else { return "—" }
        let name = profile.fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? profile.username : name
    }

    var body: some View {
        let balances = computeBalances()
        let totals = currencyTotals(from: balances)
        let activeAccounts = profileAccounts.filter { !$0.archived }

        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Signed in as \(displayName)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("Total balance")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if totals.isEmpty {
                            Text(ledgerMoney(0))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .monospacedDigit()
                        } else {
                            ForEach(totals) { entry in
                                Text(ledgerMoney(entry.total, currencyCode: entry.currency))
                                    .font(.system(size: 34, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                            }
                        }
                        Text("\(activeAccounts.count) active account\(activeAccounts.count == 1 ? "" : "s") · \(activeTransactions.count) transaction\(activeTransactions.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("Quick actions") {
                    Button {
                        activeSheet = .addAccount
                    } label: {
                        Label("Add account", systemImage: "building.columns")
                    }
                    Button {
                        activeSheet = activeAccounts.isEmpty ? .addAccount : .addTransaction
                    } label: {
                        Label("Add transaction", systemImage: "plus.circle")
                    }
                    Button {
                        activeSheet = .scanner
                    } label: {
                        Label("Scan receipt", systemImage: "doc.text.viewfinder")
                    }
                    if activeAccounts.isEmpty {
                        Text("Create an account first, then add transactions or save scanned receipts.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Accounts") {
                    if profileAccounts.isEmpty {
                        Text("No accounts yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(profileAccounts, id: \.id) { account in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.name)
                                    Text(account.archived ? "\(account.type) · Archived" : account.type)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(ledgerMoney(balances[account.id] ?? account.openingBalance, currencyCode: account.currency))
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                Section("Recent activity") {
                    if activeTransactions.isEmpty {
                        Text("No transactions yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(activeTransactions.prefix(10)), id: \.id) { transaction in
                            TransactionRow(
                                transaction: transaction,
                                accountName: accountName(for: transaction.accountId)
                            )
                        }
                        NavigationLink {
                            ActivityListView()
                        } label: {
                            Text(activeTransactions.count > 10
                                 ? "View all \(activeTransactions.count) transactions"
                                 : "View all activity")
                        }
                    }
                }

                Section("Storage") {
                    Label("Saved on this iPhone", systemImage: "iphone")
                    Label("iCloud sync not enabled yet", systemImage: "icloud.slash")
                }
            }
            .navigationTitle("OfflineLedger")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        activeSheet = .settings
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .addAccount:
                    AddAccountView()
                case .addTransaction:
                    AddTransactionView()
                case .scanner:
                    ReceiptCameraView()
                case .settings:
                    iOSSettingsView()
                }
            }
        }
    }

    private func accountName(for id: String) -> String {
        profileAccounts.first { $0.id == id }?.name ?? "Unknown account"
    }

    /// Computes every account balance in a single pass over the transactions.
    private func computeBalances() -> [String: Decimal] {
        var result: [String: Decimal] = [:]
        for account in profileAccounts {
            result[account.id] = account.openingBalance
        }
        for transaction in activeTransactions {
            switch transaction.type {
            case "income", "refund", "adjustment":
                if result[transaction.accountId] != nil {
                    result[transaction.accountId, default: 0] += transaction.amount
                }
            case "expense", "emi", "investment":
                if result[transaction.accountId] != nil {
                    result[transaction.accountId, default: 0] -= transaction.amount
                }
            case "transfer":
                if result[transaction.accountId] != nil {
                    result[transaction.accountId, default: 0] -= transaction.amount
                }
                if let destination = transaction.transferToAccountId, result[destination] != nil {
                    result[destination, default: 0] += transaction.amount
                }
            default:
                break
            }
        }
        return result
    }

    private func currencyTotals(from balances: [String: Decimal]) -> [CurrencyTotal] {
        var totals: [String: Decimal] = [:]
        for account in profileAccounts where account.includeInNetWorth && !account.archived {
            totals[account.currency, default: 0] += balances[account.id] ?? account.openingBalance
        }
        return totals
            .sorted { $0.key < $1.key }
            .map { CurrencyTotal(currency: $0.key, total: $0.value) }
    }
}

// MARK: - Transaction row

struct TransactionRow: View {
    let transaction: TransactionModel
    let accountName: String

    private var isCredit: Bool {
        switch transaction.type {
        case "income", "refund": return true
        case "adjustment": return transaction.amount >= 0
        default: return false
        }
    }

    private var tintColor: Color {
        if isCredit { return .green }
        if transaction.type == "adjustment" { return .orange }
        return .red
    }

    private var title: String {
        if !transaction.title.isEmpty { return transaction.title }
        if let payee = transaction.payee, !payee.isEmpty { return payee }
        return "Transaction"
    }

    private var symbol: String {
        switch transaction.type {
        case "income": return "arrow.down.left.circle.fill"
        case "refund": return "arrow.uturn.backward.circle.fill"
        case "expense": return "arrow.up.right.circle.fill"
        case "transfer": return "arrow.left.arrow.right.circle.fill"
        case "adjustment": return "slider.horizontal.3"
        case "investment": return "chart.line.uptrend.xyaxis.circle.fill"
        case "emi": return "calendar.circle.fill"
        default: return "circle.fill"
        }
    }

    private var amountText: String {
        let magnitude = transaction.amount < 0 ? -transaction.amount : transaction.amount
        return "\(isCredit ? "+" : "-")\(ledgerMoney(magnitude, currencyCode: transaction.currency))"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(tintColor)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                Text("\(accountName) · \(transaction.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(amountText)
                .monospacedDigit()
                .foregroundStyle(isCredit ? Color.green : Color.primary)
        }
    }
}

// MARK: - Full activity list

struct ActivityListView: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TransactionModel.date, order: .reverse) private var transactions: [TransactionModel]
    @Query private var accounts: [AccountModel]
    @State private var query = ""
    @State private var errorMessage: String?

    private var profileID: String { auth.currentProfileID ?? "" }

    private var profileTransactions: [TransactionModel] {
        transactions.filter { $0.profileID == profileID && $0.deletedAt == nil }
    }

    private var filtered: [TransactionModel] {
        let active = profileTransactions
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return active }
        return active.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || ($0.payee ?? "").localizedCaseInsensitiveContains(trimmed)
                || $0.note.localizedCaseInsensitiveContains(trimmed)
                || accountName(for: $0.accountId).localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        List {
            if filtered.isEmpty {
                Text(profileTransactions.isEmpty ? "No transactions yet." : "No transactions match “\(query)”.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filtered, id: \.id) { transaction in
                    TransactionRow(
                        transaction: transaction,
                        accountName: accountName(for: transaction.accountId)
                    )
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            delete(transaction)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("Activity")
        .inlineNavigationTitle()
        .searchable(text: $query, prompt: "Search transactions")
        .alert("Could Not Delete", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func accountName(for id: String) -> String {
        accounts.first { $0.profileID == profileID && $0.id == id }?.name ?? "Unknown account"
    }

    private func delete(_ transaction: TransactionModel) {
        guard auth.enforceSessionValidity(), transaction.profileID == profileID else { return }
        let targetProfileID = profileID
        let transactionID = transaction.id
        do {
            let allTransactions = try modelContext.fetch(FetchDescriptor<TransactionModel>(
                predicate: #Predicate { $0.profileID == targetProfileID }
            ))
            let allInvestments = try modelContext.fetch(FetchDescriptor<InvestmentModel>(
                predicate: #Predicate { $0.profileID == targetProfileID }
            ))
            if allInvestments.contains(where: { $0.transferId == transactionID }) {
                errorMessage = "This transfer funds an investment. Update the investment before deleting it."
                return
            }
            let refunds = allTransactions.filter { $0.relatedTransactionId == transactionID }
            if refunds.contains(where: { ($0.deletedAt ?? "").isEmpty }) {
                errorMessage = "Delete linked refunds first, then delete this entry."
                return
            }
            let fees = allTransactions.filter {
                $0.type == "expense" && $0.transferId == transactionID
                    && ($0.deletedAt ?? "").isEmpty
            }
            let now = LedgerDate.timestampString(from: Date())
            let syncNow = Date()
            if transaction.type == "emi",
               let loanID = transaction.loanId,
               let principal = transaction.principalAmount {
                let loans = try modelContext.fetch(FetchDescriptor<EmiModel>(
                    predicate: #Predicate { $0.id == loanID && $0.profileID == targetProfileID }
                ))
                if let loan = loans.first {
                    var balance = loan.balance + principal
                    var rounded = Decimal()
                    NSDecimalRound(&rounded, &balance, 2, .plain)
                    loan.balance = rounded
                    loan.syncUpdatedAt = syncNow
                }
            }
            for fee in fees {
                fee.deletedAt = now
                fee.updatedAt = now
                fee.syncUpdatedAt = syncNow
            }
            transaction.deletedAt = now
            transaction.updatedAt = now
            transaction.syncUpdatedAt = syncNow
            try modelContext.save()
        } catch {
            modelContext.rollback()
            errorMessage = "Could not delete the transaction: \(error.localizedDescription)"
        }
    }
}

// MARK: - Add account

struct AddAccountView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: AuthManager
    @Query private var accounts: [AccountModel]
    @State private var accountName = ""
    @State private var accountType = "cash"
    @State private var openingBalance = ""
    @State private var errorMessage: String?

    private let accountTypes: [(label: String, value: String)] = [
        ("Cash", "cash"),
        ("Bank", "savings"),
        ("Credit Card", "credit-card"),
        ("Wallet", "wallet"),
        ("Other", "custom"),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Account Details") {
                    TextField("Account name", text: $accountName)
                        .noAutocapitalization()
                        .limitLedgerText($accountName)
                    Picker("Type", selection: $accountType) {
                        ForEach(accountTypes, id: \.value) { type in
                            Text(type.label).tag(type.value)
                        }
                    }
                    TextField("Opening balance (INR)", text: $openingBalance)
                        .keyboardType(.numbersAndPunctuation)
                        .noAutocapitalization()
                }
            }
            .navigationTitle("Add Account")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save() }
                        .disabled(accountName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Could Not Save", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save() {
        guard auth.enforceSessionValidity() else { return }
        let name = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = "Enter an account name."
            return
        }
        if !openingBalance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           ledgerParseDecimal(openingBalance) == nil {
            errorMessage = "Enter a valid opening balance, for example 1000 or 1000.50."
            return
        }
        guard let profileID = auth.currentProfileID, !profileID.isEmpty else {
            errorMessage = "Sign in again to add an account."
            return
        }
        let account = AccountModel(
            id: UUID().uuidString.lowercased(),
            name: name,
            type: accountType,
            currency: "INR",
            openingBalance: ledgerParseDecimal(openingBalance) ?? 0,
            openingDate: Date(),
            includeInNetWorth: true,
            archived: false,
            sortOrder: Int64(accounts.filter { $0.profileID == profileID }.count),
            profileID: profileID
        )
        do {
            try LedgerDataService.insertValidated(account, into: modelContext)
            dismiss()
        } catch {
            errorMessage = "Could not save the account: \(error.localizedDescription)"
        }
    }
}

// MARK: - Add transaction

struct AddTransactionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: AuthManager
    @Query(sort: \AccountModel.name) private var accounts: [AccountModel]
    @Query(sort: \CategoryModel.name) private var categories: [CategoryModel]

    @State private var transactionType = "expense"
    @State private var amount = ""
    @State private var title = ""
    @State private var date = Date()
    @State private var accountID = ""
    @State private var categoryID = ""
    @State private var errorMessage: String?

    private var profileID: String { auth.currentProfileID ?? "" }

    private var activeAccounts: [AccountModel] {
        accounts.filter { $0.profileID == profileID && !$0.archived }
    }

    private var availableCategories: [CategoryModel] {
        categories.filter {
            $0.profileID == profileID && !$0.archived && $0.type == transactionType
        }
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (ledgerParseDecimal(amount) ?? 0) > 0
            && activeAccounts.contains { $0.id == accountID }
            && availableCategories.contains { $0.id == categoryID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Transaction Details") {
                    Picker("Type", selection: $transactionType) {
                        Text("Expense").tag("expense")
                        Text("Income").tag("income")
                    }
                    .pickerStyle(.segmented)

                    TextField("Amount (INR)", text: $amount)
                        .keyboardType(.numbersAndPunctuation)
                        .noAutocapitalization()
                    TextField("Description", text: $title)
                        .noAutocapitalization()
                        .limitLedgerText($title)
                    DatePicker("Date", selection: $date, in: LedgerDate.supportedRange,
                               displayedComponents: .date)
                }

                Section("Account") {
                    if activeAccounts.isEmpty {
                        Text("No accounts available. Add an account first.")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Account", selection: $accountID) {
                            Text("Select account").tag("")
                            ForEach(activeAccounts, id: \.id) { account in
                                Text(account.name).tag(account.id)
                            }
                        }
                    }
                    if availableCategories.isEmpty {
                        Text("No categories available for this transaction type.")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Category", selection: $categoryID) {
                            ForEach(availableCategories, id: \.id) { category in
                                Text(category.name).tag(category.id)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add Transaction")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save() }
                        .disabled(!canSave)
                }
            }
            .onAppear {
                if accountID.isEmpty {
                    accountID = activeAccounts.first?.id ?? ""
                }
                if !availableCategories.contains(where: { $0.id == categoryID }) {
                    categoryID = availableCategories.first?.id ?? ""
                }
            }
            .onChange(of: transactionType) { _, _ in
                if !availableCategories.contains(where: { $0.id == categoryID }) {
                    categoryID = availableCategories.first?.id ?? ""
                }
            }
            .alert("Could Not Save", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save() {
        guard auth.enforceSessionValidity() else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorMessage = "Enter a description."
            return
        }
        guard let parsedAmount = ledgerParseDecimal(amount), parsedAmount > 0 else {
            errorMessage = "Enter an amount greater than zero, for example 250 or 250.50."
            return
        }
        guard let account = activeAccounts.first(where: { $0.id == accountID }) else {
            errorMessage = "Choose an account. If there are none, add an account first."
            return
        }
        guard let category = availableCategories.first(where: { $0.id == categoryID }) else {
            errorMessage = "Choose a category for this transaction."
            return
        }
        guard let profileID = auth.currentProfileID, !profileID.isEmpty else {
            errorMessage = "Sign in again to add a transaction."
            return
        }
        let now = LedgerDate.timestampString(from: Date())
        let transaction = TransactionModel(
            id: UUID().uuidString.lowercased(),
            type: transactionType,
            title: trimmedTitle,
            note: "",
            amount: parsedAmount,
            date: date,
            currency: account.currency,
            accountId: account.id,
            categoryId: category.id,
            subcategory: nil,
            payee: nil,
            tags: [],
            paymentMethod: nil,
            attachment: nil,
            time: nil,
            timezone: nil,
            createdAt: now,
            updatedAt: now,
            source: "manual",
            deletedAt: nil,
            principalAmount: nil,
            interestAmount: nil,
            loanId: nil,
            transferId: nil,
            transferToAccountId: nil,
            relatedTransactionId: nil,
            generation: UUID(),
            syncUpdatedAt: Date(),
            profileID: profileID
        )
        do {
            try LedgerDataService.insertValidated(transaction, into: modelContext)
            dismiss()
        } catch {
            errorMessage = "Could not save the transaction: \(error.localizedDescription)"
        }
    }
}
