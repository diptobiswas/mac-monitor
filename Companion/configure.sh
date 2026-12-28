#!/bin/zsh
set -eu
cd "$(dirname "$0")"
app_id="${1:-}"
if [[ $# -ne 1 || ! "$app_id" =~ '^[a-zA-Z][a-zA-Z0-9-]*(\.[a-zA-Z0-9-]+){2,}$' ]]; then
  echo "Usage: ./configure.sh org.yourname.macmonitor" >&2
  exit 2
fi
line="MONITOR_APP_ID = $app_id"
if [[ -f Local.xcconfig ]]; then
  if [[ "$(cat Local.xcconfig)" != "$line" ]]; then
    echo "Existing Local.xcconfig differs. Keep the same ID to preserve pairing." >&2
    exit 1
  fi
else
  print -r -- "$line" > Local.xcconfig
fi
xcodegen generate
