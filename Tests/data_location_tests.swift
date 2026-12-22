import CryptoKit
import Foundation
import SwiftData

private var failures = 0

private func check(_ condition: Bool, _ message: String) {
    if condition {
        print("PASS: \(message)")
    } else {
        failures += 1
        print("FAIL: \(message)")
    }
}

private func tempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("offlineledger-location-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "offlineledger-test-\(UUID().uuidString)")!
}

private func files(in directory: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
}

private func accountRow(id: String, name: String) -> [String: Any] {
    [
        "id": id, "name": name, "type": "cash", "currency": "INR",
        "openingBalance": 10, "openingDate": "2026-01-01",
        "includeInNetWorth": true, "archived": false, "sortOrder": 0,
    ]
}

// MARK: - Password policy

@MainActor
private func policyTests() async throws {
    func ok(_ p: String) -> Bool { PasswordPolicy.problems(p).isEmpty }
    check(ok("ab12!?cd"), "8 characters with 2 numbers and 2 specials is accepted")
    check(ok("Abcdef12!?xyzabc"), "16 characters is accepted")
    check(!ok("ab12!?c"), "7 characters is refused")
    check(!ok("Abcdefgh12!?xyzab"), "17 characters is refused")
    check(!ok("abcdef1!?x"), "only one number is refused")
    check(!ok("abcdef12!x"), "only one special character is refused")
    check(!ok(""), "an empty password is refused")
    check(!ok("abcd12@#xy"), "@ next to # is refused")
    check(!ok("abcd12_@xy"), "_ next to @ is refused")
    check(!ok("abcd12##xy"), "## is refused")
    check(ok("ab@12#cd!_"), "@, # and _ apart from each other are fine")
    check(!ok("ab 12!?cd"), "spaces are refused")
    check(!ok("abcd१२!?xy"), "non-ASCII digits do not count as numbers")

    let container = try LedgerModelContainer.makeInMemoryContainer()
    let auth = AuthManager()
    auth.modelContext = container.mainContext
    do {
        _ = try await auth.createProfile(fullName: "A", username: "weakone", password: "password123", enforcePolicy: true)
        check(false, "a weak password must not create a profile")
    } catch { check(true, "a weak password cannot create a profile when the policy is on") }
    _ = try await auth.createProfile(fullName: "B", username: "strongone", password: "ab12!?cd", enforcePolicy: true)
    check(true, "a password that meets the rules creates a profile")
    _ = try await auth.createProfile(fullName: "C", username: "oldstyle", password: "password123")
    check(true, "existing behaviour (policy off) is unchanged for older profiles and code paths")
    auth.signOut()
    let signedIn = try await auth.signIn(username: "oldstyle", password: "password123")
    check(signedIn.username == "oldstyle", "a profile with an old-style password still signs in")
}

// MARK: - Drive format

private func formatTests() throws {
    check(DataLocationBookmark.formatProblem(forFileSystem: "apfs") == nil, "APFS is accepted")
    check(DataLocationBookmark.formatProblem(forFileSystem: "hfs") == nil, "Mac OS Extended is accepted")
    for name in ["exfat", "msdos", "ntfs", "udf", "weirdfs"] {
        check(DataLocationBookmark.formatProblem(forFileSystem: name) != nil, "\(name) is refused")
    }
    check(DataLocationBookmark.formatProblem(forFileSystem: "msdos")?.contains("FAT32") == true, "the message names the format")
    check(DataLocationBookmark.formatProblem(forFileSystem: nil) != nil, "an unknown format is refused")
    let root = try tempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    check(DataLocationBookmark.fileSystemName(of: root) != nil, "the file system of a folder can be read")
    check(DataLocationBookmark.formatProblem(for: root) == nil, "this Mac's own disk passes the format check")
}

// MARK: - Keyring

