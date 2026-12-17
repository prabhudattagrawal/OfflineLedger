# Build and install OfflineLedger

OfflineLedger is currently distributed as source code. These steps build a
native macOS app bundle on your Mac.

## Requirements

- macOS 26 or later.
- Full Xcode installed, with its command-line tools selected:
  ```sh
  xcode-select -p
  ```
- Python 3.9 or newer, installed as a framework-based Python distribution.
  The official macOS installer from [python.org](https://www.python.org/downloads/macos/)
  is one option.
- Internet access during the first build if the app's bundled Python
  environment needs to download `pyarrow` and `cryptography`.

Apple Vision receipt scanning is included. Tesseract OCR is optional; to bundle
it, install both `tesseract` and `dylibbundler` with Homebrew before building.

## Build

Clone the repository and build into your user Applications folder:

```sh
git clone https://github.com/prabhudattagrawal/OfflineLedger.git
cd OfflineLedger
./build-app.sh
```

The script builds version 1.3.0 (build 24), prepares the private Python runtime,
packages the icon and app resources, applies an ad-hoc signature, and verifies
the resulting bundle at:

```text
~/Applications/OfflineLedger.app
```

Launch it with:

```sh
open "$HOME/Applications/OfflineLedger.app"
```

Because the app is locally built and ad-hoc signed rather than distributed by an
identified developer, macOS may ask you to confirm that you want to open it.

## Data and network notes

Ledger profiles and encrypted snapshots are stored primarily in iCloud Drive at
`~/Library/Mobile Documents/com~apple~CloudDocs/Ledger/Data`. Encrypted daily
backups are kept locally under `~/Library/Application Support/Ledger/Backups/`,
and the device encryption key is cached at
`~/Library/Application Support/Ledger/data.key`. The first launch copies an
existing local ledger from `~/Library/Application Support/Ledger/Data/` into
iCloud Drive and leaves the old local copy in place for recovery.

Use the same profile username and password on another Mac signed in to the same
iCloud Drive to unlock the ledger there. The password is required on other Macs;
a password-protected key copy is stored in iCloud Drive. iCloud Drive syncing is
eventual, so avoid editing the same profile on two Macs at the same time.

The native app uses a private local Python subprocess bridge; it does not need an
HTTP server. Internet access is used by first-time dependency setup and by
iCloud Drive syncing; ordinary ledger operations do not open an HTTP listener.

## Troubleshooting

- If Xcode is not found, install full Xcode and select it with
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.
- If runtime preparation fails, verify that `python3` is installed and that the
  build machine can reach PyPI to install the packages in
  `Resources/LedgerRuntime/requirements.txt`.
- To use a different output folder, set `LEDGER_DESTINATION` to that directory
  before running `build-app.sh`.
