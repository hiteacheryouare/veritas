#!/bin/sh
# Builds the card renderer outside the repository and runs it. See Render.swift.
set -e
here=$(cd "$(dirname "$0")" && pwd)
design="$here/../../../apps/macos/Packages/VeritasKit/Sources/VeritasDesign"
art="$design/CardArt"
tool="${TMPDIR:-/tmp}/veritas-cards/render"
mkdir -p "$(dirname "$tool")"
if [ ! -x "$tool" ] || [ -n "$(find "$here" "$art" "$design/CardArtCache.swift" -name '*.swift' -newer "$tool")" ]; then
	xcrun swiftc -O -parse-as-library "$here"/*.swift "$art"/*.swift "$art"/Designs/*.swift "$design/CardArtCache.swift" -o "$tool"
fi
exec "$tool" "$@"
