#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
WORK_DIR="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/offlineledger-tests.XXXXXX")"
trap '/bin/rm -rf "$WORK_DIR"' EXIT

STORAGE_TESTS="$WORK_DIR/storage_tests"
RECEIPT_TESTS="$WORK_DIR/receipt_tests"
LOCATION_TESTS="$WORK_DIR/location_tests"

echo "Building storage/snapshot tests..."
/usr/bin/xcrun swiftc \
  -swift-version 5 \
  -o "$STORAGE_TESTS" \
  "$ROOT/Sources/Models/LedgerModels.swift" \
  "$ROOT/Sources/Models/LedgerRecords.swift" \
  "$ROOT/Sources/Models/LedgerDataService.swift" \
  "$ROOT/Sources/Models/LedgerReconciler.swift" \
  "$ROOT/Sources/Sync/LedgerCloudSync.swift" \
  "$ROOT/Sources/Sync/LedgerSnapshot.swift" \
  "$ROOT/Sources/Sync/CloudKitSync.swift" \
  "$ROOT/Sources/Sync/DataLocation.swift" \
  "$ROOT/Sources/Sync/DataLocationManager.swift" \
  "$ROOT/Sources/Crypto/LedgerCrypto.swift" \
  "$ROOT/Sources/Auth/AuthManager.swift" \
  "$ROOT/Sources/LedgerStore.swift" \
  "$ROOT/Sources/LedgerInsights.swift" \
  "$ROOT/Tests/storage_snapshot_tests.swift"

echo "Running storage/snapshot tests..."
"$STORAGE_TESTS" "$ROOT/Tests/fixtures"

echo "Building data location tests..."
/usr/bin/xcrun swiftc \
  -swift-version 5 \
  -o "$LOCATION_TESTS" \
  "$ROOT/Sources/Models/LedgerModels.swift" \
  "$ROOT/Sources/Models/LedgerRecords.swift" \
  "$ROOT/Sources/Models/LedgerDataService.swift" \
  "$ROOT/Sources/Models/LedgerReconciler.swift" \
  "$ROOT/Sources/Sync/LedgerCloudSync.swift" \
  "$ROOT/Sources/Sync/LedgerSnapshot.swift" \
  "$ROOT/Sources/Sync/CloudKitSync.swift" \
  "$ROOT/Sources/Sync/DataLocation.swift" \
  "$ROOT/Sources/Sync/DataLocationManager.swift" \
  "$ROOT/Sources/Crypto/LedgerCrypto.swift" \
  "$ROOT/Sources/Auth/AuthManager.swift" \
  "$ROOT/Sources/LedgerStore.swift" \
  "$ROOT/Sources/LedgerInsights.swift" \
  "$ROOT/Tests/data_location_tests.swift"

echo "Running data location tests..."
"$LOCATION_TESTS"

echo "Building receipt edge tests..."
/usr/bin/xcrun swiftc \
  -swift-version 5 \
  -o "$RECEIPT_TESTS" \
  "$ROOT/Sources/ReceiptSupport.swift" \
  "$ROOT/Tests/receipt_edge_tests.swift"

echo "Running receipt edge tests..."
"$RECEIPT_TESTS"

echo "All OfflineLedger tests passed."
