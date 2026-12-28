#!/bin/zsh
set -eu
umask 077
cd "$(dirname "$0")/.."
device="${1:-}"
if [[ $# -gt 2 || ! "$device" =~ '^[A-Fa-f0-9]{8}-([A-Fa-f0-9]{16}|[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12})$' || ( $# -eq 2 && "$2" != check ) ]]; then
  echo 'Usage: Tools/pair.sh DEVICE_IDENTIFIER [check]' >&2
  exit 2
fi
[[ -r Local.xcconfig ]] || { echo 'Run ./configure.sh first.' >&2; exit 1; }
bundle=$(awk '$1=="MONITOR_APP_ID" && $2=="=" {print $3}' Local.xcconfig)
[[ "$bundle" =~ '^[a-zA-Z][a-zA-Z0-9-]*(\.[a-zA-Z0-9-]+){2,}$' ]] || exit 1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
container=(--device "$device" --domain-type appDataContainer --domain-identifier "$bundle" --timeout 8 --quiet)
get_file() {
  rm -f "$work/monitor.$1"
  xcrun devicectl device copy from "${container[@]}" --source "Library/Caches/monitor.$1" --destination "$work/monitor.$1" 2>"$work/err"
}
if [[ "${2:-}" != check ]]; then
  get_file public || { echo 'No pairing request. Check the current connection first.'; exit 1; }
  mkdir -p "$HOME/Library/Application Support/Mac Monitor Companion"
  Mac/certificate.sh "$HOME/Library/Application Support/Mac Monitor Companion"
  swiftc Shared/Reading.swift Shared/Wire.swift Tools/Seal.swift -o "$work/seal"
  interface=$(route -n get default | awk '/interface:/{print $2;exit}')
  address=""
  if [[ "$interface" == en* ]]; then address=$(ipconfig getifaddr "$interface" || true); fi
  "$work/seal" "$work" "$(scutil --get LocalHostName).local" "$address" "$(scutil --get ComputerName)"
  Mac/install.sh
  if xcrun devicectl device copy to "${container[@]}" --source "$work/monitor.sealed" --destination Library/Caches/monitor.sealed 2>"$work/err"; then
    echo "Sealed pairing delivered. Allow Local Network access on iPhone."
  else
    echo "Delivery uncertain. Checking the status without resending."
  fi
fi
last=""
for i in {1..40}; do
  if get_file status; then
    current=$(cat "$work/monitor.status")
    if [[ "$current" == "keychain-readback two-samples snapshot-readback" ]]; then
      echo "Last recorded success: device Keychain, two authenticated readings and cached snapshot."
      exit 0
    fi
    if [[ "$last" != "$current" ]]; then
      case "$current" in
        waiting|keychain-readback|offline|storage-error|paired|received|offline-denied|offline-handshake|offline-wifi|offline-empty|offline-invalid|offline-unavailable|offline-stale|offline-pairing) echo "$current" ;;
      esac
      last="$current"
    fi
  fi
  sleep 1
done
if [[ "$last" == offline-handshake ]]; then
  echo 'Check the Mac for an incoming connection prompt for Mac Monitor Reader. Keep the firewall enabled.'
else
  echo 'No confirmation yet. Check Local Network permission and open Mac Monitor.'
fi
exit 1
