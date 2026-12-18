#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
DESTINATION="${LEDGER_DESTINATION:-$HOME/Applications}"
APP="$DESTINATION/OfflineLedger.app"
IOS_APP="$DESTINATION/OfflineLedger-iOS.app"
PRODUCT="$ROOT/build/DerivedData/Build/Products/Release/Ledger.app"
IOS_PRODUCT="$ROOT/build/DerivedData/Build/Products/Release-iphoneos/LedgerNativeiOS.app"
VERSION_FILE="$ROOT/VERSION"

if [ ! -f "$VERSION_FILE" ]; then
  echo "Repository VERSION file is missing: $VERSION_FILE" >&2
  exit 1
fi
APP_VERSION="$(sed -n '1p' "$VERSION_FILE" | tr -d '[:space:]')"
APP_BUILD="$(sed -n '2p' "$VERSION_FILE" | tr -d '[:space:]')"
if [ -z "$APP_VERSION" ] || [ -z "$APP_BUILD" ]; then
  echo "VERSION must contain the marketing version on line 1 and build number on line 2." >&2
  exit 1
fi

if ! /usr/bin/xcrun --find xcodebuild >/dev/null 2>&1; then
  echo "Full Xcode is required to build SwiftUI. Install Xcode and select it with xcode-select." >&2
  exit 1
fi

