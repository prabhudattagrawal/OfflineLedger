import SwiftUI
import SwiftData

#if os(macOS)
@main
struct LedgerNativeApp: App {
    @StateObject private var store: LedgerStore
    @StateObject private var auth: AuthManager
    @StateObject private var dataLocation: DataLocationManager
    @State private var container: ModelContainer?
    @NSApplicationDelegateAdaptor(DataLocationQuitDelegate.self) private var quitDelegate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("ledger.appearance") private var appearance = "system"

    init() {
        let container = try? LedgerModelContainer.makeModelContainer()
        let auth = AuthManager()
        auth.modelContext = container?.mainContext
        let store = LedgerStore()
        store.configure(modelContext: container?.mainContext, auth: auth)
        let dataLocation = DataLocationManager()
        dataLocation.attach(store: store)
        LedgerCloudMonitor.shared.start { [weak store] in await store?.reloadAfterCloudImport() }
        _dataLocation = StateObject(wrappedValue: dataLocation)
        _store = StateObject(wrappedValue: store)
        _auth = StateObject(wrappedValue: auth)
        _container = State(initialValue: container)
    }

    var body: some Scene {
        WindowGroup("OfflineLedger") {
            Group {
                if let container {
                    rootContent
                        .modelContainer(container)
                } else {
                    LedgerStoreUnavailableView {
                        let newContainer = try? LedgerModelContainer.makeModelContainer()
                        container = newContainer
                        auth.modelContext = newContainer?.mainContext
                        store.configure(modelContext: newContainer?.mainContext, auth: auth)
                        LedgerCloudMonitor.shared.start { [weak store] in await store?.reloadAfterCloudImport() }
                        if let newContainer {
                            do {
                                try LedgerDataService.migrateLocalDataIfNeeded(in: newContainer.mainContext)
                            } catch {
                                store.errorMessage = "Could not update local ledger data: \(error.localizedDescription)"
                            }
                        }
                        Task { await store.startup() }
                    }
                }
            }
            .environmentObject(store)
            .environmentObject(auth)
            .environmentObject(dataLocation)
            .task {
                await store.startup()
            }
            .preferredColorScheme(colorScheme)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    _ = auth.enforceSessionValidity()
                    dataLocation.foregrounded()
                } else if phase == .background {
                    dataLocation.backgrounded()
                }
            }
        }
        .defaultSize(width: 1280, height: 850)
        .windowResizability(.contentMinSize)

        Settings {
            AppPreferencesView()
        }

        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About OfflineLedger") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationName: "OfflineLedger",
                        .applicationVersion: appVersion,
                        .applicationIcon: NSImage(named: "AppIcon")!,
                        .credits: NSAttributedString(
                            string: "OfflineLedger – Personal Finance\n\nVersion \(appVersion) (Build \(appBuild))\n\nDeveloper: Prabhudatt Agrawal\nAI Agent: OpenAI GPT-6 Luna\nCode Reviewer: DeepSeek V4.1 Flash Free\n\n\(LedgerCloudSync.isActive ? "Your data is kept on this Mac and in your iCloud account." : "Local-first privacy: all data stays on this Mac.")",
                            attributes: [.font: NSFont.systemFont(ofSize: 11)]
                        )
                    ])
                }
            }
            CommandGroup(after: .textEditing) {
                Button("Save Ledger") {
                    Task { await store.save() }
                }
                .keyboardShortcut("s", modifiers: .command)
                Button("Reload Ledger") {
                    Task { await store.load() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        if auth.isSignedIn {
            LedgerRootView()
        } else {
            AuthView()
        }
    }

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.0"
    }

    private var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "24"
    }
}

private struct AppPreferencesView: View {
    @AppStorage("ledger.appearance") private var appearance = "system"

    var body: some View {
        Form {
            Section("Basic") {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
            }

            Section("Privacy & security") {
                Label("Ledger stores data locally on this Mac.", systemImage: "internaldrive")
                if LedgerCloudSync.isActive {
                    Label("Ledger also syncs through your iCloud account.", systemImage: "icloud")
                } else {
                    Label("Ledger does not need internet access for normal use.", systemImage: "wifi.slash")
                }
                Text("Manage your profile password, encrypted data, imports, and exports from the in-app Settings page.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(width: 460, height: 300)
    }
}
#endif
