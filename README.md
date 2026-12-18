<p align="center">
  <img src="assets/ledger-app-icon.png" alt="OfflineLedger app icon" width="144">
</p>

<h1 align="center">OfflineLedger</h1>

<p align="center">Private, local-first personal finance for macOS.</p>

OfflineLedger (Ledger for macOS) is a native SwiftUI app for organizing personal
finances. Ledger data is stored locally with SwiftData on this Mac; the app
does not require an HTTP server, browser session, or bundled Python runtime.

## Capabilities

- Create profiles and sign in; optionally set or update a profile password.
- Review monthly cash flow, expenses, recent activity, and loan summaries.
- Search and filter activity; create, edit, and delete transactions.
- Manage accounts, categories and category rules, budgets, recurring items,
  loans, and investments.
- Scan receipt images or PDFs on-device using Apple Vision, with optional
  Tesseract OCR when available.
- Export and import encrypted snapshots of the current profile.
- Set System, Light, or Dark appearance from **OfflineLedger → Settings…**; manage
  profile security and data transfer from the in-app Settings page.

## Privacy and setup

Ledger profiles are stored locally on this Mac with SwiftData at
`~/Library/Application Support/OfflineLedger/LedgerStore.store`. Encrypted
snapshots use AES-256-GCM with a passphrase-derived key; the passphrase is never
stored and cannot be recovered. CloudKit sync is not enabled yet.

To move a profile to another Mac, use Settings to export an encrypted snapshot
and import it there with the same snapshot passphrase.

## Build

See [INSTALL.md](INSTALL.md) for prerequisites, build/install steps, and
troubleshooting. The app bundle is built locally and is not committed here.

## Version

Native macOS app: **1.4.7 (build 33)**.

The app icon is in [`assets/ledger-app-icon.png`](assets/ledger-app-icon.png).
For the repository's GitHub social preview, use
[`assets/social-preview.png`](assets/social-preview.png).

## License

OfflineLedger is made available under the [MIT License](LICENSE).

## Credits

App development: **Prabhudatt Agrawal**  
AI coding assistance: **OpenAI GPT-6 Luna**
