import SwiftUI
import SwiftData

@main
struct LedgerNativeiOSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var auth: AuthManager
    @StateObject private var store: LedgerStore
    @StateObject private var dataLocation: DataLocationManager
    @State private var container: ModelContainer?
    @State private var startupError: String?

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
        if let container {
            do {
                try LedgerDataService.migrateLocalDataIfNeeded(in: container.mainContext)
            } catch {
                _startupError = State(initialValue: "Could not update local ledger data: \(error.localizedDescription)")
            }
        }
    }

    var body: some Scene {
        WindowGroup {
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
                                startupError = "Could not update local ledger data: \(error.localizedDescription)"
                            }
                        }
                    }
                }
            }
            .environmentObject(auth)
            .environmentObject(store)
            .environmentObject(dataLocation)
            .tint(.accentColor)
            .alert("Could Not Prepare Local Data", isPresented: Binding(
                get: { startupError != nil },
                set: { if !$0 { startupError = nil } }
            )) {
                Button("OK", role: .cancel) { startupError = nil }
            } message: {
                Text(startupError ?? "")
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    _ = auth.enforceSessionValidity()
                    dataLocation.foregrounded()
                } else if phase == .background {
                    dataLocation.backgrounded()
                }
            }
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        if auth.isSignedIn {
            iOSLedgerView()
        } else {
            AuthView()
        }
    }
}
