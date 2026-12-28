#!/bin/zsh
set -eu
umask 077
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc Shared/{Instruments,Reading,MonitorFace,MediumFace,MediumStyle,ProcessorArt,CapacityArt,ContextArt,Vault,Wire}.swift Tests/Render.swift -o "$work/render"
"$work/render" .build/Verification
