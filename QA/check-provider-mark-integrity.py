"""Verify the exact set and bytes of provider marks against the source-kit manifest."""

import argparse
import hashlib
import re
from pathlib import Path


MANIFEST = Path(__file__).resolve().parents[1] / "Resources/ProviderMarks/SOURCES.md"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("marks", type=Path, help="ProviderMarks resource directory to check")
    args = parser.parse_args()

    expected = {}
    for line in MANIFEST.read_text(encoding="utf-8").splitlines():
        if not line.startswith("| ") or "`" not in line:
            continue
        row = re.fullmatch(r"\| [^|]+ \| [^|]+ \| `([^`]+\.png)` \| `([0-9a-f]{64})` \|", line)
        if row is None:
            parser.exit(1, f"Invalid provider mark manifest row: {line}\n")
        path, digest = row.groups()
        name = Path(path).name
        if name in expected:
            parser.exit(1, f"Duplicate provider mark in manifest: {name}\n")
        expected[name] = digest
    if not expected:
        parser.exit(1, "No provider marks in manifest\n")

    actual = {entry.name for entry in args.marks.iterdir()}
    if args.marks.resolve() == MANIFEST.parent:
        actual.discard(MANIFEST.name)
    missing, extra = expected.keys() - actual, actual - expected.keys()
    if missing or extra:
        parser.exit(1, f"Provider mark file set differs: missing={sorted(missing)}, extra={sorted(extra)}\n")
    for name, digest in expected.items():
        file = args.marks / name
        if file.is_symlink() or not file.is_file() or hashlib.sha256(file.read_bytes()).hexdigest() != digest:
            parser.exit(1, f"Provider mark SHA-256 mismatch: {name}\n")
    print(f"PASS {len(expected)} provider marks match source-kit SHA-256 values ({args.marks})")


if __name__ == "__main__":
    main()
