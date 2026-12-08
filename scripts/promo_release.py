"""Release facts shared by the site packager and release refresh command."""

from dataclasses import dataclass
from hashlib import sha256
from html import unescape
import re

VERSION_PATTERN = r"[0-9]+\.[0-9]+\.[0-9]+"
READMES = ("README.md", "README.ko.md")
PROMO_PAGES = {"en": "docs/promo-en.html", "ko": "docs/promo-ko.html"}
LLMS_COPY = {"docs/llms.txt": ("en",), "docs/llms-full.txt": ("en", "ko")}
RELEASE_COPY = (*READMES, *PROMO_PAGES.values(), *LLMS_COPY)
DOWNLOAD_DETAILS = re.compile(r'<a class="[^"]*\bapp-download\b[^"]*" href="([^"]+)"')


@dataclass(frozen=True)
class Release:
    version: str
    data: bytes

    @property
    def installer(self):
        return f"download/Dynamic-Continent-{self.version}.dmg"

    @property
    def label(self):
        return f"{self.version} · DMG · {len(self.data) / 1_000_000:.1f} MB"

    @property
    def checksum(self):
        return sha256(self.data).hexdigest()

    def size(self, language="en"):
        return f"{len(self.data)} " + ("바이트" if language == "ko" else "bytes")


def read_release(docs):
    installers = sorted((docs / "download").glob("Dynamic-Continent-*.dmg"))
    if len(installers) != 1:
        raise ValueError("Expected exactly one Dynamic Continent DMG in docs/download/.")
    path = installers[0]
    match = re.fullmatch(rf"Dynamic-Continent-({VERSION_PATTERN})\.dmg", path.name)
    if not match or not path.is_file() or path.resolve() != path:
        raise ValueError(f"Unexpected installer path: {path}")
    return Release(match[1], path.read_bytes())


def read_release_copy(root):
    return {name: (root / name).read_text(encoding="utf-8") for name in RELEASE_COPY}


def validate_download_copy(sources, release):
    for language, relative in PROMO_PAGES.items():
        page = sources[relative]
        free_label = "무료" if language == "ko" else "Free"
        expected = f"{release.label} · {free_label}"
        matches = re.findall(r'<p[^>]* id="release-version"[^>]*>([^<]+)</p>', page)
        if ([unescape(match) for match in matches] != [expected]
                or DOWNLOAD_DETAILS.findall(page) != [release.installer]):
            raise ValueError(f"{relative}: DMG size, price label or download link differs. Expected {expected}.")

    for name in READMES:
        if re.findall(rf'^{VERSION_PATTERN} · DMG · [^\n]+$', sources[name], re.MULTILINE) != [release.label]:
            raise ValueError(f"{name}: DMG size differs. Expected {release.label}.")
        if re.findall(r'https://img\.shields\.io/badge/version-([0-9.]+)-', sources[name]) != [release.version]:
            raise ValueError(f"{name}: version badge differs. Expected {release.version}.")

    checksum = release.checksum
    for name, languages in LLMS_COPY.items():
        copy = sources[name]
        if re.findall(r'^[^\n]*SHA-256(?:\*\*)? `([^`]+)`', copy, re.MULTILINE) != [checksum] * len(languages):
            raise ValueError(f"{name}: SHA-256 differs from {release.installer}. Expected {checksum}.")
        expected = [f"{release.label} ({release.size(language)})" for language in languages]
        if re.findall(rf'{VERSION_PATTERN} · DMG · [^\n]+? \([^)]+\)', copy) != expected:
            raise ValueError(f"{name}: DMG size differs. Expected {', '.join(expected)}.")
        if re.findall(r'\]\((download/[^)]+\.dmg)\)', copy) != [release.installer] * len(languages):
            raise ValueError(f"{name}: download link differs. Expected {release.installer}.")
