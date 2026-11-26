"""Prepare the bilingual, silent web films, optional captions and lossless scene photographs."""
import argparse
import json
from pathlib import Path
from shutil import copy2
import subprocess
from PIL import Image


def smooth(start, end):
    t = f"clip((on/30-{start:.3f})/{end-start:.3f},0,1)"
    return f"({t})*({t})*(3-2*({t}))"


def timestamp(time):
    milliseconds = round(time * 1000)
    return f"{milliseconds//3600000:02}:{milliseconds//60000%60:02}:{milliseconds//1000%60:02}.{milliseconds%1000:03}"


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("ffmpeg", type=Path)
    p.add_argument("wide_session", type=Path)
    p.add_argument("close_session", type=Path)
    p.add_argument("language", choices=("ko", "en"))
    p.add_argument("out", type=Path)
    a = p.parse_args()
    lang, out, wide = a.language, a.out, a.wide_session
    (out / "originals").mkdir(parents=True, exist_ok=True)
    marks = json.loads((wide / "timing.json").read_text())
    frame_line = (wide / "stream.log").read_text().split("encoded frames=")[-1]
    duration = int(frame_line.split()[0]) / 30
    # Track the real shelf from the compact widget grid to the taller unfiltered library.
    # Both crops use original 2× pixels from the same continuous wide recording.
    wide_on = smooth(marks["tools"] + .02, marks["tools"] + .81)
    wide_off = smooth(marks["search"] - .48, marks["search"] + .2)
    zoom = f"1.85-0.43*({wide_on})+0.43*({wide_off})"
    filter_ = f"zoompan=z='{zoom}':x='(iw-iw/zoom)/2':y=0:d=1:s=1280x800:fps=30"
    subprocess.run([a.ffmpeg, "-v", "error", "-i", wide/"hero.mp4", "-vf",filter_,
                    "-an", "-c:v", "libx264", "-crf", "18", "-preset", "fast", "-pix_fmt", "yuv420p",
                    "-colorspace","bt709","-color_trc","bt709","-color_primaries","bt709",
                    "-movflags", "+faststart", "-y",out/f"hero-{lang}.mp4"],check=True)
    for key in ("dashboard", "files", "tools", "library", "search", "detail"):
        source = (wide if key == "library" else a.close_session)/(key+".png")
        copy2(source, out / "originals" / f"{key}-{lang}.png")
        im = Image.open(source).convert("RGB")
        if key == "library":
            width = 1520
            left = (im.width - width)//2
            im = im.crop((left,0,left+width,width*5//8)).resize((1280,800),Image.Resampling.LANCZOS)
        im.save(out/f"{key}-{lang}.webp",quality=94,method=6)
    # The poster is an actual hero frame in the same framing and color space as playback.
    poster = subprocess.check_output([a.ffmpeg,"-v","error","-ss","0.4","-i",out/f"hero-{lang}.mp4",
                                      "-frames:v","1","-f","image2pipe","-c:v","png","pipe:1"])
    from io import BytesIO
    Image.open(BytesIO(poster)).convert("RGB").save(out/f"hero-{lang}.webp",quality=95,method=6)
    ko = ["홈에서 날짜, 파리 시각, 메모와 보관함을 확인합니다.",
          "파일 보관함에서 예시 파일 두 개를 확인합니다.",
          "도구 탭에서 도구 찾기를 엽니다.",
          "‘단위’를 검색해 고정하지 않은 단위 변환을 엽니다.",
          "25.4센티미터를 입력하면 10인치로 변환됩니다.",
          "뒤로 가면 검색 결과로 돌아갑니다. 도구 탭을 거쳐 홈을 다시 엽니다."]
    en = ["Home shows the date, Paris time, a note and the file tray.",
          "The file tray contains two example documents.",
          "Open Find a Tool from the Tools tab.",
          "Search for “convert” and open the unpinned Unit Converter.",
          "Enter 25.4 centimetres to get 10 inches.",
          "Back returns to the search results. Return to Tools, then Home."]
    starts = [0,marks["dashboard"]+1.15,marks["files"]+1.65,marks["library"]+.55,
              marks["search"]+.64,marks["back_to_search"]-.25,duration]
    captions = ["WEBVTT", ""]
    for i, line in enumerate(ko if lang == "ko" else en):
        captions += [str(i+1),f"{timestamp(starts[i])} --> {timestamp(starts[i+1])}",line,""]
    (out/f"hero-{lang}.vtt").write_text("\n".join(captions),encoding="utf-8")


if __name__ == "__main__":
    main()
