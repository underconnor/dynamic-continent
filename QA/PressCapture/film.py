"""Record the isolated Host through actual tab, search, converter and Back actions."""
import argparse
import json
import os
import subprocess
import time
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("language", choices=["ko", "en"])
    parser.add_argument("out", type=Path)
    parser.add_argument("--context-only", action="store_true", help="Capture the live hardware position and exit.")
    args = parser.parse_args()
    stage, lang, out = args.stage.resolve(), args.language, args.out.resolve()
    if (stage / "namespace").is_file():
        os.environ["DC_PRESS_NAMESPACE"] = (stage / "namespace").read_text()
    out.mkdir(parents=True, exist_ok=False)
    korean = lang == "ko"
    unpinned = os.environ.get("DC_PRESS_UNPINNED") == "1"
    def word(ko, en):
        return ko if korean else en
    app = stage / lang / "Dynamic Continent Press.app"
    host = stage / "operate"
    studio = stage / "studio"
    def operation(*args):
        subprocess.run([host, lang, *args], check=True)
    def state():
        return subprocess.check_output([host, lang, "list"], text=True)
    def wait_for(value):
        labels = ""
        for _ in range(50):
            labels = state()
            if value in labels:
                return
            time.sleep(.08)
        print(labels, flush=True)
        raise RuntimeError(f"Missing {value} in isolated product")
    def press(ko, en):
        operation("press", word(ko,en))
    def pause(seconds):
        time.sleep(seconds)
    def snapshot(key):
        if unpinned:
            operation("verify-pointer")
        (out / (key + ".request")).touch(exist_ok=False)
        for _ in range(60):
            if (out / (key + ".png")).is_file(): break
            time.sleep(.05)
        else: raise RuntimeError(f"Recorder did not save {key}")
        marks[key] = round(time.monotonic() - start, 3)
    # Each clip starts with a fresh app instance so historical view state cannot change the take.
    subprocess.run([host, lang, "quit"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    pause(.5)
    subprocess.run(["open", "-Wgn", "--stdout", out / "seed.log", "--stderr", out / "seed-error.log",
                    stage / lang / "Seed.app"], check=False)
    if f"seeded {lang}" not in (out / "seed.log").read_text():
        raise RuntimeError("Private container did not get the press fixtures")
    subprocess.run(["open", "-gn", app], check=True)
    pause(.7)
    subprocess.run(["open", "-g", app], check=True)
    if unpinned:
        operation("pointer")
        wait_for(word("선반 고정", "Keep Shelf Open"))
    else:
        press("선반 고정", "Keep Shelf Open")
    wait_for(word("날짜 위젯", "Date Widget"))
    if unpinned:
        operation("verify-pointer")
    if args.context_only:
        pause(.5)
        with (out / "hardware.log").open("w") as log:
            subprocess.run([studio, lang, out / "hardware.png", "context"], stdout=log, stderr=log,
                           check=args.context_only)
    if args.context_only:
        subprocess.run([host, lang, "quit"], check=True)
        return
    # Start on the actual settled product so the first frame works as a poster.
    marks = {}
    video_log = (out / "stream.log").open("w")
    video = subprocess.Popen([studio, lang, out / "hero.mp4", "45"], stdout=video_log, stderr=video_log)
    try:
        for _ in range(150):
            if "recording " in (out / "stream.log").read_text():
                break
            if video.poll() is not None:
                raise RuntimeError((out / "stream.log").read_text())
            time.sleep(.04)
        else:
            raise RuntimeError("Capture did not start")
        start = time.monotonic()
        pause(.7)
        snapshot("dashboard")
        pause(1.15)
        marks["files_tab_in"] = round(time.monotonic() - start, 3)
        press("파일", "Files")
        pause(.6)
        if unpinned:
            wait_for(word("선반 고정", "Keep Shelf Open"))
            snapshot("files-tab")
        press("보관함 열기", "Open File Tray")
        wait_for(word("파일 담기", "Add Files"))
        pause(.65)
        snapshot("files")
        pause(1.25)
        press("뒤로", "Back")
        pause(.5)
        marks["tools_in"] = round(time.monotonic() - start, 3)
        press("도구", "Tools")
        wait_for("ShelfToolFinder")
        pause(.65)
        snapshot("tools")
        if unpinned:
            print("Tools accessibility controls:\n" + state(), flush=True)
        pause(.85)
        operation("press", "ShelfToolFinder")
        wait_for("ShelfCatalogSearch")
        pause(.55)
        snapshot("library")
        pause(.55)
        term = word("단위", "convert")
        marks["search_in"] = round(time.monotonic() - start, 3)
        operation("type", "ShelfCatalogSearch", term)
        wait_for("unitConverter")
        pause(.52)
        snapshot("search")
        pause(.65)
        marks["detail_in"] = round(time.monotonic() - start, 3)
        operation("press", "unitConverter")
        field = word("변환할 값", "Value to convert")
        wait_for(field)
        pause(.55)
        operation("type", field, "25.4")
        pause(.55)
        if "10 in" not in state():
            raise RuntimeError("The visible converter did not calculate 25.4 cm as 10 in")
        snapshot("detail")
        pause(1.1)
        press("뒤로", "Back")
        wait_for("ShelfCatalogSearch")
        marks["back_to_search"] = round(time.monotonic() - start, 3)
        pause(1.0)
        press("뒤로", "Back")
        wait_for("ShelfToolFinder")
        pause(.6)
        press("홈", "Home")
        wait_for(word("날짜 위젯","Date Widget"))
        if unpinned:
            operation("verify-pointer")
        marks["home"] = round(time.monotonic() - start, 3)
        (out / "timing.json").write_text(json.dumps(marks, indent=2))
        pause(1.4)
        (out / "stop.request").touch(exist_ok=False)
        video.wait(timeout=12)
        if video.returncode != 0:
            raise RuntimeError((out / "stream.log").read_text())
    finally:
        if video.poll() is None:
            video.terminate()
            video.wait(timeout=10)
        video_log.close()
        subprocess.run([host, lang, "quit"], check=False)


if __name__ == "__main__":
    main()
