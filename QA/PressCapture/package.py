"""Pack only the files explicitly used for this press kit, including earlier feature photographs."""
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[2]
MEDIA = ROOT / "docs" / "media"
PRESS = MEDIA / "v039"
names = {"README.md", "hardware-context.webp", "hardware-context-en.webp",
         "originals/hardware-context.png", "originals/hardware-context-en.png",
         "brand/app-icon-128.png", "brand/app-icon-1024.png"}
for lang in ("ko", "en"):
    for ext in ("mp4", "webp", "vtt"):
        names.add(f"hero-{lang}.{ext}")
    for scene in ("dashboard", "files", "tools", "library", "search", "detail"):
        names.add(f"{scene}-{lang}.webp")
        names.add(f"originals/{scene}-{lang}.png")
    for shape in ("landscape", "square", "portrait"):
        names.add(f"social/{shape}-{lang}.png")
files = {name: PRESS / name for name in names}
for name in ("island-calendar-inline-ko.png", "island-reminders-inline-ko.png", "dashboard-usage-ko.png"):
    files["extras/" + name] = MEDIA / name
for lang in ("ko", "en"):
    files[f"extras/ask-ai-038-{lang}.png"] = MEDIA / "v038" / f"ask-ai-{lang}.png"
out = PRESS / "press-kit.zip"
tmp = out.with_suffix(".zip.tmp")
with ZipFile(tmp, "w", compression=ZIP_DEFLATED, compresslevel=6) as archive:
    for name, path in sorted(files.items()):
        archive.write(path, name)
with ZipFile(tmp) as archive:
    assert set(archive.namelist()) == set(files) and archive.testzip() is None
    for name, path in files.items():
        assert archive.read(name) == path.read_bytes(), name
tmp.replace(out)
print(f"Published {len(files)} press assets and notes in {out.stat().st_size:,} bytes.")
