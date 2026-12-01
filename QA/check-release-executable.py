"""Reject debug symbols and local home paths in a distribution executable."""

from pathlib import Path
import re
import subprocess
import sys


if len(sys.argv) != 2:
    raise SystemExit("Usage: python3 QA/check-release-executable.py MACH_O")

executable = Path(sys.argv[1])
symbols = subprocess.check_output(["xcrun", "nm", "-ap", executable], text=True)
debug_entries = re.findall(r"^[0-9a-fA-F]+[ \t]+-[ \t]+\S+[ \t]+\S+[ \t]+(.+)$", symbols, re.MULTILINE)
# Xcode's strip leaves a linker marker with no debug objects or paths.
debug_count = sum(entry.split() != ["OPT", "radr://5614542"] for entry in debug_entries)
source_count = sum(bool(re.match(r"(?:OSO|SO)\b", entry)) for entry in debug_entries)
local_count = len(re.findall(r"^[0-9a-fA-F]+\s+[a-z]\s+", symbols, re.MULTILINE))
maximum_locals = 32

data = executable.read_bytes()
account_root = f"{Path.home()}/"
byte_path_count = max(data.count(b"/Users/"), data.count(account_root.encode()))
symbol_path_count = sum("/Users/" in line or account_root in line for line in symbols.splitlines())
evidence = (f"debug-map entries={debug_count}, SO/OSO={source_count}, locals={local_count} "
            f"(limit {maximum_locals}), home-path hits in bytes={byte_path_count}, nm={symbol_path_count}")
if debug_count or source_count or local_count > maximum_locals or byte_path_count or symbol_path_count:
    raise SystemExit(f"FAIL release executable stripping: {evidence}")
print(f"PASS stripped release executable: {evidence}")
