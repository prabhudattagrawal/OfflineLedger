# OfflineLedger Agent Handoff

Last updated: 2026-12-18

This document is a dense working handoff for another coding agent. It describes the current repository state, architecture, in-progress M8 changes, verification commands, known limitations, and the next actions. Read this before changing code.

## 1. Project identity

- Product: OfflineLedger, a private local-first personal finance app.
- Repository: `https://github.com/prabhudattagrawal/OfflineLedger`
- License: MIT, copyright Prabhudatt Agrawal.
- Bundle identifier: `com.malhuwan.offlineledger` on macOS and iOS.
- Public repository restriction: never add the forbidden company phrase or an all-rights-reserved notice. The bundle identifier is the only allowed place where that company word appears.
- Current version file: `1.4.9`, build `35`.
- M8 commit: `be007aa Implement M8: integration hardening and reviewer fixes`, followed by `Fix M8 review findings`.
- The previous relevant commit is `d7de0bd Implement M7: SwiftData storage and encrypted snapshots`.
- Do not push unless the user explicitly asks.
- M8 and the review fixes in section 5a are committed and pushed.

## 2. Current product shape

OfflineLedger is a dual-target SwiftUI app:

- macOS target: `LedgerNative`, entry point `Sources/LedgerNativeApp.swift`.
- iOS target: `LedgerNativeiOS`, entry point `Sources/LedgerNativeiOSApp.swift`.
- Shared SwiftData models, validation, snapshot encryption/merge, authentication, and most business logic.
- Platform-specific UI is guarded with `#if os(macOS)` / `#if os(iOS)`.
- Minimum deployment target: macOS 26.0 and iOS 26.0.
- No localhost HTTP server and no URLSession-based ledger backend.
- The legacy Python/Parquet runtime is no longer used by the native app. Legacy Python files remain in the repository history/tree but are not part of the current build.

The app stores data locally with SwiftData at:

```text
~/Library/Application Support/OfflineLedger/LedgerStore.store
```

Ad-hoc builds keep data on the device. Builds made with `OL_TEAM_ID` also sync through CloudKit (section 5d). `Sources/Sync/CloudKitSync.swift` supplies the container ID; its record mapping is unused.

## 3. Important source map

### App entry points and UI

- `Sources/LedgerNativeApp.swift`
  - macOS `App`.
  - Creates the SwiftData container, `AuthManager`, and retained `LedgerStore`.
  - The M8 fix is important: `LedgerStore` is created once, configured, and wrapped in `StateObject`; it is no longer a throwaway default instance.
  - Startup migration failures are surfaced instead of swallowed.
- `Sources/LedgerNativeiOSApp.swift`
  - iOS `App`.
  - Runs startup migration and shows an alert if migration fails.
  - Creates one `LedgerStore`, like the Mac app, and shows `iOSLedgerView` after sign-in.
- `Sources/LedgerViews.swift`
  - macOS root and section layouts, settings, and file-based receipt import.
  - M8 added a profile-mismatch confirmation alert for snapshot import.
  - Stale “unlocks on other Macs” wording was replaced with device-neutral snapshot-passphrase wording.
- `Sources/LedgerInsights.swift`
  - Foundation-only calculations used by both apps: Overview totals, balances, budgets, activity filters, recurring posting, and option labels. Compiled into the test suite.
- `Sources/UI/LedgerSharedViews.swift`
  - SwiftUI used by both apps: `LedgerPage`, Overview cards, entry rows, and `NativeRecordEditor` (decimal money parsing).
- `Sources/UI/iOSViews.swift`
  - iOS settings, encrypted snapshot export/import, change password, links to category rules, budget progress and balances, and data health.
  - M8 added session checks, async KDF calls, and profile-mismatch confirmation.
- `Sources/UI/iOSDashboardView.swift`
  - `iOSLedgerView`: the owner asked for a tab bar with only Overview and Activity plus More; every other section is a link in More.
  - All edits and deletes go through `LedgerStore`, so the soft-delete rules and guards match the Mac app.
- `Sources/UI/CoreViews.swift`
  - Shared money formatting and `ledgerParseDecimal`.
