#!/bin/zsh
# Builds the D85 section 4 storage spike as a sandboxed, ad-hoc signed app in ./StorageSpike.app.
set -eu
cd "${0:A:h}"
mkdir -p StorageSpike.app/Contents/MacOS
cp Info.plist StorageSpike.app/Contents/Info.plist
swiftc -O -swift-version 5 -o StorageSpike.app/Contents/MacOS/StorageSpike main.swift -lsqlite3
codesign -s - --force --entitlements spike.entitlements --options runtime StorageSpike.app
echo "built $(pwd)/StorageSpike.app"
