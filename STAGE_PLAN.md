# OfflineLedger — Complete Product Plan (All Stages)

**Repo:** `https://github.com/prabhudattagrawal/OfflineLedger`
**Bundle ID:** `com.malhuwan.offlineledger`
**Current release:** 1.4.9 (build 35)
**Last committed milestone:** 1.4.9 build 35, tag `v1.4.9`
**Next milestone:** 1.5.0 final release preparation
**Platform:** macOS 26.0 and iOS 26.0 native SwiftUI apps
**Detailed working state:** see `AGENT_HANDOFF.md`

---

## Stage 1 — macOS App (COMPLETED)

### 1.0.0 — 2026-09-06: Initial public baseline
- Dockerized local web app on Mac, browser at `https://localhost:4173`
- Profile sign-in by name only, no password
- Income and expense entries with a date

### 1.0.1 — 2026-09-13
- Edit and delete existing entries
- Monthly dashboard totals: income, expenses, net
- Configurable preferred currency

### 1.0.2 — 2026-09-29
- Categories
- Accounts

### 1.0.3 — 2026-10-06
- Transfers
- Derived account balances
- Activity search and filters

### 1.0.4 — 2026-10-13
- Sorting and pagination
- Per-account running balances
- CSV export
- Monthly and category reports

### 1.0.5 — 2026-10-20
- Dark mode

### 1.1.0 — 2026-10-27: Native SwiftUI app
- Native macOS SwiftUI app replacing Docker web app
- Private stdin/stdout IPC bridge to Python data engine
- Native profile sign-in and creation
- Encrypted Parquet storage
- Overview dashboard, activity workflows
- Parquet/Zip import and export
- App icon, accent color, branding

### 1.1.1 — 2026-11-06
- Optional profile passwords
- Encrypted snapshots

### 1.1.2 — 2026-11-17
- Budgets
- Recurring schedules
- Category priority rules

### 1.1.3 — 2026-11-28
- Loans and EMIs
- Investments
- Refunds and adjustments
- Maintenance backups

### 1.2.0 — 2026-12-02: Receipt OCR (Apple Vision)
- Receipt OCR via Apple Vision `VNRecognizeTextRequest`
- Automatic Tesseract fallback
- Receipt category suggestion
- Engine refactor to `ledger_engine.py`
- Receipt capture UI

### 1.2.1 — 2026-12-05
- Receipt retry UX
- Currency marker detection

### 1.2.3 — 2026-12-07: Rebrand + About
- OfflineLedger rebrand
- About panel rework
- Changelog

### 1.3.0 — 2026-12-17: Receipt scanning upgrade
- Apple Vision `RecognizeDocumentsRequest` (replaced legacy VN fallback)
- Foundation Models suggestions for missing fields only (never overwrite OCR)
- Embedded PDF text layer before OCR
- Manual Tesseract retry only (automatic retry removed)
- `VERSION` centralization (marketing version + build number)
- Receipt edge-case tests
- Receipt support module split (`Sources/ReceiptSupport.swift`)
- Minimum macOS raised to 26.0
- About panel reads version/build from bundle; product name `OfflineLedger`

### 1.4.0 — 2026-12-18: iCloud Drive primary storage
- iCloud Drive as primary storage (`~/Library/Mobile Documents/com~apple~CloudDocs/Ledger/Data`)
- Password-protected encryption key wrapping for cross-device unlock
- Cross-device profile unlock via same username + password
- Local encrypted daily backups (`~/Library/Application Support/Ledger/Backups/`)
- Legacy local data migration (copies old local Data to iCloud Drive, keeps original)
- Profile password share UI
- iCloud storage status UI

**Git:** tag `v1.4.0`, GitHub Release "OfflineLedger 1.4.0", commit `cf9d9bd`

---

## Stage 2 — iOS Application (MILESTONES M1–M8, VERSIONS 1.4.1–1.4.8, FINAL 1.5.0)

### Goals
- Bring OfflineLedger to iPhone 17 Pro (iOS 26)
- Full feature parity with macOS app
- Shared bundle ID `com.malhuwan.offlineledger`
- SwiftData-native storage on both Mac and iPhone (replaces Python/Parquet engine)
- CloudKit sync via Apple's `NSPersistentCloudKitContainer`
- Start fresh (no migration from legacy Parquet data)

