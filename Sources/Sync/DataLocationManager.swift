import Combine
import CryptoKit
import Foundation
import SwiftData
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Keeps one profile's encrypted copy in a folder the user chose (for example a
/// external storage). The local database stays the working copy; this merges newer
/// data from the folder at sign-in and writes the latest data back after edits.
@MainActor
final class DataLocationManager: ObservableObject {
    enum State: Equatable {
        case notConfigured
        case connected
        /// The folder or drive is not reachable right now.
        case missing
        /// Something else is mounted where the saved drive used to be.
        case wrongDrive
        /// The key file needs the old password or the recovery key.
        case needsKey
        case error(String)
    }

    @Published private(set) var state: State = .notConfigured
    @Published private(set) var record: DataLocationRecord?
    @Published private(set) var isWorking = false
    @Published var message: String?
    /// Shows the "where should data be stored" sheet.
    @Published var showSetup = false
    /// Set after a profile is created; the root view turns it into the sheet once it is on screen.
    @Published var offerSetup = false

    /// The manager of the running app, so quitting can save first.
    static weak var current: DataLocationManager?

    let locations: DataLocationStore
    private weak var store: LedgerStore?
    private var sessionPassword: String?
    private var folderKey: SymmetricKey?
    private var cancellables: Set<AnyCancellable> = []
    private var debounce: Task<Void, Never>?
    private var syncTask: Task<Void, Never>?
    private var rerunRequested = false
    private var rerunScan = false
    private var dirty = false
    private let debounceDelay: Duration

    init(locations: DataLocationStore = DataLocationStore(), debounceDelay: Duration = .seconds(3)) {
        self.locations = locations
        self.debounceDelay = debounceDelay
    }

    var profileID: String? {
        guard let auth = store?.auth, auth.isSignedIn else { return nil }
        return auth.currentProfileID
    }

    var isConfigured: Bool { record != nil }
    /// Edits that have not reached the drive yet.
    var hasUnsavedChanges: Bool { isConfigured && profileID != nil && dirty }
    var hasPassword: Bool { !(sessionPassword ?? "").isEmpty }