private func keyringTests() throws {
    let key = LedgerCrypto.makeDataKey()
    let recovery = FolderKeyring.makeRecoveryKey()
    check(recovery.count == 24 && recovery.split(separator: "-").count == 5, "recovery key has five groups of four")
    let keyring = try FolderKeyring.create(folderKey: key, profileID: "p1", password: "password123", recoveryKey: recovery)
    check((try? keyring.unwrap(password: "password123"))?.rawBytes == key.rawBytes, "password unwraps the folder key")
    check((try? keyring.unwrap(password: "wrong-password")) == nil, "wrong password does not unwrap")
    check((try? keyring.unwrap(recoveryKey: recovery))?.rawBytes == key.rawBytes, "recovery key unwraps the folder key")
    check((try? keyring.unwrap(recoveryKey: recovery.lowercased().replacingOccurrences(of: "-", with: " ")))?.rawBytes == key.rawBytes,
          "recovery key ignores case, spaces and dashes")
    check((try? keyring.unwrapAny(recovery))?.rawBytes == key.rawBytes, "unwrapAny accepts the recovery key")
    let rewrapped = try keyring.rewrapping(folderKey: key, password: "newpassword9")
    check((try? rewrapped.unwrap(password: "password123")) == nil, "old password stops working after re-wrap")
    check((try? rewrapped.unwrap(password: "newpassword9"))?.rawBytes == key.rawBytes, "new password works after re-wrap")
    check((try? rewrapped.unwrap(recoveryKey: recovery)) != nil, "recovery wrap survives a password re-wrap")
    let withoutRecovery = try FolderKeyring.create(folderKey: key, profileID: "p1", password: "password123", recoveryKey: nil)
    let added = try withoutRecovery.addingRecovery(folderKey: key, recoveryKey: recovery)
    check((try? added.unwrap(recoveryKey: recovery)) != nil, "recovery key can be added later")
    check((try? FolderKeyring.create(folderKey: key, profileID: "p1", password: "", recoveryKey: nil)) == nil,
          "a key file cannot be created with an empty password")
    check((try? keyring.rewrapping(folderKey: key, password: "")) == nil, "a key file cannot be re-wrapped with an empty password")
    let encoded = try JSONEncoder().encode(keyring)
    let text = String(decoding: encoded, as: UTF8.self)
    check(!text.contains("password123") && !text.contains(key.rawBytes.base64EncodedString()),
          "keyring file holds neither the password nor the raw key")
}

// MARK: - Folder engine

private func engineTests() throws {
    let root = try tempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = LedgerFolderSync.dataDirectory(root: root, profileID: "p1")
    check(dir.path.hasSuffix("OfflineLedger Data/p1"), "data folder is OfflineLedger Data/<profileID>")

    try LedgerFolderSync.ensureDirectory(dir)
    check((try? dir.deletingLastPathComponent().resourceValues(forKeys: [.isHiddenKey]).isHidden) == true,
          "the OfflineLedger Data folder is hidden")
    let mode = (try? FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int) ?? 0
    check(mode == 0o700, "the profile folder is limited to its owner")
    let first = try LedgerFolderSync.writeSnapshot(Data("one".utf8), deviceID: "AAAAAAAA-1", in: dir)
    check(files(in: dir).contains(first.file) && files(in: dir).contains("manifest-AAAAAAAA-1.json"),
          "snapshot and manifest are written")
    check(!files(in: dir).contains { $0.hasSuffix(".partial") }, "no partial file is left behind")
    let fileMode = (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(first.file).path)[.posixPermissions] as? Int) ?? 0
    check(fileMode == 0o600, "snapshot files are limited to their owner")
    check(LedgerFolderSync.newSnapshots(in: dir, excludingDevice: "AAAAAAAA-1", seen: [:]).isEmpty,
          "a device never merges its own snapshot")

    let other = try LedgerFolderSync.writeSnapshot(Data("two".utf8), deviceID: "BBBBBBBB-2", in: dir)
    var found = LedgerFolderSync.newSnapshots(in: dir, excludingDevice: "AAAAAAAA-1", seen: [:])
    check(found.count == 1 && found[0].data == Data("two".utf8), "another device's snapshot is found")
    found = LedgerFolderSync.newSnapshots(in: dir, excludingDevice: "AAAAAAAA-1", seen: ["BBBBBBBB-2": other.sha256])
    check(found.isEmpty, "an unchanged snapshot is skipped")

    // Corrupt content: hash no longer matches the manifest.
    try Data("tampered".utf8).write(to: dir.appendingPathComponent(other.file))
    check(LedgerFolderSync.newSnapshots(in: dir, excludingDevice: "AAAAAAAA-1", seen: [:]).isEmpty,
          "a snapshot that does not match its manifest is ignored")
    // Interrupted write: only a .partial file exists.
    try Data("half".utf8).write(to: dir.appendingPathComponent("ledger-CCCCCCCC-x.ledgerbackup.partial"))
    check(LedgerFolderSync.newSnapshots(in: dir, excludingDevice: "AAAAAAAA-1", seen: [:]).isEmpty,
          "a partial file is ignored")
    LedgerFolderSync.cleanPartialFiles(in: dir)
    check(files(in: dir).contains { $0.hasSuffix(".partial") }, "a fresh partial file (maybe another device writing) is left alone")
    let stale = dir.appendingPathComponent("ledger-CCCCCCCC-x.ledgerbackup.partial")
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: stale.path)
    LedgerFolderSync.cleanPartialFiles(in: dir)
    check(!files(in: dir).contains { $0.hasSuffix(".partial") }, "old partial files are cleaned up")
    // Manifest that points outside the folder.
    let evil = LedgerFolderSync.Manifest(schemaVersion: 1, deviceID: "EEEEEEEE-5", file: "../outside",
                                         createdAt: .now, sha256: "x")
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(evil).write(to: dir.appendingPathComponent("manifest-EEEEEEEE-5.json"))
    check(LedgerFolderSync.newSnapshots(in: dir, excludingDevice: "AAAAAAAA-1", seen: [:]).isEmpty,
          "a manifest naming a path outside the folder is ignored")

    // Pruning keeps the newest five per device.
    for index in 0..<8 {
        _ = try LedgerFolderSync.writeSnapshot(Data("n\(index)".utf8), deviceID: "DDDDDDDD-4", in: dir,
                                               now: Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * 10))
    }
    let kept = files(in: dir).filter { $0.hasPrefix("ledger-DDDDDDDD-") }
    check(kept.count == LedgerFolderSync.keepSnapshotsPerDevice, "only the newest five snapshots per device are kept")
}

