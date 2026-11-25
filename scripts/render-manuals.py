"""Render the two public manuals. Development dependency: Markdown==3.7."""
from html import escape
from pathlib import Path
from urllib.parse import urlsplit, urlunsplit
from xml.etree.ElementTree import Element
import markdown
from markdown.extensions.toc import slugify_unicode
from markdown.extensions import Extension
from markdown.treeprocessors import Treeprocessor

DOCS = Path(__file__).resolve().parent.parent / "docs"


class ManualLinks(Treeprocessor):
    def run(self, root: Element):
        for link in root.iter("a"):
            parts = urlsplit(link.get("href", ""))
            if not parts.netloc and parts.path in ("manual-en.md", "manual-ko.md"):
                link.set("href", urlunsplit(parts._replace(path=parts.path[:-3] + ".html")))


class PublicManual(Extension):
    def extendMarkdown(self, md):
        md.treeprocessors.register(ManualLinks(md), "manual-links", 1)


def render(language, name, contents, skip):
    source = (DOCS / f"manual-{language}.md").read_text(encoding="utf-8")
    renderer = markdown.Markdown(
        extensions=["tables", "toc", "fenced_code", PublicManual()],
        extension_configs={"toc": {"slugify": slugify_unicode, "toc_depth": "2-2"}},
    )
    body = renderer.convert(source)
    def language_link(code, label):
        current = ' aria-current="page"' if code == language else ""
        return f'<a href="manual-{code}.html" hreflang="{code}" lang="{code}" data-language="{code}" data-clear-fragment{current}>{label}</a>'

    document = f"""<!doctype html>
<html lang="{language}">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>Dynamic Continent — {escape(name)}</title>
  <link rel="icon" href="media/app-icon.png">
  <link rel="alternate" hreflang="en" href="manual-en.html">
  <link rel="alternate" hreflang="ko" href="manual-ko.html">
  <link rel="stylesheet" href="promo.css">
  <link rel="stylesheet" href="manual.css">
  <script defer src="promo.js"></script>
</head>
<body>
  <a class="skip" href="#main">{escape(skip)}</a>
  <header class="site-header"><div class="navbar wrap">
    <a class="brand" href="promo-{language}.html"><img src="media/app-icon.png" width="35" height="35" alt="">Dynamic Continent</a>
    <nav class="language" aria-label="English / 한국어">{language_link("en","English")}{language_link("ko","한국어")}</nav>
  </div></header>
  <div class="guide-layout wrap">
    <nav aria-label="{escape(contents)}" class="guide-contents"><strong>{escape(contents)}</strong>{renderer.toc}</nav>
    <main id="main" class="guide">{body}</main>
  </div>
</body>
</html>
"""
    (DOCS / f"manual-{language}.html").write_text(document, encoding="utf-8")


if __name__ == "__main__":
    render("ko", "사용 매뉴얼", "목차", "본문으로 건너뛰기")
    render("en", "User Guide", "Contents", "Skip to content")
