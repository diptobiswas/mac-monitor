#!/bin/zsh
set -eu
umask 077
cd "$(dirname "$0")/.."
home="$HOME/Library/Application Support/Mac Monitor Companion"
label=io.github.diptobiswas.macmonitor.companion.reader
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
if [[ "${1:-}" == stop ]]; then
  launchctl bootout "$domain/$label"
  mv "$agent" "$home/disabled.plist"
  exit
fi
mkdir -p "$home" "$HOME/Library/LaunchAgents"
chmod 700 "$home"
name="Mac Monitor Reader"
work=$(mktemp -d "$home/.build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
Mac/bundle.sh "$work/$name.app"
test -s "$home/server.pem" && test -s "$home/server.key" || exit 1
if [[ ! -s "$home/mac.enclave" || ! -s "$home/phone.public" ]]; then
  echo "Pair this phone with Tools/pair.sh first."
  exit 1
fi
chmod 600 "$home/mac.enclave" "$home/phone.public"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
  launchctl bootout "$domain/$label"
fi
if [[ -e "$home/$name.app" ]]; then
  mv "$home/$name.app" "$work/previous.app"
fi
mv "$work/$name.app" "$home/$name.app"
python3 - "$home" "$label" "$agent" <<'PY'
import plistlib,sys
home,label,agent = sys.argv[1:]
with open(agent, 'wb') as f:
    plistlib.dump(dict(Label=label, WorkingDirectory=home, ProgramArguments=[home+'/Mac Monitor Reader.app/Contents/MacOS/Mac Monitor Reader'],
        Sockets=dict(Telemetry=dict(SockServiceName="49786", SockType="stream")),
        ThrottleInterval=2, ProcessType='Adaptive'),f)
PY
launchctl bootstrap "$domain" "$agent"
