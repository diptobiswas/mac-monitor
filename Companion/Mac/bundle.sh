#!/bin/zsh
# Build the on-demand reader with a stable, recognizable macOS signing identity.
set -eu
umask 077
cd "$(dirname "$0")/.."
app="${1:?Choose a new .app destination}"
[[ "$app" == /*.app && ! -e "$app" && ! -L "$app" ]] || exit 1
identifier=io.github.diptobiswas.macmonitor.companion.reader
name="Mac Monitor Reader"
if [[ "${2:-}" == --fixture ]]; then
  identifier="$identifier.fixture"
  name="Mac Monitor Test Reader"
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/monitor-build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$work/Heart.iconset"
cat > "$contents/Info.plist" <<PLIST
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>Heart.icns</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSBackgroundOnly</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Reply to authenticated requests for Mac stats from your paired iPhone.</string>
</dict></plist>
PLIST
for n in 16 32 128 256 512; do
  for k in 1 2; do
    suffix=""
    if [[ "$k" == 2 ]]; then suffix="@2x"; fi
    sips -Z $((n*k)) ../Heart.png --out "$work/Heart.iconset/icon_${n}x${n}$suffix.png" >/dev/null
  done
done
iconutil -c icns "$work/Heart.iconset" -o "$contents/Resources/Heart.icns"
Mac/build.sh "$contents/MacOS/$name"
codesign --force --sign "${SIGN_IDENTITY:-Apple Development}" --options runtime --timestamp=none "$app"
codesign --verify --strict -R="identifier \"$identifier\" and anchor apple generic" "$app"
