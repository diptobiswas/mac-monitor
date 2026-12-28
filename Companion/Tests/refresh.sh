#!/bin/zsh
set -eu
umask 077
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
swiftc Shared/WidgetSchedule.swift Tests/Schedule.swift -o "$scratch/schedule"
"$scratch/schedule"
swiftc Shared/{Reading,Refresh,WidgetSchedule}.swift Tests/RefreshChecks.swift -o "$scratch/fetch"
"$scratch/fetch"
