#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
DESTINATION="${LEDGER_DESTINATION:-$HOME/Applications}"
APP="$DESTINATION/OfflineLedger.app"
PRODUCT="$ROOT/build/DerivedData/Build/Products/Release/Ledger.app"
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

/usr/bin/xcodebuild \
  -project "$ROOT/LedgerNative.xcodeproj" \
  -scheme LedgerNative \
  -configuration Release \
  -derivedDataPath "$ROOT/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  build

if [ ! -d "$PRODUCT" ]; then
  echo "Xcode did not produce Ledger.app." >&2
  exit 1
fi

/bin/rm -rf "$APP"
/bin/mkdir -p "$APP/Contents/Resources"
/usr/bin/ditto "$PRODUCT" "$APP"

if command -v tesseract >/dev/null 2>&1 && command -v dylibbundler >/dev/null 2>&1; then
  /bin/bash "$ROOT/bundle-tesseract.sh" "$APP"
else
  echo "warning: tesseract or dylibbundler is missing; Tesseract will not be bundled, so only Apple Vision OCR will be available and Retry with Tesseract will be disabled." >&2
  echo "warning: install them with: brew install tesseract dylibbundler" >&2
fi

/usr/libexec/PlistBuddy -c "Set :CFBundleName OfflineLedger" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName OfflineLedger" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.malhuwan.offlineledger" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_BUILD" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$APP/Contents/Info.plist"

/usr/bin/codesign --force --deep --sign - "$APP"
/usr/bin/codesign --verify --deep --strict "$APP"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -f "$APP" >/dev/null 2>&1 || true
fi
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
test -x "$APP/Contents/MacOS/Ledger"
test -s "$APP/Contents/Resources/AppIcon.icns"
test -s "$APP/Contents/Resources/Assets.car"
if [ -d "$APP/Contents/Resources/Tesseract" ]; then
  test -x "$APP/Contents/Resources/Tesseract/bin/tesseract"
  test -s "$APP/Contents/Resources/Tesseract/tessdata/eng.traineddata"
fi
test ! -e "$APP/Contents/Resources/Python3.framework"
test ! -e "$APP/Contents/Resources/Runtime"
test ! -e "$APP/Contents/Resources/LedgerRuntime"
test ! -e "$APP/Contents/Resources/native-bridge.py"
test ! -e "$APP/Contents/Resources/setup-private-runtime.sh"

echo "Installed and verified $APP"

# Build iOS target for iPhone
IOS_APP="$DESTINATION/OfflineLedger-iOS.app"
IOS_PRODUCT="$ROOT/build/DerivedData/Build/Products/Release-iphoneos/LedgerNativeiOS.app"

echo "Building iOS target..."
/usr/bin/xcodebuild \
  -project "$ROOT/LedgerNative.xcodeproj" \
  -scheme LedgerNativeiOS \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "$ROOT/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  IPHONEOS_DEPLOYMENT_TARGET=26.0 \
  build

if [ -d "$IOS_PRODUCT" ]; then
  /bin/mkdir -p "$DESTINATION"
  /bin/rm -rf "$IOS_APP"
  /usr/bin/ditto "$IOS_PRODUCT" "$IOS_APP"
  # iOS .app bundles have Info.plist at root, not in Contents/
  /usr/libexec/PlistBuddy -c "Set :CFBundleName OfflineLedger" "$IOS_APP/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName OfflineLedger" "$IOS_APP/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.malhuwan.offlineledger" "$IOS_APP/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$IOS_APP/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_BUILD" "$IOS_APP/Info.plist"
  /usr/bin/codesign --force --deep --sign - "$IOS_APP"
  /usr/bin/codesign --verify --deep --strict "$IOS_APP"
  echo "Installed and verified $IOS_APP"
else
  echo "warning: Xcode did not produce LedgerNativeiOS.app for iOS target." >&2
fi