### Milestone mapping

| Milestone | Version | Focus | Status |
|---|---|---|---|
| M1 | 1.4.1 | SwiftData native storage + CryptoKit encryption layer + shared bundle ID | Complete |
| M2 | 1.4.2 | CloudKit sync container code | Replaced by SwiftData sync in 1.4.9 |
| M3 | 1.4.3 | iOS sign-in / create profile + auth | Complete |
| M4 | 1.4.4 | iOS SwiftUI core UI | Complete |
| M5 | 1.4.5 | iOS receipt scan camera + Vision | Complete |
| M6 | 1.4.6 | Foundation Models iOS field fill | Complete |
| M7 | 1.4.7 | Mac SwiftData migration + iOS settings export/import | Complete, commit `d7de0bd` |
| M8 | 1.4.8 | Integration hardening, tests, snapshot/merge fixes, build polish | Code and local tests complete; reviewer re-run and physical iPhone install pending |
| iCloud sync | 1.4.9 | CloudKit sync in team-signed builds | Code complete; untested with real iCloud |
| Final | 1.5.0 | Release commit | Planned |

### iOS Platform Setup (pre-M6, before building for iPhone)

Before M6 can build for iPhone, the following must be done:

1. **Add iOS target** to `LedgerNative.xcodeproj` — new `PBXNativeTarget` with iOS 26 deployment target, same bundle ID `com.malhuwan.offlineledger`
2. **Add iOS Info.plist** — `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `UIRequiredDeviceCapabilities`
3. **Add conditional compilation guards** — wrap platform-specific code:
   - `ReceiptCameraView.swift` → `#if os(iOS)` only
   - `LedgerNativeApp.swift` About panel → `#if os(macOS)` only
   - Shared SwiftData/CloudKit/Auth → both platforms (no guard needed)
4. **Add iOS app entry point** — separate `App` struct for iOS target using `UIApplication` lifecycle
5. **Update `build-app.sh`** — build both macOS and iOS targets, sign both

### 1.4.1 — M1: SwiftData native storage + CryptoKit + shared bundle ID
- SwiftData `@Model` classes for all tables (Transaction, Account, Category, CategoryRule, Budget, Emi, Investment, Recurring, Profile)
- CryptoKit encryption layer: data key, AES-GCM envelope `LEDGER-ENC-1`, PBKDF2 (310k iterations) key wrapping
- Shared bundle ID `com.malhuwan.offlineledger` across Mac and iOS targets
- Local encrypted snapshots in app container

### 1.4.2 — M2: CloudKit sync container
- Apple `NSPersistentCloudKitContainer` private database
- Container `iCloud.com.malhuwan.offlineledger` shared with Mac
- Generation-based conflict resolution (last-write-wins, old generations preserved)

### 1.4.3 — M3: iOS sign-in / create profile + auth
- Profile create and sign-in UI
- Username validation (2–20 chars, alphanumeric + `_ -`)
- Password optional, ≥8 chars if set
- PBKDF2 password hash, key wrapper upload/download to CloudKit
- 12-hour session timeout, 5-failure / 15-min lockout

### 1.4.4 — M4: iOS SwiftUI core UI
- Overview dashboard, activity list, accounts, categories, budgets, EMIs, investments
- Settings screen with encrypted format, iCloud/CloudKit status, profile password
- Dark/light/system appearance

### 1.4.5 — M5: iOS receipt scan camera + Vision
- `AVCaptureSession` + iPhone 17 Pro 48 MP camera
- Vision `RecognizeDocumentsRequest` on captured photo
- Auto-crop / perspective correction
- Manual retake when Vision misses amount

### 1.4.6 — M6: Foundation Models iOS field fill
- On-device Foundation Models for missing merchant/date/amount/description
- Fill-only rule: OCR values never overwritten
- Receipt field parser integration

### 1.4.7 — M7: Mac SwiftData migration + iOS settings export/import
- Mac `LedgerStore.swift` migrated from Python native-bridge to SwiftData + CryptoKit
- Remove Python runtime from `build-app.sh`
- iOS export/import encrypted snapshots
- Backup status and CloudKit health UI
- Completed in commit `d7de0bd`; version remained 1.4.7 build 33

