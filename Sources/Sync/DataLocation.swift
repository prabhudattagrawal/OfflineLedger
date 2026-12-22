import CryptoKit
import Foundation
import Security

// MARK: - Saved location (per profile, per device)

/// What this device remembers about one profile's data folder. It lives in
/// UserDefaults on this device only: a bookmark is not valid on another device,
/// so it never goes into the ledger data or onto the drive.
struct DataLocationRecord: Codable, Equatable {
    var bookmarkData: Data
    var displayPath: String
    var volumeUUID: String?
    var volumeName: String?
    var lastScan: Date?
    var lastError: String?
    /// Device ID -> sha256 of the newest snapshot from that device already merged here.
    var seenHashes: [String: String] = [:]
    var hasRecoveryKey = false
    /// The drive's key file still uses an older password; retried when the drive is reachable.
    var keyringStale: Bool?
    /// sha256 of the newest snapshot this device wrote; a different one under our name means another device shares our ID.
    var lastWrittenHash: String?

    init(bookmarkData: Data, displayPath: String, volumeUUID: String? = nil, volumeName: String? = nil,
         lastScan: Date? = nil, lastError: String? = nil, seenHashes: [String: String] = [:],
         hasRecoveryKey: Bool = false, keyringStale: Bool? = nil, lastWrittenHash: String? = nil) {
        self.bookmarkData = bookmarkData; self.displayPath = displayPath
        self.volumeUUID = volumeUUID; self.volumeName = volumeName
        self.lastScan = lastScan; self.lastError = lastError; self.seenHashes = seenHashes
        self.hasRecoveryKey = hasRecoveryKey; self.keyringStale = keyringStale
        self.lastWrittenHash = lastWrittenHash
    }

    /// Tolerant decoding: a field added or missing in another version must not
    /// make the stored link disappear.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bookmarkData = try c.decode(Data.self, forKey: .bookmarkData)
        displayPath = (try? c.decode(String.self, forKey: .displayPath)) ?? ""
        volumeUUID = try? c.decodeIfPresent(String.self, forKey: .volumeUUID)
        volumeName = try? c.decodeIfPresent(String.self, forKey: .volumeName)
        lastScan = try? c.decodeIfPresent(Date.self, forKey: .lastScan)
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
        seenHashes = (try? c.decodeIfPresent([String: String].self, forKey: .seenHashes)) ?? [:]
        hasRecoveryKey = (try? c.decodeIfPresent(Bool.self, forKey: .hasRecoveryKey)) ?? false
        keyringStale = try? c.decodeIfPresent(Bool.self, forKey: .keyringStale)
        lastWrittenHash = try? c.decodeIfPresent(String.self, forKey: .lastWrittenHash)
    }
}

final class DataLocationStore {
    private let defaults: UserDefaults
    private let prefix = "ledger.dataLocation."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func record(for profileID: String) -> DataLocationRecord? {
        guard let data = defaults.data(forKey: prefix + profileID) else { return nil }
        return try? JSONDecoder().decode(DataLocationRecord.self, from: data)
    }

    func save(_ record: DataLocationRecord, for profileID: String) {
        if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: prefix + profileID)
        }
    }

    func remove(for profileID: String) {
        defaults.removeObject(forKey: prefix + profileID)
    }

    /// A copied app data folder or restored backup can give two devices one ID; this gives this one a fresh ID.
    @discardableResult
    func regenerateDeviceID() -> String {
        let created = UUID().uuidString
        defaults.set(created, forKey: "ledger.deviceID")
        return created
    }

    /// Random per install. Names this device's files so devices never overwrite each other.
    var deviceID: String {
        if let existing = defaults.string(forKey: "ledger.deviceID"), !existing.isEmpty { return existing }
        let created = UUID().uuidString
        defaults.set(created, forKey: "ledger.deviceID")
        return created
    }
}

// MARK: - Bookmarks and volume identity

enum DataLocationBookmark {
    struct VolumeInfo: Equatable {
        var uuid: String?
        var name: String?
    }

