#!/bin/bash
set -euo pipefail
project_dir=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$project_dir"
reader=Sources/Host/CodexUsageReader.swift
app_server=Sources/Host/CodexUsageAppServer.swift
xcrun swiftc -swift-version 6 -warnings-as-errors "$reader" "$app_server" \
    QA/CodexUsageChecks.swift -o "$work/reader-checks"
"$work/reader-checks"
xcrun swiftc -swift-version 6 -warnings-as-errors "$reader" "$app_server" \
    Sources/Host/CodexUsageStore.swift Sources/Host/DCLocalization.swift \
    QA/CodexUsageStoreChecks.swift -o "$work/store-checks"
"$work/store-checks"
xcrun swiftc -swift-version 6 -warnings-as-errors -D CODEX_USAGE_QA \
    Tools/CodexUsageQuery.swift -o "$work/query"
python3 - "$work" <<'PY'
import json
from pathlib import Path
import subprocess
import sys

work = Path(sys.argv[1])
fixture = work / "fixture-cli"
driver = """
import json
import sys

def receive():
    return json.loads(sys.stdin.readline())
assert receive()["method"] == "initialize"
print('fixture startup line outside JSON-RPC', flush=True)
print(json.dumps({"id": 1, "result": {}}), flush=True)
assert receive()["method"] == "initialized"
assert receive()["method"] == "account/rateLimits/read"
print(json.dumps(RESPONSE), flush=True)
"""

legacy = {"limitId": "codex", "primary": {"windowDurationMins": 10080, "usedPercent": 98, "resetsAt": 1800000000}}
for reply, expected in [
    ({"result": {"rateLimits": legacy, "rateLimitsByLimitId": {"unrelated": {"primary": {"usedPercent": "invalid"}},
                   "codex": {"limitId": "codex", "primary": {"usedPercent": "invalid"},
                             "secondary": legacy["primary"] | {"usedPercent": 97}}}}}, 97),
    ({"result": {"rateLimits": legacy, "rateLimitsByLimitId": {"codex": {"limitId": "codex", "primary": None}}}}, 98),
    ({"result": {"rateLimits": {"limitId": "other", "primary": legacy["primary"]}}}, None),
    ({"error": {"code": -32600, "message": "codex account authentication required to read rate limits"}}, "signed out"),
]:
    fixture.write_text("#!" + sys.executable + "\nRESPONSE = " + repr({"id": 2} | reply) + "\n" + driver)
    fixture.chmod(0o700)
    payload = json.loads(subprocess.check_output([work / "query", fixture], timeout=12))
    assert "fiveHour" not in payload
    if expected == "signed out":
        assert payload["requiresSignIn"] is True and "weekly" not in payload
    elif expected is None:
        assert "weekly" not in payload and "requiresSignIn" not in payload
    else:
        assert payload["weekly"]["usedPercent"] == expected and "requiresSignIn" not in payload

print("PASS helper tolerates unrelated buckets and startup output, preserves a valid weekly limit, and never borrows quota from another bucket")
PY
