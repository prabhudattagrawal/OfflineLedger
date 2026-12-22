# Changelog

All notable changes to OfflineLedger are documented here.

## [Unreleased]

### Changed (license, noncommercial-storage branch)

- This branch is licensed under the PolyForm Noncommercial License 1.0.0. `main` and earlier releases remain MIT.

### Changed (1.5.0)

- Sign-in and create-profile screens (Mac and iPhone) show Full name, Username and Password as grey placeholder text inside the fields instead of labels beside them. The heading now reads "Welcome to OfflineLedger".

### Added

- Mac: Settings > Data location. Keep an encrypted copy of a profile in a folder
  or on a external storage, chosen per profile. The copy is merged in at sign-in and
  rewritten a few seconds after each change, on sign-out and when the app goes
  to the background. Files are encrypted with a random folder key wrapped by the
  profile password and an optional recovery key. A missing or different drive is
  detected and never written to. New profiles are offered the choice right after
  they are created. The profile record (name, username, password verifier) is saved in an
  encrypted file there too, and "Open data from external storage…" on the
  sign-in screen restores a profile and its data on another Mac. (iPhone is
  not built yet.)
- Optional Reference ID on income and expense entries (bank, UPI or invoice
  number). Shown in lists, searchable in Activity, and kept in snapshots. Older
  snapshots and ledgers open unchanged.
- Reminders card on Overview (Mac and iPhone): recurring entries that are due
  or fall due within 7 days, with a Post due now button, and budgets that have
  reached an alert threshold (80% and 100% when none is set). The budget row
  turns orange from 80%. These are in-app flags; no notification permission or
  paid signing is needed.
- Optional Subcategory on income and expense entries (free text, for example
  Rent under Housing). Shown after the category in lists, searchable, and
  filterable in Activity by typing part of it. Budgets still use the category only.
- Duplicate check: saving an income or expense with the same amount and
  Reference ID as an existing entry asks for confirmation first.

## [1.4.9] - 2026-12-18

### Added

- iCloud sync between Mac and iPhone, in builds signed with an Apple Developer
  team (see INSTALL.md). Other builds keep data on the device, as before.
- Settings shows the real iCloud sync state on Mac and iPhone.
- The app keeps one copy of the ledger from before its first sync, in the
  folder `Before iCloud sync` next to the ledger file.

- iPhone screens for every Mac section. The tab bar has Overview, Activity, and
  More; More opens Accounts, Categories, Budgets, Recurring, Loans,
  Investments, and Settings.
- The iPhone Overview shows every Mac Overview view: month switcher, total
  balance, income, outflow, net cash flow, investments, monthly cash flow
  chart, expense categories, monthly activity, and upcoming EMIs.
- iPhone adding and editing for all record types and entry types, swipe to
  delete, archive and reopen, search and filters, "Post due now", category
  rules, and data health.

### Changed

- Mac and iPhone share one record editor, the Overview cards, and the
  calculations behind them.
- Receipt saving on iPhone suggests a category from the category rules and
  hides archived accounts.
- A failed change shows the status "Last change not saved" instead of "Action
  failed".
- Ledger storage now follows iCloud's data rules. Ledgers saved by 1.4.7 and
  1.4.8 open without losing data.
- Duplicate copies of a record, categories with the same type and name, and
  budgets for the same month and category are combined automatically.
- Profiles with the same username are combined at sign-in, but only those the
  entered password opens.
- A snapshot that contains deleted accounts, categories, rules, budgets, loans,
  investments, or recurring entries cannot be opened by 1.4.8 or earlier.

### Fixed

- Transfers no longer store a hidden expense category, which could block
  deleting that category.
- Editors no longer show amounts of 0 or 1 as "false" or "true".
- Older entries that break a validation rule can be corrected or deleted.
- Editor titles read "Add Category" and "Add Recurring Entry", option names
  read "EMI", "UPI", and "Starts with", and counts read "1 entry".
- Mac "Import Anyway" now imports a snapshot from another profile; closing the
  alert no longer discards the pending import.
- Mac transaction deletes are soft deletes, as on iPhone, so deleted entries no
  longer return on the next snapshot import. Deleting an entry twice cannot
  restore an EMI principal twice.
- "Post due now" keeps soft-deleted transactions and no longer re-posts a
  recurring entry the user deleted.
- Soft-deleted transactions are excluded from refund totals and reference
  checks, so they cannot block new refunds, exports, or deleting the loan,
  account, or category they used to point to.
- Security: the Mac store is cleared whenever the session expires or the
  signed-in profile changes, and changes are refused unless the loaded data
  belongs to the signed-in profile.
- Stores created before `InvestmentModel.updated` was renamed now migrate in
  place and keep the stored value.
