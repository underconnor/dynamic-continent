"""Typeset bilingual sharing images around the actual ScreenCaptureKit stills."""
import argparse
from html import escape
from pathlib import Path
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MEDIA = ROOT / "docs/media/v039"
ICON = ROOT / "docs/media/app-icon.png"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SIZES = {"landscape": (1200, 630), "square": (1080, 1080), "portrait": (1080, 1920)}
COPY = {
    "ko": {
        "platform": "OLED MacBook Pro용",
        "landscape": ("아일랜드 아래,", "나만의 작업 선반."),
        "square": ("필요한 도구를", "이름으로 바로."),
        "portrait": ("오늘의 일정부터", "필요한 도구까지."),
        "dashboard": "홈 대시보드", "tools": "도구 찾기",
    },
    "en": {
        "platform": "For the OLED MacBook Pro",
        "landscape": ("Your workspace,", "below the Island."),
        "square": ("Find a tool.", "Open it right here."),
        "portrait": ("From your day", "to your next tool."),
        "dashboard": "Home dashboard", "tools": "Find a Tool",
    },
}

CSS = """
* {box-sizing:border-box}
html,body {margin:0; overflow:hidden}
body {height:100vh; padding:54px 62px; font-family:-apple-system,BlinkMacSystemFont,'Apple SD Gothic Neo',sans-serif;
      -webkit-font-smoothing:antialiased; color:#161825; background:linear-gradient(138deg,#fff 0%,#fcfcff 58%,#e5e6ff 100%);
      display:flex; flex-direction:column; position:relative}
header {display:flex; gap:14px; align-items:center; font-size:26px; font-weight:650; letter-spacing:-1px}
header img {width:47px; height:47px}
h1 {font-size:59px; line-height:1.05; letter-spacing:-3.4px; font-weight:750; margin:14px 0 0; word-break:keep-all}
h1 span {display:block;color:#4743bd}
small {font-size:21px; font-weight:550; color:#535775; letter-spacing:-.5px}
main {flex:1; min-height:0; display:flex; align-items:center}
figure {margin:0}
.frame {position:relative; overflow:hidden; border-radius:28px; box-shadow:0 16px 55px -20px #25265650}
.frame.hardware {aspect-ratio:912 / 600}
.frame.dashboard {aspect-ratio:990 / 599}
.frame.tools {aspect-ratio:1028 / 461}
.shot {position:absolute;display:block;height:auto}
.hardware .shot {width:100%;left:0;top:0}
.dashboard .shot {width:129.293%;left:-14.646%;top:-2.671%}
.tools .shot {width:124.514%;left:-12.257%;top:-2.603%}
figcaption {font-size:22px; font-weight:600; color:#444962; margin-bottom:14px}
.landscape main {gap:25px}
.landscape article {width:43%}.landscape figure {flex:1}
.square {padding:68px 78px}
.square header,.portrait header {font-size:31px}
.square header img,.portrait header img {width:56px;height:56px}
.square main,.portrait main {display:flex;flex-direction:column;justify-content:center;align-items:stretch}
.square article {margin-bottom:46px}
.square h1,.portrait h1 {font-size:83px;letter-spacing:-4.8px}
.square .frame {width:94%;margin:auto}
.portrait {padding:114px 82px; background:linear-gradient(157deg,#fcfcff 0%,#eef0ff 49%,#e4e5fc 100%)}
.portrait main {gap:40px}
.portrait article {margin-bottom:8px}
.portrait figure {width:88%}
.portrait figure:last-child {align-self:flex-end}
.portrait small,.square small {font-size:25px}
"""

def still(name, language, caption):
    source = "search" if name == "tools" else name
    filename = f"{source}-{language}.png"
    if name == "hardware":
        filename = "hardware-context.png" if language == "ko" else "hardware-context-en.png"
    path = MEDIA / "originals" / filename
    if not path.is_file():
        raise FileNotFoundError(path)
    return f'<figure>{caption}<div class="frame {name}"><img class="shot" src="{path.as_uri()}" alt=""></div></figure>'


def render(chrome, work, shape, language):
    width, height = SIZES[shape]
    copy = COPY[language]
    names = {"landscape": ["hardware"], "square": ["tools"], "portrait": ["dashboard", "tools"]}[shape]
    images = "".join(still(name, language, f'<figcaption>{copy[name]}</figcaption>' if shape == "portrait" else "") for name in names)
    first, second = map(escape, copy[shape])
    html = work / f"{shape}-{language}.html"
    html.write_text(f'''<!doctype html><html lang="{language}"><meta charset="utf-8"><style>{CSS}</style>
<body class="{shape}"><header><img src="{ICON.as_uri()}" alt="">Dynamic Continent</header>
<main><article><small>{copy['platform']}</small><h1>{first}<span>{second}</span></h1></article>{images}</main></body></html>''')
    target = MEDIA / "social" / (html.stem + ".png")
    target.parent.mkdir(exist_ok=True)
    subprocess.run([chrome, "--headless", "--disable-gpu", "--no-first-run", "--disable-background-networking",
                    "--disable-extensions", "--hide-scrollbars", "--force-device-scale-factor=1",
                    f"--user-data-dir={work / 'profile'}", f"--window-size={width},{height}",
                    "--virtual-time-budget=1500", f"--screenshot={target}", html.as_uri()],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if struct.unpack(">II", target.read_bytes()[16:24]) != (width, height):
        raise RuntimeError(f"Unexpected PNG dimensions: {target}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chrome", default=CHROME)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="dc-press-cards-") as temp:
        for locale in COPY:
            for layout in SIZES:
                render(args.chrome, Path(temp), layout, locale)