# With an Apple Developer team ID, the apps are signed for iCloud sync.
# Without one they are ad-hoc signed and keep data on this device.
SIGN_ARGS=(CODE_SIGNING_ALLOWED=NO)
if [ -n "${OL_TEAM_ID:-}" ]; then
  if ! [[ "$OL_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "OL_TEAM_ID must be a 10-character Apple Developer team ID." >&2
    exit 1
  fi
  SIGN_ARGS=(-xcconfig "$ROOT/OfflineLedger-Sync.xcconfig" -allowProvisioningUpdates "DEVELOPMENT_TEAM=$OL_TEAM_ID")
fi

# Signs a staged app. Sync builds reuse the identity and entitlements that
# Xcode gave the built product, because staging changes the bundle.
sign_staged_app() {
  local product="$1"
  local staged="$2"
  if [ -z "${OL_TEAM_ID:-}" ]; then
    /usr/bin/codesign --force --deep --sign - "$staged"
    return
  fi
  local identity entitlements
  identity="$(/usr/bin/codesign -dvv "$product" 2>&1 | sed -n 's/^Authority=//p' | sed -n '1p')"
  entitlements="$(dirname "$staged")/entitlements.plist"
  /usr/bin/codesign -d --entitlements "$entitlements" --xml "$product"
  if [ -z "$identity" ] || [ ! -s "$entitlements" ]; then
    echo "Xcode did not sign $product for iCloud." >&2
    exit 1
  fi
  /usr/bin/codesign --force --deep --sign "$identity" "$staged"
  /usr/bin/codesign --force --sign "$identity" --entitlements "$entitlements" "$staged"
}

# Build and install happen in a staging directory first. The already-installed
# app is only replaced after the new bundle has been signed and verified, so a
# failed build or copy cannot delete a working installation.
STAGE_DIR=""
cleanup_stage() {
  if [ -n "$STAGE_DIR" ] && [ -d "$STAGE_DIR" ]; then
    /bin/rm -rf "$STAGE_DIR"
  fi
}
trap cleanup_stage EXIT

swap_staged_app() {
  local staged="$1"
  local target="$2"
  local backup="$STAGE_DIR/previous-app"

  /bin/rm -rf "$backup"
  if [ -e "$target" ]; then
    /bin/mv "$target" "$backup"
  fi
  if /bin/mv "$staged" "$target"; then
    /bin/rm -rf "$backup"
  else
    if [ -e "$backup" ] && [ ! -e "$target" ]; then
      /bin/mv "$backup" "$target"
    fi
    echo "Failed to install $target; the previous installation was left in place." >&2
    exit 1
  fi
}

/usr/bin/xcodebuild \
  -project "$ROOT/LedgerNative.xcodeproj" \
  -scheme LedgerNative \
  -configuration Release \
  -derivedDataPath "$ROOT/build/DerivedData" \
  "${SIGN_ARGS[@]}" \
  build

if [ ! -d "$PRODUCT" ]; then
  echo "Xcode did not produce Ledger.app." >&2
  exit 1
fi

/bin/mkdir -p "$DESTINATION"
STAGE_DIR="$(/usr/bin/mktemp -d "$DESTINATION/.OfflineLedger-install.XXXXXX")"
STAGED_APP="$STAGE_DIR/OfflineLedger.app"
/bin/mkdir -p "$STAGED_APP/Contents/Resources"
/usr/bin/ditto "$PRODUCT" "$STAGED_APP"

if command -v tesseract >/dev/null 2>&1 && command -v dylibbundler >/dev/null 2>&1; then
  /bin/bash "$ROOT/bundle-tesseract.sh" "$STAGED_APP"
else
  echo "warning: tesseract or dylibbundler is missing; Tesseract will not be bundled, so only Apple Vision OCR will be available and Retry with Tesseract will be disabled." >&2
  echo "warning: install them with: brew install tesseract dylibbundler" >&2
fi

/usr/libexec/PlistBuddy -c "Set :CFBundleName OfflineLedger" "$STAGED_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName OfflineLedger" "$STAGED_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.malhuwan.offlineledger" "$STAGED_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$STAGED_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_BUILD" "$STAGED_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$STAGED_APP/Contents/Info.plist"

sign_staged_app "$PRODUCT" "$STAGED_APP"
/usr/bin/codesign --verify --deep --strict "$STAGED_APP"
/usr/bin/plutil -lint "$STAGED_APP/Contents/Info.plist"
test -x "$STAGED_APP/Contents/MacOS/Ledger"
test -s "$STAGED_APP/Contents/Resources/AppIcon.icns"
test -s "$STAGED_APP/Contents/Resources/Assets.car"
if [ -d "$STAGED_APP/Contents/Resources/Tesseract" ]; then
  test -x "$STAGED_APP/Contents/Resources/Tesseract/bin/tesseract"
  test -s "$STAGED_APP/Contents/Resources/Tesseract/tessdata/eng.traineddata"
fi
test ! -e "$STAGED_APP/Contents/Resources/Python3.framework"
test ! -e "$STAGED_APP/Contents/Resources/Runtime"
test ! -e "$STAGED_APP/Contents/Resources/LedgerRuntime"
test ! -e "$STAGED_APP/Contents/Resources/native-bridge.py"
test ! -e "$STAGED_APP/Contents/Resources/setup-private-runtime.sh"

swap_staged_app "$STAGED_APP" "$APP"
/bin/rm -rf "$STAGE_DIR"
STAGE_DIR=""

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -f "$APP" >/dev/null 2>&1 || true
fi

echo "Installed and verified $APP"

# Build the iOS target. Only a build with OL_TEAM_ID can run on an iPhone.
echo "Building iOS target..."
/usr/bin/xcodebuild \
  -project "$ROOT/LedgerNative.xcodeproj" \
  -scheme LedgerNativeiOS \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "$ROOT/build/DerivedData" \
  "${SIGN_ARGS[@]}" \
  IPHONEOS_DEPLOYMENT_TARGET=26.0 \
  build

if [ -d "$IOS_PRODUCT" ]; then
  IOS_STAGE_DIR="$(/usr/bin/mktemp -d "$DESTINATION/.OfflineLedger-ios-install.XXXXXX")"
  IOS_STAGED_APP="$IOS_STAGE_DIR/OfflineLedger-iOS.app"
  /usr/bin/ditto "$IOS_PRODUCT" "$IOS_STAGED_APP"
  # iOS .app bundles have Info.plist at root, not in Contents/
  /usr/libexec/PlistBuddy -c "Set :CFBundleName OfflineLedger" "$IOS_STAGED_APP/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName OfflineLedger" "$IOS_STAGED_APP/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.malhuwan.offlineledger" "$IOS_STAGED_APP/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$IOS_STAGED_APP/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_BUILD" "$IOS_STAGED_APP/Info.plist"
  sign_staged_app "$IOS_PRODUCT" "$IOS_STAGED_APP"
  /usr/bin/codesign --verify --deep --strict "$IOS_STAGED_APP"
  /usr/bin/plutil -lint "$IOS_STAGED_APP/Info.plist"
  test -d "$IOS_STAGED_APP"

  # Reuse the macOS staging cleanup/swap helpers for the iOS bundle.
  STAGE_DIR="$IOS_STAGE_DIR"
  swap_staged_app "$IOS_STAGED_APP" "$IOS_APP"
  /bin/rm -rf "$STAGE_DIR"
  STAGE_DIR=""
  IOS_STAGE_DIR=""
  echo "Installed and verified $IOS_APP"
else
  echo "warning: Xcode did not produce LedgerNativeiOS.app for iOS target." >&2
fi
