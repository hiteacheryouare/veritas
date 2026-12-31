#!/bin/bash
# [VERITAS_PICTURES_JOIN=1] websitePictures.sh <folder> [names]
# Draws the website pictures that need the screen into <folder>, `names` being a comma-separated list or `all`, then
# checks from outside the test process that every picture it planned was written: a process that quits early can still
# report success. It opens windows, so nothing else should use the screen while it runs. VERITAS_PICTURES_JOIN=1 draws
# the tall pages by scrolling and joining them, which otherwise happens only when screencapture clips one.
set -euo pipefail

if [ $# -lt 1 ]; then
	echo "websitePictures.sh: give a folder for the pictures" >&2
	exit 1
fi
if lsappinfo info -only name "$(lsappinfo front)" | grep -q '"loginwindow"'; then
	echo "websitePictures.sh: the Mac is locked; unlock it and run again" >&2
	exit 1
fi
mkdir -p "$1"
folder=$(cd "$1" && pwd)
expected=$(mktemp -t veritas-pictures)
trap 'rm -f "$expected"' EXIT
started=$(date +%s)

cd "$(dirname "$0")/../../apps/macos/Packages/VeritasMacUI"
VERITAS_PICTURES_ON_SCREEN=1 VERITAS_PICTURES="${2:-all}" VERITAS_PICTURES_FOLDER="$folder" VERITAS_PICTURES_EXPECTED="$expected" \
	swift test --filter WebsiteWindowPictureTests

if [ ! -s "$expected" ]; then
	echo "websitePictures.sh: the run ended before it listed its pictures" >&2
	exit 1
fi
missing=0
while read -r file; do
	if [ ! -f "$folder/$file" ] || [ "$(stat -f %m "$folder/$file")" -lt "$started" ]; then
		echo "websitePictures.sh: $file wasn't drawn" >&2
		missing=$((missing + 1))
	fi
done <"$expected"
if [ "$missing" -gt 0 ]; then
	echo "websitePictures.sh: $missing of $(wc -l <"$expected" | tr -d ' ') pictures missing" >&2
	exit 1
fi
echo "websitePictures.sh: all $(wc -l <"$expected" | tr -d ' ') pictures drawn into $folder"