- iPhone accounts, transactions, and receipts are validated before saving. Date
  pickers are limited to 1900-2100 and text fields to 2,000 characters.
- Deleted records in every section stay deleted after importing an older
  snapshot. Before, only transactions did.
- An account used by a recurring entry can no longer be deleted.

## [1.4.8] - 2026-12-18: M8 integration hardening

### Added

- Standalone Mac↔iPhone snapshot integration coverage using two independent
  SwiftData stores, including every ledger table, exact decimal money,
  cross-device edits, and soft-delete tombstones.
- `Tests/run-tests.sh` to build and run the storage/snapshot and receipt suites.
- Profile-mismatch confirmation when importing a snapshot from another profile.
- Persistent login lockout state across app relaunches.
- Detailed `AGENT_HANDOFF.md` project documentation for future agents.

### Changed

- Version bumped to 1.4.8 (build 34).
- Snapshot money fields are encoded as decimal strings; legacy numeric payloads
  are tolerated only for sub-micro-unit binary-fraction noise.
- Soft-deleted transactions are preserved as tombstones through export, merge,
  and import, while UI layers continue to hide them.
- iOS transaction deletion now guards refunds and investment-linked transfers
  and restores the EMI loan balance from the deleted payment principal.
- Legacy uncategorized or wrongly categorized transactions are repaired during
  migration so they can be exported and validated.
- Mac record-editor money fields parse through `Decimal` instead of `Double`.
- Profile ordering compares parsed creation dates, then `syncUpdatedAt`, then ID.
- Snapshot merge keeps local rows on untimestamped conflicts, merges categories
  by natural key, remaps cross-profile category IDs, and resolves same-category
  budget conflicts deterministically.
- Snapshot encryption/decryption in UI flows runs PBKDF2 off the main actor and
  accepts only the fixed 310,000-iteration work factor.
- `build-app.sh` stages, signs, and verifies a new bundle before replacing an
  installed app, preserving the previous installation on failure.
- CloudKit dormant record mapping uses deterministic profile-scoped record IDs.
- Stale macOS-only wording, unused local-networking allowance, and unused
  CloudKit entitlement contents were removed.

### Fixed

- Critical macOS `StateObject` wiring bug where `LedgerStore.configure(...)` was
  called on a throwaway store instance.
- Whole-number parsing no longer traps for values at or above `2^63`.
- Regex category rules are accepted by validation and category suggestions.
- SwiftData persist operations roll back partial changes when a fetch or save
  fails.
- Migration no longer swallows errors or re-seeds categories after a profile
  intentionally has zero categories.
- `InvestmentModel` persistence property renamed from `updated` to
  `investmentUpdated` because SwiftData’s generated persistence code crashed for
  that property name. The snapshot JSON key remains `updated`.

## [1.4.7] - 2026-12-18: Bugfix release

### Fixed

- Password hash format now matches Python engine (`pbkdf2_sha256$iterations$salt_hex$digest_hex`)
- `AuthPassword.verify()` correctly parses `$`-separated hash
- `AuthManager.signIn()`/`createProfile()` implemented against SwiftData store
- Camera `CGImage` creation via `CIImage` + `CIContext` (was crashing on capture)
- Vision `VNRecognizeTextRequest` API (was using nonexistent `VNRecognizeDocumentsRequest`)
- `PhotoCaptureDelegate` race condition fixed with `withCheckedContinuation`
- `CIContext` reused instead of created per capture
- CloudKit `fetchChanges()` now returns proper change token for incremental sync
- Added `CKRecord` → model converters for categoryRule, budget, emi, investment, recurring
- `LedgerStore` macOS-only code (Process, NSSavePanel, NSOpenPanel) guarded with `#if os(macOS)`
- `LedgerViews.swift` entirely wrapped in `#if os(macOS)`
- `ReceiptSupport.swift` PDFKit/Tesseract guarded for macOS-only
- `AuthView` compiler diagnostic bug resolved
- `Color.ledgerAccent` redeclaration removed
- `iOSViews.swift` `auth` environment object added
- `Keychain` storage added for data key (LedgerKeychain)
- iOS dual-target Xcode project with `LedgerNativeiOSApp.swift` and `Info-iOS.plist`

## [1.4.6] - 2026-12-18: M6 — Foundation Models iOS field fill + iOS dual-target setup

### Added

- iOS dual-target setup in Xcode project: separate iOS target with shared bundle ID
  `com.malhuwan.offlineledger`, iOS 26 deployment target, Info-iOS.plist
- Conditional compilation (`#if os(macOS)` / `#if os(iOS)`) for platform-specific code:
  - macOS-only: AppKit About panel, PDFKit text layer, Python bridge, Tesseract
  - iOS-only: Camera receipt scan, Vision OCR
  - Shared: SwiftData models, CryptoKit, CloudKit sync, Auth, CoreViews helpers