// MARK: - Store and bookmarks

private func storeTests() throws {
    let defaults = freshDefaults()
    let store = DataLocationStore(defaults: defaults)
    check(store.record(for: "p1") == nil, "no record by default")
    let record = DataLocationRecord(bookmarkData: Data([1, 2, 3]), displayPath: "/Volumes/USB",
                                    volumeUUID: "U", volumeName: "USB")
    store.save(record, for: "p1")
    check(store.record(for: "p1") == record && store.record(for: "p2") == nil, "record is kept per profile")
    store.remove(for: "p1")
    check(store.record(for: "p1") == nil, "record can be removed")
    check(store.deviceID == store.deviceID && !store.deviceID.isEmpty, "device ID is stable")
    check(DataLocationStore(defaults: freshDefaults()).deviceID != store.deviceID, "devices get different IDs")

    let root = try tempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let bookmark = try DataLocationBookmark.make(for: root)
    let resolved = DataLocationBookmark.resolve(bookmark)
    check(resolved?.url.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path, "bookmark resolves to the folder")
    check(DataLocationBookmark.volumeInfo(of: root).uuid != nil, "the folder's volume has an ID")
    check(DataLocationBookmark.isReachableDirectory(root), "folder is reachable")
    try FileManager.default.removeItem(at: root)
    check(!DataLocationBookmark.isReachableDirectory(root), "removed folder is not reachable")
}

// MARK: - Manager end to end

