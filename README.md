# OfflineLedger

OfflineLedger (Ledger for macOS) is a native SwiftUI personal-finance app
designed to keep a user's finance records on their Mac. The native interface
communicates with its local data engine through a private Python subprocess
using stdin/stdout; it does not need an HTTP server or browser session.

> **Repository status:** This repository currently contains project
> documentation and a connectivity-test artifact; the macOS application source
> and build scripts have not yet been added here.

## Capabilities

- Create profiles and sign in; optionally set or update a profile password.
- Review an overview of monthly cash flow, expenses, recent activity, and loans.
- Search and filter activity; add, edit, and delete transactions.
- Manage accounts, categories, category rules, budgets, recurring items, loans,
  and investments.
- Scan receipt images or PDFs on-device using Apple Vision, with optional
  Tesseract OCR when available.
- Import Parquet or ZIP files and export a full ledger or individual tables.
- Store records in encrypted Parquet snapshots and create local backups.
- Configure the app's appearance from the macOS **Ledger → Settings…** menu;
  manage data transfer and profile security in the in-app Settings page.

## Privacy and setup

The native UI uses a local process bridge rather than an HTTP listener. Ledger's
data engine stores profile data and its encryption key under
`~/Library/Application Support/Ledger/`. The first-time private runtime setup
requires Python 3.9 or newer and may need internet access to install the
`pyarrow` and `cryptography` dependencies. After setup, normal local data
operations do not require an internet connection.

## Version

The native macOS app is version **1.2.0 (build 20)**.

## Credits

App development: **Prabhudatt Agrawal**  
AI coding assistance: **OpenAI GPT-6 Luna**
