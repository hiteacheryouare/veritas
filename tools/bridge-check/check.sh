#!/bin/sh
# D87 real-machine check: build Release Veritas.app, start the bundled,
# sandboxed veritas-mcp the way an AI app does (unsandboxed parent, stdio),
# and speak MCP to it in both protocol eras over a stub budget. Touches no AI
# app's config and no budget of the owner's. Removes the stub afterwards.
#
# The stub lives in the helper's own container, passed with --root: macOS
# lets only the app (after the person allows it once) write into the App
# Group container, so a script can't put a read model there.
#
#   tools/bridge-check/check.sh [--skip-build]

set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
app="$root/target/xcode/Build/Products/Release/Veritas.app"
helper="$app/Contents/MacOS/veritas-mcp"
container="$HOME/Library/Containers/app.veritas.Veritas.mcp/Data"
stub_root="$container/tmp/bridge-check-$$"
stub_id="bridge-check-$$"
stub="$stub_root/bridge/$stub_id"

if [ "${1:-}" != "--skip-build" ]; then
	(cd "$root" && cargo xtask bindings && cargo xtask app-release)
fi

echo "== signature"
codesign --verify --strict --verbose=1 "$app"
codesign --display --verbose=1 "$helper" 2>&1 | grep -E '^(Identifier|Signature|CodeDirectory)'
codesign --display --entitlements - --xml "$helper" 2>/dev/null | plutil -p -

echo "== launch from the bundle"
set +e
message=$("$helper" --budget "$stub_id" 2>&1 </dev/null)
status=$?
set -e
echo "exit $status: $message"
if [ "$status" -ne 1 ] || [ ! -d "$container" ]; then
	echo "The sandboxed helper didn't start (exit $status). See ~/Library/Logs/DiagnosticReports/veritas-mcp-*.ips" >&2
	exit 1
fi

trap 'rm -rf "$stub_root"' EXIT

mkdir -p "$stub"
snapshot=$(cat "$root/tools/bridge-check/stub-snapshot.json" | sed "s/STUB_ID/$stub_id/")
sqlite3 "$stub/ai-view.sqlite" >/dev/null <<SQL
PRAGMA journal_mode = DELETE;
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE snapshot (json TEXT NOT NULL);
CREATE TABLE transactions (position INTEGER PRIMARY KEY, id TEXT NOT NULL, date TEXT NOT NULL,
	account_id TEXT NOT NULL, categories TEXT NOT NULL, search TEXT NOT NULL, json TEXT NOT NULL);
CREATE TABLE proposal_status (id TEXT PRIMARY KEY, source TEXT NOT NULL, title TEXT NOT NULL,
	state TEXT NOT NULL, received_at TEXT NOT NULL, reason TEXT, changes TEXT NOT NULL);
PRAGMA user_version = 1;
INSERT INTO meta VALUES ('format', 'veritas.ai-view'), ('version', '1'),
	('budgetId', '$stub_id'), ('asOf', '2026-12-16T12:00:00Z'), ('pendingFromBridge', '0'),
	('notices', '{"base":["Amounts are in USD."],"leftOutRows":null,"payees":null,"notes":null,"bills":"Missed means dated before today and not paid.","cut":null,"oldScale":null}');
INSERT INTO snapshot VALUES ('$(printf '%s' "$snapshot" | sed "s/'/''/g")');
SQL

echo "== helper over stdio"
python3 -I "$root/tools/bridge-check/drive.py" "$helper" "$stub_id" "$stub_root"
