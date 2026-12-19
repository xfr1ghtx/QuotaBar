#!/usr/bin/env bash
# Builds build/QuotaBar.app (release, ad-hoc signed).
set -euo pipefail

cd "$(dirname "$0")/.."

swift build -c release --product QuotaBar
bin_dir="$(swift build -c release --product QuotaBar --show-bin-path)"

app="build/QuotaBar.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin_dir/QuotaBar" "$app/Contents/MacOS/QuotaBar"
cp Resources/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"

echo "Built $app"