    func attach(store: LedgerStore) {
        self.store = store
        Self.current = self
        store.dataLocation = self
        store.auth?.passwordChangeGuard = { [weak self] new in
            MainActor.assumeIsolated { self?.passwordChangeRefusal(newPassword: new) }
        }
        // Write after edits, a few seconds after the last one.
        store.$revision.dropFirst().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleFlush() }
        }.store(in: &cancellables)
        // Secrets live only as long as the session.
        store.auth?.$currentProfileID.sink { [weak self] newID in
            // This fires before the new value is stored, so use the value it carries.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sessionPassword = nil
                self.folderKey = nil
                self.debounce?.cancel()
                self.record = nil
                self.state = .notConfigured
                self.message = nil
                self.offerSetup = false
                if let newID, !newID.isEmpty {
                    self.record = self.locations.record(for: newID)
                    self.refreshStatus()
                }
            }
        }.store(in: &cancellables)
        #if os(macOS)
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didMountNotification).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isConfigured, self.state != .connected else { return }
                Task { await self.runSync(scan: true) }
            }
        }.store(in: &cancellables)
        center.publisher(for: NSWorkspace.didUnmountNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatus() }
        }.store(in: &cancellables)
        #endif
    }

    // MARK: - Session hooks (called by LedgerStore)

    func sessionStarted(password: String) {
        sessionPassword = password
        folderKey = nil
        loadRecord()
        if record != nil {
            Task { await runSync(scan: true) }
        }
    }

    /// Writes the latest data to the drive before the session ends.
    func prepareSignOut() async {
        debounce?.cancel()
        if record != nil, profileID != nil, store?.signedIn == true {
            await runSync(scan: false)
        }
        sessionPassword = nil
        folderKey = nil
    }

    /// A drive needs a password: while one is linked, a blank password is refused.
    func passwordChangeRefusal(newPassword: String) -> String? {
        guard newPassword.isEmpty, profileID != nil, record != nil else { return nil }
        return "This profile keeps its data on external storage, and the drive's key needs a password. Choose “Use this device only” in Settings first if you really want to remove the password."
    }

    func passwordChanged(to newPassword: String) async {
        sessionPassword = newPassword
        guard !newPassword.isEmpty, profileID != nil, var current = record else { return }
        var failure: String?
        if let key = folderKey {
            await withLocation(current) { [self] dir in
                guard let keyring = try LedgerFolderSync.readKeyring(in: dir) else { throw FolderKeyringError.invalidFile }
                try LedgerFolderSync.writeKeyring(try keyring.rewrapping(folderKey: key, password: newPassword), in: dir)
                if let id = self.profileID, let context = self.store?.modelContext,
                   let backup = self.profileBackup(id: id, context: context) {
                    try LedgerFolderSync.writeProfile(backup, key: key, in: dir)
                }
            } onFailure: { error in
                failure = error.localizedDescription
            }
        } else {
            failure = "the drive was not connected"
        }
        if failure == nil {
            current.keyringStale = nil
            save(current)
        } else {
            // Remembered on disk: it is retried when the drive is reachable.
            current.keyringStale = true
            save(current)
            message = "The drive's key still uses your old password (\(failure ?? "")). It will be updated when the drive is connected; until then keep your old password or recovery key."
        }
    }

    /// Foreground check: scans again when the last scan is not recent.
    func foregrounded() {
        guard isConfigured, profileID != nil else { return }
        if state != .connected || (record?.lastScan ?? .distantPast).timeIntervalSinceNow < -30 {
            Task { await runSync(scan: true) }
        }
    }

    func backgrounded() {
        guard isConfigured, profileID != nil else { return }
        debounce?.cancel()
        #if os(iOS)
        // Ask iOS for a little time so the last write can finish.
        var task = UIBackgroundTaskIdentifier.invalid
        var ended = false
        let finish = {
            guard !ended else { return }
            ended = true
            UIApplication.shared.endBackgroundTask(task)
        }
        task = UIApplication.shared.beginBackgroundTask(withName: "OfflineLedger drive write") { finish() }
        Task {
            await runSync(scan: false)
            finish()
        }
        #else
        Task { await runSync(scan: false) }
        #endif
    }

    /// Writes the final copy and says whether the drive can be removed.
    func saveAndDetach() async {
        debounce?.cancel()
        guard isConfigured else { return }
        await runSync(scan: false)
        if state == .connected {
            message = "Saved. It is safe to remove the external storage."
        } else {
            message = "Could not confirm the final save. Do not remove the drive yet. \(statusDetail)"
        }
    }

    // MARK: - User actions

    #if os(macOS)
    func chooseFolderURL() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose a folder or external storage for this profile's encrypted data."
        return panel.runModal() == .OK ? panel.url : nil
    }
    #endif

    struct FolderInspection {
        var problem: String?
        var hasKeyring = false
        var hasRecovery = false
    }

    /// Looks at a chosen folder before anything is written, so the recovery-key
    /// step is only shown when it would actually protect something.
    func inspectFolder(_ url: URL) -> FolderInspection {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard DataLocationBookmark.isReachableDirectory(url) else {
            return FolderInspection(problem: "That folder is not available.")
        }
        if let problem = DataLocationBookmark.formatProblem(for: url) { return FolderInspection(problem: problem) }
        guard let id = profileID else { return FolderInspection(problem: "Sign in first.") }
        let dir = LedgerFolderSync.dataDirectory(root: url, profileID: id)
        let keyring = try? LedgerFolderSync.readKeyring(in: dir)
        return FolderInspection(problem: nil, hasKeyring: keyring != nil, hasRecovery: keyring?.recovery != nil)
    }

    /// Saves the folder, creates or opens its key file, merges what is there,
    /// and writes the first snapshot. Returns false (with `message` set) on failure.
    @discardableResult
    func setLocation(_ url: URL, recoveryKey: String?) async -> Bool {
        guard let id = profileID else { message = "Sign in first."; return false }
        guard let password = sessionPassword, !password.isEmpty else {
            message = "Set a profile password first (Settings > Change password), then sign in again. The drive's key is protected by it."
            return false
        }
        isWorking = true
        defer { isWorking = false }
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        do {
            guard DataLocationBookmark.isReachableDirectory(url) else {
                throw CocoaError(.fileNoSuchFile)
            }
            if let problem = DataLocationBookmark.formatProblem(for: url) {
                message = problem
                return false
            }
            let bookmark = try DataLocationBookmark.make(for: url)
            let dir = LedgerFolderSync.dataDirectory(root: url, profileID: id)
            try LedgerFolderSync.ensureDirectory(dir)
            var key: SymmetricKey?
            var hasRecovery = false
            if let existing = try LedgerFolderSync.readKeyring(in: dir) {
                key = try? existing.unwrap(password: password)
                hasRecovery = existing.recovery != nil
                if let key, !hasRecovery, let recoveryKey {
                    // The folder already had a key file: attach the recovery key the user just saved.
                    try LedgerFolderSync.writeKeyring(try existing.addingRecovery(folderKey: key, recoveryKey: recoveryKey), in: dir)
                    hasRecovery = true
                }
            } else {
                let fresh = LedgerCrypto.makeDataKey()
                let keyring = try FolderKeyring.create(folderKey: fresh, profileID: id,
                                                       password: password, recoveryKey: recoveryKey)
                try LedgerFolderSync.writeKeyring(keyring, in: dir)
                key = fresh
                hasRecovery = recoveryKey != nil
            }
            let info = DataLocationBookmark.volumeInfo(of: url)
            let saved = DataLocationRecord(
                bookmarkData: bookmark, displayPath: url.path,
                volumeUUID: info.uuid, volumeName: info.name,
                lastScan: nil, lastError: nil, hasRecoveryKey: hasRecovery
            )
            locations.save(saved, for: id)
            record = saved
            folderKey = key
            message = nil
            if key == nil {
                state = .needsKey
                message = "This folder already holds data for this profile, locked with a different password. Enter that password or the recovery key to link it."
                return true
            }
        } catch {
            message = "Could not use that folder: \(error.localizedDescription)"
            return false
        }
        await runSync(scan: true)
        return state == .connected
    }

    func syncNow() async {
        await runSync(scan: true)
    }

    /// Stops using the folder. Files already on the drive are left alone.
    func useDefault() {
        guard let id = profileID else { return }
        debounce?.cancel()
        locations.remove(for: id)
        record = nil
        folderKey = nil
        state = .notConfigured
        message = "Using this device only. The drive's files were left as they are."
    }

    /// Unlocks the folder with the old password or the recovery key, then
    /// re-wraps its key with the current password.
    func relink(secret: String) async {
        guard let record, let password = sessionPassword, !password.isEmpty else { return }
        var failure: String?
        await withLocation(record) { [self] dir in
            guard let keyring = try LedgerFolderSync.readKeyring(in: dir) else { throw FolderKeyringError.invalidFile }
            let key = try keyring.unwrapAny(secret)
            try LedgerFolderSync.writeKeyring(try keyring.rewrapping(folderKey: key, password: password), in: dir)
            self.folderKey = key
        } onFailure: { error in
            failure = error.localizedDescription
        }
        if let failure {
            message = failure
            return
        }
        message = nil
        await runSync(scan: true)
    }

    /// Adds a recovery key to a folder that has none. Returns the key to show once.
    func addRecoveryKey() async -> String? {
        guard let record, let key = folderKey else {
            message = "Connect the data drive first."
            return nil
        }
        let recovery = FolderKeyring.makeRecoveryKey()
        var failure: String?
        await withLocation(record) { dir in
            guard let keyring = try LedgerFolderSync.readKeyring(in: dir) else { throw FolderKeyringError.invalidFile }
            try LedgerFolderSync.writeKeyring(try keyring.addingRecovery(folderKey: key, recoveryKey: recovery), in: dir)
        } onFailure: { error in
            failure = error.localizedDescription
        }
        if let failure {
            message = failure
            return nil
        }
        var updated = record
        updated.hasRecoveryKey = true
        save(updated)
        return recovery
    }

    /// Removes a profile and every row that belongs to it (used to undo a failed restore).
    private static func purgeProfile(_ id: String, in context: ModelContext) {
        let target = id
        func purge<T: PersistentModel>(_ type: T.Type, _ predicate: Predicate<T>) {
            for item in (try? context.fetch(FetchDescriptor<T>(predicate: predicate))) ?? [] { context.delete(item) }
        }
        purge(AccountModel.self, #Predicate { $0.profileID == target })
        purge(BudgetModel.self, #Predicate { $0.profileID == target })
        purge(CategoryModel.self, #Predicate { $0.profileID == target })
        purge(CategoryRuleModel.self, #Predicate { $0.profileID == target })
        purge(EmiModel.self, #Predicate { $0.profileID == target })
        purge(InvestmentModel.self, #Predicate { $0.profileID == target })
        purge(RecurringModel.self, #Predicate { $0.profileID == target })
        purge(TransactionModel.self, #Predicate { $0.profileID == target })
        purge(ProfileModel.self, #Predicate { $0.id == target })
        try? context.save()
    }

    private func profileBackup(id: String, context: ModelContext) -> ProfileBackup? {
        let target = id
        guard let model = try? context.fetch(FetchDescriptor<ProfileModel>(
            predicate: #Predicate { $0.id == target }
        )).first(where: { $0.mergedIntoProfileID.isEmpty }) else { return nil }
        return ProfileBackup(id: model.id, fullName: model.fullName, username: model.username,
                             usernameKey: model.usernameKey, createdAt: model.createdAt,
                             passwordHash: model.passwordHash)
    }

    // MARK: - Open a data drive (restore on a Mac that lacks the profile)

    /// Unlocks the folder with the password or recovery key, recreates the profile
    /// and merges its data. The user then signs in with the profile's own password.
    @discardableResult
    func openDrive(root pickedRoot: URL, secret: String, username: String?) async -> Bool {
        guard let context = store?.modelContext else { message = "The data store is not ready."; return false }
        guard !secret.isEmpty else { message = "Enter the profile password or recovery key."; return false }
        isWorking = true
        defer { isWorking = false }
        let root = LedgerFolderSync.normalizedRoot(pickedRoot)
        #if os(iOS)
        // iOS only grants access to the folder that was picked, never its parents.
        if root != pickedRoot {
            message = "Choose the drive's top folder (the one that contains “OfflineLedger Data”)."
            return false
        }
        #endif
        let started = root.startAccessingSecurityScopedResource()
        defer { if started { root.stopAccessingSecurityScopedResource() } }
        do {
            if let problem = DataLocationBookmark.formatProblem(for: root) {
                message = problem
                return false
            }
            let wanted = username?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
            let candidates = LedgerFolderSync.profileDirectories(root: root)
            guard !candidates.isEmpty else {
                message = "No OfflineLedger data was found in that folder."
                return false
            }
            var matches: [(dir: URL, key: SymmetricKey, profile: ProfileBackup, hasRecovery: Bool)] = []
            for dir in candidates {
                guard let keyring = try? LedgerFolderSync.readKeyring(in: dir),
                      let key = try? keyring.unwrapAny(secret),
                      let profile = try? LedgerFolderSync.readProfile(
                        key: key, profileID: dir.lastPathComponent, in: dir) else { continue }
                if !wanted.isEmpty && profile.usernameKey != wanted { continue }
                matches.append((dir, key, profile, keyring.recovery != nil))
            }
            guard let match = matches.first else {
                message = "That password or recovery key does not open any profile in this folder. If the data was saved by an older build, open it from the original Mac first so it adds the profile file."
                return false
            }
            if matches.count > 1 {
                message = "More than one profile opens with that secret. Enter the username too."
                return false
            }
            let profile = match.profile
            let existing = try context.fetch(FetchDescriptor<ProfileModel>())
                .filter { $0.mergedIntoProfileID.isEmpty }
            if existing.contains(where: { $0.id == profile.id }) {
                message = "This profile is already on this Mac. Sign in, then choose this location in Settings."
                return false
            }
            if existing.contains(where: { $0.usernameKey == profile.usernameKey }) {
                message = "A different profile with the username '\(profile.username)' already exists on this Mac."
                return false
            }
            // Everything that can fail without touching the store comes first.
            let passphrase = FolderKeyring.snapshotPassphrase(for: match.key)
            let snapshots = LedgerFolderSync.newSnapshots(in: match.dir, excludingDevice: "", seen: [:])
            var readable: [(manifest: LedgerFolderSync.Manifest, data: Data)] = []
            for item in snapshots {
                if (try? await LedgerSnapshot.decryptPayloadAsync(data: item.data, passphrase: passphrase)) != nil {
                    readable.append(item)
                }
            }
            guard !readable.isEmpty else {
                message = "The profile was found, but none of its data snapshots could be read, so nothing was restored. Try again with the drive from the original device."
                return false
            }
            let info = DataLocationBookmark.volumeInfo(of: root)
            let bookmark = try DataLocationBookmark.make(for: root)
            // Create the profile last; undo it completely if the import fails.
            let model = ProfileModel(
                id: profile.id, fullName: profile.fullName, username: profile.username,
                usernameKey: profile.usernameKey, createdAt: profile.createdAt,
                passwordHash: profile.passwordHash
            )
            context.insert(model)
            do { try context.save() } catch {
                context.rollback()
                throw error
            }
            var seen: [String: String] = [:]
            for (manifest, data) in readable {
                do {
                    _ = try await LedgerDataService.importSnapshotAsync(
                        into: context, profileID: profile.id, data: data, passphrase: passphrase)
                    seen[manifest.deviceID] = manifest.sha256
                } catch {
                    Self.purgeProfile(profile.id, in: context)
                    message = "Could not restore the data (\(error.localizedDescription)). Nothing was kept; you can try again."
                    return false
                }
            }
            locations.save(DataLocationRecord(
                bookmarkData: bookmark, displayPath: root.path,
                volumeUUID: info.uuid, volumeName: info.name, lastScan: .now,
                seenHashes: seen, hasRecoveryKey: match.hasRecovery
            ), for: profile.id)
            message = "Restored '\(profile.username)' with \(seen.count) data snapshot(s). Sign in with its password to continue."
            return true
        } catch {
            message = "Could not open that data: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Status

    func loadRecord() {
        guard let id = profileID else {
            record = nil
            state = .notConfigured
            return
        }
        record = locations.record(for: id)
        refreshStatus()
    }

    /// Cheap check of the drive without reading any files.
    func refreshStatus() {
        guard let record else { state = .notConfigured; return }
        if state == .needsKey { return }
        state = Self.locate(record).state
    }

    private static func locate(_ record: DataLocationRecord) -> (url: URL?, state: State) {
        guard let resolved = DataLocationBookmark.resolve(record.bookmarkData) else { return (nil, .missing) }
        let url = resolved.url
        return DataLocationBookmark.withAccess(url) {
            guard DataLocationBookmark.isReachableDirectory(url) else { return (nil, .missing) }
            let info = DataLocationBookmark.volumeInfo(of: url)
            if let saved = record.volumeUUID, let now = info.uuid, saved != now { return (nil, .wrongDrive) }
            return (url, .connected)
        }
    }

    // MARK: - Sync

    private func scheduleFlush() {
        guard isConfigured, profileID != nil, folderKey != nil || state != .needsKey else { return }
        dirty = true
        debounce?.cancel()
        debounce = Task { [weak self, debounceDelay] in
            try? await Task.sleep(for: debounceDelay)
            guard !Task.isCancelled else { return }
            await self?.runSync(scan: false)
        }
    }

    /// Opens the data folder (right drive only), runs `body`, and closes it.
    private func withLocation(_ record: DataLocationRecord, _ body: (URL) throws -> Void,
                              onFailure: (Error) -> Void) async {
        guard let id = profileID else { return }
        let found = Self.locate(record)
        guard let root = found.url else {
            state = found.state
            onFailure(CocoaError(.fileNoSuchFile))
            return
        }
        do {
            try DataLocationBookmark.withAccess(root) {
                try body(LedgerFolderSync.dataDirectory(root: root, profileID: id))
            }
        } catch {
            onFailure(error)
        }
    }

    private func save(_ updated: DataLocationRecord) {
        guard let id = profileID else { return }
        locations.save(updated, for: id)
        record = updated
    }

    /// `scan` merges newer snapshots from other devices before writing this one.
    /// Returns only when the data written reflects every request made before the call.
    func runSync(scan: Bool) async {
        if let running = syncTask {
            rerunRequested = true
            if scan { rerunScan = true }
            await running.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isWorking = true
            await self.syncOnce(scan: scan)
            while self.rerunRequested {
                self.rerunRequested = false
                let again = self.rerunScan
                self.rerunScan = false
                await self.syncOnce(scan: again)
            }
            self.isWorking = false
            self.syncTask = nil
        }
        syncTask = task
        await task.value
    }

    private func syncOnce(scan: Bool) async {
        guard let id = profileID, let store, let context = store.modelContext,
              var current = locations.record(for: id) else {
            state = .notConfigured
            return
        }
        guard let resolved = DataLocationBookmark.resolve(current.bookmarkData) else {
            state = .missing
            dirty = true
            return
        }
        let root = resolved.url
        let started = root.startAccessingSecurityScopedResource()
        defer { if started { root.stopAccessingSecurityScopedResource() } }
        guard DataLocationBookmark.isReachableDirectory(root) else {
            state = .missing
            dirty = true
            return
        }
        // Never write to a drive other than the one that was chosen.
        let info = DataLocationBookmark.volumeInfo(of: root)
        if let saved = current.volumeUUID, let now = info.uuid, saved != now {
            state = .wrongDrive
            dirty = true
            return
        }
        if resolved.stale, let fresh = try? DataLocationBookmark.make(for: root) {
            current.bookmarkData = fresh
        }
        if let name = info.name { current.volumeName = name }
        current.displayPath = root.path

        let dir = LedgerFolderSync.dataDirectory(root: root, profileID: id)
        var skippedNote: String?
        do {
            try LedgerFolderSync.ensureDirectory(dir)
            LedgerFolderSync.cleanPartialFiles(in: dir)
            if folderKey == nil {
                if let keyring = try LedgerFolderSync.readKeyring(in: dir) {
                    guard let password = sessionPassword, !password.isEmpty else {
                        current.lastError = "Sign in again to unlock the data folder."
                        save(current)
                        state = .needsKey
                        return
                    }
                    // PBKDF2 takes a moment; keep it off the main thread.
                    let unwrapped = await Task.detached { try? keyring.unwrap(password: password) }.value
                    guard let key = unwrapped else {
                        current.lastError = "Password changed elsewhere. Enter the other password or the recovery key to re-link."
                        save(current)
                        state = .needsKey
                        return
                    }
                    folderKey = key
                    current.hasRecoveryKey = keyring.recovery != nil
                } else {
                    // Never mint a new key during a sync: the real key file may just not be visible yet.
                    throw FolderKeyringError.invalidFile
                }
            }
            if current.keyringStale == true, let key = folderKey, let password = sessionPassword, !password.isEmpty,
               let keyring = try LedgerFolderSync.readKeyring(in: dir) {
                try await Task.detached {
                    try LedgerFolderSync.writeKeyring(try keyring.rewrapping(folderKey: key, password: password), in: dir)
                }.value
                current.keyringStale = nil
            }
            guard let key = folderKey else { return }
            let passphrase = FolderKeyring.snapshotPassphrase(for: key)
            // Two devices with one ID (a copied app folder) would overwrite each other's files.
            if let last = current.lastWrittenHash,
               let onDisk = LedgerFolderSync.readManifest(deviceID: locations.deviceID, in: dir),
               onDisk.sha256 != last {
                locations.regenerateDeviceID()
                current.lastWrittenHash = nil
            }
            let deviceID = locations.deviceID

            if scan {
                var merged = 0
                var skipped = 0
                let seenNow = current.seenHashes
                let incoming = await Task.detached {
                    LedgerFolderSync.newSnapshots(in: dir, excludingDevice: deviceID, seen: seenNow)
                }.value
                for (manifest, data) in incoming {
                    do {
                        let counts = try await LedgerDataService.importSnapshotAsync(
                            into: context, profileID: id, data: data, passphrase: passphrase
                        )
                        merged += counts.values.reduce(0, +)
                        current.seenHashes[manifest.deviceID] = manifest.sha256
                    } catch {
                        // A damaged or foreign file is skipped; the rest still merge.
                        skipped += 1
                        continue
                    }
                }
                if merged > 0 {
                    await store.reloadAfterCloudImport()
                }
                skippedNote = skipped > 0
                    ? "Skipped \(skipped) unreadable snapshot(s) from the drive. Your data was still saved."
                    : nil
            }

            let data = try await LedgerDataService.exportSnapshotAsync(
                from: context, profileID: id, passphrase: passphrase
            )
            let backup = profileBackup(id: id, context: context)
            // Disk work (and drive latency) stays off the main thread.
            let manifest = try await Task.detached { () throws -> LedgerFolderSync.Manifest in
                let manifest = try LedgerFolderSync.writeSnapshot(data, deviceID: deviceID, in: dir)
                if let backup { try LedgerFolderSync.writeProfile(backup, key: key, in: dir) }
                // Read it back before calling it saved.
                let written = try Data(contentsOf: dir.appendingPathComponent(manifest.file))
                guard LedgerFolderSync.sha256Hex(written) == manifest.sha256 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return manifest
            }.value
            current.lastWrittenHash = manifest.sha256
            current.lastScan = .now
            current.lastError = scan ? skippedNote : (current.lastError?.hasPrefix("Skipped") == true ? current.lastError : nil)
            save(current)
            state = .connected
            dirty = false
            message = nil
        } catch {
            dirty = true
            current.lastError = error.localizedDescription
            save(current)
            state = .error("Could not update the data folder: \(error.localizedDescription)")
        }
    }

    // MARK: - Text for the UI

    var statusTitle: String {
        switch state {
        case .notConfigured: return "This device only"
        case .connected: return "Connected"
        case .missing: return "Drive not connected"
        case .wrongDrive: return "Wrong drive"
        case .needsKey: return "Needs key"
        case .error: return "Problem"
        }
    }

    var statusDetail: String {
        let base = baseStatusDetail
        if record?.keyringStale == true {
            return base + " The drive's key still uses your old password and will be updated when the drive is connected."
        }
        return base
    }

    private var baseStatusDetail: String {
        let name = record?.volumeName ?? "the data drive"
        switch state {
        case .notConfigured:
            return "Data stays in this app on this Mac. Choose a folder or external storage to keep an encrypted copy there as well."
        case .connected:
            return "Encrypted copy kept up to date at \(record?.displayPath ?? "")."
        case .missing:
            return "'\(name)' is not connected. Using this Mac's copy. Changes will be saved to the drive when it returns."
        case .wrongDrive:
            return "A different drive is mounted where '\(name)' was. Nothing was written to it. Connect the right drive or choose another location."
        case .needsKey:
            return record?.lastError ?? "This folder's key needs the old password or the recovery key."
        case .error(let text):
            return text
        }
    }
}

#if os(macOS)
/// Saves to the drive before the app quits, instead of dropping the last edits.
final class DataLocationQuitDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let manager = DataLocationManager.current, manager.hasUnsavedChanges else { return .terminateNow }
        var replied = false
        let reply = {
            guard !replied else { return }
            replied = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        Task { @MainActor in
            await manager.runSync(scan: false)
            reply()
        }
        // Never hold the quit hostage to a slow drive.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { reply() }
        return .terminateLater
    }
}
#endif
