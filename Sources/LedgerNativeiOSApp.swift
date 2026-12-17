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
                do {
                    let container = try LedgerModelContainer.makeModelContainer()
                    auth.modelContext = ModelContext(container)
                    await store.startup()
                } catch {
                    // Log error but don't crash - app can still function without SwiftData
                    print("Failed to create ModelContainer: \(error)")
                }
            }
        }
    }
}
