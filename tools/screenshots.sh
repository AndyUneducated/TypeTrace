#!/bin/sh
# Rebuilds the README screenshots from the demo data set.
# Usage: tools/screenshots.sh   (after building the Debug app into ./build)
set -e
cd "$(dirname "$0")/.."
APP=build/Build/Products/Debug/TypeTrace.app/Contents/MacOS/TypeTrace
TMP=$(mktemp -d)
"$APP" --demo --screenshots "$TMP"
for shot in today-light-en trends-dark-en workload-light-en apps-light-en keyboard-light-en \
            content-light-zh reports-year-light-en reports-calendar-dark-en settings-light-zh today-dark-zh; do
  sips -Z 1600 "$TMP/$shot.png" --out "docs/images/$shot.png" >/dev/null
done
rm -rf "$TMP"
echo "Screenshots written to docs/images"
