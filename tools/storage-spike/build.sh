#!/bin/zsh
# Builds the D85 section 4 storage spike as a sandboxed, ad-hoc signed app in ./StorageSpike.app.
# Run: open the app, add targets with "Pick file" (save panel) and "Pick folder" in each provider, press
# "Run 1000 saves", quit and relaunch (bookmarks are checked on launch), evict synced files (brctl evict
# for iCloud, Free Up Space in Finder for others), press "Coordinated read". The log is appended to
# ~/Library/Containers/app.veritas.storagespike/Data/spike-results.txt.
set -eu
cd "${0:A:h}"
mkdir -p StorageSpike.app/Contents/MacOS
cp Info.plist StorageSpike.app/Contents/Info.plist
swiftc -O -swift-version 5 -o StorageSpike.app/Contents/MacOS/StorageSpike main.swift -lsqlite3
codesign -s - --force --entitlements spike.entitlements --options runtime StorageSpike.app
echo "built $(pwd)/StorageSpike.app"
