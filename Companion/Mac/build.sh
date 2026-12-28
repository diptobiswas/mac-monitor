#!/bin/zsh
set -eu
umask 077
ssl=/opt/homebrew/opt/openssl@3
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
clang -O2 -Wall -Wextra -I"$ssl/include" -c Mac/HTTPS.c -o "$tmp/https.o"
swiftc -O -import-objc-header Mac/Bridge.h Mac/Sampler.swift Shared/Reading.swift Shared/Wire.swift Mac/main.swift "$tmp/https.o" "$ssl/lib/libssl.a" "$ssl/lib/libcrypto.a" -o "$1"
