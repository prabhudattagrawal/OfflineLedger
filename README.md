<p align="center">
  <img src="assets/ledger-app-icon.png" alt="OfflineLedger app icon" width="144">
</p>

<h1 align="center">OfflineLedger</h1>

<p align="center">Private, local-first personal finance for macOS.</p>

OfflineLedger (Ledger for macOS) is a native SwiftUI app for organizing personal
finances. Its UI communicates with its local data engine through a private
Python subprocess over stdin/stdout; the native app does not require an HTTP
server or browser session.

## Capabilities

- Create profiles and sign in; optionally set or update a profile password.
- Review monthly cash flow, expenses, recent activity, and loan summaries.
- Search and filter activity; create, edit, and delete transactions.
- Manage accounts, categories and category rules, budgets, recurring items,
  loans, and investments.
- Scan receipt images or PDFs on-device using Apple Vision, with optional
  Tesseract OCR when available.
- Import Parquet or ZIP files and export a full ledger or individual tables.
- Store records in encrypted Parquet snapshots in iCloud Drive, with daily
  encrypted backups stored locally.
- Set System, Light, or Dark appearance from **OfflineLedger → Settings…**; manage
  profile security and data transfer from the in-app Settings page.

## Privacy and setup

The app's native data interface uses a local process bridge, not an HTTP
listener. Ledger profiles and encrypted snapshots are stored in iCloud Drive at
`~/Library/Mobile Documents/com~apple~CloudDocs/Ledger/Data`. The device
encryption key is cached at `~/Library/Application Support/Ledger/data.key`, and
encrypted daily backups are kept locally under
`~/Library/Application Support/Ledger/Backups/`.

To use the same ledger on another Mac with your iCloud Drive, sign in there with
the same profile username and password. A password-protected copy of the
encryption key is stored in iCloud Drive; the password itself is never stored.
Profiles without a password remain usable only on the Mac holding the local key.
The first launch copies any existing local ledger into iCloud Drive and keeps
the old local copy for recovery. First-time runtime setup requires Python 3.9 or
newer and may need internet access to install `pyarrow` and `cryptography`.
Normal ledger operations do not require internet access after setup, apart from
iCloud Drive syncing.

## Build

See [INSTALL.md](INSTALL.md) for prerequisites, build/install steps, and
troubleshooting. The app bundle is built locally and is not committed here.

## Version

Native macOS app: **1.4.0 (build 24)**.

The app icon is in [`assets/ledger-app-icon.png`](assets/ledger-app-icon.png).
For the repository's GitHub social preview, use
[`assets/social-preview.png`](assets/social-preview.png).

## License

OfflineLedger is made available under the [MIT License](LICENSE).

## Credits

App development: **Prabhudatt Agrawal**  
AI coding assistance: **OpenAI GPT-6 Luna**