@MainActor
private func managerTests() async throws {
    let container = try LedgerModelContainer.makeInMemoryContainer()
    let context = container.mainContext
    let auth = AuthManager()
    auth.modelContext = context
    let profile = try await auth.createProfile(fullName: "Drive User", username: "driveuser", password: "password123")
    let store = LedgerStore()
    store.configure(modelContext: context, auth: auth)
    await store.startup()
    await store.upsert(.accounts, record: accountRow(id: "local-acc", name: "Local Cash Secret"))

    let defaults = freshDefaults()
    let manager = DataLocationManager(locations: DataLocationStore(defaults: defaults), debounceDelay: .milliseconds(80))
    manager.attach(store: store)
    manager.sessionStarted(password: "password123")
    check(manager.state == .notConfigured, "a profile starts on this device only")

    let drive = try tempDirectory()
    defer { try? FileManager.default.removeItem(at: drive) }
    let recovery = FolderKeyring.makeRecoveryKey()
    let ok = await manager.setLocation(drive, recoveryKey: recovery)
    check(ok && manager.state == .connected, "choosing a folder connects it")
    let dir = LedgerFolderSync.dataDirectory(root: drive, profileID: profile.id)
    let written = files(in: dir)
    check(written.contains("keyring.json") && written.contains { $0.hasSuffix(".ledgerbackup") }
          && written.contains { $0.hasPrefix("manifest-") }, "first snapshot, manifest and keyring are on the drive")
    let allBytes = try written.reduce(into: Data()) { $0.append(try Data(contentsOf: dir.appendingPathComponent($1))) }
    check(allBytes.range(of: Data("Local Cash Secret".utf8)) == nil, "nothing readable is stored on the drive")
    check(manager.record?.hasRecoveryKey == true && manager.record?.lastScan != nil, "record notes the recovery key and scan time")

    // Another device writes newer data into the same folder.
    let keyring = try LedgerFolderSync.readKeyring(in: dir)!
    let folderKey = try keyring.unwrap(password: "password123")
    var tables = try LedgerDataService.loadTables(from: context, profileID: profile.id)
    tables["accounts", default: []].append(accountRow(id: "phone-acc", name: "Phone Wallet"))
    let foreign = try LedgerSnapshot.encrypt(tables: tables, profileID: profile.id,
                                             passphrase: FolderKeyring.snapshotPassphrase(for: folderKey))
    try LedgerFolderSync.writeSnapshot(foreign, deviceID: "PHONE-DEVICE", in: dir)
    await manager.syncNow()
    check(store.rows("accounts").contains { $0["id"] as? String == "phone-acc" }, "newer data from another device is merged")
    check(store.rows("accounts").contains { $0["id"] as? String == "local-acc" }, "local data is kept")
    check(manager.state == .connected, "still connected after merging")

    // A damaged snapshot from a third device does not stop the scan.
    let junk = try LedgerFolderSync.writeSnapshot(Data("not a snapshot".utf8), deviceID: "JUNK-DEVICE", in: dir)
    await manager.syncNow()
    check(manager.state == .connected && files(in: dir).contains(junk.file), "an unreadable snapshot is skipped, not fatal")

    // Edits are written back after a short delay.
    let before = try Data(contentsOf: dir.appendingPathComponent(LedgerFolderSync.manifestName(deviceID: manager.locations.deviceID)))
    await store.upsert(.accounts, record: accountRow(id: "new-acc", name: "Added later"))
    try await Task.sleep(for: .seconds(2.5))
    let after = try Data(contentsOf: dir.appendingPathComponent(LedgerFolderSync.manifestName(deviceID: manager.locations.deviceID)))
    check(before != after, "an edit is written to the drive shortly afterwards")

    // A different drive at the same place is never written to.
    var saved = manager.locations.record(for: profile.id)!
    let countBefore = files(in: dir).count
    let realUUID = saved.volumeUUID
    saved.volumeUUID = "00000000-0000-0000-0000-000000000000"
    manager.locations.save(saved, for: profile.id)
    await manager.syncNow()
    check(manager.state == .wrongDrive && files(in: dir).count == countBefore, "a different drive is detected and left untouched")
    saved.volumeUUID = realUUID
    manager.locations.save(saved, for: profile.id)

    // Password change re-wraps the key file only.
    await manager.passwordChanged(to: "brandnewpass1")
    let rewrapped = try LedgerFolderSync.readKeyring(in: dir)!
    check((try? rewrapped.unwrap(password: "brandnewpass1")) != nil && (try? rewrapped.unwrap(password: "password123")) == nil,
          "changing the password re-wraps the drive key")

    // New session on this device: sign-in password unlocks it.
    manager.sessionStarted(password: "brandnewpass1")
    await manager.syncNow()
    check(manager.state == .connected, "the new password opens the drive in a new session")

    // Password changed elsewhere: old password fails, recovery key re-links.
    manager.sessionStarted(password: "password123")
    await manager.syncNow()
    check(manager.state == .needsKey, "a stale password asks for the old password or recovery key")
    await manager.relink(secret: "wrong wrong")
    check(manager.state == .needsKey, "a wrong secret does not re-link")
    await manager.relink(secret: recovery)
    check(manager.state == .connected, "the recovery key re-links the drive")
    let relinked = try LedgerFolderSync.readKeyring(in: dir)!
    check((try? relinked.unwrap(password: "password123")) != nil, "re-linking wraps the key with the current password")

    // Drive removed: the app keeps working and nothing is created in its place.
    try FileManager.default.removeItem(at: drive)
    await manager.syncNow()
    check(manager.state == .missing, "a missing drive is reported")
    check(!FileManager.default.fileExists(atPath: drive.path), "nothing is written where the drive was")
    await store.upsert(.accounts, record: accountRow(id: "offline-acc", name: "Offline edit"))
    check(store.rows("accounts").contains { $0["id"] as? String == "offline-acc" }, "editing still works without the drive")

    // (drive restored above is deleted; restore is tested separately)
    manager.useDefault()
    check(manager.state == .notConfigured && manager.locations.record(for: profile.id) == nil, "use default forgets the folder")
}

