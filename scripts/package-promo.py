"""Copy the published guide, site pages, and only the static assets they use."""
import argparse
from html.parser import HTMLParser
from pathlib import Path
from shutil import copy2
from urllib.parse import unquote, urlsplit

DOCS = Path(__file__).resolve().parent.parent / "docs"
PAGES = {"index.html", "promo-ko.html", "promo-en.html", "manual-ko.html", "manual-en.html"}
STATIC = {"promo.css", "manual.css", "promo.js"}
PUBLIC_MEDIA = {".png", ".webp", ".mp4", ".gif", ".vtt"}


class LocalURLs(HTMLParser):
    def __init__(self):
        super().__init__()
        self.paths = set()

    def handle_starttag(self, tag, attrs):
        for name, value in attrs:
            if name not in {"src", "href", "poster", "data-motion"} or not value:
                continue
            url = urlsplit(value)
            if not url.scheme and not url.netloc and url.path:
                self.paths.add(unquote(url.path))


def package(destination):
    if destination.exists() and any(destination.iterdir()):
        raise ValueError("Use an empty output directory.")
    files = set(PAGES | STATIC)
    for page in PAGES:
        links = LocalURLs()
        links.feed((DOCS / page).read_text(encoding="utf-8"))
        for path in links.paths:
            if path in {".", "./", "/"} or path in files:
                continue
            candidate = (DOCS / path).resolve(strict=True)
            if path.startswith("media/") and candidate.is_relative_to(DOCS / "media") and candidate.suffix in PUBLIC_MEDIA:
                files.add(path)
            else:
                raise ValueError(f"Unpackaged link in {page}: {path}")
    for relative in sorted(files):
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        copy2(DOCS / relative, target)
    print(f"Packaged {len(files)} site files in {destination}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    package(parser.parse_args().output)
