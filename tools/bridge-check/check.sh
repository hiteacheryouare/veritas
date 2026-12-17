#!/bin/sh
# D87 real-machine check: build Release Veritas.app, put a stub budget's read
# model in the App Group container, and speak MCP to the bundled, sandboxed
# veritas-mcp over stdio the way an AI app does. Touches no AI app's config
# and no budget of the owner's. Removes the stub afterwards.
#
#   tools/bridge-check/check.sh [--skip-build]

set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
app="$root/target/xcode/Build/Products/Release/Veritas.app"
helper="$app/Contents/MacOS/veritas-mcp"
group="$HOME/Library/Group Containers/group.app.veritas"
stub_id="bridge-check-$$"
stub="$group/bridge/$stub_id"

if [ "${1:-}" != "--skip-build" ]; then
	(cd "$root" && cargo xtask bindings && cargo xtask app-release)
fi

echo "== signature"
codesign --verify --strict --verbose=1 "$app"
codesign --display --verbose=1 "$helper" 2>&1 | grep -E '^(Identifier|Signature|CodeDirectory)'
codesign --display --entitlements - --xml "$helper" 2>/dev/null | plutil -p -

made_group=no
[ -d "$group" ] || made_group=yes
cleanup() {
	rm -rf "$stub"
	rmdir "$group/bridge" 2>/dev/null || true
	if [ "$made_group" = yes ]; then rmdir "$group" 2>/dev/null || true; fi
}
trap cleanup EXIT

mkdir -p "$stub"
snapshot=$(cat "$root/tools/bridge-check/stub-snapshot.json" | sed "s/STUB_ID/$stub_id/")
sqlite3 "$stub/ai-view.sqlite" <<SQL
PRAGMA journal_mode = DELETE;
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE snapshot (json TEXT NOT NULL);
CREATE TABLE transactions (position INTEGER PRIMARY KEY, id TEXT NOT NULL, date TEXT NOT NULL,
	account_id TEXT NOT NULL, categories TEXT NOT NULL, search TEXT NOT NULL, json TEXT NOT NULL);
CREATE TABLE proposal_status (id TEXT PRIMARY KEY, source TEXT NOT NULL, title TEXT NOT NULL,
	state TEXT NOT NULL, received_at TEXT NOT NULL, reason TEXT, changes TEXT NOT NULL);
PRAGMA user_version = 1;
INSERT INTO meta VALUES ('format', 'veritas.ai-view'), ('version', '1'),
	('budgetId', '$stub_id'), ('asOf', '2026-12-16T12:00:00Z'), ('pendingFromBridge', '0');
INSERT INTO snapshot VALUES ('$(printf '%s' "$snapshot" | sed "s/'/''/g")');
SQL

echo "== helper over stdio"
python3 -I "$root/tools/bridge-check/drive.py" "$helper" "$stub_id"