- `Sources/Auth/AuthView.swift`
  - Shared sign-in/create-profile UI.
- `Sources/Receipts/ReceiptCameraView.swift`
  - iOS camera receipt capture and save flow.

### Data and validation

- `Sources/Models/LedgerModels.swift`
  - SwiftData `@Model` classes: profile, transaction, account, category, category rule, budget, EMI, investment, recurring.
  - `LedgerModelContainer` creates the on-disk or in-memory store and seeds default categories.
  - Default-category seeding is marked in `UserDefaults` so migration does not re-seed a profile after the user intentionally deletes all categories.
  - Important M8 fix: `InvestmentModel` persistence property is named `investmentUpdated`, not `updated`. SwiftData’s generated persistence code crashed when saving a property named `updated`. The snapshot JSON key remains `updated` for compatibility.
- `Sources/Models/LedgerRecords.swift`
  - Ledger schema, normalization, integrity validation, value parsing, date helpers, category-rule suggestion, receipt field extraction.
  - Money is normalized to `NSDecimalNumber`.
  - Snapshot payloads encode money as decimal strings; numeric JSON is accepted only as a legacy compatibility path and only for tiny binary-fraction noise.
  - Whole-number parsing stays strictly below `Double(Int.max)` so `Int(...)` cannot trap.
  - Category rules support `contains`, `startsWith`, and validated `regex`.
- `Sources/Models/LedgerReconciler.swift`
  - Pure function that repairs one profile's rows after data from two devices is combined (section 5c).
- `Sources/Models/LedgerDataService.swift`
  - SwiftData bridge: load tables, export/import snapshots, persist diffs, legacy migration.
  - `loadTables` includes tombstones from every table so snapshots and merges do not lose deletion state.
  - `persist` wraps the whole diff in rollback protection.
  - Migration assigns legacy empty-`profileID` rows to the oldest profile, seeds default categories once, and repairs legacy uncategorized or wrongly categorized transactions.
  - Row metadata `updatedAt` comes from each model’s `syncUpdatedAt` for all non-transaction tables; transactions use their `updatedAt` string.
- `Sources/LedgerStore.swift`
  - macOS/UI-facing store facade.
  - `rows(_:)` hides tombstones in every table from UI calculations while internal state keeps tombstones.
  - Mutations stamp `updatedAt` only on added or content-changed rows.
  - Export/import use async snapshot APIs so PBKDF2 does not run on the main actor.
  - Snapshot import checks profile identity and can ask the user to confirm a cross-profile import.
- `Sources/Sync/LedgerSnapshot.swift`
  - Encrypted snapshot envelope and deterministic merge.
  - Envelope format: `LEDGER-ENC-1`.
  - Payload format: `offlineledger-snapshot`, version 1, or 2 when a table other than transactions has tombstones. Both can be read.
  - KDF: PBKDF2-SHA256, fixed 310,000 iterations.
  - AES-256-GCM; the sealed ciphertext includes the GCM tag.
  - AAD: `offlineledger-snapshot-v1`.
  - File extension: `.ledgerbackup`.
  - Minimum passphrase length: 8.
  - Decrypt requires the exact fixed iteration count, valid salt size, and a ciphertext longer than the GCM tag.
  - Merge:
    - newer `updatedAt` wins;
    - untimestamped conflicts keep the local row;
    - categories merge by natural key `(type, case-insensitive trimmed name)`;
    - cross-profile category-ID collisions are remapped instead of overwriting target categories;
    - budgets with the same ID merge by timestamp; budgets with different IDs but the same natural key keep the local row;
    - transaction/rule/budget/recurring category references are rewritten after category remapping.
- `Sources/Sync/LedgerCloudSync.swift`
  - Build check, sync state, and reload after imports (section 5d).
- `Sources/Crypto/LedgerCrypto.swift`
  - AES-GCM envelope helpers and bounded PBKDF2.
  - `wrapDataKey`/`unwrapDataKey` and `LedgerKeychain` are currently unused by the app but have tighter validation and are covered by tests.
