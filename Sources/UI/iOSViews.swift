#if os(iOS)
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// MARK: - Snapshot document for file exporter

struct LedgerSnapshotDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - iOS Settings view

struct iOSSettingsView: View {
    @ObservedObject private var cloud = LedgerCloudMonitor.shared
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var store: LedgerStore
    @EnvironmentObject private var dataLocation: DataLocationManager
    @Query private var profiles: [ProfileModel]
    @State private var showChangePassword = false
    @State private var snapshotPassphrase = ""
    @State private var exportDocument: LedgerSnapshotDocument?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var backupBusy = false
    @State private var backupMessage: String?
    @State private var backupError: String?
    @State private var pendingMismatchURL: URL?
    @State private var pendingMismatchPassphrase = ""
    @State private var showMismatchAlert = false

    private var profile: ProfileModel? {
        guard let id = auth.currentProfileID else { return nil }
        return profiles.first { $0.id == id }
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }

    var body: some View {
        Group {
            Form {
                Section("Account") {
                    LabeledContent("Username", value: profile?.username ?? "—")
                    LabeledContent("Full name", value: displayName)
                    LabeledContent("Password", value: (profile?.passwordHash.isEmpty == false) ? "Set" : "Not set")
                    Button("Change password") {
                        showChangePassword = true
                    }
                    .disabled(profile == nil)
                }

                Section("Encrypted backup") {
                    SecureField("Snapshot passphrase (8+ characters)", text: $snapshotPassphrase)
                        .textContentType(.newPassword)
                    Button("Export encrypted snapshot") {
                        exportSnapshot()
                    }
                    .disabled(backupBusy || profile == nil)
                    Button("Import encrypted snapshot") {
                        startImport()
                    }
                    .disabled(backupBusy || profile == nil)
                    if backupBusy {
                        ProgressView()
                    }
                    if let backupMessage {
                        Text(backupMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let backupError {
                        Text(backupError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    Text("Snapshots are encrypted with AES-256-GCM using your passphrase. Keep it safe; it cannot be recovered. Importing merges newer records and keeps local entries.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                iOSDataLocationSection()

                Section("Ledger") {
                    NavigationLink("Category rules") { iOSCategoryRulesView() }
                    NavigationLink("Budget progress") { iOSBudgetsView() }
                    NavigationLink("Account balances") { iOSAccountsView() }
                }

                Section("Data health") {
                    LabeledContent("Storage", value: "SwiftData on this iPhone")
                    LabeledContent("iCloud sync") {
                        VStack(alignment: .trailing) {
                            Text(cloud.title)
                            Text(cloud.note).font(.caption)
                        }
                    }
                    LabeledContent("Snapshot format", value: "LEDGER-ENC-1")
                    LabeledContent("Transactions", value: "\(store.rows("transactions").count)")
                    LabeledContent("Accounts", value: "\(store.rows("accounts").count)")
                    LabeledContent("Status", value: store.status)
                    LabeledContent("Version", value: versionText)
                }

                Section {
                    Button("Sign out", role: .destructive) {
                        Task { await store.signOut() }
                    }
                }
            }
            .navigationTitle("Settings")
            .inlineNavigationTitle()
            .sheet(isPresented: $showChangePassword) {
                ChangePasswordView()
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: .data,
                defaultFilename: LedgerSnapshot.suggestedFilename()
            ) { result in
                exportDocument = nil
                switch result {
                case .success:
                    backupError = nil
                    backupMessage = "Encrypted snapshot exported."
                case .failure(let error):
                    backupMessage = nil
                    backupError = "Could not export the snapshot: \(error.localizedDescription)"
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else {
                        backupError = "No snapshot file was selected."
                        return
                    }
                    importSnapshot(from: url)
                case .failure(let error):
                    backupMessage = nil
                    backupError = "Could not open the snapshot: \(error.localizedDescription)"
                }
            }
            .alert("Different Profile Snapshot", isPresented: $showMismatchAlert) {
                Button("Import Anyway") {
                    let url = pendingMismatchURL
                    let passphrase = pendingMismatchPassphrase
                    pendingMismatchURL = nil
                    pendingMismatchPassphrase = ""
                    if let url {
                        importSnapshot(from: url, passphrase: passphrase, allowProfileMismatch: true)
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingMismatchURL = nil
                    pendingMismatchPassphrase = ""
                    backupMessage = nil
                    backupError = "Import cancelled."
                }
            } message: {
                Text("This snapshot was exported from a different profile. Import it into the signed-in profile anyway? Matching records merge by newest timestamp; categories match by type and name.")
            }
        }
    }

    private var displayName: String {
        guard let profile else { return "—" }
        let name = profile.fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "—" : name
    }

    private func validatePassphrase() -> Bool {
        backupError = nil
        backupMessage = nil
        guard snapshotPassphrase.count >= LedgerSnapshot.minimumPassphraseLength else {
            backupError = LedgerSnapshotError.passphraseTooShort.localizedDescription
            return false
        }
        return true
    }

    private func exportSnapshot() {
        guard !backupBusy, validatePassphrase() else { return }
        guard auth.enforceSessionValidity(),
              let profileID = auth.currentProfileID,
              profile?.id == profileID else {
            backupMessage = nil
            backupError = "Sign in again to export a snapshot."
            return
        }
        let passphrase = snapshotPassphrase
        backupBusy = true
        Task { @MainActor in
            defer { backupBusy = false }
            do {
                let data = try await LedgerDataService.exportSnapshotAsync(
                    from: modelContext, profileID: profileID, passphrase: passphrase
                )
                exportDocument = LedgerSnapshotDocument(data: data)
                showExporter = true
            } catch {
                backupMessage = nil
                backupError = error.localizedDescription
            }
        }
    }

    private func startImport() {
        guard !backupBusy, validatePassphrase() else { return }
        showImporter = true
    }

    private func importSnapshot(from url: URL, passphrase: String? = nil,
                                allowProfileMismatch: Bool = false) {
        guard auth.enforceSessionValidity(),
              let profileID = auth.currentProfileID,
              profile?.id == profileID else {
            backupMessage = nil
            backupError = "Sign in again to import a snapshot."
            return
        }
        let passphrase = passphrase ?? snapshotPassphrase
        backupBusy = true
        backupError = nil
        backupMessage = nil
        Task { @MainActor in
            defer { backupBusy = false }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let counts = try await LedgerDataService.importSnapshotAsync(
                    into: modelContext, profileID: profileID,
                    data: data, passphrase: passphrase,
                    allowProfileMismatch: allowProfileMismatch
                )
                await store.load()
                let summary = counts.keys.sorted().compactMap { key -> String? in
                    guard let value = counts[key], value > 0 else { return nil }
                    return "\(key): \(value)"
                }.joined(separator: ", ")
                backupMessage = summary.isEmpty
                    ? "Snapshot merged; no new changes."
                    : "Imported \(summary)."
            } catch let error as LedgerSnapshotError where error == .profileMismatch {
                backupError = nil
                pendingMismatchURL = url
                pendingMismatchPassphrase = passphrase
                showMismatchAlert = true
            } catch {
                backupMessage = nil
                backupError = error.localizedDescription
            }
        }
    }
}

// MARK: - Change password

struct ChangePasswordView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var store: LedgerStore
    @Query private var profiles: [ProfileModel]

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var isBusy = false

    private var profile: ProfileModel? {
        guard let id = auth.currentProfileID else { return nil }
        return profiles.first { $0.id == id }
    }

    private var hasExistingPassword: Bool {
        profile?.passwordHash.isEmpty == false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Change Password") {
                    if hasExistingPassword {
                        SecureField("Current password", text: $currentPassword)
                            .textContentType(.password)
                    }
                    SecureField("New password (optional)", text: $newPassword)
                        .textContentType(.newPassword)
                    SecureField("Confirm new password", text: $confirmPassword)
                        .textContentType(.newPassword)
                    Text(PasswordPolicy.hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Leave the new password blank to make this profile passwordless.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.callout)
                    }
                }

                Section {
                    Button(isBusy ? "Saving…" : "Update Password") {
                        save()
                    }
                    .disabled(isBusy || profile == nil)
                }
            }
            .navigationTitle("Change Password")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isBusy)
                }
            }
        }
    }

    private func save() {
        guard !isBusy else { return }
        if newPassword != confirmPassword {
            errorMessage = "The new passwords do not match."
            return
        }
        let current = currentPassword
        let updated = newPassword
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                try await auth.changePassword(current: current, new: updated, enforcePolicy: true)
                await store.dataLocation?.passwordChanged(to: updated)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
#endif
