#!/bin/sh
# Fails if the app or the core package contains networking code or spawns processes.
# TypeTrace's privacy promise is "no networking code"; this keeps it true.
set -e
cd "$(dirname "$0")/.."
PATTERN='import Network|URLSession|CFNetwork|NWConnection|NWListener|URLRequest|Process\(\)|import WebKit'
if grep -rnE "$PATTERN" App Packages/TypeTraceKit/Sources; then
  echo "error: networking or process-spawning code found" >&2
  exit 1
fi
echo "No networking code found."