- `Sources/Sync/CloudKitSync.swift`
  - Dormant CloudKit record mapping code.
  - M8 made record IDs deterministic and profile-scoped using SHA-256 over record type, profile ID, and model ID. Records also carry `profileID` and `modelID`.
  - Only `containerIdentifier` and `container` are used. SwiftData does the syncing.
- `Sources/ReceiptSupport.swift`
  - Receipt parsing, PDF text extraction, OCR support, Foundation Models field-fill helpers.
- `Sources/Auth/AuthManager.swift`
  - Profile creation/sign-in, optional PBKDF2 passwords, 12-hour sessions, 5-failure/15-minute lockout.
  - M8 persists login lockout state in `UserDefaults` so relaunching does not reset it.
  - Profile `createdAt` is now a full ISO-8601 timestamp with fractional seconds.

### Tests and scripts

- `Tests/storage_snapshot_tests.swift`
  - Standalone SwiftData/snapshot/merge/auth/store regression suite.
  - Covers validation, money edge cases, `2^63` bounds, regex rules, tombstones, legacy migration, cross-profile merges, merge ties, envelope tampering, key wrappers, persistent lockout, and a Mac↔iPhone integration flow using two independent in-memory stores.
- `Tests/receipt_edge_tests.swift`
  - Receipt parser/OCR edge-case suite.
- `Tests/run-tests.sh`
  - New executable script that builds and runs both standalone suites.
- `build-app.sh`
  - Builds macOS and iOS product bundles.
  - M8 changed installation to stage, sign, verify, and only then atomically replace an existing app. A failed install leaves the previous app in place.
- `bundle-tesseract.sh`
  - Optional Tesseract bundling helper.

## 4. Snapshot format details

Outer envelope JSON:

```json
{
  "format": "LEDGER-ENC-1",
  "version": 1,
  "kdf": "pbkdf2_sha256",
  "iterations": 310000,
  "salt": "<base64 16 bytes>",
  "ciphertext": "<base64 AES-GCM sealed payload including tag>"
}
```

Inner payload JSON:

```json
{
  "format": "offlineledger-snapshot",
  "version": 1,
  "exportedAt": "<ISO-8601 timestamp>",
  "profileID": "<optional source profile ID>",
  "tables": {
    "transactions": [],
    "accounts": [],
    "categories": [],
    "categoryRules": [],
    "budgets": [],
    "emis": [],
    "investments": [],
    "recurring": []
  }
}
```

Money fields are serialized as decimal strings. This avoids JSON binary-fraction artifacts such as `8.03 -> 8.029999999999999`. Numeric values from older payloads are tolerated only when they differ from a 2-decimal value by sub-micro-unit noise.

The snapshot includes soft-deleted rows from every table as tombstones. Payload version 2 marks tombstones outside transactions, because older builds would show them as normal rows. UI layers hide tombstones, but persistence and merge keep them. This preserves dependencies such as refunds referencing an original expense and transfer fees referencing a transfer.

Cross-profile import behavior:

- If the snapshot has a `profileID` different from the signed-in profile, the service throws `LedgerSnapshotError.profileMismatch`.
- Mac and iOS settings then ask the user to confirm.
- After confirmation, import runs with `allowProfileMismatch: true`.
- Categories are matched by natural key. Colliding IDs from another profile are remapped, and dependent references are rewritten.
- Budgets with the same natural key but different IDs keep the local row. Budgets with the same ID merge by timestamp.

## 5. M8 change set (committed as `be007aa`)

M8 contains the hardening changes on top of `d7de0bd`. Main areas:

1. Mac `StateObject` store wiring fix.
2. Decimal-string money snapshots and tolerant legacy numeric parsing.
3. Soft-delete tombstones preserved through load/export/merge/import.
4. iOS soft-delete dependency guards and EMI balance restoration.
5. Legacy uncategorized/wrong-category transaction migration.
6. Mac editor decimal parsing for amount, decimal, opening balance, adjustment, and investment amount.
7. Profile ordering by parsed creation date, then `syncUpdatedAt`, then ID.
8. Merge tie behavior and natural-key category/budget conflicts.
9. Snapshot `profileID` checks and user confirmation flows.
10. `Int`/`intList` bounds below `Double(Int.max)`.
11. Persist rollback protection.
12. Regex category-rule suggestion support.
13. Async PBKDF2 snapshot APIs and fixed iteration count.
14. Persistent login lockout.
15. CloudKit profile-scoped dormant record IDs.
16. Atomic `build-app.sh` installation.
17. Version bump to 1.4.8/build 34.
18. Removal of unused `NSAllowsLocalNetworking`.
19. Empty CloudKit entitlements file.
20. Expanded standalone tests and `Tests/run-tests.sh`.
21. Documentation updates.

