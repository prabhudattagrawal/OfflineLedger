# Build and install OfflineLedger

OfflineLedger is distributed as source code. These steps build the native macOS
app and the iOS app bundle from the same Xcode project.

## Requirements

- macOS 26 or later for building and running the Mac app.
- iOS 26 or later on the iPhone for the iOS app.
- Full Xcode installed, with its command-line tools selected:

  ```sh
  xcode-select -p
  ```

No Python runtime is required; the app uses SwiftData, CryptoKit, and SwiftUI.

Apple Vision receipt scanning is included. Tesseract OCR is optional on macOS;
to bundle it, install both `tesseract` and `dylibbundler` with Homebrew before
building:

```sh
brew install tesseract dylibbundler
```

## Build and install the macOS app

From the repository root:

```sh
./build-app.sh
```

The script reads `VERSION` (currently 1.4.8, build 34), builds the macOS and iOS
products, packages icons and resources, applies an ad-hoc signature, verifies
the bundles, and installs them under:

```text
~/Applications/OfflineLedger.app
~/Applications/OfflineLedger-iOS.app
```

The install is staged first. An existing app is replaced only after the new
bundle has been signed and verified; if installation fails, the previous app is
left in place.

To use a different output folder:

```sh
LEDGER_DESTINATION="$HOME/Applications" ./build-app.sh
```

Launch the Mac app with:

```sh
open "$HOME/Applications/OfflineLedger.app"
```

Because the app is locally built and ad-hoc signed rather than distributed by
an identified developer, macOS may ask you to confirm that you want to open it.

## Build only with Xcode

macOS Debug:

```sh
xcodebuild \
  -project LedgerNative.xcodeproj \
  -scheme LedgerNative \
  -configuration Debug \
  -derivedDataPath /tmp/ol-dd \
  build
```

macOS Release:

```sh
xcodebuild \
  -project LedgerNative.xcodeproj \
  -scheme LedgerNative \
  -configuration Release \
  -derivedDataPath /tmp/ol-dd-release \
  build
```

iOS simulator:

```sh
xcodebuild \
  -project LedgerNative.xcodeproj \
  -scheme LedgerNativeiOS \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath /tmp/ol-dd-ios \
  build
```

## Run tests

The standalone Swift suites cover storage, snapshots, merge behavior,
authentication, and receipt parsing:

```sh
./Tests/run-tests.sh
```

The script compiles the tests with `swiftc`, runs them from a temporary
directory, and removes the temporary binaries when it finishes.

## Install on a physical iPhone

The iOS bundle produced by `build-app.sh` is ad-hoc signed for inspection. It is
not enough to install the app on a physical iPhone. A device build needs a real
Apple Developer team, provisioning, and a trusted device.

Connect the iPhone, note its device identifier with Xcode or `xcrun xctrace list
devices`, then build with automatic signing:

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

Install and launch the resulting app through Xcode or `devicectl`. On the
iPhone, enable Developer Mode if iOS requests it and trust the developer
profile in Settings → General → VPN & Device Management.

The repository’s checked-in signing settings remain `CODE_SIGNING_ALLOWED = NO`
for the iOS target. Passing signing overrides on the command line does not
change the project file.

## Data and network notes

Ledger profiles are stored locally on each device with SwiftData. On macOS the
store is at `~/Library/Application Support/OfflineLedger/LedgerStore.store`.
Encrypted snapshots exported from Settings use AES-256-GCM with a
passphrase-derived key and can be imported on another Mac or iPhone to merge
records. The passphrase is never stored and cannot be recovered.

CloudKit sync is not enabled yet. The app does not require an HTTP server,
local networking, or a bundled Python runtime.

## Troubleshooting

- If Xcode is not found, install full Xcode and select it with:

  ```sh
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  ```

- If the build fails, verify that full Xcode is selected and run:

  ```sh
  xcodebuild -project LedgerNative.xcodeproj -scheme LedgerNative build
  ```

  to inspect the compiler output.

- If the iPhone build fails with provisioning errors, confirm the Apple Developer
  team, bundle identifier `com.malhuwan.offlineledger`, device registration, and
  that the device is unlocked and trusted.

- If Tesseract is missing, the macOS app still builds and uses Apple Vision OCR;
  the optional Tesseract retry path is disabled.
