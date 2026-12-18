import SwiftUI
import SwiftData

// MARK: - iOS Dashboard view (main screen when signed in)

struct iOSDashboardView: View {
    @EnvironmentObject private var store: LedgerStore
    @EnvironmentObject private var auth: AuthManager
    @State private var showReceiptScanner = false
    @State private var showAddAccount = false
    @State private var showAddTransaction = false

    var body: some View {
        NavigationStack {
            List {
                Section("Account") {
                    Text(store.profile?["username"] as? String ?? "—")
                    Text(store.profile?["fullName"] as? String ?? "—")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section("Quick actions") {
                    Button("Add account") {
                        showAddAccount = true
                    }
                    Button("Add transaction") {
                        showAddTransaction = true
                    }
                    Button("Scan receipt") {
                        showReceiptScanner = true
                    }
                    Button("View activity") { }
                }
                Section("Storage") {
                    Label("Primary: iCloud Drive", systemImage: "icloud")
                    Label("Local backups: encrypted", systemImage: "externaldrive")
                }
                Section("Profile") {
                    Button("Change password") { }
                    Button("Sign out", role: .destructive) {
                        Task { }
                    }
                }
                Section("About") {
                    Text("OfflineLedger 1.4.6 (build 31)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("OfflineLedger")
            .sheet(isPresented: $showReceiptScanner) {
                ReceiptCameraView()
            }
            .sheet(isPresented: $showAddAccount) {
                AddAccountView()
            }
            .sheet(isPresented: $showAddTransaction) {
                AddTransactionView()
            }
        }
    }
}

struct AddAccountView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var accountName = ""
    @State private var accountType = "Cash"
    @State private var openingBalance = ""
    
    var body: some View {
        NavigationStack {
            Form {
                Section("Account Details") {
                    TextField("Account name", text: $accountName)
                        .autocapitalization(.none)
                    Picker("Type", selection: $accountType) {
                        Text("Cash").tag("Cash")
                        Text("Bank").tag("Bank")
                        Text("Credit Card").tag("Credit Card")
                        Text("Other").tag("Other")
                    }
                    TextField("Opening balance", text: $openingBalance)
                        .keyboardType(.decimalPad)
                        .autocapitalization(.none)
                }
            }
            .navigationTitle("Add Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Add") {
                        createAccount()
                    }
                    .disabled(accountName.isEmpty)
                }
            }
        }
    }
    
    private func createAccount() {
        let account = AccountModel(
            id: UUID().uuidString,
            name: accountName,
            type: accountType,
            currency: "INR",
            openingBalance: Decimal(string: openingBalance) ?? 0,
            openingDate: Date(),
            includeInNetWorth: true,
            archived: false,
            sortOrder: 0
        )
        modelContext.insert(account)
        try? modelContext.save()
        dismiss()
    }
}

struct AddTransactionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var transactionType = "Expense"
    @State private var amount = ""
    @State private var description = ""
    @State private var date = Date()
    @Query private var accounts: [AccountModel]
    
    var body: some View {
        NavigationStack {
            Form {
                Section("Transaction Details") {
                    Picker("Type", selection: $transactionType) {
                        Text("Expense").tag("Expense")
                        Text("Income").tag("Income")
                    }
                    TextField("Amount", text: $amount)
                        .keyboardType(.decimalPad)
                        .autocapitalization(.none)
                    TextField("Description", text: $description)
                        .autocapitalization(.none)
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                }
            }
            .navigationTitle("Add Transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Add") {
                        createTransaction()
                    }
                    .disabled(amount.isEmpty || description.isEmpty || accounts.isEmpty)
                }
            }
        }
    }
    
    private func createTransaction() {
        guard let firstAccount = accounts.first else { return }
        
        let transaction = TransactionModel(
            id: UUID().uuidString,
            type: transactionType.lowercased(),
            title: description,
            note: "",
            amount: Decimal(string: amount) ?? 0,
            date: date,
            currency: "INR",
            accountId: firstAccount.id,
            categoryId: nil,
            subcategory: nil,
            payee: nil,
            tags: [],
            paymentMethod: nil,
            attachment: nil,
            time: nil,
            timezone: nil,
            createdAt: ISO8601DateFormatter().string(from: Date()),
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            source: "manual",
            deletedAt: nil,
            principalAmount: nil,
            interestAmount: nil,
            loanId: nil,
            transferId: nil,
            transferToAccountId: nil,
            relatedTransactionId: nil,
            generation: UUID(),
            syncUpdatedAt: Date()
        )
        modelContext.insert(transaction)
        try? modelContext.save()
        dismiss()
    }
}