@MainActor
private func restoreTest() async throws {
    // Machine A: a profile with a password and some data, saved to a drive.
    let a = try LedgerModelContainer.makeInMemoryContainer()
    let authA = AuthManager()
    authA.modelContext = a.mainContext
    let profile = try await authA.createProfile(fullName: "Mover", username: "mover", password: "password123")
    let storeA = LedgerStore()
    storeA.configure(modelContext: a.mainContext, auth: authA)
    await storeA.startup()
    await storeA.upsert(.accounts, record: accountRow(id: "acc-move", name: "Moved Account"))
    let managerA = DataLocationManager(locations: DataLocationStore(defaults: freshDefaults()))
    managerA.attach(store: storeA)
    managerA.sessionStarted(password: "password123")
    let drive = try tempDirectory()
    defer { try? FileManager.default.removeItem(at: drive) }
    let recovery = FolderKeyring.makeRecoveryKey()
    check(await managerA.setLocation(drive, recoveryKey: recovery), "machine A saves to the drive")
    let dir = LedgerFolderSync.dataDirectory(root: drive, profileID: profile.id)
    check(files(in: dir).contains(LedgerFolderSync.profileFileName), "the profile record is on the drive")
    let profileBytes = try Data(contentsOf: dir.appendingPathComponent(LedgerFolderSync.profileFileName))
    let hash = (try a.mainContext.fetch(FetchDescriptor<ProfileModel>())).first!.passwordHash
    check(!hash.isEmpty && profileBytes.range(of: Data(hash.utf8)) == nil && profileBytes.range(of: Data("mover".utf8)) == nil,
          "the profile file shows neither the username nor the password verifier")

    // Machine B: empty. Open the drive.
    let b = try LedgerModelContainer.makeInMemoryContainer()
    let authB = AuthManager()
    authB.modelContext = b.mainContext
    let storeB = LedgerStore()
    storeB.configure(modelContext: b.mainContext, auth: authB)
    await storeB.startup()
    let managerB = DataLocationManager(locations: DataLocationStore(defaults: freshDefaults()))
    managerB.attach(store: storeB)
    check(!(await managerB.openDrive(root: drive, secret: "wrong-password", username: nil)), "a wrong password restores nothing")
    check((try b.mainContext.fetch(FetchDescriptor<ProfileModel>())).isEmpty, "nothing was created by the failed attempt")
    check(await managerB.openDrive(root: drive.appendingPathComponent(LedgerFolderSync.folderName),
                                   secret: "password123", username: nil), "the password restores the profile (folder level may be the data folder)")
    check(!(await managerB.openDrive(root: drive, secret: "password123", username: nil)), "restoring twice is refused")
    do {
        let restored = try await authB.signIn(username: "mover", password: "password123")
        check(restored.id == profile.id, "the restored profile signs in with the same password and ID")
        let tables = try LedgerDataService.loadTables(from: b.mainContext, profileID: profile.id)
        check((tables["accounts"] ?? []).contains { $0["id"] as? String == "acc-move" }, "the profile's data came across")
        authB.signOut()
        do {
            _ = try await authB.signIn(username: "mover", password: "not-the-password")
            check(false, "wrong password must fail after restore")
        } catch { check(true, "the wrong password still fails after restore") }
    }
    // Recovery key also opens a drive on a third machine.
    let c = try LedgerModelContainer.makeInMemoryContainer()
    let authC = AuthManager()
    authC.modelContext = c.mainContext
    let storeC = LedgerStore()
    storeC.configure(modelContext: c.mainContext, auth: authC)
    let managerC = DataLocationManager(locations: DataLocationStore(defaults: freshDefaults()))
    managerC.attach(store: storeC)
    check(await managerC.openDrive(root: drive, secret: recovery, username: "MOVER"), "the recovery key and a username also restore the profile")
}

@MainActor
private struct Linked {
    let store: LedgerStore
    let auth: AuthManager
    let context: ModelContext
    let container: ModelContainer
    let manager: DataLocationManager
    let drive: URL
    let profileID: String
    var dir: URL { LedgerFolderSync.dataDirectory(root: drive, profileID: profileID) }
}

