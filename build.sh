#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="Scroll Switcher.app/Contents"
mkdir -p "$app/MacOS"
swiftc -module-cache-path "${SWIFT_MODULE_CACHE:-$PWD/.build/modules}" main.swift -o "$app/MacOS/ScrollSwitcher"
cp Info.plist "$app/Info.plist"
codesign --force --sign - "Scroll Switcher.app"
"$app/MacOS/ScrollSwitcher" --check
