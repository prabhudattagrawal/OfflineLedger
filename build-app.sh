#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
DESTINATION="${LEDGER_DESTINATION:-$HOME/Applications}"
APP="$DESTINATION/OfflineLedger.app"
PRODUCT="$ROOT/build/DerivedData/Build/Products/Release/Ledger.app"
RUNTIME="$ROOT/Resources/LedgerRuntime"
if [ ! -f "$RUNTIME/server.py" ] || [ ! -f "$RUNTIME/ledger_engine.py" ] || [ ! -f "$RUNTIME/requirements.txt" ]; then
  echo "Repository Ledger runtime is missing: $RUNTIME" >&2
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
  echo "warning: tesseract or dylibbundler is missing; the packaged app will use Apple Vision OCR only." >&2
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
  --minimum-deployment-target 13.0 \
  --app-icon AppIcon \
  --output-partial-info-plist "$ROOT/build/AssetCatalog/PartialInfo.plist" \
  "$ROOT/Assets.xcassets"
/bin/cp "$ROOT/build/AssetCatalog/Assets.car" "$APP/Contents/Resources/Assets.car"
/usr/bin/iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" "$ICONSET"

/bin/bash "$APP/Contents/Resources/setup-private-runtime.sh"

/usr/libexec/PlistBuddy -c "Set :CFBundleName OfflineLedger" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName OfflineLedger" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.malhuwan.offlineledger" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.2.3" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion 23" "$APP/Contents/Info.plist"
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
