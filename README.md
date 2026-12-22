<p align="center">
  <img src="assets/ledger-app-icon.png" alt="OfflineLedger app icon" width="144">
</p>

<h1 align="center">OfflineLedger</h1>

<p align="center">Private, local-first personal finance for macOS and iPhone.</p>

OfflineLedger is a native SwiftUI app for organizing personal finances on
macOS 26 and iOS 26. Ledger data is stored locally with SwiftData; the app does
not require an HTTP server, browser session, or bundled Python runtime.

## Capabilities

- Create profiles and sign in; optionally set or update a profile password.
- Review monthly cash flow, expenses, recent activity, and loan summaries.
- Search and filter activity; create, edit, and delete transactions.
- Manage accounts, categories and category rules, budgets, recurring items,
  loans, and investments.
- Scan receipt images or PDFs on-device using Apple Vision, with optional
  Tesseract OCR on macOS when available.
- Export and import encrypted snapshots between a Mac and an iPhone.
- Set System, Light, or Dark appearance where supported; manage profile
  security and data transfer from the in-app Settings page.

## Privacy and setup

Ledger profiles are stored locally on each device with SwiftData. On macOS the
store is at `~/Library/Application Support/OfflineLedger/LedgerStore.store`.
Encrypted snapshots use AES-256-GCM with a passphrase-derived key; the
passphrase is never stored and cannot be recovered. A build signed
with an Apple Developer team also syncs through your private iCloud database;
other builds do not use iCloud. iCloud data is not encrypted with your profile
password or a snapshot passphrase.

To move ledger data without iCloud sync, export an encrypted snapshot from Settings
and import it on the other device with the same snapshot passphrase. Imports
merge newer records, preserve local entries on ties, and ask for confirmation
when a snapshot came from a different profile.

## Build and test

See [INSTALL.md](INSTALL.md) for prerequisites, build/install steps, and
troubleshooting. The app bundle is built locally and is not committed here.

Run the standalone Swift regression suites with:

```sh
./Tests/run-tests.sh
```

## Version

Current app: **1.5.0 (build 36)**.

For a detailed architecture and working-state handoff, see
[AGENT_HANDOFF.md](AGENT_HANDOFF.md).

The app icon is in [`assets/ledger-app-icon.png`](assets/ledger-app-icon.png).
For the repository's GitHub social preview, use
[`assets/social-preview.png`](assets/social-preview.png).

## License

OfflineLedger is source-available under the [PolyForm Noncommercial License 1.0.0](LICENSE). You may use, copy, modify and share it for noncommercial purposes (personal use, study, research, charities and similar). Commercial use is not permitted. Earlier versions of this project that were published under the MIT License stay under that license for people who already received them.

## Credits

App development: **Prabhudatt Agrawal**  
AI coding assistance: **OpenAI GPT-6 Luna**
