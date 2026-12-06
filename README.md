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
- Store records in encrypted Parquet snapshots and create backups.
- Set System, Light, or Dark appearance from **Ledger → Settings…**; manage
  profile security and data transfer from the in-app Settings page.

## Privacy and setup

The app's native data interface uses a local process bridge, not an HTTP
listener. Profile data and the encryption key are stored under
`~/Library/Application Support/Ledger/`. First-time runtime setup requires
Python 3.9 or newer and may need internet access to install `pyarrow` and
`cryptography`. Normal local data operations do not require internet access
after setup.

## Build

Build requirements: macOS, Xcode, and Python 3.9 or newer. On first build,
runtime setup may download the Python dependencies listed in
`Resources/LedgerRuntime/requirements.txt`.

```sh
LEDGER_DESTINATION="$HOME/Applications" ./build-app.sh
open "$HOME/Applications/Ledger v1.2.app"
```

The app bundle is built locally and is not committed to this repository.

## Version

Native macOS app: **1.2.0 (build 20)**.

The app icon is in [`assets/ledger-app-icon.png`](assets/ledger-app-icon.png).
For the repository's GitHub social preview, use
[`assets/social-preview.png`](assets/social-preview.png).

## Credits

App development: **Prabhudatt Agrawal**  
AI coding assistance: **OpenAI GPT-6 Luna**