Do not commit or push unless the user asks.

## 5a. Review fixes on top of M8

1. `LedgerStore.dismissProfileMismatchPrompt()` only hides the alert; the buttons confirm or cancel the pending import.
2. `LedgerStore.delete(.transactions)` writes tombstones for the entry and its live transfer fees.
3. `saveRecurringPost(newTransactions:recurring:)` appends only; `postDueRecurring` checks IDs against unfiltered `tables`.
4. `validateIntegrity` skips tombstones (`LedgerStateValidator.isTombstone`): they count toward nothing and may reference deleted records. Field-level normalization still applies. Delete guards count live entries only, and migration does not repair tombstones.
5. `LedgerStore` observes `auth.$currentProfileID` and resets on change; `mutate` and `refreshState` refuse a profile that is not the signed-in one.
6. `InvestmentModel.investmentUpdated` has `@Attribute(originalName: "updated")` and a default value.
7. iOS forms save through `LedgerDataService.insertValidated(...)`; `LedgerDate.supportedRange` and `limitLedgerText` bound the inputs.

## 5b. iPhone parity

1. Both apps use `LedgerStore`, `LedgerInsights.swift`, and `LedgerSharedViews.swift`. Add new calculations and editor fields there, not in one app.
2. iPhone accounts are saved through `LedgerStore`; `LedgerDataService.insertValidated(_:)` now covers only receipt transactions.
3. `LedgerStore.mutate` checks integrity on the result only, so an old invalid row can be corrected or deleted.
4. Still Mac-only: receipts from image or PDF files with a choice of engine (iPhone scans with the camera), and the Save now and Reload buttons (iPhone saves each change at once). The iPhone Overview lists the 10 newest entries of the month and links to Activity.

## 5c. iCloud data preparation

1. Models have no unique attributes, and every property is optional or has a default. A test checks this against the generated Core Data model. Keep it true for new properties.
2. `migrateLocalDataIfNeeded` runs at startup and on `LedgerStore.load()`. It moves rows to the right profile, keeps one copy per (profile, ID), seeds categories, then runs `LedgerStateReconciler`. For copies, the newest wins, then a tombstone, then the larger `generation`.
3. `LedgerStateReconciler` must give the same result on every device, in any order. It merges categories by type and name (a `default-` ID wins, then the smallest ID) and rewrites references, keeps the newest budget per month and category, and restores a deleted account, loan, or category that a live row still uses. Merging does not change `updatedAt` on the rewritten rows, so a newer edit from another device still wins.
4. Every table has `deletedAt`. `LedgerStore.delete` writes a tombstone; validation and delete guards count live rows only.
5. Starter categories are seeded with `syncUpdatedAt` at the epoch, so seeding a second device cannot undo a rename or delete.
6. Profiles with the same username are combined in `AuthManager.signIn`, not at load, and only if the password opens them (or they have none). Combining at load could expose one person's data under another's password. The combined profile stays with `mergedIntoProfileID` set, so rows that arrive later follow it.
7. `InvestmentModel.migratedUpdated` exists only for migration. 1.4.8 stores use the name `investmentUpdated` without a rename hint, and SwiftData puts their value there. Do not remove it or the `originalName` hints.
8. `Tests/fixtures/LedgerStore-1.4.8.store` was written by the `f51c46c` build with invented data. Tests open a copy.

## 5d. iCloud sync (1.4.9)

