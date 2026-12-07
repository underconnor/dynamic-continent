"""Copy the published guide, site pages, and only the static assets they use."""
import argparse
from datetime import datetime, timezone
from hashlib import sha256
from html import escape, unescape
from html.parser import HTMLParser
import json
from pathlib import Path, PurePosixPath
import re
from shutil import copy2
import subprocess
from urllib.parse import unquote, urljoin, urlsplit
from xml.etree import ElementTree

DOCS = Path(__file__).resolve().parent.parent / "docs"
PROMO = {"en": "promo-en.html", "ko": "promo-ko.html", "x-default": "./"}
MANUAL = {"en": "manual-en.html", "ko": "manual-ko.html", "x-default": "manual-en.html"}
INDEXABLE = {"index.html", "promo-en.html", "promo-ko.html", "manual-en.html", "manual-ko.html"}
PAGES = INDEXABLE | {"404.html"}
LLMS_FILES = {"llms.txt", "llms-full.txt"}
STATIC = {"promo.css", "manual.css", "promo.js", "manual-en.md", "manual-ko.md"} | LLMS_FILES
PUBLIC_MEDIA = {".png", ".webp", ".avif", ".mp4", ".gif", ".vtt"}
SOCIAL_IMAGES = {language: f"media/v039/social/landscape-{language}.png" for language in ("en", "ko")}
APP_VERSION = "0.3.10"
APP_INSTALLER = f"download/Dynamic-Continent-{APP_VERSION}.dmg"
PUBLIC_METADATA = "<!-- public-page-metadata -->"
ALTERNATE_HREF = re.compile(r'^  <link rel="alternate" hreflang="[^"]+" href="[^"]+">\n', re.MULTILINE)
MARKDOWN_LINK = re.compile(r'(\[[^\]\n]+\]\()([^\s)]+)(\))')
DOWNLOAD_DETAILS = re.compile(
    r'<a class="[^"]*\bapp-download\b[^"]*" href="([^"]+)"',
)
SITEMAP_NS = "http://www.sitemaps.org/schemas/sitemap/0.9"
XHTML_NS = "http://www.w3.org/1999/xhtml"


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


def fact(document, pattern):
    match = re.search(pattern, document)
    return unescape(match[1]) if match else None


def validate_download_copy(pages, installer):
    checksum = sha256(installer).hexdigest()
    sizes = {"en": f"{len(installer)} bytes", "ko": f"{len(installer)} 바이트"}
    button = f"{APP_VERSION} · DMG · {len(installer) / 1_000_000:.1f} MB"
    for language in sizes:
        relative = PROMO[language]
        page = pages[relative]
        free_label = "무료" if language == "ko" else "Free"
        release = f"{button} · {free_label}"
        if (fact(page, r'<p[^>]* id="release-version"[^>]*>([^<]+)</p>') != release
                or DOWNLOAD_DETAILS.findall(page) != [APP_INSTALLER]):
            raise ValueError(f"{relative}: DMG size, price label or download link differs. Expected {release}.")

    for name in ("README.md", "README.ko.md"):
        copy = (DOCS.parent / name).read_text(encoding="utf-8")
        if re.findall(r'^\d+\.\d+\.\d+ · DMG · [^\n]+$', copy, re.MULTILINE) != [button]:
            raise ValueError(f"{name}: DMG size differs. Expected {button}.")

    llms = (
        (DOCS / "llms.txt", ("en",)),
        (DOCS / "llms-full.txt", ("en", "ko")),
    )
    for path, languages in llms:
        copy = path.read_text(encoding="utf-8")
        if re.findall(r'^[^\n]*SHA-256(?:\*\*)? `([^`]+)`', copy, re.MULTILINE) != [checksum] * len(languages):
            raise ValueError(f"{path.name}: SHA-256 differs from {APP_INSTALLER}. Expected {checksum}.")
        expected = [f"{button} ({sizes[language]})" for language in languages]
        if re.findall(r'\d+\.\d+\.\d+ · DMG · [^\n]+? \([^)]+\)', copy) != expected:
            raise ValueError(f"{path.name}: DMG size differs. Expected {', '.join(expected)}.")
    return checksum, sizes["en"]


