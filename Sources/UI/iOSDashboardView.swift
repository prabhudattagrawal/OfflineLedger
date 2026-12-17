import SwiftUI

// MARK: - iOS Dashboard view (main screen when signed in)

struct iOSDashboardView: View {
    @EnvironmentObject private var store: LedgerStore
    @State private var showReceiptScanner = false

    var body: some View {
        NavigationStack {
            List {
                Section("Account") {
                    Text(store.profile?["username"] as? String ?? "—")
                    Text(store.profile?["fullName"] as? String ?? "—")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section("Quick actions") {
                    Button("Add transaction") { }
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
        }
    }
}
