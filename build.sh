#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=.build/HarborStats.app
mkdir -p "$app/Contents/"{MacOS,Resources}
cp App.icns probe.py "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
MACOSX_DEPLOYMENT_TARGET=14.0 xcrun swiftc -parse-as-library Monitor.swift Dashboard.swift -o "$app/Contents/MacOS/HarborStats"
codesign --force --sign - "$app"