def alternates(page):
    return MANUAL if page.startswith("manual-") else PROMO


def app_schema(page, source, base, checksum, size):
    language = page.removeprefix("promo-").removesuffix(".html")
    url = urljoin(base, page)
    website = urljoin(base, "./") + "#website"
    download = urljoin(base, APP_INSTALLER)
    schema = {
        "@context": "https://schema.org",
        "@graph": [
            {"@type": "WebSite", "@id": website, "url": urljoin(base, "./"),
             "name": "Dynamic Continent", "inLanguage": ["en", "ko"]},
            {"@type": "WebPage", "@id": url + "#webpage", "url": url,
             "name": fact(source, r'<title>([^<]+)</title>'), "inLanguage": language,
             "isPartOf": {"@id": website}, "mainEntity": {"@id": url + "#app"}},
            {"@type": "SoftwareApplication", "@id": url + "#app", "name": "Dynamic Continent",
             "description": fact(source, r'<p id="app-description">([^<]+)</p>'),
             "operatingSystem": fact(source, r'<span id="release-os">([^<]+)</span>'),
             "softwareVersion": APP_VERSION, "applicationCategory": "UtilitiesApplication",
             "offers": {"@type": "Offer", "price": 0, "priceCurrency": "KRW" if language == "ko" else "USD"},
             "downloadUrl": download, "fileSize": size,
             "encoding": {"@type": "MediaObject", "contentUrl": download, "contentSize": size, "sha256": checksum,
                          "encodingFormat": "application/x-apple-diskimage"},
             "screenshot": urljoin(base, f"media/v0310-site/reshoot/home-{language}.webp"),
             "inLanguage": language},
        ],
    }
    return json.dumps(schema, ensure_ascii=False, indent=2).replace("<", "\\u003c")


def render_page(relative, source, base_url, checksum, size):
    if relative == "404.html":
        start = escape(urlsplit(base_url).path or "/", quote=True) if base_url else "/"
        source = source.replace('href="./"', f'href="{start}"').replace('href="promo.css"', f'href="{start}promo.css"')
        tags = ['<meta name="robots" content="noindex">', f'<link rel="alternate" type="text/plain" href="{start}llms.txt">']
    else:
        base = base_url or ""
        tags = ['<meta name="robots" content="index, follow, max-image-preview:large, max-snippet:-1, max-video-preview:-1">',
                '<link rel="alternate" type="text/plain" href="llms.txt">']
        for language, path in alternates(relative).items():
            href = escape(urljoin(base, path), quote=True)
            tags.append(f'<link rel="alternate" hreflang="{language}" href="{href}">')
        if base_url:
            canonical = escape(urljoin(base, "./" if relative == "index.html" else relative), quote=True)
            tags.append(f'<link rel="canonical" href="{canonical}">')
        if relative.startswith(("promo-", "manual-")):
            language = relative.removesuffix(".html").rsplit("-", 1)[1]
            if base_url:
                image = escape(urljoin(base, SOCIAL_IMAGES[language]), quote=True)
                tags += [f'<meta property="og:image" content="{image}">', f'<meta name="twitter:image" content="{image}">']
        if relative.startswith("manual-"):
            intro = re.search(r'<main\b[^>]*>.*?<p\b[^>]*>(.*?)</p>', source, re.DOTALL)
            if not intro:
                raise ValueError(f"Missing manual introduction in {relative}.")
            description = escape(unescape(re.sub(r"<[^>]+>", "", intro[1])), quote=True)
            title = escape(fact(source, r'<title>([^<]+)</title>'), quote=True)
            markdown = f"manual-{language}.md"
            label = "Markdown 매뉴얼 보기" if language == "ko" else "Read this guide in Markdown"
            source = source[:intro.end()] + f'\n<p><a href="{markdown}">{label}</a></p>' + source[intro.end():]
            tags += [f'<link rel="alternate" type="text/markdown" href="{markdown}">',
                     f'<meta name="description" content="{description}">',
                     '<meta property="og:type" content="website">',
                     f'<meta property="og:title" content="{title}">',
                     f'<meta property="og:description" content="{description}">',
                     '<meta name="twitter:card" content="summary_large_image">']
        if relative.startswith("promo-"):
            schema = app_schema(relative, source, base, checksum, size)
            tags.append(f'<script type="application/ld+json">\n{schema}\n  </script>')
    source = ALTERNATE_HREF.sub("", source)
    metadata = "\n  ".join(tags)
    if PUBLIC_METADATA in source:
        return source.replace(PUBLIC_METADATA, metadata)
    return source.replace("</head>", f"  {metadata}\n</head>", 1)


