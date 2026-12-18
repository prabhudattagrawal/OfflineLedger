# Build and install OfflineLedger

OfflineLedger is currently distributed as source code. These steps build a
native macOS app bundle on your Mac.

## Requirements

- macOS 26 or later.
- Full Xcode installed, with its command-line tools selected:
  ```sh
  xcode-select -p
  ```

No Python runtime is required; the app uses SwiftData and CryptoKit.

Apple Vision receipt scanning is included. Tesseract OCR is optional; to bundle
it, install both `tesseract` and `dylibbundler` with Homebrew before building.

## Build

Clone the repository and build into your user Applications folder:

```sh
git clone https://github.com/prabhudattagrawal/OfflineLedger.git
cd OfflineLedger
./build-app.sh
```

The script builds version 1.4.7 (build 33), packages the icon and app resources,
applies an ad-hoc signature, and verifies the resulting bundle at:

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

Ledger profiles are stored locally on this Mac with SwiftData at
`~/Library/Application Support/OfflineLedger/LedgerStore.store`. Encrypted
snapshots exported from Settings use AES-256-GCM with a passphrase-derived key
and can be imported on another Mac or iPhone to merge records. The passphrase is
never stored and cannot be recovered. CloudKit sync is not enabled yet, and the
app does not require an HTTP server or bundled Python runtime.

## Troubleshooting

- If Xcode is not found, install full Xcode and select it with
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.
- If the build fails, verify that full Xcode is selected and run
  `xcodebuild -project LedgerNative.xcodeproj -scheme LedgerNative build` to
  inspect the compiler output.
- To use a different output folder, set `LEDGER_DESTINATION` to that directory
  before running `build-app.sh`.
