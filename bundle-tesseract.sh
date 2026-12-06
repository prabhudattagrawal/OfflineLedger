#!/bin/bash
# Bundle Tesseract into a packaged Ledger app so the second OCR pass is self-contained.
# Usage: bundle-tesseract.sh "/path/to/Ledger v1.2.app"
set -euo pipefail

APP="${1:-}"
if [ -z "$APP" ] || [ ! -d "$APP/Contents/Resources" ]; then
  echo "Pass the path to a packaged Ledger .app." >&2
  exit 1
fi
DEST="$APP/Contents/Resources/Tesseract"

TESSERACT="$(command -v tesseract || true)"
if [ -z "$TESSERACT" ]; then
  echo "Tesseract is not installed on this build machine. Run: brew install tesseract dylibbundler" >&2
  exit 1
fi
BUNDLER="$(command -v dylibbundler || true)"
if [ -z "$BUNDLER" ]; then
  echo "dylibbundler is not installed on this build machine. Run: brew install dylibbundler" >&2
  exit 1
fi

DATADIR="$("$TESSERACT" --list-langs 2>/dev/null | /usr/bin/sed -n 's/.*in "\(.*\)":$/\1/p' | head -1)"
if [ -z "$DATADIR" ] || [ ! -f "$DATADIR/eng.traineddata" ]; then
  DATADIR="$(/usr/bin/dirname "$(/usr/bin/dirname "$TESSERACT")")/share/tessdata"
fi
if [ ! -f "$DATADIR/eng.traineddata" ]; then
  echo "Could not find eng.traineddata next to the Tesseract install." >&2
  exit 1
fi

/bin/rm -rf "$DEST"
/bin/mkdir -p "$DEST/bin" "$DEST/lib" "$DEST/tessdata"
/bin/cp "$TESSERACT" "$DEST/bin/tesseract"
/bin/chmod 755 "$DEST/bin/tesseract"
for language in eng osd; do
  if [ -f "$DATADIR/$language.traineddata" ]; then
    /bin/cp "$DATADIR/$language.traineddata" "$DEST/tessdata/$language.traineddata"
  fi
done

"$BUNDLER" -of -b -x "$DEST/bin/tesseract" -d "$DEST/lib" -p "@executable_path/../lib" >/dev/null

TESSDATA_PREFIX="$DEST/tessdata" "$DEST/bin/tesseract" --list-langs 2>/dev/null | /usr/bin/grep -qx "eng" || {
  echo "Bundled Tesseract could not load eng.traineddata." >&2
  exit 1
}

echo "Bundled Tesseract into $DEST"
