#!/bin/zsh
# Check configuration and device selection without touching a real phone or reader.
set -eu
umask 077
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cp -R configure.sh project.yml MacMonitorCompanion Shared Widget Config Tools "$scratch/"
cd "$scratch"
if ./configure.sh bad/id 2>/dev/null; then exit 1; fi
./configure.sh org.example.testmonitor
if ./configure.sh org.example.different 2>/dev/null; then exit 1; fi
grep -Fx 'MONITOR_APP_ID = org.example.testmonitor' Local.xcconfig
grep -Fq '$(AppIdentifierPrefix)$(MONITOR_APP_ID)' Config/Shared.entitlements
for target in Config/Info.plist Config/Widget.plist; do
  [[ "$(plutil -extract KeychainGroup raw "$target")" == '$(AppIdentifierPrefix)$(MONITOR_APP_ID)' ]]
done
mkdir bin
cat > bin/xcrun <<'SH'
#!/bin/zsh
set -eu
[[ "$*" == 'devicectl device copy from --device 00000000-0000000000000000 --domain-type appDataContainer --domain-identifier org.example.testmonitor --timeout 8 --quiet --source Library/Caches/monitor.status --destination '* ]] || exit 1
echo 'keychain-readback two-samples snapshot-readback' > "${@[-1]}"
touch invoked
SH
chmod +x bin/xcrun
export PATH="$PWD/bin:$PATH"
if Tools/pair.sh invalid check 2>/dev/null; then exit 1; fi
[[ ! -e invoked ]]
Tools/pair.sh 00000000-0000000000000000 check >/dev/null
[[ -e invoked ]]
echo 'Verified ID validation, target configuration and simulated status-only device selection.'