### 1.4.8 — M8: Final integration testing and hardening
- End-to-end Mac ↔ iPhone snapshot exchange validation using independent stores
- Receipt scan full flow remains device-dependent and needs physical iPhone testing
- Performance and stability checks on the target iPhone remain pending
- Bug fixes and polish from the M7 reviewer pass
- Decimal-string snapshot money, tombstone preservation, profile-mismatch
  confirmation, natural-key merge rules, async PBKDF2, persistent lockout,
  atomic app installation, expanded tests, and documentation

### iCloud sync
- Data preparation: done. Models follow CloudKit's rules, duplicates are combined, and every table keeps deletions.
- Sync code: done in 1.4.9. It runs only in builds made with `OL_TEAM_ID`.
- Not done: a signed build and a test with two real devices. Both need a paid Apple Developer membership and a team ID.
- Remaining steps are in `AGENT_HANDOFF.md` section 5c.

### 1.5.0 — Final release commit
- All M1–M8 complete
- Tag `v1.5.0`, GitHub Release "OfflineLedger 1.5.0"
- Working tree clean

---

## Architecture Decisions (Stage 2)

| Decision | Value |
|---|---|
| Data layer | SwiftData (both Mac and iPhone) |
| Sync | SwiftData with a private CloudKit database in team-signed builds; encrypted snapshots otherwise |
| CloudKit code | `LedgerCloudSync.swift`; `CloudKitSync.swift` supplies only the container ID, its record mapping is unused |
| Bundle ID | Shared `com.malhuwan.offlineledger` |
| Encryption | CryptoKit AES-256-GCM; PBKDF2-SHA256 310,000 iterations for snapshot passphrase derivation |
| Storage format | SwiftData-native + encrypted `.ledgerbackup` snapshots |
| Migration | Start fresh for SwiftData; no legacy Parquet import tool |
| Mac target | SwiftUI + SwiftData, macOS 26 |
| iPhone target | SwiftUI + SwiftData, iOS 26 |
| App targets | Dual targets in one Xcode project, shared code with `#if os(macOS)` / `#if os(iOS)` guards |
| Platform-specific code | Receipt camera (iOS only), About panel/AppKit (macOS only), shared SwiftData/Auth (both) |

---

## Cross-Platform Security Model (current)

- Profile password, when set, is hashed locally with PBKDF2-SHA256 (310,000 iterations); the password itself is never stored.
- Profiles and ledger rows are stored in the local SwiftData store on each device.
- Encrypted snapshots use a separate passphrase → PBKDF2-SHA256 (310,000 iterations) → AES-256-GCM.
- Snapshot passphrases are never stored and cannot be recovered.
- A passwordless profile can be opened by anyone with access to that device.
- In sync builds, profiles (with password hashes) and rows are stored in the user's private CloudKit database. They are not encrypted with the profile password.
- Without sync, use encrypted snapshot export/import to move data.
- Cross-profile snapshot imports require explicit user confirmation and merge categories by natural key rather than overwriting target rows.

---

## Constraints (carried forward)

- No localhost server or `URLSession` in the native app; IPC only
- Ad-hoc code signing by default; team signing only through `OL_TEAM_ID`; no Developer ID or notarization
- Bundle identifier stays `com.malhuwan.offlineledger`
- Public repo must not contain the forbidden company phrase; the bundle ID is the only allowed "malhuwan" string
- README, LICENSE, and `.gitignore` edited only when necessary
- User data under `~/Library/Application Support/Ledger` must never be deleted without a backup and explicit request
- Recurring schedules are not expenses; a due entry must be posted explicitly
- Only the `test` profile may be mutated during testing

---

## AI Agents

| Agent | Provider | Role |
|---|---|---|
| Nemotron 3.5 Super VL 120B A12B | NVIDIA | Planning, Swift/SwiftUI implementation, Python data engine, receipt OCR/AI, build/release |
| Kimi K3.1 | Moonshot AI | Planning, iOS/SwiftUI implementation, SwiftData/CloudKit architecture, receipt scan, testing |
