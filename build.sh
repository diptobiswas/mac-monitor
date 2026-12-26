#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d "${TMPDIR:-/tmp}/mac-monitor-build.XXXXXXXX")"
app="${1:-$work/Mac Monitor.app}"
if [[ "$app" != *.app || -e "$app" || -L "$app" ]]; then
    echo "Choose a new .app destination. Existing bundles are never overwritten." >&2
    exit 1
fi
sign="${SIGN_IDENTITY:--}"
args=()
bundle=io.github.diptobiswas.macmonitor
if [[ "${VERIFY:-0}" == 1 ]]; then
    args=(-D VERIFY Tests/*.swift)
    bundle="$bundle.verify"
    sign=-
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<PLIST
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundleName</key><string>Mac Monitor</string>
<key>CFBundleExecutable</key><string>MacMonitor</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>Heart.icns</string>
<key>CFBundleVersion</key><string>11</string>
<key>LSEnvironment</key><dict>
    <key>MallocSpaceEfficient</key><string>1</string>
    <key>MallocMaxMagazines</key><string>1</string>
</dict>
<key>CFBundleShortVersionString</key><string>1.1.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSLocationUsageDescription</key><string>Show your Wi-Fi network name and security details in Mac Monitor.</string>
<key>NSLocationWhenInUseUsageDescription</key><string>Show your Wi-Fi network name and security details in Mac Monitor.</string>
<key>NSRemovableVolumesUsageDescription</key><string>Read sizes in external folders you select for analysis.</string>
</dict></plist>
PLIST
sips -Z 448 Laptop.png --out "$app/Contents/Resources/Laptop.png" >/dev/null
cp PrivacyInfo.xcprivacy "$app/Contents/Resources/"
mkdir "$work/Heart.iconset"
for n in 16 32 128 256 512; do
    for k in 1 2; do
        suffix=""; if [[ "$k" == 2 ]]; then suffix="@2x"; fi
        sips -Z $((n*k)) Heart.png --out "$work/Heart.iconset/icon_${n}x${n}$suffix.png" >/dev/null
    done
done
iconutil -c icns "$work/Heart.iconset" -o "$app/Contents/Resources/Heart.icns"
xcrun clang -O2 -mmacosx-version-min=26.0 -c Hardware.c -o "$work/h.o"
xcrun swiftc "${OPT:--O}" -whole-module-optimization -swift-version 5 -target arm64-apple-macosx26.0 \
  -import-objc-header Hardware.h "$work/h.o" -framework IOKit *.swift ${args[@]+"${args[@]}"} -o "$app/Contents/MacOS/MacMonitor"
plutil -lint "$app/Contents/Info.plist" "$app/Contents/Resources/PrivacyInfo.xcprivacy"
codesign --force --options runtime --sign "$sign" "$app"
codesign --verify --strict "$app"
echo "$app"
