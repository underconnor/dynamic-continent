#!/usr/bin/env python3
"""Create and check synthetic files for manual and automated QA."""

import argparse
import base64
import hashlib
import json
from pathlib import Path, PurePosixPath
import tempfile
import zipfile


MANIFEST = "fixture-manifest.json"
FORMAT = "dynamic-continent-qa-v1"
ROOT_PREFIX = "dynamic-continent-qa."
INTAKE = "intake"
FOLDERS = (INTAKE, "other-location", "unsupported-folder")
PNG = (
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8"
    "/x8AAwMCAO+a/wAAAABJRU5ErkJggg=="
)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def create():
    root = Path(tempfile.mkdtemp(prefix=ROOT_PREFIX)).resolve()
    for directory in FOLDERS:
        (root / directory).mkdir()

    files = {
        "intake/sample.txt": b"Dynamic Continent QA: original A\n",
        "other-location/sample.txt": b"Dynamic Continent QA: original B\n",
        "intake/긴 한글 파일 이름과 공백 테스트 1234567890.txt": "합성 테스트 데이터\n".encode(),
        "intake/pixel.png": base64.b64decode(PNG),
        "intake/empty.txt": b"",
    }
    for name, content in files.items():
        (root / name).write_bytes(content)

    archive_name = "intake/sample.zip"
    with zipfile.ZipFile(root / archive_name, "w") as archive:
        archive.writestr(zipfile.ZipInfo("synthetic.txt"), b"Archive QA\n")

    file_hashes = {name: digest(root / name) for name in sorted([*files, archive_name])}
    (root / MANIFEST).write_text(
        json.dumps({"format": FORMAT, "sha256": file_hashes}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(root)
    return 0


def check(root):
    root = root.resolve(strict=True)
    if not root.is_dir() or not root.name.startswith(ROOT_PREFIX):
        raise ValueError("Expected the isolated directory created by this script")

    manifest_path = root / MANIFEST
    if manifest_path.is_symlink():
        raise ValueError("Fixture manifest must be a regular file")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if manifest.get("format") != FORMAT or not manifest.get("sha256"):
        raise ValueError("Missing fixture manifest")

    changed = 0
    for name, expected in manifest["sha256"].items():
        relative = PurePosixPath(name)
        if relative.is_absolute() or ".." in relative.parts:
            raise ValueError("Fixture manifest contains an invalid path")
        path = root / relative
        if path.is_file() and path.resolve() == path and digest(path) == expected:
            print(f"OK {name}")
        else:
            print(f"CHANGED OR MISSING {name}")
            changed += 1
    return 1 if changed else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("create", help="Print the path to a new isolated fixture directory")
    check_parser = commands.add_parser("check", help="Compare original fixture files with their initial hashes")
    check_parser.add_argument("root", type=Path)
    arguments = parser.parse_args()
    if arguments.command == "create":
        return create()
    try:
        return check(arguments.root)
    except (OSError, ValueError) as error:
        parser.exit(2, f"{error}\n")


if __name__ == "__main__":
    raise SystemExit(main())
