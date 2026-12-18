import SwiftUI
import SwiftData

@main
struct LedgerNativeiOSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var auth: AuthManager
    @State private var container: ModelContainer?

    init() {
        let container = try? LedgerModelContainer.makeModelContainer()
        let auth = AuthManager()
        auth.modelContext = container?.mainContext
        if let container {
            try? LedgerDataService.migrateLocalDataIfNeeded(in: container.mainContext)
        }
        _auth = StateObject(wrappedValue: auth)
        _container = State(initialValue: container)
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
                        if let newContainer {
                            try? LedgerDataService.migrateLocalDataIfNeeded(in: newContainer.mainContext)
                        }
                    }
                }
            }
            .environmentObject(auth)
            .tint(.accentColor)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    _ = auth.enforceSessionValidity()
                }
            }
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        if auth.isSignedIn {
            iOSDashboardView()
        } else {
            AuthView()
        }
    }
}