    static func make(for url: URL) throws -> Data {
        #if os(macOS)
        return try url.bookmarkData(options: .withSecurityScope,
                                    includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
    }

    /// Returns nil when the bookmark cannot be resolved (for example, the drive is not mounted).
    static func resolve(_ data: Data) -> (url: URL, stale: Bool)? {
        var stale = false
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI, .withoutMounting]
        #else
        let options: URL.BookmarkResolutionOptions = [.withoutUI]
        #endif
        guard let url = try? URL(resolvingBookmarkData: data, options: options,
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        return (url, stale)
    }

    /// Runs `body` with access to the folder and always balances start/stop.
    static func withAccess<T>(_ url: URL, _ body: () throws -> T) rethrows -> T {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        return try body()
    }

    static func volumeInfo(of url: URL) -> VolumeInfo {
        let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeNameKey])
        return VolumeInfo(uuid: values?.volumeUUIDString, name: values?.volumeName)
    }

    /// File system name as the OS reports it ("apfs", "hfs", "exfat", "msdos", "ntfs"…).
    static func fileSystemName(of url: URL) -> String? {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return nil }
        return withUnsafePointer(to: &info.f_fstypename) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
    }

    /// Only Apple-formatted storage is accepted: APFS and Mac OS Extended.
    static let allowedFileSystems: Set<String> = ["apfs", "hfs"]

    static func formatProblem(forFileSystem name: String?) -> String? {
        guard let name else {
            return "OfflineLedger could not tell how this drive is formatted, so it will not use it. Use an Apple-formatted drive (APFS or Mac OS Extended)."
        }
        if allowedFileSystems.contains(name.lowercased()) { return nil }
        let pretty = ["msdos": "FAT32", "exfat": "exFAT", "ntfs": "NTFS", "udf": "UDF"][name.lowercased()] ?? name
        return "This drive is formatted as \(pretty). OfflineLedger only uses Apple-formatted drives (APFS or Mac OS Extended) for external storage. Reformat it on a Mac in Disk Utility (this erases the drive) or choose another one."
    }

    static func formatProblem(for url: URL) -> String? {
        formatProblem(forFileSystem: fileSystemName(of: url))
    }

    static func isReachableDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

// MARK: - Keyring (folder key wrapped by password and optional recovery key)

enum FolderKeyringError: LocalizedError, Equatable {
    case wrongSecret
    case invalidFile
    case noRecoveryKey
    case emptyPassword

    var errorDescription: String? {
        switch self {
        case .emptyPassword: return "The drive's key cannot be protected by an empty password."
        case .wrongSecret: return "The password or recovery key does not unlock this data folder."
        case .invalidFile: return "The data folder's key file is not readable."
        case .noRecoveryKey: return "This data folder has no recovery key yet."
        }
    }
}

struct FolderKeyring: Codable, Equatable {
    var schemaVersion = 1
    var profileID: String
    var password: [String: String]
    var recovery: [String: String]?

    static func create(folderKey: SymmetricKey, profileID: String, password: String,
                       recoveryKey: String?) throws -> FolderKeyring {
        guard !password.isEmpty else { throw FolderKeyringError.emptyPassword }
        return FolderKeyring(
            profileID: profileID,
            password: try LedgerCrypto.wrapDataKey(folderKey, password: password, profileId: profileID),
            recovery: try recoveryKey.map {
                try LedgerCrypto.wrapDataKey(folderKey, password: normalizeRecoveryKey($0), profileId: profileID)
            }
        )
    }

    func unwrap(password secret: String) throws -> SymmetricKey {
        guard password["profileId"] == profileID else { throw FolderKeyringError.invalidFile }
        do {
            return try LedgerCrypto.unwrapDataKey(password, password: secret)
        } catch {
            throw FolderKeyringError.wrongSecret
        }
    }

