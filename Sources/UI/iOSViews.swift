import SwiftUI

// MARK: - iOS Settings view

struct iOSSettingsView: View {
    @EnvironmentObject private var store: LedgerStore
    @EnvironmentObject private var auth: AuthManager

    var body: some View {
        List {
            Section {
                Text(store.profile?["username"] as? String ?? "—")
                Text(store.profile?["fullName"] as? String ?? "—")
                    .font(.subheadline).foregroundStyle(.secondary)
            } header: {
                Text("Account")
            }
            Section {
                Label("Primary: iCloud Drive", systemImage: "icloud")
                Label("Local backups: encrypted", systemImage: "externaldrive")
            } header: {
                Text("Storage")
            }
            Section {
                Button("Sign out", role: .destructive) {
                    Task { auth.signOut() }
                }
            } header: {
                Text("Profile")
            }
        }
        .navigationTitle("Settings")
    }
}