def last_modified(page):
    try:
        result = subprocess.run(
            ["git", "--no-optional-locks", "log", "-1", "--format=%cs", "--", f"docs/{page}"],
            cwd=DOCS.parent, check=False, text=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        if result.returncode == 0 and result.stdout.strip():
            return result.stdout.strip()
    except OSError:
        pass
    modified = datetime.fromtimestamp((DOCS / page).stat().st_mtime, timezone.utc)
    return modified.date().isoformat()


def write_sitemap(target, base):
    ElementTree.register_namespace("", SITEMAP_NS)
    ElementTree.register_namespace("xhtml", XHTML_NS)
    root = ElementTree.Element(f"{{{SITEMAP_NS}}}urlset")
    for page in sorted(INDEXABLE):
        entry = ElementTree.SubElement(root, f"{{{SITEMAP_NS}}}url")
        ElementTree.SubElement(entry, f"{{{SITEMAP_NS}}}loc").text = urljoin(base, "./" if page == "index.html" else page)
        ElementTree.SubElement(entry, f"{{{SITEMAP_NS}}}lastmod").text = last_modified(page)
        for language, path in alternates(page).items():
            ElementTree.SubElement(entry, f"{{{XHTML_NS}}}link",
                                   rel="alternate", hreflang=language, href=urljoin(base, path))
    ElementTree.indent(root)
    ElementTree.ElementTree(root).write(target, encoding="utf-8", xml_declaration=True)


def package(destination, base_url=None):
    if destination.exists() and any(destination.iterdir()):
        raise ValueError("Use an empty output directory.")
    installer_path = DOCS / APP_INSTALLER
    if installer_path.resolve(strict=True) != installer_path:
        raise ValueError(f"Unexpected installer path: {installer_path}")
    installer = installer_path.read_bytes()
    pages = {page: (DOCS / page).read_text(encoding="utf-8") for page in PAGES}
    checksum, size = validate_download_copy(pages, installer)

    files = PAGES | STATIC | {APP_INSTALLER}
    if base_url:
        files.update(SOCIAL_IMAGES.values())
    for pattern in ("google*.html", "naver*.html"):
        files.update(path.name for path in DOCS.glob(pattern) if path.is_file() and not path.is_symlink())
    for page, source in pages.items():
        links = LocalURLs()
        links.feed(source)
        for path in links.paths:
            if path in {".", "./", "/"} or path in files:
                continue
            candidate = (DOCS / path).resolve(strict=True)
            is_media = (path.startswith("media/") and candidate.is_relative_to(DOCS / "media")
                        and candidate.suffix in PUBLIC_MEDIA)
            if is_media:
                files.add(path)
            else:
                raise ValueError(f"Unpackaged link in {page}: {path}")
    for relative in sorted(files):
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        if relative in PAGES:
            target.write_text(render_page(relative, pages[relative], base_url, checksum, size), encoding="utf-8")
        elif relative == APP_INSTALLER:
            target.write_bytes(installer)
        elif relative in LLMS_FILES and base_url:
            source = (DOCS / relative).read_text(encoding="utf-8")
            absolute = MARKDOWN_LINK.sub(lambda link: link[1] + urljoin(base_url, link[2]) + link[3], source)
            target.write_text(absolute, encoding="utf-8")
        else:
            copy2(DOCS / relative, target)
    if base_url:
        write_sitemap(destination / "sitemap.xml", base_url)
    (destination / ".nojekyll").touch()
    print(f"Packaged {len(files) + 1 + bool(base_url)} site files in {destination}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--base-url", type=normalize_base_url, help="Public site root, including the project path when applicable.")
    arguments = parser.parse_args()
    package(arguments.output, arguments.base_url)
