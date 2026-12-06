# Build and install OfflineLedger

OfflineLedger is currently distributed as source code. These steps build a
native macOS app bundle on your Mac.

## Requirements

- macOS 13 or later.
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
LEDGER_DESTINATION="$HOME/Applications" ./build-app.sh
```

The script builds version 1.2.0 (build 20), prepares the private Python runtime,
packages the icon and app resources, applies an ad-hoc signature, and verifies
the resulting bundle at:

```text
~/Applications/Ledger v1.2.app
```

Launch it with:

```sh
open "$HOME/Applications/Ledger v1.2.app"
```

Because the app is locally built and ad-hoc signed rather than distributed by an
identified developer, macOS may ask you to confirm that you want to open it.

## Data and network notes

Profile data and the encryption key are kept under
`~/Library/Application Support/Ledger/`. The native app uses a private local
Python subprocess bridge; it does not need an HTTP server. Internet access is
used by first-time dependency setup only; ordinary local ledger operations work
without it.

## Troubleshooting

- If Xcode is not found, install full Xcode and select it with
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.
- If runtime preparation fails, verify that `python3` is installed and that the
  build machine can reach PyPI to install the packages in
  `Resources/LedgerRuntime/requirements.txt`.
- To use a different output folder, set `LEDGER_DESTINATION` to that directory
  before running `build-app.sh`.
