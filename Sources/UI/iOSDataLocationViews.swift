#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import UIKit

// MARK: - Settings section

struct iOSDataLocationSection: View {
    @EnvironmentObject private var dataLocation: DataLocationManager
    @State private var relinkSecret = ""
    @State private var newRecoveryKey: String?

    var body: some View {
        Section("External storage") {
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    if dataLocation.isWorking { ProgressView() }
                    Text(dataLocation.statusTitle)
                }
            }
            Text(dataLocation.statusDetail).font(.footnote).foregroundStyle(.secondary)
            if let last = dataLocation.record?.lastScan {
                LabeledContent("Last scanned", value: last.formatted(date: .abbreviated, time: .shortened))
            }
            if let message = dataLocation.message {
                Text(message).font(.footnote).foregroundStyle(.orange)
            }
            if dataLocation.state == .needsKey {
                SecureField("Old password or recovery key", text: $relinkSecret)
                Button("Re-link") {
                    let secret = relinkSecret
                    relinkSecret = ""
                    Task { await dataLocation.relink(secret: secret) }
                }
                .disabled(relinkSecret.isEmpty)
            }
            Button(dataLocation.isConfigured ? "Choose another folder…" : "Choose folder or external storage…") {
                dataLocation.showSetup = true
            }
            if dataLocation.isConfigured {
                Button("Sync now") { Task { await dataLocation.syncNow() } }
                    .disabled(dataLocation.isWorking)
                Button("Save and detach") { Task { await dataLocation.saveAndDetach() } }
                    .disabled(dataLocation.isWorking)
                Button("Use this iPhone only") { dataLocation.useDefault() }
                if dataLocation.record?.hasRecoveryKey == false, dataLocation.state == .connected {
                    Button("Create a recovery key…") {
                        Task { newRecoveryKey = await dataLocation.addRecoveryKey() }
                    }
                }
            }
            Text("Everything on the drive is encrypted, and external storage needs a profile password. Use an Apple-formatted drive (APFS or Mac OS Extended). Without the profile password or recovery key it cannot be read.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: Binding(
            get: { newRecoveryKey.map { iOSRecoveryItem(key: $0) } },
            set: { if $0 == nil { newRecoveryKey = nil } }
        )) { item in
            iOSRecoveryKeyView(key: item.key, onDone: { newRecoveryKey = nil }, onSkip: nil)
        }
    }
}

private struct iOSRecoveryItem: Identifiable {
    let key: String
    var id: String { key }
}

// MARK: - Recovery key

struct iOSRecoveryKeyView: View {
    let key: String
    let onDone: () -> Void
    let onSkip: (() -> Void)?
    @State private var typed = ""
    @State private var copied = false

    private var expected: String { String(FolderKeyring.normalizeRecoveryKey(key).suffix(4)) }
    private var confirmed: Bool { typed.uppercased().filter { !$0.isWhitespace } == expected }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("If you forget your profile password, this is the only way to open the data on the drive. It is shown once. Save it somewhere safe, away from the drive.")
                    Text(key).font(.system(.title3, design: .monospaced).bold()).textSelection(.enabled)
                    Button(copied ? "Copied" : "Copy") {
                        UIPasteboard.general.string = key
                        copied = true
                    }
                    ShareLink(item: key) { Text("Share or save…") }
                }
                Section("Confirm you saved it") {
                    TextField("Type the last 4 characters", text: $typed)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                if let onSkip {
                    Section {
                        Button("Skip (not recommended)", role: .destructive) { onSkip() }
                        Text("If you skip, a forgotten password means the drive's data cannot be recovered. You can create a recovery key later in Settings.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Recovery key")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDone() }.disabled(!confirmed)
                }
            }
        }
    }
}

// MARK: - Setup sheet (after creating a profile, and from Settings)

struct iOSDataLocationSetupSheet: View {
    @EnvironmentObject private var dataLocation: DataLocationManager
    @Environment(\.dismiss) private var dismiss
    @State private var recoveryKey = FolderKeyring.makeRecoveryKey()
    @State private var step = 0
    @State private var picking = false
    @State private var picked: URL?

    var body: some View {
        Group {
            if !dataLocation.hasPassword {
                simple(title: "Where should this profile's data be stored?",
                       text: "A drive copy is encrypted with a key protected by your profile password, so external storage needs a password. This profile has no password, so it stays on this iPhone.") {
                    Button("OK") { dismiss() }.buttonStyle(.borderedProminent)
                }
            } else if step == 0 {
                simple(title: "Where should this profile's data be stored?",
                       text: "OfflineLedger always keeps a working copy on this iPhone. You can also keep an encrypted copy on external storage (an Apple-formatted USB-C drive) or in a folder. It is updated after every change and merged in when you sign in.") {
                    if let message = dataLocation.message { Text(message).foregroundStyle(.orange).font(.footnote) }
                    if dataLocation.isWorking { ProgressView() }
                    Button("This device only") { dismiss() }
                    Button("Choose external storage…") { picking = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(dataLocation.isWorking)
                }
            } else {
                iOSRecoveryKeyView(key: recoveryKey,
                                   onDone: { finish(recoveryKey: recoveryKey) },
                                   onSkip: { finish(recoveryKey: nil) })
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            let info = dataLocation.inspectFolder(url)
            if let problem = info.problem {
                dataLocation.message = problem
                return
            }
            picked = url
            if info.hasRecovery { finish(recoveryKey: nil) } else { step = 1 }
        }
        .onAppear {
            step = 0
            picked = nil
            recoveryKey = FolderKeyring.makeRecoveryKey()
            dataLocation.message = nil
        }
    }

    private func finish(recoveryKey: String?) {
        guard let url = picked else { step = 0; return }
        step = 0
        Task {
            if await dataLocation.setLocation(url, recoveryKey: recoveryKey) { dismiss() }
        }
    }

    private func simple<Actions: View>(title: String, text: String,
                                       @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.bold())
            Text(text).foregroundStyle(.secondary)
            actions()
            Spacer()
        }
        .padding(24)
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Open data from external storage (sign-in screen)

struct iOSOpenDriveSheet: View {
    @ObservedObject var manager: DataLocationManager
    @Environment(\.dismiss) private var dismiss
    @State private var folder: URL?
    @State private var secret = ""
    @State private var username = ""
    @State private var picking = false
    @State private var done = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Choose the drive or folder that holds an “OfflineLedger Data” folder, then enter the profile's password or recovery key. The profile and its data are restored on this iPhone, then you sign in as usual.")
                        .font(.footnote)
                    Button(folder == nil ? "Choose folder…" : "Folder: \(folder!.lastPathComponent)") { picking = true }
                }
                Section {
                    SecureField("Profile password or recovery key", text: $secret)
                    TextField("Username (only if the drive has several profiles)", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let message = manager.message {
                    Text(message).foregroundStyle(done ? .green : .orange).font(.footnote)
                }
                Section {
                    Button("Open") {
                        guard let folder else { return }
                        Task { done = await manager.openDrive(root: folder, secret: secret, username: username) }
                    }
                    .disabled(folder == nil || secret.isEmpty || manager.isWorking || done)
                    if manager.isWorking { ProgressView() }
                }
            }
            .navigationTitle("Open external storage")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(done ? "Done" : "Cancel") { dismiss() } }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { folder = url }
            }
            .onAppear { manager.message = nil }
        }
    }
}
#endif
