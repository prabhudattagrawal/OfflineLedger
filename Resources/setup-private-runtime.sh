#!/bin/bash
set -euo pipefail

RESOURCE="$(cd "$(dirname "$0")" && pwd -P)"
RUNTIME="$RESOURCE/LedgerRuntime"
SUPPORT="$HOME/Library/Application Support/Ledger"
FRAMEWORK="$RESOURCE/Python3.framework"
VERSIONS="$FRAMEWORK/Versions"
SITE="$RESOURCE/Runtime/site-packages"
PYTHON="$VERSIONS/3.9/bin/python3"

if [ ! -x "$PYTHON" ]; then
  BASE_PYTHON=""
  for candidate in "$(command -v python3 2>/dev/null || true)" /usr/bin/python3 /opt/homebrew/bin/python3 /usr/local/bin/python3; do
    if [ -n "$candidate" ] && [ -x "$candidate" ] && "$candidate" -c 'import sys; raise SystemExit(sys.version_info < (3, 9))' >/dev/null 2>&1; then
      BASE_PYTHON="$candidate"
      break
    fi
  done
  if [ -z "$BASE_PYTHON" ]; then
    echo "Python 3.9 or newer is required to prepare Ledger’s private encrypted-data engine." >&2
    exit 1
  fi
  BASE_PREFIX="$("$BASE_PYTHON" -c 'import sys; print(sys.base_prefix)')"
  SOURCE_FRAMEWORK="$(dirname "$(dirname "$BASE_PREFIX")")"
  case "$SOURCE_FRAMEWORK" in
    *.framework) /usr/bin/ditto "$SOURCE_FRAMEWORK" "$FRAMEWORK" ;;
    *) echo "Ledger needs a framework-based Python 3 runtime to run inside the app." >&2; exit 1 ;;
  esac
fi

/bin/mkdir -p "$SUPPORT/Data" "$SITE"
if ! PYTHONPATH="$SITE" "$PYTHON" -c 'import pyarrow, cryptography' >/dev/null 2>&1; then
  PYTHONPATH="$SITE" "$PYTHON" -m pip install \
    --disable-pip-version-check \
    --retries 2 \
    --timeout 30 \
    --target "$SITE" \
    -r "$RUNTIME/requirements.txt"
fi
