#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=.build/HarborStats.app
mkdir -p "$app/Contents/"{MacOS,Resources}
cp App.icns probe.py storage.py gguf.py lab_probe.py "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
xcrun swift build -j 4 -c release --product HarborStats
cp .build/release/HarborStats "$app/Contents/MacOS/"
install -m 644 .build/checkouts/SwiftTerm/LICENSE "$app/Contents/Resources/SwiftTerm-LICENSE"
codesign --force --sign - "$app"