- Foundation Models iOS field fill: on-device AI fills missing receipt fields
  (merchant, date, amount, description); OCR values never overwritten.

## [1.4.5] - 2026-12-18: M5 — iOS receipt scan camera + Vision

### Added

- `ReceiptCameraView`: iOS camera capture via `AVCaptureSession` with
  `AVCapturePhotoOutput` and `ReceiptCameraViewModel`.
- Vision `RecognizeDocumentsRequest` (accurate level, language correction)
  for on-device receipt OCR.
- `ReceiptResultView`: confirm/edit recognized text before saving.
- Vision framework linked in `LedgerNative.xcodeproj`.

## [1.4.4] - 2026-12-18: M4 — iOS SwiftUI core UI

### Added

- `iOSSettingsView`: shared SwiftUI settings screen (account, storage, profile,
  about).
- `CoreViews.swift`: shared iOS helper functions (money formatting, amount
  parsing, string coercion).
- iOS UI infrastructure added to `LedgerNative.xcodeproj`.

## [1.4.3] - 2026-12-18: M3 — iOS sign-in / create profile + auth

### Added

- `AuthManager`: sign-in, profile creation, username/password validation,
  PBKDF2-SHA256 password hashing (310k iterations, matching Python engine),
  session timeout (12 hours), login failure lockout (5 failures / 15 min).
- `AuthView`: shared SwiftUI sign-in / create profile form with password
  field clarified for cross-device unlock.
- `AuthPassword`: password hash verification compatible with `ledger_engine.py`.

## [1.4.2] - 2026-12-18: M2 — CloudKit sync container

### Added

- CloudKit container `iCloud.com.malhuwan.offlineledger` (private database) for
  Mac-to-iPhone sync.
- `CKRecord` type mappings for all 9 ledger models (Profile, Transaction,
  Account, Category, CategoryRule, Budget, Emi, Investment, Recurring).
- `LedgerSyncEngine` with save/fetch/conflict-resolution primitives using
  generation-based last-write-wins.
- `LedgerCKField` field name constants for all record attributes.

## [1.4.1] - 2026-12-18: M1 — SwiftData native storage + CryptoKit

### Added

- SwiftData `@Model` classes for all ledger tables (Transaction, Account,
  Category, CategoryRule, Budget, Emi, Investment, Recurring, Profile), matching
  `ledger_engine.py` schemas exactly.
- CryptoKit encryption layer: AES-GCM `LEDGER-ENC-1` envelope encryption,
  per-device 256-bit data key, PBKDF2-SHA256 (310k iterations) key wrapping for
  profile password protection.
- `LedgerModelContainer` with SwiftData schema, model configuration, and container
  factory for local encrypted storage.
- Files added to `LedgerNative.xcodeproj` with CryptoKit and SwiftData frameworks
  linked.

## [1.4.0] - 2026-12-17

### Added

- iCloud Drive as the primary ledger storage location: profiles and encrypted
  Parquet snapshots are stored under
  `~/Library/Mobile Documents/com~apple~CloudDocs/Ledger/Data`.
- Password-protected encryption key sharing through iCloud Drive: sign in with
  the same profile username and password on another Mac to unlock the same
  ledger. The password itself is never stored; only an encrypted key copy is.
- Encrypted daily backups kept locally under
  `~/Library/Application Support/Ledger/Backups/`.
- First launch copies an existing local ledger into iCloud Drive and retains the
  old local copy for recovery.

### Changed

- Primary data directory moved from `~/Library/Application Support/Ledger/Data/`
  to iCloud Drive; local `data.key` cache and backups remain under
  `~/Library/Application Support/Ledger/`.
- Sign-in status card now shows "Primary storage: iCloud Drive".
- Password field clarified: a profile password unlocks the ledger on other Macs.

## [1.3.0] - 2026-12-17

### Added

- Receipt scanning with Apple Vision `RecognizeDocumentsRequest`, plus optional
  Apple Foundation Models suggestions for missing fields only; OCR values are
  never overwritten.
- Vision detected money amounts, dates, currencies, paragraphs, and table totals
  feed receipt field suggestions.
- Text-based PDF receipts use their embedded text layer before OCR.
- Receipt OCR and AI helpers in `Sources/ReceiptSupport.swift`; edge-case tests
  in `Tests/receipt_edge_tests.swift`.

### Changed

- Minimum macOS raised to 26.0; removed the legacy `VNRecognizeTextRequest`
  fallback and availability guards.
- Tesseract is manual retry only; removed automatic retry when Vision misses an
  amount.
- About menu item and panel now show `OfflineLedger` and read version/build from
  the bundle.
- `VERSION` stores the marketing version and build number used by
  `build-app.sh`; its warning text reflects the manual Tesseract fallback.