@MainActor
private func makeLinked(recovery: String?, link: Bool = true) async throws -> Linked {
    let container = try LedgerModelContainer.makeInMemoryContainer()
    let auth = AuthManager()
    auth.modelContext = container.mainContext
    let profile = try await auth.createProfile(fullName: "Fix", username: "fixuser", password: "password123")
    let store = LedgerStore()
    store.configure(modelContext: container.mainContext, auth: auth)
    await store.startup()
    await store.upsert(.accounts, record: accountRow(id: "fix-acc", name: "Fix Account"))
    let manager = DataLocationManager(locations: DataLocationStore(defaults: freshDefaults()))
    manager.attach(store: store)
    manager.sessionStarted(password: "password123")
    let drive = try tempDirectory()
    if link { _ = await manager.setLocation(drive, recoveryKey: recovery) }
    return Linked(store: store, auth: auth, context: container.mainContext, container: container,
                  manager: manager, drive: drive, profileID: profile.id)
}

@MainActor
private func reviewFixTests() async throws {
    // 1. A linked profile can never be changed to a blank password.
    let a = try await makeLinked(recovery: FolderKeyring.makeRecoveryKey())
    defer { try? FileManager.default.removeItem(at: a.drive) }
    do {
        try await a.auth.changePassword(current: "password123", new: "")
        check(false, "a blank password must be refused while a drive is linked")
    } catch { check(true, "changing to a blank password is refused while a drive is linked") }
    let ring = try LedgerFolderSync.readKeyring(in: a.dir)!
    check((try? ring.unwrap(password: "password123")) != nil, "the drive key still opens with the real password after the refusal")
    a.manager.useDefault()
    try await a.auth.changePassword(current: "password123", new: "")
    check(true, "a blank password is allowed again once the drive is unlinked")

    // 2. Recovery key with an existing key file.
    let b = try await makeLinked(recovery: nil)
    defer { try? FileManager.default.removeItem(at: b.drive) }
    check(b.manager.record?.hasRecoveryKey == false, "setup without a recovery key records none")
    var info = b.manager.inspectFolder(b.drive)
    check(info.hasKeyring && !info.hasRecovery && info.problem == nil, "inspecting a folder reports a key file without a recovery key")
    b.manager.useDefault()
    let rk = FolderKeyring.makeRecoveryKey()
    _ = await b.manager.setLocation(b.drive, recoveryKey: rk)
    check(b.manager.record?.hasRecoveryKey == true, "linking an existing key file adds the recovery key that was shown")
    check((try? LedgerFolderSync.readKeyring(in: b.dir)!.unwrap(recoveryKey: rk)) != nil, "the shown recovery key really opens the drive")
    info = b.manager.inspectFolder(b.drive)
    check(info.hasRecovery, "a folder that has a recovery key is reported, so the screen can skip that step")

    // 3. The key file survives a lost or damaged main file, and sync never mints a new key.
    let main = b.dir.appendingPathComponent(LedgerFolderSync.keyringFileName)
    check(files(in: b.dir).contains(LedgerFolderSync.keyringBackupName), "a backup of the key file is kept")
    try FileManager.default.removeItem(at: main)
    check((try? LedgerFolderSync.readKeyring(in: b.dir)) != nil, "a missing key file is read from the backup")
    await b.manager.syncNow()
    check(b.manager.state == .connected, "sync still works from the backup")
    try Data("garbage".utf8).write(to: main)
    check((try? LedgerFolderSync.readKeyring(in: b.dir)) != nil, "a damaged key file is read from the backup")
    try FileManager.default.removeItem(at: main)
    try FileManager.default.removeItem(at: b.dir.appendingPathComponent(LedgerFolderSync.keyringBackupName))
    let before = files(in: b.dir)
    let fresh = try await makeLinked(recovery: nil, link: false)
    defer { try? FileManager.default.removeItem(at: fresh.drive) }
    b.manager.sessionStarted(password: "password123")
    await b.manager.syncNow()
    check(!files(in: b.dir).contains(LedgerFolderSync.keyringFileName) && files(in: b.dir).count <= before.count + 1,
          "a missing key file is reported, not replaced by a new key")
    if case .error = b.manager.state { check(true, "the missing key file shows as a problem") } else { check(false, "the missing key file shows as a problem") }

    // 4. A failed key re-wrap is remembered and retried.
    let c = try await makeLinked(recovery: FolderKeyring.makeRecoveryKey())
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: c.dir.path)
        try? FileManager.default.removeItem(at: c.drive)
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: c.dir.path)
    await c.manager.passwordChanged(to: "Newpass12!?")
    check(c.manager.locations.record(for: c.profileID)?.keyringStale == true, "a failed re-wrap is remembered on disk")
    check(c.manager.statusDetail.contains("old password"), "the status explains that the drive's key is outdated")
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: c.dir.path)
    await c.manager.syncNow()
    check(c.manager.locations.record(for: c.profileID)?.keyringStale == nil, "the re-wrap is retried and cleared once the drive is writable")
    check((try? LedgerFolderSync.readKeyring(in: c.dir)!.unwrap(password: "Newpass12!?")) != nil, "the drive key now opens with the new password")

    // 5. A failed restore leaves nothing behind and can be retried.
    let src = try await makeLinked(recovery: nil)
    defer { try? FileManager.default.removeItem(at: src.drive) }
    let backups = files(in: src.dir).filter { $0.hasSuffix(".ledgerbackup") }
    var originals: [String: Data] = [:]
    for name in backups {
        let url = src.dir.appendingPathComponent(name)
        originals[name] = try Data(contentsOf: url)
        try Data("damaged".utf8).write(to: url)
    }
    let target = try LedgerModelContainer.makeInMemoryContainer()
    let targetAuth = AuthManager()
    targetAuth.modelContext = target.mainContext
    let targetStore = LedgerStore()
    targetStore.configure(modelContext: target.mainContext, auth: targetAuth)
    let targetManager = DataLocationManager(locations: DataLocationStore(defaults: freshDefaults()))
    targetManager.attach(store: targetStore)
    let failed = await targetManager.openDrive(root: src.drive, secret: "password123", username: nil)
    check(!failed, "a restore with unreadable data fails")
    check((try target.mainContext.fetch(FetchDescriptor<ProfileModel>())).isEmpty, "a failed restore leaves no empty profile behind")
    for (name, data) in originals { try data.write(to: src.dir.appendingPathComponent(name)) }
    let retried = await targetManager.openDrive(root: src.drive, secret: "password123", username: nil)
    check(retried, "the restore can simply be tried again")
    let restored = try target.mainContext.fetch(FetchDescriptor<ProfileModel>())
    check(restored.count == 1, "exactly one profile exists after the retry")
}