    func unwrap(recoveryKey: String) throws -> SymmetricKey {
        guard let recovery else { throw FolderKeyringError.noRecoveryKey }
        guard recovery["profileId"] == profileID else { throw FolderKeyringError.invalidFile }
        do {
            return try LedgerCrypto.unwrapDataKey(recovery, password: Self.normalizeRecoveryKey(recoveryKey))
        } catch {
            throw FolderKeyringError.wrongSecret
        }
    }

    /// Tries the secret as a password first, then as a recovery key.
    func unwrapAny(_ secret: String) throws -> SymmetricKey {
        if let key = try? unwrap(password: secret) { return key }
        if recovery != nil, let key = try? unwrap(recoveryKey: secret) { return key }
        throw FolderKeyringError.wrongSecret
    }

    func rewrapping(folderKey: SymmetricKey, password newPassword: String) throws -> FolderKeyring {
        guard !newPassword.isEmpty else { throw FolderKeyringError.emptyPassword }
        var copy = self
        copy.password = try LedgerCrypto.wrapDataKey(folderKey, password: newPassword, profileId: profileID)
        return copy
    }

    func addingRecovery(folderKey: SymmetricKey, recoveryKey: String) throws -> FolderKeyring {
        guard !Self.normalizeRecoveryKey(recoveryKey).isEmpty else { throw FolderKeyringError.emptyPassword }
        var copy = self
        copy.recovery = try LedgerCrypto.wrapDataKey(
            folderKey, password: Self.normalizeRecoveryKey(recoveryKey), profileId: profileID
        )
        return copy
    }

    // Recovery keys are 20 characters from an alphabet without look-alikes.
    // That is 100 random bits, shown in groups of four.
    private static let recoveryAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    static func makeRecoveryKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let characters = bytes.map { recoveryAlphabet[Int($0) % recoveryAlphabet.count] }
        return stride(from: 0, to: 20, by: 4)
            .map { String(characters[$0..<$0 + 4]) }
            .joined(separator: "-")
    }

    static func normalizeRecoveryKey(_ value: String) -> String {
        value.uppercased().filter { !$0.isWhitespace && $0 != "-" }
    }

    /// The folder key doubles as the passphrase of every snapshot file in the folder.
    static func snapshotPassphrase(for key: SymmetricKey) -> String {
        key.rawBytes.base64EncodedString()
    }
}

// MARK: - Folder engine

/// Reads and writes the encrypted files in `OfflineLedger Data/<profileID>/`.
/// Everything here works on plain URLs; the caller opens the folder's
/// security scope and checks that the right drive is mounted first.
enum LedgerFolderSync {
    static let folderName = "OfflineLedger Data"
    static let schemaVersion = 1
    static let keepSnapshotsPerDevice = 5
    static let keyringFileName = "keyring.json"

    struct Manifest: Codable, Equatable {
        var schemaVersion: Int
        var deviceID: String
        var file: String
        var createdAt: Date
        var sha256: String
    }

    static func dataDirectory(root: URL, profileID: String) -> URL {
        root.appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(profileID, isDirectory: true)
    }

