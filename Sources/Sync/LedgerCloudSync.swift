import CloudKit
import Combine
import CoreData
import Foundation
import Security

/// Decides whether this build can use iCloud.
///
/// Creating a CloudKit container without the iCloud entitlement stops the app,
/// so sync starts only in builds made with `OfflineLedger-Sync.xcconfig`, which
/// sets `LedgerCloudSync` in Info.plist and signs with the entitlement.
enum LedgerCloudSync {
    static let isSupportedBuild: Bool = {
        guard Bundle.main.object(forInfoDictionaryKey: "LedgerCloudSync") as? String == "YES" else { return false }
        #if os(macOS)
        // The app may have been signed again without its entitlements.
        guard let task = SecTaskCreateFromSelf(nil),
              let containers = SecTaskCopyValueForEntitlement(
                task, "com.apple.developer.icloud-container-identifiers" as CFString, nil
              ) as? [String] else { return false }
        return containers.contains(LedgerCloudKit.containerIdentifier)
        #else
        return true
        #endif
    }()

    /// True while the open store syncs. Data can then arrive in parts.
    static var isActive = false
    /// Why sync could not start in a build that supports it.
    static var startError: String?
}

/// Reports the real sync state and tells the app when other devices' data arrives.
@MainActor
final class LedgerCloudMonitor: ObservableObject {
    enum State: Equatable {
        case notSigned
        case failedToStart(String)
        case noAccount
        case connecting
        case on(Date)
        case problem(String)
    }

    static let shared = LedgerCloudMonitor()

    @Published private(set) var state: State = .notSigned
    private var observers: Set<AnyCancellable> = []
    private var reload: Task<Void, Never>?

    var title: String {
        switch state {
        case .notSigned, .failedToStart: "Off"
        case .noAccount: "iCloud unavailable"
        case .connecting: "Connecting…"
        case .on: "On"
        case .problem: "Sync problem"
        }
    }

    var note: String {
        switch state {
        case .notSigned: "This app is not signed for iCloud"
        case .failedToStart(let reason): "Sync could not start: \(reason)"
        case .noAccount: "Sign in to iCloud on this device to sync"
        case .connecting: "Waiting for iCloud"
        case .on(let date): "Last activity \(date.formatted(date: .abbreviated, time: .shortened))"
        case .problem(let reason): reason
        }
    }

    /// Call after the store opens. `onImport` runs after data arrives.
    func start(onImport: @escaping @MainActor () async -> Void) {
        observers.removeAll()
        guard LedgerCloudSync.isActive else {
            state = LedgerCloudSync.startError.map(State.failedToStart) ?? .notSigned
            return
        }
        state = .connecting
        NotificationCenter.default.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let event = notification.userInfo?[
                    NSPersistentCloudKitContainer.eventNotificationUserInfoKey
                ] as? NSPersistentCloudKitContainer.Event, let finished = event.endDate else { return }
                MainActor.assumeIsolated {
                    self?.finish(event, at: finished, onImport: onImport)
                }
            }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: .CKAccountChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.checkAccount() }
            }
            .store(in: &observers)
        checkAccount()
    }

    private func finish(_ event: NSPersistentCloudKitContainer.Event, at date: Date,
                        onImport: @escaping @MainActor () async -> Void) {
        if event.succeeded {
            state = .on(date)
        } else {
            if state != .noAccount {
                state = .problem(event.error?.localizedDescription ?? "iCloud did not accept the last change")
            }
            checkAccount()
        }
        guard event.type == .import, event.succeeded else { return }
        // Imports come in bursts; reload once they pause.
        reload?.cancel()
        reload = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await onImport() }
        }
    }

    private func checkAccount() {
        Task {
            let status = try? await LedgerCloudKit.container.accountStatus()
            if status != .available {
                state = .noAccount
            } else if state == .noAccount {
                state = .connecting
            }
        }
    }
}
