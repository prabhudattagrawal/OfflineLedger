import SwiftUI
import SwiftData

// MARK: - iOS Settings view

struct iOSSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthManager
    @Query private var profiles: [ProfileModel]
    @State private var showChangePassword = false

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
        NavigationStack {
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

                Section("Storage") {
                    LabeledContent("Location", value: "On this iPhone")
                    LabeledContent("iCloud sync", value: "Not enabled yet")
                    LabeledContent("Version", value: versionText)
                }

                Section {
                    Button("Sign out", role: .destructive) {
                        auth.signOut()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Settings")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showChangePassword) {
                ChangePasswordView()
            }
        }
    }

    private var displayName: String {
        guard let profile else { return "—" }
        let name = profile.fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "—" : name
    }
}

// MARK: - Change password

struct ChangePasswordView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: AuthManager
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
        guard let profile else {
            errorMessage = "Sign in again to change the password."
            return
        }
        if newPassword != confirmPassword {
            errorMessage = "The new passwords do not match."
            return
        }
        if !newPassword.isEmpty {
            do {
                try auth.validatePassword(newPassword)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }

        let storedHash = profile.passwordHash
        let enteredCurrent = currentPassword
        let newValue = newPassword
        isBusy = true
        errorMessage = nil

        Task {
            defer { isBusy = false }

            if !storedHash.isEmpty {
                let verified = await Task.detached(priority: .userInitiated) {
                    AuthPassword.verify(enteredCurrent, against: storedHash)
                }.value
                guard verified else {
                    errorMessage = "Current password is incorrect."
                    return
                }
            }

            let newHash: String
            if newValue.isEmpty {
                newHash = ""
            } else {
                do {
                    newHash = try await Task.detached(priority: .userInitiated) {
                        try AuthPassword.hash(newValue)
                    }.value
                } catch {
                    errorMessage = "Could not secure the new password: \(error.localizedDescription)"
                    return
                }
            }

            profile.passwordHash = newHash
            profile.updatedAt = .now
            do {
                try modelContext.save()
                dismiss()
            } catch {
                modelContext.rollback()
                errorMessage = "Could not save the password: \(error.localizedDescription)"
            }
        }
    }
}
