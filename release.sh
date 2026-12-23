#!/bin/bash
# Build only from the tracked sources and an explicit resource list.
set -euo pipefail
cd "$(dirname "$0")"
if [[ -n ${SIGN_IDENTITY:-} || -n ${NOTARY_PROFILE:-} ]]; then
    if [[ -z ${SIGN_IDENTITY:-} || ${SIGN_IDENTITY:-} == "-" || -z ${NOTARY_PROFILE:-} ]]; then
        echo "Developer ID and notarization must both be configured." >&2
        exit 1
    fi
    sign=(--sign "$SIGN_IDENTITY" --timestamp)
elif [[ ${ALLOW_ADHOC:-} == 1 ]]; then
    sign=(--sign -)
else
    echo "Set SIGN_IDENTITY and NOTARY_PROFILE, or explicitly opt into a non-notarized build with ALLOW_ADHOC=1." >&2
    exit 1
fi

mkdir -p .build
work=$(mktemp -d "$PWD/.build/release.XXXXXXXX")
stage="$work/image"
app="$stage/HarborStats.app"
bin="$app/Contents/MacOS/HarborStats"
dmg="$work/HarborStats.dmg"
trap 'rm -rf "$work"' EXIT

mkdir -p "$app/Contents/"{MacOS,Resources}
for arch in arm64 x86_64; do
    xcrun swift build -j 4 -c release --arch "$arch" --product HarborStats \
        --disable-automatic-resolution -Xswiftc -file-prefix-map -Xswiftc "$PWD=/src"
    xcrun strip -S -x -o "$work/$arch" ".build/$arch-apple-macosx/release/HarborStats"
done
xcrun lipo -create "$work/arm64" "$work/x86_64" -output "$bin"
xcrun lipo "$bin" -verify_arch arm64 x86_64
install -m 644 Info.plist "$app/Contents/"
for resource in App.icns probe.py storage.py gguf.py lab_probe.py; do
    install -m 644 "$resource" "$app/Contents/Resources/"
done
install -m 644 .build/checkouts/SwiftTerm/LICENSE "$app/Contents/Resources/SwiftTerm-LICENSE"
ln -s /Applications "$stage/Applications"
xattr -cr "$app"
codesign --force --options runtime "${sign[@]}" "$app"
codesign --verify --deep --strict --all-architectures "$app"
python3 tests/check_bundle.py "$app"

hdiutil create -quiet -fs HFS+ -volname HarborStats -srcfolder "$stage" -format UDZO "$dmg"
if [[ -n ${NOTARY_PROFILE:-} ]]; then
    codesign --force "${sign[@]}" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    spctl --assess --type open --context context:primary-signature "$dmg"
fi
hdiutil verify -quiet "$dmg"
mv -f "$dmg" .build/HarborStats.dmg
(cd .build && shasum -a 256 HarborStats.dmg >HarborStats.dmg.sha256)
