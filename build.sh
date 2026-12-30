#!/bin/bash
# Build K3BatterySyncService
#
#   ./build.sh          Build ./K3BatterySyncService
#   ./build.sh run      Build and run the service (Control-C to quit)
set -euo pipefail
cd "$(dirname "$0")"

BIN="K3BatterySyncService"

echo "==> Building K3BatterySyncService"
rm -f "$BIN"
swiftc -O -swift-version 5 \
    -framework AppKit -framework IOKit \
    Sources/*.swift \
    -o "$BIN"

echo "==> Built $(pwd)/$BIN"

if [ "${1:-}" = "run" ]; then
    echo "==> Starting the service (Control-C to quit)"
    echo
    exec "./$BIN"
fi