@MainActor
private func passwordlessTest() async throws {
    let container = try LedgerModelContainer.makeInMemoryContainer()
    let auth = AuthManager()
    auth.modelContext = container.mainContext
    _ = try await auth.createProfile(fullName: "No Pass", username: "nopass", password: "")
    let store = LedgerStore()
    store.configure(modelContext: container.mainContext, auth: auth)
    await store.startup()
    let manager = DataLocationManager(locations: DataLocationStore(defaults: freshDefaults()))
    manager.attach(store: store)
    manager.sessionStarted(password: "")
    let drive = try tempDirectory()
    defer { try? FileManager.default.removeItem(at: drive) }
    let ok = await manager.setLocation(drive, recoveryKey: nil)
    check(!ok && manager.state == .notConfigured && files(in: drive).isEmpty,
          "a profile without a password cannot use a drive, and nothing is written")
}

// MARK: - Medium / low review fixes

@MainActor
private func mediumLowTests() async throws {
    // Equal timestamps: both devices pick the same row, whichever way they merge.
    var rowA = accountRow(id: "tie", name: "Alpha"); rowA["updatedAt"] = "2026-03-01T10:00:00Z"
    var rowB = accountRow(id: "tie", name: "Beta"); rowB["updatedAt"] = "2026-03-01T10:00:00Z"
    func state(_ row: [String: Any]) -> [String: [[String: Any]]] {
        var all: [String: [[String: Any]]] = [:]
        for table in LedgerSchema.tables { all[table] = [] }
        all["accounts"] = [row]
        return all
    }
    let one = try LedgerSnapshot.merge(existing: state(rowA), incoming: state(rowB))
    let two = try LedgerSnapshot.merge(existing: state(rowB), incoming: state(rowA))
    check((one.tables["accounts"]?.first?["name"] as? String) == (two.tables["accounts"]?.first?["name"] as? String),
          "equal-timestamp conflicts resolve the same way on both devices")

    // A key file copied in from another profile is not used.
    let linked = try await makeLinked(recovery: nil)
    defer { try? FileManager.default.removeItem(at: linked.drive) }
    let foreign = linked.drive.appendingPathComponent("OfflineLedger Data/other-profile", isDirectory: true)
    try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: linked.dir.appendingPathComponent("keyring.json"),
                                     to: foreign.appendingPathComponent("keyring.json"))
    var refused = false
    do { _ = try LedgerFolderSync.readKeyring(in: foreign) } catch { refused = true }
    check(refused, "a key file that belongs to another profile is refused")

    // Stored link records survive missing or extra fields.
    let json = #"{"bookmarkData":"AQID","displayPath":"/Volumes/X","futureField":42}"#
    let decoded = try? JSONDecoder().decode(DataLocationRecord.self, from: Data(json.utf8))
    check(decoded?.displayPath == "/Volumes/X" && decoded?.seenHashes.isEmpty == true,
          "a stored link with missing and unknown fields still loads")

    // Key wrappers: new ones use more iterations, older ones still open.
    let dataKey = LedgerCrypto.makeDataKey()
    let fresh = try LedgerCrypto.wrapDataKey(dataKey, password: "pw-for-test", profileId: "p1")
    check(fresh["iterations"] == "600000" && (try? LedgerCrypto.unwrapDataKey(fresh, password: "pw-for-test")) != nil,
          "new key wrappers use 600000 iterations and open")
    let salt = Data((0..<16).map { UInt8($0) })
    let legacyKEK = try LedgerCrypto.deriveKEK(password: "pw-for-test", salt: salt, iterations: 310_000)
    let sealed = try AES.GCM.seal(dataKey.rawBytes, using: legacyKEK, authenticating: Data("p1".utf8))
    let legacy: [String: String] = [
        "version": "1", "profileId": "p1", "iterations": "310000", "salt": salt.base64EncodedString(),
        "nonce": sealed.nonce.data.base64EncodedString(),
        "ciphertext": (sealed.ciphertext + sealed.tag).base64EncodedString(),
    ]
    check((try? LedgerCrypto.unwrapDataKey(legacy, password: "pw-for-test"))?.rawBytes == dataKey.rawBytes,
          "key wrappers written with 310000 iterations still open")

    // Changing a password applies the same rules as creating one.
    do {
        try await linked.auth.changePassword(current: "password123", new: "weak", enforcePolicy: true)
        check(false, "a weak new password is refused")
    } catch { check(true, "a weak new password is refused when changing the password") }
    do {
        try await linked.auth.changePassword(current: "password123", new: "Good#Pass_12\u{21}9", enforcePolicy: true)
        check(true, "a password that meets the rules is accepted when changing")
    } catch { check(false, "a valid new password is accepted: \(error)") }
    await linked.manager.passwordChanged(to: "Good#Pass_12\u{21}9")

    // Two overlapping sync requests both finish, and the drive holds the latest data.
    await linked.store.upsert(.accounts, record: accountRow(id: "late", name: "Late Account"))
    async let first: Void = linked.manager.runSync(scan: false)
    async let second: Void = linked.manager.runSync(scan: false)
    _ = await (first, second)
    check(linked.manager.state == .connected && !linked.manager.hasUnsavedChanges,
          "overlapping sync requests both wait for the save and finish")

    // Another device with the same device ID is detected and given a new one.
    let before = linked.manager.locations.deviceID
    let manifestURL = linked.dir.appendingPathComponent(LedgerFolderSync.manifestName(deviceID: before))
    var text = try String(contentsOf: manifestURL, encoding: .utf8)
    if let range = text.range(of: #""sha256" : "[0-9a-f]+""#, options: .regularExpression) {
        text.replaceSubrange(range, with: #""sha256" : "deadbeef""#)
    }
    try text.write(to: manifestURL, atomically: true, encoding: .utf8)
    await linked.manager.runSync(scan: true)
    check(linked.manager.locations.deviceID != before,
          "a duplicate device ID is replaced so devices stop overwriting each other")
}

@main
struct DataLocationTests {
    @MainActor
    static func main() async {
        do {
            try formatTests()
            try await policyTests()
            try keyringTests()
            try engineTests()
            try storeTests()
            try await managerTests()
            try await restoreTest()
            try await reviewFixTests()
            try await passwordlessTest()
            try await mediumLowTests()
        } catch {
            failures += 1
            print("FAIL: data location tests threw \(error)")
        }
        print(failures == 0 ? "ALL DATA LOCATION TESTS PASSED" : "\(failures) FAILURE(S)")
        if failures > 0 { exit(1) }
    }
}