    static func ensureDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        harden(directory)
        if directory.deletingLastPathComponent().lastPathComponent == folderName {
            harden(directory.deletingLastPathComponent())
        }
    }

    /// Best-effort tidiness, not security: hides the folder from Finder and
    /// limits it to the owner where the drive format has permissions. FAT and
    /// exFAT ignore the permissions; anyone can undo any of this. The
    /// encryption is what protects the data.
    static func harden(_ url: URL, isDirectory: Bool = true) {
        var target = url
        if isDirectory {
            var values = URLResourceValues()
            values.isHidden = true
            try? target.setResourceValues(values)
        }
        try? FileManager.default.setAttributes(
            [.posixPermissions: isDirectory ? 0o700 : 0o600], ofItemAtPath: url.path
        )
    }

    // MARK: Keyring

    static let keyringBackupName = "keyring.json.bak"

    private static func decodeKeyring(at url: URL) -> FolderKeyring? {
        guard let data = try? Data(contentsOf: url),
              let keyring = try? JSONDecoder().decode(FolderKeyring.self, from: data),
              keyring.schemaVersion == 1 else { return nil }
        return keyring
    }

    /// Reads `keyring.json`, or its backup if the main file is missing or damaged.
    static func readKeyring(in directory: URL) throws -> FolderKeyring? {
        // A keyring copied in from another profile's folder must not be used.
        func belongs(_ keyring: FolderKeyring?) -> FolderKeyring? {
            guard let keyring, keyring.profileID == directory.lastPathComponent else { return nil }
            return keyring
        }
        let main = directory.appendingPathComponent(keyringFileName)
        let backup = directory.appendingPathComponent(keyringBackupName)
        let mainExists = FileManager.default.fileExists(atPath: main.path)
        let backupExists = FileManager.default.fileExists(atPath: backup.path)
        if mainExists, let keyring = belongs(decodeKeyring(at: main)) { return keyring }
        if backupExists, let keyring = belongs(decodeKeyring(at: backup)) { return keyring }
        if mainExists || backupExists { throw FolderKeyringError.invalidFile }
        return nil
    }

    /// The key file is the one thing that cannot be lost, so a verified copy is
    /// written first and used if the main file is ever missing or damaged.
    static func writeKeyring(_ keyring: FolderKeyring, in directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(keyring)
        let backup = directory.appendingPathComponent(keyringBackupName)
        let main = directory.appendingPathComponent(keyringFileName)
        try atomicWrite(data, to: backup)
        guard decodeKeyring(at: backup) == keyring else { throw CocoaError(.fileWriteUnknown) }
        try atomicWrite(data, to: main)
        guard decodeKeyring(at: main) == keyring else { throw CocoaError(.fileWriteUnknown) }
    }

    // MARK: Snapshots

    static func manifestName(deviceID: String) -> String { "manifest-\(deviceID).json" }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Writes the snapshot (via a `.partial` file), then its manifest, then prunes old snapshots.
    @discardableResult
    static func writeSnapshot(_ data: Data, deviceID: String, in directory: URL,
                              now: Date = .now) throws -> Manifest {
        try ensureDirectory(directory)
        let stamp = ISO8601DateFormatter().string(from: now)
            .replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        let name = "ledger-\(deviceID.prefix(8))-\(stamp)-\(UUID().uuidString.prefix(4)).\(LedgerSnapshot.fileExtension)"
        try atomicWrite(data, to: directory.appendingPathComponent(name))
        let manifest = Manifest(schemaVersion: schemaVersion, deviceID: deviceID, file: name,
                                createdAt: now, sha256: sha256Hex(data))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try atomicWrite(try encoder.encode(manifest),
                        to: directory.appendingPathComponent(manifestName(deviceID: deviceID)))
        prune(deviceID: deviceID, in: directory, keeping: manifest.file)
        return manifest
    }

    static func readManifest(deviceID: String, in directory: URL) -> Manifest? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let raw = try? Data(contentsOf: directory.appendingPathComponent(manifestName(deviceID: deviceID))) else { return nil }
        return try? decoder.decode(Manifest.self, from: raw)
    }

    /// Snapshots from OTHER devices that are intact and not merged yet.
    /// Partial, corrupt or hash-mismatching files are ignored.
    static func newSnapshots(in directory: URL, excludingDevice own: String,
                             seen: [String: String]) -> [(manifest: Manifest, data: Data)] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result: [(Manifest, Data)] = []
        for name in names.sorted() where name.hasPrefix("manifest-") && name.hasSuffix(".json") {
            guard let raw = try? Data(contentsOf: directory.appendingPathComponent(name)),
                  let manifest = try? decoder.decode(Manifest.self, from: raw),
                  manifest.schemaVersion == schemaVersion,
                  manifest.deviceID != own,
                  manifest.file == (manifest.file as NSString).lastPathComponent,
                  seen[manifest.deviceID] != manifest.sha256,
                  let data = try? Data(contentsOf: directory.appendingPathComponent(manifest.file)),
                  sha256Hex(data) == manifest.sha256 else { continue }
            result.append((manifest, data))
        }
        return result
    }

    /// Removes leftovers from interrupted writes.
    static func cleanPartialFiles(in directory: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        // Only leftovers: another device may be writing a partial file right now.
        for name in names where name.hasSuffix(".partial") {
            let url = directory.appendingPathComponent(name)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, Date().timeIntervalSince(modified) < 600 { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func prune(deviceID: String, in directory: URL, keeping current: String) {
        let mine = "ledger-\(deviceID.prefix(8))-"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let files = names.filter { $0.hasPrefix(mine) && $0.hasSuffix(".\(LedgerSnapshot.fileExtension)") }.sorted()
        // Names start with a sortable timestamp, so the last ones are the newest.
        for name in files.dropLast(keepSnapshotsPerDevice) where name != current {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Whole-file writes only: write `<name>.partial`, then move it into place.
    static func atomicWrite(_ data: Data, to url: URL) throws {
        let partial = url.appendingPathExtension("partial")
        try? FileManager.default.removeItem(at: partial)
        try data.write(to: partial)
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: partial)
            } catch {
                // Some drive formats cannot replace in place.
                try FileManager.default.removeItem(at: url)
                try FileManager.default.moveItem(at: partial, to: url)
            }
        } else {
            try FileManager.default.moveItem(at: partial, to: url)
        }
        harden(url, isDirectory: false)
    }
}


// MARK: - Profile record on the drive

/// The profile itself (name, username, password verifier). It is stored only
/// inside `profile.ledgerprofile`, encrypted with the folder key, so the
/// verifier is never readable without first unlocking the key file with the
/// password (slow PBKDF2) or the recovery key.
struct ProfileBackup: Codable, Equatable {
    var schemaVersion = 1
    var id: String
    var fullName: String
    var username: String
    var usernameKey: String
    var createdAt: String
    var passwordHash: String
}

extension LedgerFolderSync {
    static let profileFileName = "profile.ledgerprofile"

    private static func profileAAD(_ profileID: String) -> Data {
        Data("offlineledger-profile-v1:\(profileID)".utf8)
    }

    static func writeProfile(_ profile: ProfileBackup, key: SymmetricKey, in directory: URL) throws {
        let plain = try JSONEncoder().encode(profile)
        let sealed = try LedgerCrypto.encrypt(plain, with: key, aad: profileAAD(profile.id))
        try atomicWrite(sealed, to: directory.appendingPathComponent(profileFileName))
    }

    /// `profileID` is the folder name; the file only opens for that ID.
    static func readProfile(key: SymmetricKey, profileID: String, in directory: URL) throws -> ProfileBackup {
        let data = try Data(contentsOf: directory.appendingPathComponent(profileFileName))
        let plain = try LedgerCrypto.decrypt(data, with: key, aad: profileAAD(profileID))
        let profile = try JSONDecoder().decode(ProfileBackup.self, from: plain)
        guard profile.id == profileID, profile.schemaVersion == 1 else { throw FolderKeyringError.invalidFile }
        return profile
    }

    /// Accepts the drive's top folder, the "OfflineLedger Data" folder, or one profile's folder.
    static func normalizedRoot(_ url: URL) -> URL {
        if FileManager.default.fileExists(atPath: url.appendingPathComponent(keyringFileName).path) {
            return url.deletingLastPathComponent().deletingLastPathComponent()
        }
        if url.lastPathComponent == folderName { return url.deletingLastPathComponent() }
        return url
    }

    /// Profile folders under `root/OfflineLedger Data`.
    static func profileDirectories(root: URL) -> [URL] {
        let base = root.appendingPathComponent(folderName, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        return names.sorted().map { base.appendingPathComponent($0, isDirectory: true) }.filter {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent(keyringFileName).path)
                || FileManager.default.fileExists(atPath: $0.appendingPathComponent(keyringBackupName).path)
        }
    }
}
