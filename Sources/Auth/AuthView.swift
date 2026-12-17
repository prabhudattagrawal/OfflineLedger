import SwiftUI

// MARK: - Sign in / create profile view

struct AuthView: View {
    @EnvironmentObject private var auth: AuthManager
    @State private var createMode = false
    @State private var fullName = ""
    @State private var username = ""
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var isBusy = false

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
                        .autocapitalization(.none)
                        .onSubmit { attempt() }
                }
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .autocapitalization(.none)
                    .autocorrectionDisabled()
                    .onSubmit { attempt() }
                SecureField(createMode ? "Password (unlocks on other Macs)" : "Password (if set)", text: $password)
                    .textContentType(.password)
                    .onSubmit { attempt() }

                Button(createMode ? "Create profile" : "Sign in") {
                    attempt()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isBusy || username.isEmpty || (createMode && fullName.isEmpty))
                .keyboardShortcut(.defaultAction)

                if let errorMessage = errorMessage {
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
            .frame(maxWidth: 390, maxHeight: 220)

            Button(createMode ? "I already have a profile" : "Create a profile") {
                createMode.toggle()
                password = ""
                errorMessage = nil
            }
            .buttonStyle(.plain)
            .foregroundStyle(.blue)

            Text(createMode
                 ? "Without a password, anyone with access to this Mac can sign in, and the profile cannot be unlocked on other Macs."
                 : "Without a password, anyone with access to this Mac can sign in.")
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
        guard !isBusy && !username.isEmpty else { return }
        Task {
            isBusy = true
            errorMessage = nil
            defer { isBusy = false }

            do {
                if createMode {
                    try await auth.createProfile(fullName: fullName, username: username, password: password)
                } else {
                    _ = try await auth.signIn(username: username, password: password)
                }
            } catch {
                if let authError = error as? AuthError {
                    errorMessage = authError.localizedDescription
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Preview

#Preview {
    AuthView()
        .environmentObject(AuthManager.shared)
}
