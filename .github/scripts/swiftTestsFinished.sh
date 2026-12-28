#!/bin/bash
# swiftTestsFinished.sh <log>
# A test process that quits halfway can still exit 0, so every run in the log has to have finished with a pass.
set -euo pipefail

started=$(grep -c 'Test run started' "$1" || true)
passed=$(grep -Ec 'Test run with [0-9]+ tests? .*passed after' "$1" || true)

if [ "$started" -eq 0 ] || [ "$passed" -ne "$started" ]; then
	echo "::error::$started test runs started and $passed finished with a pass."
	exit 1
fi
