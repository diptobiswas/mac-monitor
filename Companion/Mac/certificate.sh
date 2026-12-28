#!/bin/zsh
set -eu
umask 077
cd "$1"
ssl=/opt/homebrew/opt/openssl@3/bin/openssl
host="$(scutil --get LocalHostName).local"
interface=$(route -n get default | awk '/interface:/{print $2;exit}')
alt="DNS:$host"
if [[ "$interface" == en* ]]; then
  addr=$(ipconfig getifaddr "$interface" || true)
  if [[ -n "$addr" ]]; then alt="$alt,IP:$addr"; fi
fi
if [[ ! -e server.key && ! -e server.pem ]]; then
  "$ssl" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -noenc -sha256 -days 365 \
    -subj "/CN=$host" -addext "subjectAltName=$alt" -addext 'extendedKeyUsage=serverAuth' \
    -addext 'basicConstraints=critical,CA:FALSE' -keyout server.key -out server.pem 2>/dev/null
fi
"$ssl" x509 -checkend 60 -noout -in server.pem >/dev/null
"$ssl" x509 -outform der -in server.pem -out server.der