## [1.0.0] - 2026-09-06

Initial public baseline.

### Added

- Dockerized local web app, run on the Mac and opened in the browser at
  `https://localhost:4173`.
- Profile sign-in by name only, with no password.
- Income and expense entries with a date.

## [1.0.1] - 2026-09-13

### Added

- Edit and delete existing income and expense entries.
- Monthly dashboard totals: income, expenses, and net.
- Configurable preferred currency.

## [1.0.2] - 2026-09-29

### Added

- Categories for income and expenditure.
- Accounts support, with a default account for new entries.

## [1.0.3] - 2026-10-06

### Added

- Transfers between accounts.
- Derived account balances from opening balance plus activity.
- Activity search and filters (month, type, text).

## [1.0.4] - 2026-10-13

### Added

- Sorting and pagination on the activity list.
- Per-account running balances.
- CSV export of all transactions.
- Monthly and per-category reports.

## [1.0.5] - 2026-10-20

### Added

- Dark mode, with a light/dark theme toggle.
- Theme-aware styling across dashboard, activity, and forms.

## [1.1.0] - 2026-10-27

The big native rewrite.

### Added

- Native SwiftUI macOS app, replacing the localhost browser UI.
- Private stdin/stdout bridge (`Resources/native-bridge.py`) to the Python
  engine — no localhost server, no `URLSession`.
- Native profile sign-in and profile creation, with no data migration.
- Overview dashboard, Activity (search/filter/CRUD), Accounts, and Categories.
- Parquet + ZIP import and full-ledger/per-table Parquet export.
- Matte icon with the `#5b63e6` brand purple, full icon rendition set,
  `Assets.car` + `AppIcon.icns`, and `AccentColor` (`#5b63e6` light,
  `#969aff` dark).

### Fixed

- Login requests cancelled by the old localhost dependency.
- Blank and opaque Dock/Finder app icon.
- Left-sidebar items that did not respond to clicks.
- Bridge subprocesses that could outlive their response.
- Transaction type changes retaining incompatible relation fields.
- Packaging dependence on a previously installed app for the runtime.
- Sign-in inheriting the signed-in window's 980-point minimum width.
- Blank icon after updates from stale Launch Services and a bundle-ID mismatch.

## [1.1.1] - 2026-11-06

### Added

- Optional profile passwords, PBKDF2-hashed; passwordless profiles still allowed.
- Password set and change flows.
- Encrypted Parquet snapshots keyed by `data.key` under
  `~/Library/Application Support/Ledger/`.

## [1.1.2] - 2026-11-17

### Added

- Monthly budgets per category, with progress against spend.
- Recurring income and expense schedules, posted on request.
- Category priority rules for auto-assignment.

## [1.1.3] - 2026-11-28

### Added

- Loans and EMI tracking, with principal/interest splits.
- Investments, funded by account transfers.
- Refund and adjustment transaction types.
- Maintenance backups of encrypted snapshots.

## [1.2.0] - 2026-12-02

### Added

- Receipt scanning: Apple Vision OCR first, automatic Tesseract fallback, and
  manual retry. Extracts amount, date, and merchant, and suggests a category.
- Bridge actions `categorize` and `receiptFields`; `LedgerStore` gained
  `suggestCategory(merchant:description:)`.
- `ReceiptCaptureSheet` UI.

### Changed

- Engine refactored from `server.py` to `ledger_engine.py` (~1,106 lines),
  dropping server, session, TLS, and multipart code and adding
  `extract_receipt_fields()` and `suggest_receipt_category()`.
- `LedgerViews.swift` grew ~613 lines (1,820 → 2,433).

## [1.2.1] - 2026-12-05

### Added

- Clearer retry path for Tesseract after a failed Vision pass.
- Guidance when a profile cannot yet save a receipt ("Open Accounts" /
  "Open Categories").
- Currency-marker detection notice when a receipt amount is treated as INR.
- "Scan receipt" copy clarified to state the receipt file is not saved.

## [1.2.3] - 2026-12-07

### Changed

- App and product renamed to OfflineLedger, installed at
  `~/Applications/OfflineLedger.app`.
- Bundle identity set to `com.malhuwan.offlineledger`, version `1.2.3 (23)`.
- Login window title `WindowGroup("Ledger")` → `WindowGroup("OfflineLedger")`.
- Build script, `Info.plist`, Xcode project, README, and INSTALL updated;
  ad-hoc signing kept.
- About panel title changed to `OfflineLedger – Personal Finance` and
  `Code Reviewer: DeepSeek V4.1 Flash Free` added.
- Repository `prabhudattagrawal/OfflineLedger` reconstructed from the installed
  app's newer engine and pushed as `685e5cf`.

### Removed

- Company and copyright credit lines from the About panel.
