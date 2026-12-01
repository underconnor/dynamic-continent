"""Copy the published guide, site pages, and only the static assets they use."""
import argparse
from html import escape
from html.parser import HTMLParser
from pathlib import Path, PurePosixPath
import re
from shutil import copy2
from urllib.parse import unquote, urljoin, urlsplit

DOCS = Path(__file__).resolve().parent.parent / "docs"
PAGES = {"404.html", "index.html", "promo-ko.html", "promo-en.html", "manual-ko.html", "manual-en.html"}
STATIC = {"promo.css", "manual.css", "promo.js"}
PUBLIC_MEDIA = {".png", ".webp", ".avif", ".mp4", ".gif", ".vtt"}
PRESS_KIT = "media/v0310-site/press-kit-v0310.zip"
PUBLIC_METADATA = "<!-- public-page-metadata -->"
ALTERNATE_HREF = re.compile(r'(<link rel="alternate" hreflang="[^"]+" href=")([^"]+)(")')


class LocalURLs(HTMLParser):
    def __init__(self):
        super().__init__()
        self.paths = set()

    def handle_starttag(self, tag, attrs):
        for name, value in attrs:
            if not value:
                continue
            if name == "srcset":
                for source in value.split(","):
                    candidate, _, _ = source.strip().partition(" ")
                    if candidate:
                        self.add_url(candidate)
            elif name in {"src", "href", "poster", "data-motion"}:
                self.add_url(value)

    def add_url(self, value):
        url = urlsplit(value)
        if not url.scheme and not url.netloc and url.path:
            self.paths.add(str(PurePosixPath(unquote(url.path))))


def normalize_base_url(value):
    url = urlsplit(value)
    if (url.scheme not in {"http", "https"} or not url.hostname or url.username is not None
            or url.query or url.fragment or any(c.isspace() for c in value)):
        raise argparse.ArgumentTypeError("Specify an absolute HTTP(S) base URL without a query or fragment.")
    return value.rstrip("/") + "/"


def page_metadata(page, base_url):
    if not base_url or page == "404.html":
        return ""
    canonical = urljoin(base_url, "" if page == "index.html" else page)
    tags = [f'<link rel="canonical" href="{escape(canonical, quote=True)}">']
    if page in {"promo-ko.html", "promo-en.html"}:
        language = page.removeprefix("promo-").removesuffix(".html")
        image = escape(urljoin(base_url, f"media/v039/social/landscape-{language}.png"), quote=True)
        tags += [f'<meta property="og:image" content="{image}">', f'<meta name="twitter:image" content="{image}">']
    return "\n  ".join(tags)


def render_page(relative, base_url):
    page = (DOCS / relative).read_text(encoding="utf-8")
    if relative == "404.html":
        start = escape(urlsplit(base_url).path or "/", quote=True) if base_url else "/"
        return page.replace('href="./"', f'href="{start}"').replace('href="promo.css"', f'href="{start}promo.css"')
    metadata = page_metadata(relative, base_url)
    if base_url:
        page = ALTERNATE_HREF.sub(lambda match: match[1] + escape(urljoin(base_url, match[2]), quote=True) + match[3], page)
    if PUBLIC_METADATA in page:
        return page.replace(PUBLIC_METADATA, metadata)
    if metadata:
        return page.replace("</head>", f"  {metadata}\n</head>", 1)
    return page


def package(destination, base_url=None):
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
            if (path.startswith("media/") and candidate.is_relative_to(DOCS / "media")
                    and (candidate.suffix in PUBLIC_MEDIA or path == PRESS_KIT)):
                files.add(path)
            else:
                raise ValueError(f"Unpackaged link in {page}: {path}")
    for relative in sorted(files):
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        if relative in PAGES:
            target.write_text(render_page(relative, base_url), encoding="utf-8")
        else:
            copy2(DOCS / relative, target)
    (destination / ".nojekyll").touch()
    print(f"Packaged {len(files) + 1} site files in {destination}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--base-url", type=normalize_base_url, help="Public site root, including the project path when applicable.")
    arguments = parser.parse_args()
    package(arguments.output, arguments.base_url)
