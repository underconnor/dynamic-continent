"""Build an IndexNow payload from a packaged site. Submit only with --submit."""

import argparse
import json
from pathlib import Path
import re
import sys
from urllib.parse import urljoin, urlsplit
from urllib.request import Request, urlopen
from xml.etree import ElementTree

SITEMAP_NS = "http://www.sitemaps.org/schemas/sitemap/0.9"
INDEXNOW_ENDPOINT = "https://api.indexnow.org/indexnow"


def indexnow_key_file(directory):
    candidates = [path for path in directory.glob("*.txt") if re.fullmatch(r"[0-9a-fA-F]{32}", path.stem)]
    if len(candidates) != 1:
        raise ValueError(f"{directory}: expected exactly one 32-hex IndexNow key file.")
    key_file = candidates[0]
    if key_file.is_symlink() or not key_file.is_file() or key_file.read_text(encoding="utf-8").strip() != key_file.stem:
        raise ValueError(f"{key_file}: expected a regular UTF-8 file containing its key.")
    return key_file


def build_payload(directory, base_url):
    base = urlsplit(base_url)
    if (base.scheme not in {"http", "https"} or not base.hostname or base.username is not None
            or base.query or base.fragment or any(c.isspace() for c in base_url)):
        raise ValueError("Specify an absolute HTTP(S) base URL without a query or fragment.")
    base_url = base_url.rstrip("/") + "/"
    key_file = indexnow_key_file(directory)
    sitemap = ElementTree.parse(directory / "sitemap.xml").getroot()
    ns = f"{{{SITEMAP_NS}}}"
    urls = [(loc.text or "").strip() for loc in sitemap.findall(f"{ns}url/{ns}loc")]
    if sitemap.tag != f"{ns}urlset" or not 1 <= len(urls) <= 10_000:
        raise ValueError("Expected a sitemap with 1 to 10,000 page URLs.")
    for url in urls:
        if not url.startswith(base_url):
            raise ValueError(f"Sitemap URL is outside the base URL: {url}")
    return {
        "host": base.hostname,
        "key": key_file.stem,
        "keyLocation": urljoin(base_url, key_file.name),
        "urlList": urls,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path, help="Packaged site directory containing sitemap.xml.")
    parser.add_argument("--base-url", required=True, help="Public site root used to build the sitemap.")
    parser.add_argument("--submit", action="store_true", help="POST the payload to api.indexnow.org.")
    args = parser.parse_args()
    try:
        payload = json.dumps(build_payload(args.package, args.base_url), indent=2)
        if args.submit:
            request = Request(INDEXNOW_ENDPOINT, data=payload.encode("utf-8"), method="POST",
                              headers={"Content-Type": "application/json; charset=utf-8"})
            with urlopen(request, timeout=30) as response:
                print(f"IndexNow HTTP {response.status}", file=sys.stderr)
        print(payload)
    except (OSError, ValueError, ElementTree.ParseError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
