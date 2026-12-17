#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
DESTINATION="${LEDGER_DESTINATION:-$HOME/Applications}"
APP="$DESTINATION/OfflineLedger.app"
PRODUCT="$ROOT/build/DerivedData/Build/Products/Release/Ledger.app"
RUNTIME="$ROOT/Resources/LedgerRuntime"
VERSION_FILE="$ROOT/VERSION"
if [ ! -f "$RUNTIME/server.py" ] || [ ! -f "$RUNTIME/ledger_engine.py" ] || [ ! -f "$RUNTIME/requirements.txt" ]; then
  echo "Repository Ledger runtime is missing: $RUNTIME" >&2
  exit 1
fi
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

for file in "$RUNTIME/server.py" "$RUNTIME/ledger_engine.py" "$RUNTIME/requirements.txt" \
            "$ROOT/Resources/native-bridge.py" "$ROOT/Resources/setup-private-runtime.sh"; do
  if [ ! -f "$file" ]; then
    echo "Required Ledger runtime file is missing: $file" >&2
    exit 1
  fi
done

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

/bin/mkdir -p "$APP/Contents/Resources"
/usr/bin/ditto "$PRODUCT" "$APP"
/bin/rm -f "$APP/Contents/Resources/launch-ledger.sh"
/usr/bin/ditto "$RUNTIME" "$APP/Contents/Resources/LedgerRuntime"
/bin/cp "$ROOT/Resources/native-bridge.py" "$APP/Contents/Resources/native-bridge.py"
/bin/cp "$ROOT/Resources/setup-private-runtime.sh" "$APP/Contents/Resources/setup-private-runtime.sh"
/bin/chmod 755 "$APP/Contents/Resources/setup-private-runtime.sh"
/bin/chmod 644 "$APP/Contents/Resources/native-bridge.py"

if command -v tesseract >/dev/null 2>&1 && command -v dylibbundler >/dev/null 2>&1; then
  /bin/bash "$ROOT/bundle-tesseract.sh" "$APP"
else
  echo "warning: tesseract or dylibbundler is missing; Tesseract will not be bundled, so only Apple Vision OCR will be available and Retry with Tesseract will be disabled." >&2
  echo "warning: install them with: brew install tesseract dylibbundler" >&2
fi

ICONSET="$ROOT/build/AppIcon.iconset"
/bin/mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  /usr/bin/sips -s format png -z "$size" "$size" "$ROOT/Resources/AppIcon.png" \
    --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  /usr/bin/sips -s format png -z "$((size * 2))" "$((size * 2))" "$ROOT/Resources/AppIcon.png" \
    --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
/bin/mkdir -p "$ROOT/build/AssetCatalog"
/usr/bin/xcrun actool \
  --compile "$ROOT/build/AssetCatalog" \
  --platform macosx \
  --minimum-deployment-target 26.0 \
  --app-icon AppIcon \
  --output-partial-info-plist "$ROOT/build/AssetCatalog/PartialInfo.plist" \
  "$ROOT/Assets.xcassets"
/bin/cp "$ROOT/build/AssetCatalog/Assets.car" "$APP/Contents/Resources/Assets.car"
/usr/bin/iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" "$ICONSET"

/bin/bash "$APP/Contents/Resources/setup-private-runtime.sh"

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
test -x "$APP/Contents/Resources/setup-private-runtime.sh"
test -s "$APP/Contents/Resources/native-bridge.py"
test -s "$APP/Contents/Resources/AppIcon.icns"
test -s "$APP/Contents/Resources/Assets.car"
test -s "$APP/Contents/Resources/LedgerRuntime/server.py"
test -s "$APP/Contents/Resources/LedgerRuntime/ledger_engine.py"
if [ -d "$APP/Contents/Resources/Tesseract" ]; then
  test -x "$APP/Contents/Resources/Tesseract/bin/tesseract"
  test -s "$APP/Contents/Resources/Tesseract/tessdata/eng.traineddata"
fi
test -x "$APP/Contents/Resources/Python3.framework/Versions/3.9/bin/python3"
test -d "$APP/Contents/Resources/Runtime/site-packages/pyarrow"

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
