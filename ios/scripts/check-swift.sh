#!/usr/bin/env bash
# Checks the app's Swift where there is no Xcode (WSL Ubuntu with Swift, from the repository's root):
# parses every file, type-checks the ones that do not use SwiftUI (Shifty/Core, and Shifty/Opening: the man's
# openings, whose pictures Tests/OpeningCheck checks) and runs the store's, the cloud mirror's, the pay
# period's, the location stays', the sending to a server's and the attendance record's and the news' checks on Core
# (Tests/StoreCheck, SyncCheck, PeriodCheck, StaysCheck, WebhookCheck, AttendanceCheck, NewsCheck).
# The app itself compiles only on a Mac (codemagic.yaml); the wage engine's equality with the web app's is
# check-calc.sh's.
set -uo pipefail
cd ios || exit 1
mapfile -t files < <(find Shifty Widget -name '*.swift')
swiftc -parse "${files[@]}" && echo "Parsed: ${#files[@]} files"
# NewsCheck looks for its news; the others take no argument
version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)".*/\1/p' project.yml)
if compgen -G "Shifty/Core/*.swift" > /dev/null; then
  swiftc -typecheck Shifty/Core/*.swift && echo "Type-checked: Core"
  for check in StoreCheck SyncCheck PeriodCheck StaysCheck WebhookCheck AttendanceCheck NewsCheck; do
    swiftc Shifty/Core/*.swift "Tests/$check/main.swift" -o "/tmp/shifty-$check" &&
      TZ=Asia/Jerusalem "/tmp/shifty-$check" "$version"
  done
fi
if compgen -G "Shifty/Opening/*.swift" > /dev/null; then
  swiftc -typecheck -swift-version 5 -warnings-as-errors Shifty/Opening/*.swift Shifty/Opening/Scenes/*.swift &&
    echo "Type-checked: Opening"
fi
