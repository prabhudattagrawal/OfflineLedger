import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Sign in / create profile view

struct AuthView: View {
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var store: LedgerStore
    @State private var createMode = false
    @State private var fullName = ""
    @State private var username = ""
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var isBusy = false
    @State private var showOpenDrive = false

    private var deviceName: String {
        #if os(macOS)
        return "this Mac"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "this iPad" : "this iPhone"
        #endif
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)

            VStack(spacing: 7) {
                Text(createMode ? "Create your profile" : "Welcome to OfflineLedger")
                    .font(.largeTitle.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(LedgerCloudSync.isActive
                     ? "Your finance data is kept on \(deviceName) and in your iCloud account."
                     : "Your finance data stays on \(deviceName).")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            #if os(macOS)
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
                .disabled(isBusy || username.isEmpty || (createMode && (fullName.isEmpty || !PasswordPolicy.problems(password).isEmpty)))
                .keyboardShortcut(.defaultAction)

                if createMode { passwordRules }

                if let errorMessage = errorMessage ?? store.errorMessage {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }

                if isBusy {
                    ProgressView("Working…")
                }
            
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .frame(maxWidth: 272)
            #else
            Form {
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
                .frame(maxWidth: .infinity, alignment: .center)
                .disabled(isBusy || username.isEmpty || (createMode && (fullName.isEmpty || !PasswordPolicy.problems(password).isEmpty)))
                .keyboardShortcut(.defaultAction)

                if createMode { passwordRules }

                if let errorMessage = errorMessage ?? store.errorMessage {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }

                if isBusy {
                    ProgressView("Working…")
                }
            
            }
            .formStyle(.grouped)
            .frame(maxWidth: 420)
            #endif

            Button(createMode ? "I already have a profile" : "Create a profile") {
                createMode.toggle()
                password = ""
                errorMessage = nil
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)

            if !createMode, let manager = store.dataLocation {
                Button("Open data from external storage…") { showOpenDrive = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .sheet(isPresented: $showOpenDrive) {
                        #if os(macOS)
                        OpenDriveSheet(manager: manager)
                        #else
                        iOSOpenDriveSheet(manager: manager)
                        #endif
                    }
            }

            Text(createMode
                 ? "Without a password, anyone with access to \(deviceName) can sign in. Encrypted snapshots use their own passphrase."
                 : "Without a password, anyone with access to \(deviceName) can sign in.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)

            Spacer(minLength: 0)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Live checklist for the new password.
    private var passwordRules: some View {
        let problems = PasswordPolicy.problems(password)
        return VStack(alignment: .leading, spacing: 3) {
            Text("Password: \(PasswordPolicy.hint)")
                .foregroundStyle(.secondary)
            if !password.isEmpty || !problems.isEmpty {
                ForEach(problems, id: \.self) { Text("• \($0)").foregroundStyle(.orange) }
                if problems.isEmpty { Text("Password meets the rules.").foregroundStyle(.green) }
            }
        }
        .font(.caption)
        .frame(maxWidth: 360, alignment: .leading)
    }

    private func attempt() {
        guard !isBusy && !username.isEmpty else { return }
        isBusy = true
        errorMessage = nil
        store.errorMessage = nil
        Task {
            defer { isBusy = false }

            do {
                if createMode {
                    _ = try await auth.createProfile(fullName: fullName, username: username, password: password, enforcePolicy: true)
                } else {
                    _ = try await auth.signIn(username: username, password: password)
                }
                // This screen signs in through AuthManager directly, so tell the data-folder manager here.
                store.dataLocation?.sessionStarted(password: password)
                if createMode { store.dataLocation?.offerSetup = true }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Preview

#Preview {
    AuthView()
        .environmentObject(AuthManager())
        .environmentObject(LedgerStore())
}
