#!/bin/bash
# swiftTests.sh <minutes> <log> <runs> <swift test arguments>
# Runs swift test in the current package and fails unless every one of the runs finished with a pass. When nothing new has
# been printed for 10 minutes, or after <minutes> in all, it writes down what the test process is doing and stops it.
set -euo pipefail

minutes=$1 log=$2 runs=$3
shift 3
quiet=${QUIET_SECONDS:-600}
package=$(pwd -P)
: >"$log"

stop() {
	local size=0 seen=$SECONDS reason
	while :; do
		sleep 5
		if [ "$(stat -f %z "$log")" -ne "$size" ]; then
			size=$(stat -f %z "$log")
			seen=$SECONDS
		fi
		if [ $((SECONDS - seen)) -ge "$quiet" ]; then
			reason="Nothing was printed for $((quiet / 60)) minutes"
		elif [ "$SECONDS" -ge $((minutes * 60)) ]; then
			reason="The tests were still running after $minutes minutes"
		else
			continue
		fi
		break
	done
	echo "::error::$reason, so we stopped them. These started and never finished:"
	sed $'s/\x1b\\[[0-9;]*m//g' "$log" | tr -d '\r' | awk '
		/^◇ Test (case|run)/ { next }
		/^◇ (Test|Suite) .* started\.$/ { name = $0; sub(/^◇ /, "", name); sub(/ started\.$/, "", name); open[name] = 1 }
		/^[✔✘] (Test|Suite) .* (passed|failed) after / { name = $0; sub(/^[^ ]+ /, "", name); sub(/( with [0-9]+ test cases?)? (passed|failed) after .*$/, "", name); delete open[name] }
		END { for (name in open) print "  " name }' || true
	for process in $(pgrep -f "swift-test.*|swiftpm-testing-helper.*$package/"); do
		[ "$(lsof -a -p "$process" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')" = "$package" ] || continue
		sudo -n sample "$process" 5 -mayDie 2>/dev/null | sed -n '1,250p' || true
		kill -9 "$process" 2>/dev/null || true
	done
}
stop 2>/dev/null &
watch=$!
trap 'pkill -P $watch || true; kill $watch 2>/dev/null || true' EXIT

# Into a pipe, the test process holds back 64 KB of lines at a time, and a hang loses the ones that say where it is.
script -q /dev/null swift test "$@" </dev/null 2>&1 | tee "$log"
"$(dirname "$0")/swiftTestsFinished.sh" "$log" "$runs"
