#if os(macOS)
import AppKit
import CoreGraphics
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import Vision
import FoundationModels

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
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var dataLocation: DataLocationManager
    @State private var selection: LedgerPage? = .overview

    var body: some View {
        Group {
            if store.signedIn || auth.isSignedIn {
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
        .onChange(of: store.signedIn) { _, signedIn in resizeWindow(signedIn: signedIn) }
        .task(id: auth.currentProfileID) {
            if auth.isSignedIn {
                await store.load()
            }
        }
        .environment(\.navigateLedgerPage) { page in selection = page }
        .task(id: dataLocation.offerSetup) {
            guard dataLocation.offerSetup, auth.isSignedIn else { return }
            // A sheet requested while the window is still switching screens is dropped.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            dataLocation.offerSetup = false
            dataLocation.showSetup = true
        }
        .sheet(isPresented: $dataLocation.showSetup) {
            DataLocationSetupSheet()
                .environmentObject(dataLocation)
        }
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
                ForEach(store.accountBalances) { item in
                    HStack {
                        Image(systemName: "building.columns")
                            .foregroundStyle(Color.ledgerAccent)
                            .frame(width: 38, height: 38)
                            .background(Color.ledgerAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(.headline)
                            Text("\(optionLabel(item.type)) · \(string(item.record["currency"])) · Opening \(money(amount(item.record["openingBalance"]), currency: item.currency))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ledgerMoney(item.balance, currencyCode: item.currency)).font(.headline.monospacedDigit())
                        Button { editor = EditorSelection(table: .accounts, record: item.record) } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        if bool(item.record["archived"]) {
                            Button("Reopen") { Task { await store.setArchived(.accounts, record: item.record, archived: false) } }
                                .buttonStyle(.borderless)
                        } else {
                            Button("Archive") { Task { await store.setArchived(.accounts, record: item.record, archived: true) } }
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
                            Text(optionLabel(string(record["type"]))).font(.caption).foregroundStyle(.secondary)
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
                                await store.setArchived(.categories, record: record, archived: !bool(record["archived"]))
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

    private var progress: [BudgetProgress] { store.budgetProgress(month: month) }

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
                    ForEach(store.budgetMonths, id: \.self) { Text(monthLabel($0)).tag($0) }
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
                Text(createMode ? "Create your profile" : "Welcome to OfflineLedger")
                    .font(.largeTitle.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(LedgerCloudSync.isActive
                     ? "Your finance data is kept on this Mac and in your iCloud account."
                     : "Your finance data stays on this Mac.")
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 14) {
                if createMode {
                    TextField("", text: $fullName, prompt: Text("Full name"))
                        .accessibilityLabel("Full name")
                        .multilineTextAlignment(.center)
                        .noAutocapitalization()
                        .onSubmit { attempt() }
                }
                TextField("", text: $username, prompt: Text("Username"))
                    .accessibilityLabel("Username")
                    .multilineTextAlignment(.center)
                    .textContentType(.username)
                    .noAutocapitalization()
                    .autocorrectionDisabled()
                    .onSubmit { attempt() }
                SecureField("", text: $password, prompt: Text(createMode ? "Password" : "Password (if set)"))
                    .accessibilityLabel("Password")
                    .multilineTextAlignment(.center)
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
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .frame(maxWidth: 340)
            Button(createMode ? "I already have a profile" : "Create a profile") {
                createMode.toggle()
                password = ""
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.ledgerAccent)
            Text("Without a password, anyone with access to this device can sign in. Snapshots use their own passphrase.")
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

    private var monthLabel: String {
        month.formatted(.dateTime.month(.wide).year())
    }

    var body: some View {
        let overview = LedgerOverview(month: month, transactions: store.rows("transactions"))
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
                RemindersCard(month: monthKey(dateString(month)))
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 18) {
                    MetricCard(title: "Income", value: money(overview.income), symbol: "arrow.down.left", tint: .green)
                    MetricCard(title: "Outflow", value: money(overview.outflow), symbol: "arrow.up.right", tint: .red)
                    MetricCard(title: "Net cash flow", value: money(overview.net), symbol: "equal", tint: overview.net >= 0 ? .green : .red)
                    MetricCard(title: "Investments", value: money(store.rows("investments").reduce(0) { $0 + amount($1["value"]) }), symbol: "chart.line.uptrend.xyaxis", tint: Color.ledgerAccent)
                }
                HStack(alignment: .top, spacing: 16) {
                    CashFlowCard(points: overview.cashFlow)
                    .frame(height: 324)
                    ExpenseCategoriesCard(totals: overview.categoryTotals)
                    .frame(maxWidth: 310)
                    .frame(height: 324)
                }
                HStack(alignment: .top, spacing: 16) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("Monthly activity").font(.headline)
                                    Text("\(overview.transactions.count) entries · \(monthLabel)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("See all in Activity").font(.caption).foregroundStyle(.tint)
                            }
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(overview.transactions.enumerated()), id: \.offset) { _, row in
                                        LedgerEntryRow(record: row)
                                        Divider()
                                    }
                                }
                            }
                            .frame(height: 240)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 350)
                    UpcomingEMIsCard(loans: store.rows("emis"))
                    .frame(maxWidth: 310)
                    .frame(height: 350)
                }
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 34)
        }
        .navigationTitle("Overview")
    }

    private func shiftMonth(_ by: Int) {
        month = Calendar.current.date(byAdding: .month, value: by, to: month) ?? month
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
        ReceiptFieldParser.isISODate(receiptDate) &&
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
                    Text("The first scan uses Apple Vision document reading. You can retry manually with Tesseract if needed. If a field is still missing, Ledger tries Apple Foundation Models on this Mac when available. Review every field; the receipt file is not saved.")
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
                        .noAutocapitalization()
                    TextField("Description", text: $description)
                        .noAutocapitalization()
                    TextField("Total (INR)", text: $amountText)
                        .noAutocapitalization()
                    TextField("Date (YYYY-MM-DD)", text: $receiptDate)
                        .noAutocapitalization()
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
                try await ReceiptOCR.read(data: data, isPDF: isPDF, maximumPDFPages: pageLimit, engine: engine)
            }.value
            let parsedFields = await store.extractReceiptFields(from: recognized.text)
            applySuggestions(from: recognized.text, parsedFields: parsedFields, hints: recognized.hints)
            let recognizedText = ["\(recognized.engines.joined(separator: " + ")):\n\(recognized.text)"]
            let enginesUsed = recognized.engines

            let aiOutcome = await applyFoundationModelSuggestions(
                to: recognizedText.joined(separator: "\n\n")
            )
            let finalEngines = enginesUsed + (aiOutcome.engineLabel.map { [$0] } ?? [])

            extractedText = recognizedText.joined(separator: "\n\n")
            let engineName = finalEngines.joined(separator: " + ")
            let amountMissing = amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let amountNote = amountMissing ? "Amount was not detected; enter it manually. " : ""
            let aiNote = aiOutcome.note
            if let suggestion = await store.suggestCategory(
                merchant: merchant,
                description: description
            ), categoryID == categoryBeforeSuggestion,
               categories.contains(where: { string($0["id"]) == suggestion }) {
                categoryID = suggestion
                status = "\(aiNote)\(amountNote)Review and correct every field. Recognized with \(engineName) on this Mac; a category rule suggested a category. The source file was not retained."
            } else {
                status = "\(aiNote)\(amountNote)Review and correct every field before saving. Recognized with \(engineName) on this Mac. The source file was not retained."
            }
        } catch {
            status = error.localizedDescription
        }
        isRecognizing = false
    }

    private struct AIOutcome {
        let engineLabel: String?
        let note: String
    }

    private func applyFoundationModelSuggestions(to text: String) async -> AIOutcome {
        var current = ReceiptFieldValues()
        current.merchant = merchant
        current.description = description
        current.amount = amountText
        current.date = receiptDate
        current.containsNonINRCurrency = containsNonINRCurrency
        current.assumesINR = assumesINR
        guard ReceiptFieldParser.needsAIFields(current) else {
            return AIOutcome(engineLabel: nil, note: "")
        }
        guard ReceiptAI.isAvailable else {
            return AIOutcome(engineLabel: nil, note: "Apple Foundation Models is unavailable on this Mac. ")
        }
        status = "Refining receipt fields with Apple Foundation Models on this Mac…"
        let fields = await ReceiptAI.extractFields(from: text)
        guard !fields.isEmpty else {
            return AIOutcome(engineLabel: nil, note: "Apple Foundation Models could not extract additional fields. ")
        }
        applyAIFields(fields)
        return AIOutcome(
            engineLabel: "Apple Foundation Models",
            note: "Apple Foundation Models suggested missing fields; verify them. "
        )
    }

    private func applyAIFields(_ fields: [String: String]) {
        var values = ReceiptFieldValues()
        values.merchant = merchant
        values.description = description
        values.amount = amountText
        values.date = receiptDate
        values.containsNonINRCurrency = containsNonINRCurrency
        values.assumesINR = assumesINR
        ReceiptFieldParser.mergeAIFields(fields, into: &values)
        merchant = values.merchant
        description = values.description
        amountText = values.amount
        receiptDate = values.date
    }

    private func applySuggestions(from text: String, parsedFields: [String: String], hints: ReceiptHints) {
        let values = ReceiptFieldParser.applySuggestions(from: text, parsedFields: parsedFields, hints: hints)
        merchant = values.merchant
        description = values.description
        amountText = values.amount
        receiptDate = values.date
        containsNonINRCurrency = values.containsNonINRCurrency
        assumesINR = values.assumesINR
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
            "createdAt": LedgerDate.timestampString(from: .now),
            "updatedAt": LedgerDate.timestampString(from: .now),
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

private struct ActivityView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var query = ""
    @State private var typeFilter = "all"
    @State private var monthFilter = "all"
    @State private var paymentFilter = "all"
    @State private var subcategoryFilter = ""
    @State private var useRange = false
    @State private var fromDate = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var toDate = Date.now
    @State private var editor: EditorSelection?
    @State private var pageLimit = 100
    @State private var pendingDelete: [String: Any]?
    @State private var confirmDelete = false
    @State private var receiptCapture = false

    private var filtered: [[String: Any]] {
        store.activity(matching: query, type: typeFilter, month: monthFilter, payment: paymentFilter, subcategory: subcategoryFilter,
                       from: useRange ? dateString(fromDate) : nil, to: useRange ? dateString(toDate) : nil)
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
                TextField("Search descriptions, subcategories, payees, reference IDs, tags…", text: $query)
                    .noAutocapitalization()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                Picker("Type", selection: $typeFilter) {
                    Text("All types").tag("all")
                    ForEach(LedgerStore.entryTypes, id: \.self) {
                        Text(optionLabel($0)).tag($0)
                    }
                }
                Picker("Month", selection: $monthFilter) {
                    Text("All dates").tag("all")
                    ForEach(store.activityMonths, id: \.self) { Text(monthLabel($0)).tag($0) }
                }
                Picker("Payment", selection: $paymentFilter) {
                    Text("All payments").tag("all")
                    ForEach(LedgerStore.paymentMethods, id: \.self) { Text($0).tag($0) }
                }
                TextField("Subcategory", text: $subcategoryFilter)
                    .noAutocapitalization()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 150)
                Spacer()
                Text(entryCountLabel(filtered.count)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            HStack {
                Toggle("Date range", isOn: $useRange)
                if useRange {
                    DatePicker("From", selection: $fromDate, in: LedgerDate.supportedRange, displayedComponents: .date)
                    DatePicker("To", selection: $toDate, in: LedgerDate.supportedRange, displayedComponents: .date)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
            List {
                ForEach(Array(filtered.prefix(pageLimit).enumerated()), id: \.offset) { _, record in
                    HStack {
                        LedgerEntryRow(record: record)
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
                    Text(page.description).foregroundStyle(.secondary)
                }
                Spacer()
                if page == .recurring {
                    Button("Post due now") { Task { await store.postDueRecurring() } }
                        .buttonStyle(.bordered)
                }
                Button { editor = EditorSelection(table: table, record: nil) } label: {
                    Label("Add \(page.addLabel)", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(24)
            HStack {
                TextField("Search \(title.lowercased())", text: $query)
                    .noAutocapitalization()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 340)
                Spacer()
                Text(itemCountLabel(rows.count)).foregroundStyle(.secondary)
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
                        Text(recordValue(record, in: table)).font(.subheadline.weight(.semibold)).monospacedDigit()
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
}

private struct SettingsView: View {
    @EnvironmentObject private var store: LedgerStore
    @EnvironmentObject private var dataLocation: DataLocationManager
    @ObservedObject private var cloud = LedgerCloudMonitor.shared
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var snapshotPassphrase = ""
    @State private var editor: EditorSelection?
    @State private var insightsMonth = String(dateString(.now).prefix(7))

    private var budgetProgress: [BudgetProgress] { store.budgetProgress(month: insightsMonth) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Settings").font(.largeTitle.bold())
                    Text("Data health, imports, exports, and profile security.")
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190))], spacing: 12) {
                    HealthCard(title: "Storage", value: "SwiftData", note: "On this Mac")
                    HealthCard(title: "iCloud sync", value: cloud.title, note: cloud.note)
                    HealthCard(title: "Snapshot format", value: "LEDGER-ENC-1", note: "AES-256-GCM · PBKDF2-SHA256")
                    HealthCard(title: "Transactions", value: "\(store.rows("transactions").count)", note: "Current profile")
                    HealthCard(title: "Accounts", value: "\(store.rows("accounts").count)", note: "Active and archived")
                    HealthCard(title: "Profile", value: store.profile?["username"] as? String ?? "—", note: store.status)
                }
                DataLocationSection()
                GroupBox("Encrypted snapshots") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Export an encrypted snapshot of this profile, or import one to merge newer records. Snapshots need a passphrase of at least 8 characters; keep it safe because it cannot be recovered.")
                            .foregroundStyle(.secondary)
                        SecureField("Snapshot passphrase (8+ characters)", text: $snapshotPassphrase)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 380)
                        HStack {
                            Button("Export encrypted snapshot…") {
                                Task { await store.exportSnapshot(passphrase: snapshotPassphrase) }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isBusy)
                            Button("Import encrypted snapshot…") {
                                Task { await store.importSnapshotFromPanel(passphrase: snapshotPassphrase) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isBusy)
                        }
                        Text("The profile password is separate from the snapshot passphrase.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                                    Text("\(string(rule["matchType"])) · \(store.categoryName(string(rule["categoryId"]))) · priority \(string(rule["priority"]))")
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
                            ForEach(store.budgetMonths, id: \.self) { Text(monthLabel($0)).tag($0) }
                        }
                        ForEach(budgetProgress) { item in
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
                        ForEach(store.accountBalances) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name).font(.subheadline.weight(.semibold))
                                    Text(item.type).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(ledgerMoney(item.balance, currencyCode: item.currency)).font(.subheadline.monospacedDigit())
                            }
                        }
                        if store.accountBalances.isEmpty {
                            Text("No accounts recorded.").foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                }
                GroupBox("Profile password") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("The profile password controls sign-in on this Mac. Encrypted snapshots use their own passphrase; share that passphrase separately if you restore on another device. A profile without a password can be opened by anyone using this Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        SecureField("Current password (if set)", text: $currentPassword)
                            .textFieldStyle(.roundedBorder)
                        SecureField("New password (blank removes it)", text: $newPassword)
                            .textFieldStyle(.roundedBorder)
                        Text(PasswordPolicy.hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
        .alert("Different Profile Snapshot", isPresented: Binding(
            get: { store.profileMismatchPrompt != nil },
            set: { if !$0 { store.dismissProfileMismatchPrompt() } }
        )) {
            Button("Import Anyway") { Task { await store.confirmProfileMismatchImport() } }
            Button("Cancel", role: .cancel) { store.cancelProfileMismatchImport() }
        } message: {
            Text(store.profileMismatchPrompt ?? "")
        }
    }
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


// MARK: - Data location

private struct DataLocationSection: View {
    @EnvironmentObject private var dataLocation: DataLocationManager
    @State private var relinkSecret = ""
    @State private var newRecoveryKey: String?

    var body: some View {
        GroupBox("Data location") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .foregroundStyle(color)
                    Text(dataLocation.statusTitle).font(.headline)
                    if dataLocation.isWorking { ProgressView().controlSize(.small) }
                }
                Text(dataLocation.statusDetail)
                    .foregroundStyle(.secondary)
                if let record = dataLocation.record {
                    if let last = record.lastScan {
                        Text("Last scanned \(last.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let error = record.lastError, dataLocation.state != .needsKey {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                if let message = dataLocation.message {
                    Text(message).font(.callout).foregroundStyle(.orange)
                }
                if dataLocation.state == .needsKey {
                    HStack {
                        SecureField("Old password or recovery key", text: $relinkSecret)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 320)
                        Button("Re-link") {
                            let secret = relinkSecret
                            relinkSecret = ""
                            Task { await dataLocation.relink(secret: secret) }
                        }
                        .disabled(relinkSecret.isEmpty)
                    }
                }
                HStack {
                    Button(dataLocation.isConfigured ? "Choose another folder…" : "Choose folder or external storage…") {
                        dataLocation.showSetup = true
                    }
                    .buttonStyle(.borderedProminent)
                    if dataLocation.isConfigured {
                        Button("Sync now") { Task { await dataLocation.syncNow() } }
                            .buttonStyle(.bordered)
                            .disabled(dataLocation.isWorking)
                        Button("Save and detach") { Task { await dataLocation.saveAndDetach() } }
                            .buttonStyle(.bordered)
                            .disabled(dataLocation.isWorking)
                        Button("Use this device only") { dataLocation.useDefault() }
                            .buttonStyle(.bordered)
                        if let path = dataLocation.record?.displayPath {
                            Button("Show in Finder") {
                                NSWorkspace.shared.open(URL(fileURLWithPath: path))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                if dataLocation.isConfigured, dataLocation.record?.hasRecoveryKey == false,
                   dataLocation.state == .connected {
                    Button("Create a recovery key…") {
                        Task { newRecoveryKey = await dataLocation.addRecoveryKey() }
                    }
                    .buttonStyle(.link)
                }
                Text("Everything on the drive is encrypted. Without the profile password or recovery key it cannot be read.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        }
        .sheet(item: Binding(
            get: { newRecoveryKey.map { RecoveryKeyItem(key: $0) } },
            set: { if $0 == nil { newRecoveryKey = nil } }
        )) { item in
            RecoveryKeyConfirmView(key: item.key, onDone: { newRecoveryKey = nil }, onSkip: nil)
        }
    }

    private var icon: String {
        switch dataLocation.state {
        case .connected: "externaldrive.fill.badge.checkmark"
        case .notConfigured: "internaldrive"
        default: "externaldrive.badge.exclamationmark"
        }
    }

    private var color: Color {
        switch dataLocation.state {
        case .connected: .green
        case .notConfigured: .secondary
        default: .orange
        }
    }
}

private struct RecoveryKeyItem: Identifiable {
    let key: String
    var id: String { key }
}

/// Shows the recovery key once and asks for its last characters to prove it was saved.
private struct RecoveryKeyConfirmView: View {
    let key: String
    let onDone: () -> Void
    let onSkip: (() -> Void)?
    @State private var typed = ""
    @State private var copied = false
    @State private var saveNote: String?

    private var expected: String { String(FolderKeyring.normalizeRecoveryKey(key).suffix(4)) }
    private var confirmed: Bool { typed.uppercased().filter { !$0.isWhitespace } == expected }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your recovery key").font(.title2.bold())
            Text("If you forget your profile password, this is the only way to open the data on the drive. It is shown once. Save it somewhere safe, away from the drive.")
                .foregroundStyle(.secondary)
            Text(key)
                .font(.system(.title3, design: .monospaced).bold())
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(key, forType: .string)
                    copied = true
                }
                Button("Save as file…") { saveFile() }
                Button("Print…") { printKey() }
            }
            if let saveNote {
                Text(saveNote).font(.caption).foregroundStyle(.secondary)
            }
            TextField("Type the last 4 characters to confirm you saved it", text: $typed)
                .textFieldStyle(.roundedBorder)
            HStack {
                if let onSkip {
                    Button("Skip (not recommended)") { onSkip() }
                }
                Spacer()
                Button("Done") { onDone() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!confirmed)
            }
            if onSkip != nil {
                Text("If you skip, a forgotten password means the drive's data cannot be recovered. You can create a recovery key later in Settings > Data location.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func saveFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "OfflineLedger recovery key.txt"
        panel.message = "Do not save this on the external storage it protects. Keep it somewhere else."
        panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.path.hasPrefix("/Volumes/") {
            saveNote = "Saved to an external volume. Keep another copy somewhere else too: a lost drive would take this file with it."
        } else {
            saveNote = nil
        }
        do {
            try "OfflineLedger recovery key\n\n\(key)\n".write(to: url, atomically: true, encoding: .utf8)
            if saveNote == nil { saveNote = "Saved to \(url.lastPathComponent)." }
        } catch {
            saveNote = "Could not save the file: \(error.localizedDescription). Copy the key instead."
        }
    }

    private func printKey() {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 468, height: 200))
        view.string = "OfflineLedger recovery key\n\n\(key)\n\nKeep this somewhere safe, away from the drive."
        view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        NSPrintOperation(view: view).run()
    }
}

/// "Where should this profile's data be stored?" Used after creating a profile and from Settings.
/// The folder is chosen first, so the recovery-key step only appears when it will protect something.
private struct DataLocationSetupSheet: View {
    @EnvironmentObject private var dataLocation: DataLocationManager
    @Environment(\.dismiss) private var dismiss
    @State private var recoveryKey = FolderKeyring.makeRecoveryKey()
    @State private var step = 0
    @State private var picked: URL?

    var body: some View {
        Group {
            if !dataLocation.hasPassword {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Where should this profile's data be stored?").font(.title2.bold())
                    Text("A drive copy is encrypted with a key protected by your profile password, so external storage needs a password. This profile has no password, so it stays on this Mac. Set a password in Settings first, then sign in again.")
                        .foregroundStyle(.secondary)
                    HStack { Spacer(); Button("OK") { dismiss() }.buttonStyle(.borderedProminent) }
                }
                .padding(24)
                .frame(width: 520)
            } else if step == 0 {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Where should this profile's data be stored?").font(.title2.bold())
                    Text("OfflineLedger always keeps a working copy on this Mac. You can also keep an encrypted copy in a folder or on external storage (an Apple-formatted drive). It is updated after every change and merged back in when you sign in.")
                        .foregroundStyle(.secondary)
                    if let message = dataLocation.message {
                        Text(message).foregroundStyle(.orange)
                    }
                    HStack {
                        Button("This device only") { dismiss() }
                        Spacer()
                        if dataLocation.isWorking { ProgressView().controlSize(.small) }
                        Button("Choose a folder or external storage…") { choose() }
                            .buttonStyle(.borderedProminent)
                            .disabled(dataLocation.isWorking)
                    }
                    Text("You can change this any time in Settings > Data location.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(24)
                .frame(width: 520)
            } else {
                RecoveryKeyConfirmView(key: recoveryKey,
                                       onDone: { finish(recoveryKey: recoveryKey) },
                                       onSkip: { finish(recoveryKey: nil) })
            }
        }
        .onAppear {
            step = 0
            picked = nil
            recoveryKey = FolderKeyring.makeRecoveryKey()
            dataLocation.message = nil
        }
    }

    private func choose() {
        guard let url = dataLocation.chooseFolderURL() else { return }
        let info = dataLocation.inspectFolder(url)
        if let problem = info.problem {
            dataLocation.message = problem
            return
        }
        picked = url
        if info.hasRecovery {
            finish(recoveryKey: nil)
        } else {
            step = 1
        }
    }

    private func finish(recoveryKey: String?) {
        guard let url = picked else { step = 0; return }
        step = 0
        Task {
            if await dataLocation.setLocation(url, recoveryKey: recoveryKey) { dismiss() }
        }
    }
}

/// "Open data from external storage": restores a profile and its data on a Mac that does not have it.
struct OpenDriveSheet: View {
    @ObservedObject var manager: DataLocationManager
    @Environment(\.dismiss) private var dismiss
    @State private var folder: URL?
    @State private var secret = ""
    @State private var username = ""
    @State private var done = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open data from external storage").font(.title2.bold())
            Text("Choose the folder or drive that holds an “OfflineLedger Data” folder, then enter the profile's password (or its recovery key). The profile and its data are restored on this Mac, then you sign in as usual.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Choose folder…") { folder = manager.chooseFolderURL() }
                Text(folder?.path ?? "No folder chosen")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            SecureField("Profile password or recovery key", text: $secret)
                .textFieldStyle(.roundedBorder)
            TextField("Username (only if the drive has several profiles)", text: $username)
                .textFieldStyle(.roundedBorder)
            if let message = manager.message {
                Text(message).foregroundStyle(done ? .green : .orange)
            }
            HStack {
                Button(done ? "Done" : "Cancel") { dismiss() }
                Spacer()
                if manager.isWorking { ProgressView().controlSize(.small) }
                Button("Open") {
                    guard let folder else { return }
                    Task { done = await manager.openDrive(root: folder, secret: secret, username: username) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(folder == nil || secret.isEmpty || manager.isWorking || done)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear { manager.message = nil }
    }
}
#endif
