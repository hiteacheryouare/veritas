#!/bin/bash
# swiftTestsFinished.sh <log> <runs>
# A test process that quits early can still exit 0, so every one of the runs has to have started and finished with a pass.
set -euo pipefail

started=$(grep -c 'Test run started' "$1" || true)
passed=$(grep -Ec 'Test run with [0-9]+ tests? .*passed after' "$1" || true)

if [ "$started" -ne "$2" ] || [ "$passed" -ne "$2" ]; then
	echo "::error::$started of $2 test runs started and $passed finished with a pass."
	exit 1
fi