1. `LedgerCloudSync.isSupportedBuild` decides whether to sync: Info.plist key `LedgerCloudSync` must be `YES`, and on the Mac the process must also have the iCloud entitlement. Never create a `CKContainer` without this check; it stops an app that lacks the entitlement.
2. `OfflineLedger-Sync.xcconfig` sets that key, automatic signing, and the two `OfflineLedger-Sync-*.entitlements` files. Only `OL_TEAM_ID=… ./build-app.sh` uses it. The project file has no signing changes.
3. `makeModelContainer` copies the ledger to `Before iCloud sync` once, opens it with the private database, and falls back to local-only if that fails.
4. `LedgerCloudMonitor` follows `NSPersistentCloudKitContainer` events and the account status, drives the Settings text, and calls `LedgerStore.reloadAfterCloudImport()` one second after imports pause.
5. Imports can be partial. `migrateLocalDataIfNeeded(dataMayBePartial:)` must not give an entry a fallback category because its own has not arrived: that change would sync back and overwrite the right one.
6. If another device combined the signed-in profile, the user is signed out and asked to sign in again.

Still to do: sign with a real team and test two devices; deploy the CloudKit schema to production before distribution (and then switch `aps-environment`); remove very old tombstones; delete the unused mapping in `CloudKitSync.swift`. Known gap: if a deleted account arrives before the deletion of an entry that used it, the account is restored and must be deleted again.

## 6. Verification status

Re-run for 1.4.9 (section 5d) on 2026-12-18: the test script passed with 213 checks; Mac Debug, Mac Release, and iOS simulator Debug builds succeeded. On clean iPhone 17 simulators, the normal build showed sync "Off", and a build with `OfflineLedger-Sync.xcconfig` opened a 1.4.8 ledger with CloudKit on, kept the copy from before sync, and showed "iCloud unavailable" (no iCloud account). A Mac build with `LEDGER_CLOUD_SYNC=YES` but no entitlement ran without sync. No signing identity was available, so signed builds, the signing path in `build-app.sh`, and syncing itself are untested.

Re-run with section 5c on 2026-12-18: the test script passed with 208 checks, three times in a row; Mac Debug, Mac Release, and iOS simulator Debug builds succeeded. The Mac app (isolated home folder) and the iPhone app (clean iPhone 17 simulator) each opened a copy of the 1.4.8 fixture, kept its data, and merged its duplicate category. Signing in on the simulator showed the right totals. Syncing through iCloud itself is untested.

Re-run with section 5b on 2026-12-18: the test script passed with 172 checks; Mac Debug, Mac Release, and iOS simulator Debug builds succeeded; the Mac Debug app launched against an isolated home folder. On a clean iPhone 17 simulator, adding an account, category, category rule, expense, income, transfer, budget, loan, investment, and recurring entry worked, as did posting due entries, editing, deleting, the linked-account guard, search, and month switching. Archive, the Activity filters, and the receipt camera were not tried by hand.


Re-run with the section 5a fixes on 2026-12-18: the test script passed with 160 checks; Mac Debug, Mac Release, and iOS simulator Debug builds succeeded; the app installed over existing data on the iPhone 17 simulator and launched; creating a profile, account, and transaction worked on a clean iPhone 17 simulator; the Mac Debug app launched against an isolated home folder (`CFFIXED_USER_HOME`). The Mac alert and the receipt camera were not clicked through. `build-app.sh` was not re-run.

Completed for M8 on 2026-12-18:

- `./Tests/run-tests.sh` passed all storage/snapshot and receipt tests.
- Mac Debug build passed with `xcodebuild`.
- Mac Release build passed with `xcodebuild`.
- iOS simulator Debug build passed with `xcodebuild` for `iPhone 17`.
- iOS simulator install/launch/terminate/relaunch smoke test passed for bundle
  ID `com.malhuwan.offlineledger`.
- `LEDGER_DESTINATION=/tmp/ol-buildapp-test2 ./build-app.sh` completed with both
  bundles at version 1.4.8/build 34, ad-hoc signatures verified, and no staging
  directories left behind.

The remaining build warnings are project-level headermap style and App Intents
metadata notices, not source compile errors.

Useful commands:

```sh
# Standalone Swift tests
./Tests/run-tests.sh

# macOS Debug
xcodebuild \
  -project LedgerNative.xcodeproj \
  -scheme LedgerNative \
  -configuration Debug \
  -derivedDataPath /tmp/ol-dd \
  build

# macOS Release
xcodebuild \
  -project LedgerNative.xcodeproj \
  -scheme LedgerNative \
  -configuration Release \
  -derivedDataPath /tmp/ol-dd-release \
  build

# iOS simulator
xcodebuild \
  -project LedgerNative.xcodeproj \
  -scheme LedgerNativeiOS \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath /tmp/ol-dd-ios \
  build
```

The Xcode project currently sets `CODE_SIGNING_ALLOWED = NO` for the iOS target and does not wire `CODE_SIGN_ENTITLEMENTS`. Leave that signing behavior as-is unless the user asks for a change.

## 7. Physical iPhone installation status

An ad-hoc or unsigned build is not enough to install on a physical iPhone. The user must provide a real Apple Developer team and connect the device. The intended build command shape is:

```sh
xcodebuild \
  -project LedgerNative.xcodeproj \
  -scheme LedgerNativeiOS \
  -configuration Debug \
  -sdk iphoneos \
  -destination 'id=<DEVICE_UDID>' \
  -derivedDataPath /tmp/ol-dd-device \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM=<TEAM_ID> \
  -allowProvisioningUpdates \
  build
```

Then install/launch through Xcode, `devicectl`, or the user’s preferred flow. On the phone, enable Developer Mode and trust the developer profile if iOS asks. No physical device was connected during the current work, and no project signing changes were made.

## 8. Known limitations and dormant code

- iCloud sync has not been tested with a real team or iCloud account. `OfflineLedger.entitlements` is empty and unused.
- `wrapDataKey`, `unwrapDataKey`, and `LedgerKeychain` are not used by the current profile-password flow. They are bounded and tested, but still dormant.
- Legacy Python files remain in the repository tree but are excluded from the native build.
- The standalone test suite does not directly exercise a SwiftData save failure rollback path because injecting a fetch/save failure is awkward. The code path is wrapped in rollback protection.
- Transaction dates are date-only by design; a separate optional `time` field exists. Account opening dates, investment dates, and recurring dates are also date-only.
- The `InvestmentModel` property rename migrates in place. The test suite covers on-disk stores with the M7 (`updated`) and M8 (`investmentUpdated`) schemas. There is no legacy Parquet migration.
- Tombstones are never removed, so a ledger keeps a small record of everything deleted.
- The seven reviewer findings against M8 are fixed (section 5a).
- The ignored local vault at `OfflineLedger-Vault/` contains compact TSV indexes. Its advertised source file `OfflineLedger-Vault/version-feature-graph.json` is absent, so `OfflineLedger-Vault/graph/generate.py` cannot currently regenerate the indexes. The TSV files were updated manually for M8; keep them consistent by hand until the JSON source is restored.

## 9. Next actions for the next agent

1. Rerun full verification after any further source edits:
   - `./Tests/run-tests.sh`
   - Mac Debug build
   - Mac Release build
   - iOS simulator build
2. Review any new reviewer findings and fix anything above low severity.
3. Update `CHANGELOG.md`, `README.md`, `INSTALL.md`, `STAGE_PLAN.md`, and the local ignored `OfflineLedger-Vault/graph/*.tsv` indexes if code or version changes.
4. Ask the user before committing or pushing.
5. For physical iPhone testing, wait for the user’s Apple Developer team ID and a connected trusted device. Do not mutate project signing without an explicit request.

## 10. Privacy and safety rules

- Never print, log, commit, or upload `.env` files, API keys, tokens, email addresses, mobile numbers, home addresses, or invoice details.
- Treat user data under `~/Library/Application Support/OfflineLedger` as private. Do not delete it without a backup and explicit request.
- Keep README, LICENSE, and `.gitignore` changes minimal.
- Do not install Qodo.
- Do not commit the idea “Remove company copyright line from About panel.”
- Power of Ten remediation is check/report only unless the user asks for implementation.
- Leave ad-hoc signing as-is; only a `test` profile may be mutated if the user explicitly asks for signing work.
