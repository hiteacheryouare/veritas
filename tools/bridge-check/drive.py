"""Speaks MCP to veritas-mcp over stdio, once per protocol era."""

import json
import subprocess
import sys

helper, budget, root = sys.argv[1], sys.argv[2], sys.argv[3]
META = {
    "io.modelcontextprotocol/protocolVersion": "2026-07-28",
    "io.modelcontextprotocol/clientInfo": {"name": "bridge-check", "version": "1"},
    "io.modelcontextprotocol/clientCapabilities": {},
}


def session(modern):
    process = subprocess.Popen(
        [helper, "--budget", budget, "--root", root],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    next_id = [1]

    def request(method, params):
        if modern:
            params = dict(params, _meta=META)
        message = {"jsonrpc": "2.0", "id": next_id[0], "method": method, "params": params}
        next_id[0] += 1
        process.stdin.write(json.dumps(message) + "\n")
        process.stdin.flush()
        while True:
            line = process.stdout.readline()
            if not line:
                raise SystemExit("helper exited: " + process.stderr.read().strip())
            reply = json.loads(line)
            if reply.get("id") == message["id"]:
                if "error" in reply:
                    raise SystemExit(f"{method} failed: {reply['error']}")
                return reply["result"]

    era = "2026-07-28" if modern else "2025-11-25"
    if modern:
        hello = request("server/discover", {})
        print(f"[{era}] server/discover supportedVersions={hello['supportedVersions']}")
    else:
        hello = request(
            "initialize",
            {"protocolVersion": era, "capabilities": {}, "clientInfo": {"name": "bridge-check", "version": "1"}},
        )
        process.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n")
        process.stdin.flush()
        print(f"[{era}] initialize protocolVersion={hello['protocolVersion']}")
    tools = sorted(tool["name"] for tool in request("tools/list", {})["tools"])
    print(f"[{era}] tools: {', '.join(tools)}")
    month = request("tools/call", {"name": "budget_month", "arguments": {}})
    if month.get("isError"):
        raise SystemExit(f"budget_month failed: {month['content'][0]['text']}")
    answer = month["structuredContent"]
    print(f"[{era}] budget_month {answer['month']['month']}: toBudget {answer['month']['toBudget']}, asOf {answer['asOf']}, note: {answer.get('note')}")
    if answer.get("notices") != ["Amounts are in USD."] or answer.get("redaction", {}).get("rounding") != "exact":
        raise SystemExit(f"budget_month carries no redaction notices: {answer}")
    print(f"[{era}] notices: {answer['notices']}")
    process.stdin.close()
    code = process.wait(timeout=5)
    if code != 0:
        raise SystemExit(f"helper exited {code} when stdin closed")


def closes_before_the_handshake():
    process = subprocess.run([helper, "--budget", budget, "--root", root], stdin=subprocess.DEVNULL, capture_output=True, timeout=5)
    if process.returncode != 0:
        raise SystemExit(f"helper exited {process.returncode} when stdin closed early: {process.stderr.decode().strip()}")
    print("closed before the handshake: exit 0")


session(modern=False)
session(modern=True)
closes_before_the_handshake()
print("OK")
