#!/bin/sh
# Builds the card renderer outside the repository and runs it. See Render.swift.
set -e
here=$(cd "$(dirname "$0")" && pwd)
tool="${TMPDIR:-/tmp}/veritas-cards/render"
mkdir -p "$(dirname "$tool")"
if [ ! -x "$tool" ] || [ -n "$(find "$here" -name '*.swift' -newer "$tool")" ]; then
	xcrun swiftc -O -parse-as-library "$here"/*.swift "$here"/Designs/*.swift -o "$tool"
fi
exec "$tool" "$@"
