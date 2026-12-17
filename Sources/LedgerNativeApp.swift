import SwiftUI
import SwiftData

#if os(macOS)
@main
struct LedgerNativeApp: App {
    @StateObject private var store = LedgerStore()
    @StateObject private var auth = AuthManager()
    @AppStorage("ledger.appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup("OfflineLedger") {
            Group {
                if auth.isSignedIn {
                    LedgerRootView()
                } else {
                    AuthView()
                }
            }
            .environmentObject(store)
            .environmentObject(auth)
            .task {
                // Inject SwiftData model context into AuthManager for sign-in/create.
                do {
                    let container = try LedgerModelContainer.makeModelContainer()
                    auth.modelContext = ModelContext(container)
                    await store.startup()
                } catch {
                    // Log error but don't crash - app can still function without SwiftData
                    print("Failed to create ModelContainer: \(error)")
                }
            }
            .preferredColorScheme(colorScheme)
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
                            string: "OfflineLedger – Personal Finance\n\nVersion \(appVersion) (Build \(appBuild))\n\nDeveloper: Prabhudatt Agrawal\nAI Agent: OpenAI GPT-6 Luna\nCode Reviewer: DeepSeek V4.1 Flash Free\n\nLocal-first privacy: all data stays on this Mac.",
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
                Label("Ledger does not need internet access for normal use.", systemImage: "wifi.slash")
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
