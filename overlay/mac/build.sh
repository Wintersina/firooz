#!/bin/bash
# Builds dist/Zaytoon-mac.zip, for Apple and Intel Macs. Usage: overlay/mac/build.sh [version]
set -euo pipefail
cd "$(dirname "$0")/../.."
version="${1:-1.0.0}"
app=dist/Zaytoon.app
rm -rf "$app" dist/Zaytoon-mac.zip
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/zaytoon" dist/work
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13.0" overlay/*.swift -o "dist/work/$arch"
done
lipo -create dist/work/arm64 dist/work/x86_64 -output "$app/Contents/MacOS/Zaytoon"
sed "s/VERSION/$version/" overlay/mac/Info.plist > "$app/Contents/Info.plist"
cp assets/cat/zaytoon/*.png assets/cat/zaytoon/*.json "$app/Contents/Resources/zaytoon/"
set=dist/work/Zaytoon.iconset
mkdir -p "$set"
for s in 16 32 128 256 512; do
  sips -z $s $s overlay/mac/icon.png --out "$set/icon_${s}x$s.png" > /dev/null
  sips -z $((s * 2)) $((s * 2)) overlay/mac/icon.png --out "$set/icon_${s}x$s@2x.png" > /dev/null
done
iconutil -c icns "$set" -o "$app/Contents/Resources/Zaytoon.icns"
# Signed by nobody in particular: enough to run, not enough to skip the Mac's first question.
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" dist/Zaytoon-mac.zip
rm -rf dist/work
echo "built dist/Zaytoon-mac.zip"
