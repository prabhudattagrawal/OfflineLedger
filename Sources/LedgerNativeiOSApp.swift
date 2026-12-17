import SwiftUI
import SwiftData

@main
struct LedgerNativeiOSApp: App {
    @StateObject private var store = LedgerStore()
    @StateObject private var auth = AuthManager()

    var body: some Scene {
        WindowGroup {
            Group {
                if auth.isSignedIn {
                    iOSDashboardView()
                } else {
                    AuthView()
                }
            }
            .environmentObject(store)
            .environmentObject(auth)
            .task {
                let container = LedgerModelContainer.modelContainer
                auth.modelContext = ModelContext(container)
                await store.startup()
            }
        }
    }
}
