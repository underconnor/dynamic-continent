"""Render the two silent Dynamic Continent motion illustrations and their posters.

Requires Pillow and FFmpeg. Supply --ffmpeg if the binary is not on PATH.
All visible interface content is fictional and drawn by this file.
"""

import argparse
import math
from pathlib import Path
import subprocess
from functools import lru_cache

from PIL import Image, ImageDraw, ImageFilter, ImageFont


WIDTH, HEIGHT, FPS, DURATION = 980, 780, 30, 15
POSTER_TIME = .95
RETURN_HOME = 13.34
CURRENT_DIR = Path(__file__).resolve().parent
SANS = "/System/Library/Fonts/SFNS.ttf"
KOREAN = "/System/Library/Fonts/AppleSDGothicNeo.ttc"
BLACK, WHITE, MUTED = "#050506", "#f8f9ff", "#b6b6c7"
CARD, TINT, BLUE = "#191a21", "#444651", "#aeb5ff"
TEXT = {
    "en": {
        "finder": "Finder", "file": "File", "view": "View", "menu": "Go",
        "home": "Home", "files": "Files", "usage": "AI Usage", "tools": "Tools",
        "today": "Today", "day": "TUE", "project": "Project review",
        "tray": "Tray", "no_files": "No files yet", "note": "Quick Note", "draft": "Draft outline",
        "reminders": "Reminders", "open": "2 incomplete", "edits": "Edit Widgets",
        "calendar": "Calendar", "month": "November 2026",
        "days": ("S", "M", "T", "W", "T", "F", "S"),
        "date": "Tuesday, November 24", "event": "Design review", "studio": "Studio check-in",
        "time": "10:00–10:30", "time_two": "14:00–14:30", "open_cal": "Open Calendar",
        "window": "Documents", "drop": "Drop to open AirDrop", "hold": "Hold ⌥ to keep in Tray",
        "keep": "Drop to keep in Tray", "file_count": "1 file", "choose": "Choose a receiving device",
        "cancel": "Cancel", "waiting": "Looking for devices…", "added": "Added to Tray",
    },
    "ko": {
        "finder": "Finder", "file": "파일", "view": "보기", "menu": "이동",
        "home": "홈", "files": "파일", "usage": "AI 사용량", "tools": "도구",
        "today": "오늘", "day": "화요일", "project": "프로젝트 검토",
        "tray": "보관함", "no_files": "파일 없음", "note": "빠른 메모", "draft": "초안 개요",
        "reminders": "미리 알림", "open": "미완료 2개", "edits": "위젯 편집",
        "calendar": "캘린더", "month": "2026년 11월",
        "days": ("일", "월", "화", "수", "목", "금", "토"),
        "date": "11월 24일 화요일", "event": "디자인 검토", "studio": "스튜디오 회의",
        "time": "오전 10:00–10:30", "time_two": "오후 2:00–2:30", "open_cal": "캘린더 앱 열기",
        "window": "문서", "drop": "놓아서 AirDrop 열기", "hold": "⌥ 보관함에 담기",
        "keep": "놓아서 보관함에 담기", "file_count": "파일 1개", "choose": "받는 기기 선택",
        "cancel": "취소", "waiting": "기기 검색 중…", "added": "보관함에 담음",
    },
}


@lru_cache(maxsize=None)
def font(size, bold=False, korean=False):
    if korean:
        return ImageFont.truetype(KOREAN, size, index=7 if bold else 4)
    face = ImageFont.truetype(SANS, size)
    if bold:
        face.set_variation_by_name("Bold")
    return face


def text(draw, point, value, size, color=WHITE, *, bold=False, anchor=None, opacity=1):
    korean = any("\uac00" <= character <= "\ud7a3" for character in value)
    draw.text(point, value, font=font(size, bold, korean), fill=shade(color, opacity), anchor=anchor)


def shade(color, opacity):
    return tuple(round(int(color[i:i + 2], 16) * opacity) for i in (1, 3, 5))


def lerp(start, end, amount):
    return start + (end - start) * amount


def blend(start, end, amount):
    return tuple(round(lerp(a, b, amount)) for a, b in zip(start, end))


def ease(start, end, time):
    progress = min(1, max(0, (time - start) / (end - start)))
    return progress * progress * (3 - 2 * progress)


def fade_in_out(time, start, hold, out, end):
    return ease(start, hold, time) * (1 - ease(out, end, time))


def round_rect(draw, box, radius, fill, outline=None, width=1):
    draw.rounded_rectangle(tuple(round(value) for value in box), radius, fill=fill,
                           outline=outline, width=width)


def icon(draw, name, x, y, size, color, width=2):
    def points(*coords):
        return [(x + dx * size, y + dy * size) for dx, dy in coords]

    def line(*coords):
        draw.line(points(*coords), fill=color, width=width, joint="curve")

    def frame(a, b, c, d):
        return [x + a * size, y + b * size, x + c * size, y + d * size]

    if name == "calendar":
        round_rect(draw, frame(.08, .16, .92, .91), 2, None, color, width)
        line((.08, .39), (.92, .39))
        line((.33, .04), (.33, .28))
        line((.68, .04), (.68, .28))
    elif name == "tray":
        line((.08, .55), (.22, .22), (.78, .22), (.92, .55), (.92, .86),
             (.08, .86), (.08, .55), (.33, .55), (.4, .68), (.6, .68), (.67, .55), (.92, .55))
    elif name == "note":
        round_rect(draw, frame(.08, .13, .78, .87), 2, None, color, width)
        line((.39, .57), (.88, .08))
        line((.3, .68), (.55, .6))
    elif name == "reminders":
        draw.ellipse(frame(.04, .04, .96, .96), outline=color, width=width)
        for row in (.34, .51, .68):
            draw.ellipse(frame(.26, row - .037, .333, row + .037), fill=color)
            line((.43, row), (.72, row))
    elif name == "back":
        line((.64, .12), (.25, .50), (.64, .88))
    elif name == "check":
        line((.12, .51), (.4, .78), (.87, .24))
    elif name == "pin":
        line((.29, .18), (.71, .18), (.63, .54), (.77, .63), (.23, .63), (.37, .54), (.29, .18))
        line((.5, .66), (.5, .92))
    elif name == "settings":
        draw.ellipse(frame(.1, .1, .9, .9), outline=color, width=width)
        draw.ellipse(frame(.34, .34, .66, .66), outline=color, width=width)
    elif name == "airdrop":
        for extent in (.37, .68, .97):
            half = extent / 2
            draw.arc(frame(.5 - half, .44 - half, .5 + half, .44 + half), 145, 395, fill=color, width=width)
        line((.5, .44), (.5, .98))
    elif name == "document":
        draw.polygon(points((.18, .03), (.62, .03), (.84, .25), (.84, .96), (.18, .96)), fill=color)
        draw.polygon(points((.62, .04), (.62, .25), (.83, .25)), fill="#999aec")
        for row in (.47, .61, .75):
            draw.line(points((.31, row), (.69, row)), fill="#7b7cb2", width=width)
    elif name == "wifi":
        for extent in (.25, .55, .85):
            half = extent / 2
            draw.arc(frame(.5 - half, .78 - half, .5 + half, .78 + half), 224, 316, fill=color, width=width)
        draw.ellipse(frame(.44, .69, .56, .81), fill=color)
    elif name == "battery":
        round_rect(draw, frame(.02, .24, .88, .74), 2, None, color)
        draw.rectangle(frame(.12, .34, .74, .64), fill=color)
        draw.rectangle(frame(.89, .4, .98, .58), fill=color)


def display_backdrop():
    canvas = Image.new("RGB", (WIDTH, HEIGHT))
    draw = ImageDraw.Draw(canvas)
    for row in range(HEIGHT):
        color = blend((229, 228, 251), (215, 213, 246), row / HEIGHT)
        draw.line((0, row, WIDTH, row), fill=color)
    for x in range(0, WIDTH, 36):
        draw.line((x, 0, x, HEIGHT), fill="#e9e8fb")
    for y in range(0, HEIGHT, 36):
        draw.line((0, y, WIDTH, y), fill="#e9e8fb")

    shadow = Image.new("RGBA", canvas.size)
    shadow_draw = ImageDraw.Draw(shadow)
    round_rect(shadow_draw, (59, 97, 921, 698), 39, (52, 38, 122, 111))
    canvas.paste(shadow.filter(ImageFilter.GaussianBlur(34)), (0, 0),
                 shadow.filter(ImageFilter.GaussianBlur(34)))
    round_rect(draw, (40, 67, 940, 699), 43, "#171722", "#76758e", 2)
    round_rect(draw, (43, 70, 937, 696), 40, "#07080d", "#282934")
    round_rect(draw, (46, 73, 934, 686), 37, "#13152b")
    draw.line((82, 691, 898, 691), fill="#323344")
    draw.line((205, 696, 776, 696), fill="#414255")

    display = Image.new("RGB", (870, 590), "#191a46")
    screen_draw = ImageDraw.Draw(display)
    for y in range(590):
        screen_draw.line((0, y, 870, y), fill=blend((32, 30, 73), (16, 16, 37), y / 590))

    bands = Image.new("RGBA", display.size)
    waves = [
        (380, 95, .5, (113, 76, 247, 160)),
        (426, 100, .84, (69, 111, 234, 150)),
        (473, 100, 1.15, (95, 133, 255, 160)),
        (535, 75, 1.4, (172, 153, 255, 177)),
        (588, 55, 1.6, (128, 101, 241, 120)),
    ]
    for depth, amplitude, slope, color in waves:
        crest = []
        for x in range(0, 873, 3):
            y = depth + amplitude * math.sin(x / 165 + slope) - x * .14
            crest.append((x, y))
        band = Image.new("RGBA", display.size)
        line = ImageDraw.Draw(band)
        line.polygon(crest + [(870, 590), (0, 590)], fill=color)
        bands = Image.alpha_composite(bands, band.filter(ImageFilter.GaussianBlur(21)))
        band_draw = ImageDraw.Draw(bands)
        band_draw.line(crest, fill=(*color[:3], 100), width=1)
    display.paste(bands, (0, 0), bands)
    round_mask = Image.new("L", display.size)
    round_rect(ImageDraw.Draw(round_mask), (0, 0, 869, 589), 31, 255)
    canvas.paste(display, (55, 83), round_mask)
    return canvas


def menu_bar(draw, strings):
    for x, key in ((79, "finder"), (138, "file"), (178, "view"), (223, "menu")):
        text(draw, (x, 102), strings[key], 13, "#d9dbf6", bold=key == "finder")
    for name, x in (("wifi", 788), ("battery", 813)):
        icon(draw, name, x, 103, 17, "#d9dbf6")
    text(draw, (898, 103), "9:41", 13, "#d9dbf6", anchor="ra")
    round_rect(draw, (392, 83, 588, 123), 13, BLACK)
    draw.rectangle((392, 83, 588, 98), fill=BLACK)
    draw.ellipse((483, 94, 497, 108), fill="#191726")
    draw.ellipse((487, 97, 493, 103), fill="#0c0e1c")
    draw.ellipse((489, 98, 491, 100), fill="#313455")


def panel(draw, x, y, width, height):
    round_rect(draw, (x + 2, y + 8, x + width + 2, y + height + 9), 25, "#18182d")
    round_rect(draw, (x, y, x + width, y + height), 25, BLACK, "#33333f")


def draw_home(draw, strings, x, y, width, height, opacity, contains_file):
    inner = x + 18
    round_rect(draw, (inner, y + 17, x + width - 84, y + 50), 10, shade(CARD, opacity))
    tab_width = (width - 103) / 4
    round_rect(draw, (inner + 3, y + 20, inner + tab_width - 3, y + 47), 8, shade(TINT, opacity))
    for index, key in enumerate(("home", "files", "usage", "tools")):
        text(draw, (inner + (index + .5) * tab_width, y + 34), strings[key], 14,
             bold=index == 0, anchor="mm", opacity=opacity)
    icon(draw, "pin", x + width - 69, y + 26, 15, shade(MUTED, opacity))
    icon(draw, "settings", x + width - 41, y + 26, 15, shade(MUTED, opacity))

    tile_width = (width - 46) / 2
    tile_specs = (
        ("calendar", "day", "project"), ("tray", "tray", "file_count" if contains_file else "no_files"),
        ("note", "note", "draft"), ("reminders", "reminders", "open"),
    )
    for slot, (symbol, heading, detail) in enumerate(tile_specs):
        left = inner + slot % 2 * (tile_width + 10)
        top = y + 62 + slot // 2 * 77
        round_rect(draw, (left, top, left + tile_width, top + 67), 12, shade(CARD, opacity))
        if slot == 0:
            text(draw, (left + 12, top + 8), strings[heading], 12, "#f4a0ab", bold=True, opacity=opacity)
            text(draw, (left + 12, top + 24), "24", 29, bold=True, opacity=opacity)
            draw.line((left + 50, top + 12, left + 50, top + 54), fill=shade(TINT, opacity))
            text(draw, (left + 63, top + 15), "10:00", 12, MUTED, opacity=opacity)
            text(draw, (left + 63, top + 31), strings[detail], 15, bold=True, opacity=opacity)
        else:
            icon(draw, symbol, left + 13, top + 15, 14, shade(BLUE, opacity))
            text(draw, (left + 34, top + 13), strings[heading], 13, MUTED, opacity=opacity)
            text(draw, (left + 13, top + 35), strings[detail], 16, bold=True, opacity=opacity)
    footer_opacity = opacity * ease(230, 237, height)
    if footer_opacity > 0:
        text(draw, (x + width - 23, y + height - 21), strings["edits"], 12,
             MUTED, anchor="ra", opacity=footer_opacity)


def draw_calendar(draw, strings, x, y, width, opacity):
    right = x + width
    ink = shade(MUTED, opacity)
    line = shade("#333440", opacity)
    icon(draw, "back", x + 20, y + 20, 14, ink)
    icon(draw, "calendar", x + 45, y + 18, 17, ink)
    text(draw, (x + 71, y + 16), strings["calendar"], 16, bold=True, opacity=opacity)
    draw.line((x + 19, y + 46, right - 19, y + 46), fill=line)
    text(draw, (x + 21, y + 61), strings["month"], 18, bold=True, opacity=opacity)
    today = x + 169
    round_rect(draw, (today, y + 58, today + 43, y + 80), 8, shade(CARD, opacity))
    text(draw, (today + 22, y + 69), strings["today"], 12, anchor="mm", opacity=opacity)
    icon(draw, "back", x + 222, y + 64, 11, ink)
    text(draw, (x + 246, y + 57), "›", 19, MUTED, opacity=opacity)
    for column, day in enumerate(strings["days"]):
        text(draw, (x + 28 + column * 36, y + 101), day, 13, MUTED, anchor="mm", opacity=opacity)
    for row in range(5):
        for column in range(7):
            number = row * 7 + column + 1
            px, py = x + 28 + column * 36, y + 127 + row * 25
            if number == 24:
                draw.ellipse((px - 12, py - 12, px + 12, py + 12), fill=shade("#b45065", opacity))
            display_number = number if number <= 30 else number - 30
            color = WHITE if number <= 30 else "#77778c"
            text(draw, (px, py), str(display_number), 14, color, anchor="mm", opacity=opacity)

    split = x + 277
    draw.line((split, y + 58, split, y + 244), fill=line)
    text(draw, (split + 17, y + 62), strings["today"], 13, "#f19da9", bold=True, opacity=opacity)
    text(draw, (split + 17, y + 81), strings["date"], 19, bold=True, opacity=opacity)
    for index, (event, time) in enumerate((("event", "time"), ("studio", "time_two"))):
        event_y = y + 119 + 55 * index
        round_rect(draw, (split + 17, event_y, split + 20, event_y + 34), 1, shade(BLUE, opacity))
        text(draw, (split + 30, event_y - 3), strings[event], 16, bold=True, opacity=opacity)
        text(draw, (split + 30, event_y + 18), strings[time], 13, MUTED, opacity=opacity)
    draw.line((x + 19, y + 250, right - 19, y + 250), fill=line)
    text(draw, (right - 21, y + 261), strings["open_cal"], 13, MUTED, anchor="ra", opacity=opacity)


def draw_finder(canvas, strings, opacity, file_visible):
    x, y = 109, 367 + 17 * (1 - opacity)
    layer = Image.new("RGBA", (WIDTH, HEIGHT))
    draw = ImageDraw.Draw(layer)
    round_rect(draw, (x + 4, y + 8, x + 526, y + 263), 21, "#262048")
    round_rect(draw, (x, y, x + 524, y + 256), 20, "#e9e8f6", "#9390aa")
    round_rect(draw, (x + 1, y + 1, x + 523, y + 47), 18, "#fbfaff")
    draw.rectangle((x + 1, y + 25, x + 523, y + 47), fill="#fbfaff")
    for i, color in enumerate(("#ee7580", "#e9b454", "#76b688")):
        px = x + 23 + i * 18
        draw.ellipse((px - 5, y + 20, px + 5, y + 30), fill=color)
    text(draw, (x + 100, y + 14), strings["window"], 17, "#32314f", bold=True)
    draw.line((x + 1, y + 47, x + 522, y + 47), fill="#dbd8ef")
    draw.rectangle((x + 1, y + 48, x + 120, y + 238), fill="#dbd9ee")
    for i in range(5):
        start_y = y + 69 + i * 27
        round_rect(draw, (x + 18, start_y, x + 27, start_y + 9), 2, "#a5a1c2")
        round_rect(draw, (x + 34, start_y + 2, x + 90 - i * 3, start_y + 7), 2, "#b3afcd")
    for i in range(3):
        px = x + 210 + i * 110
        if i == 1:
            if file_visible:
                round_rect(draw, (px - 38, y + 63, px + 38, y + 154), 8, "#d9dafa")
                icon(draw, "document", px - 24, y + 67, 48, "#fbfaff")
                text(draw, (px, y + 127), "Brief.pdf", 14, "#303050", anchor="mm")
            continue
        round_rect(draw, (px - 24, y + 80, px + 25, y + 116), 6, "#aaa7ea")
        round_rect(draw, (px - 20, y + 74, px + 4, y + 88), 4, "#aaa7ea")
        round_rect(draw, (px - 28, y + 127, px + 28, y + 132), 2, "#b1add2")
    if opacity < 1:
        layer.putalpha(layer.getchannel("A").point(lambda value: round(value * opacity)))
    canvas.paste(layer, (0, 0), layer)


def draw_target(draw, strings, opacity, option=False, landed=False, y=143):
    width = lerp(218, 394, opacity)
    x = (WIDTH - width) / 2
    height = lerp(45, 116, opacity)
    panel(draw, x, y, width, height)
    if opacity < .24:
        return
    color = "#b2b7ff" if option else "#93ccff"
    symbol = "check" if landed else ("tray" if option else "airdrop")
    title = "added" if landed else ("keep" if option else "drop")
    icon(draw, symbol, x + 20, y + 18, 23, shade(color, opacity), 3)
    text(draw, (x + 20, y + 48), strings[title], 20, bold=True, opacity=opacity)
    if not landed:
        text(draw, (x + 20, y + 78), strings["hold"] if not option else "⌥ Option", 15, MUTED, opacity=opacity)
    icon(draw, "document", x + width - 73, y + 26, 39, shade("#d8d8f7", opacity))
    text(draw, (x + width - 53, y + 76), strings["file_count"], 14, MUTED, anchor="ma", opacity=opacity)


def draw_dialog(canvas, strings, opacity, time):
    layer = Image.new("RGBA", (WIDTH, HEIGHT))
    draw = ImageDraw.Draw(layer)
    left, top = 271, 278 + 10 * (1 - opacity)
    right, bottom = left + 438, top + 283
    round_rect(draw, (left + 7, top + 10, right + 7, bottom + 12), 22, "#141426")
    round_rect(draw, (left, top, right, bottom), 20, "#272734", "#575768")
    text(draw, (left + 24, top + 18), "AirDrop", 21, bold=True)
    draw.line((left + 1, top + 56, right - 1, top + 56), fill="#444455")
    text(draw, (490, top + 77), strings["choose"], 16, MUTED, anchor="ma")
    center = (490, top + 148)
    draw.ellipse((center[0] - 30, center[1] - 30, center[0] + 30, center[1] + 30), fill="#363d6a")
    icon(draw, "airdrop", center[0] - 16, center[1] - 15, 32, "#b5bdff")
    pulse = time * 4
    for index in range(3):
        value = round(125 + 65 * (.5 + .5 * math.sin(pulse - index * .9)))
        px = 478 + 12 * index
        draw.ellipse((px - 2, top + 192, px + 2, top + 196), fill=(value, value, 235))
    text(draw, (490, top + 203), strings["waiting"], 14, MUTED, anchor="ma")
    round_rect(draw, (right - 93, bottom - 44, right - 16, bottom - 14), 8, "#424251")
    text(draw, (right - 55, bottom - 29), strings["cancel"], 14, anchor="mm")
    if opacity < 1:
        layer.putalpha(layer.getchannel("A").point(lambda value: round(value * opacity)))
    canvas.paste(layer, (0, 0), layer)


def cursor(draw, x, y, dragging=False):
    if dragging:
        round_rect(draw, (x + 10, y - 37, x + 53, y + 10), 7, "#6260aa")
        icon(draw, "document", x + 13, y - 42, 38, "#f7f5ff")
    points = [(x, y), (x, y + 22), (x + 6, y + 17), (x + 12, y + 26),
              (x + 16, y + 23), (x + 11, y + 14), (x + 19, y + 14)]
    draw.polygon(points, fill="#121322")
    draw.line(points + [points[0]], fill="#fcfbff", width=2, joint="curve")


def drag_position(time, start, end):
    motion = ease(start, end, time)
    return lerp(429, 484, motion) + 30 * math.sin(motion * math.pi), lerp(463, 116, motion)


def frame(backdrop, strings, time, poster=False):
    canvas = backdrop.copy()
    draw = ImageDraw.Draw(canvas)
    menu_bar(draw, strings)
    returned_home = time >= RETURN_HOME
    if returned_home:
        show_home = fade_in_out(time, RETURN_HOME, 13.69, 14.56, 14.9)
        show_calendar = 0
    else:
        show_home = ease(.22, .9, time) * (1 - ease(4.65, 5.15, time))
        show_calendar = fade_in_out(time, 1.74, 2.2, 4, 4.47)
    if poster:
        show_home, show_calendar = 1, 0
    if show_home > 0:
        width = lerp(235, lerp(440, 555, show_calendar), show_home)
        height = lerp(40, lerp(237, 287, show_calendar), show_home)
        x = (WIDTH - width) / 2
        y = lerp(131, 146, show_home)
        panel(draw, x, y, width, height)
        home_opacity = ease(208, 226, height) * (1 - ease(0, .4, show_calendar))
        if home_opacity > 0:
            draw_home(draw, strings, x, y, width, height, home_opacity, contains_file=returned_home)
        if show_calendar > .69:
            draw_calendar(draw, strings, x, y, width, ease(.69, .95, show_calendar))
    if not poster and .18 < time < 4.65:
        if time < 1.8:
            phase = ease(.75, 1.65, time)
            cursor(draw, lerp(483, 348, phase), lerp(114, 241, phase))
        elif time > 3.72:
            phase = ease(3.72, 4.2, time)
            cursor(draw, lerp(339, 242, phase), lerp(216, 174, phase))
    if 4.82 < time < RETURN_HOME and not poster:
        finder_opacity = fade_in_out(time, 4.82, 5.35, 12.95, RETURN_HOME)
        dragging_first = 5.75 <= time < 7.47
        dragging_second = 10.58 <= time < 12.32
        draw_finder(canvas, strings, finder_opacity, not (dragging_first or dragging_second))
        target = fade_in_out(time, 6.35, 6.92, 7.47, 7.78)
        if target > 0:
            draw_target(draw, strings, target)
        air = fade_in_out(time, 7.48, 7.85, 9.36, 9.74)
        if air > 0:
            draw_dialog(canvas, strings, air, time)
        if 8.87 < time < 9.56:
            phase = ease(8.87, 9.36, time)
            cursor(draw, lerp(578, 653, phase), lerp(468, 531, phase))
        keep = fade_in_out(time, 11.2, 11.73, 12.98, 13.3)
        if keep > 0:
            draw_target(draw, strings, keep, option=True, landed=time >= 12.32)
        if dragging_first:
            cursor(draw, *drag_position(time, 5.75, 7.47), dragging=True)
        elif dragging_second:
            cursor(draw, *drag_position(time, 10.58, 12.32), dragging=True)
        elif 5.2 < time < 5.75 or 9.55 < time < 10.58:
            phase = ease(5.2, 5.75, time) if time < 5.75 else ease(9.55, 10.58, time)
            cursor(draw, lerp(496, 429, phase), lerp(510, 463, phase))
    return canvas


def render(ffmpeg, lang, backdrop):
    strings = TEXT[lang]
    prefix = CURRENT_DIR / f"notch-motion-{lang}"
    frame(backdrop, strings, POSTER_TIME, poster=True).save(prefix.with_suffix(".webp"), quality=88)
    writer = subprocess.Popen([
        ffmpeg, "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24",
        "-s", f"{WIDTH}x{HEIGHT}", "-r", str(FPS), "-i", "-", "-an",
        "-c:v", "libx264", "-preset", "slow", "-crf", "19", "-pix_fmt", "yuv420p",
        "-movflags", "+faststart", str(prefix.with_suffix(".mp4")),
    ], stdin=subprocess.PIPE)
    assert writer.stdin is not None
    with writer.stdin:
        for i in range(FPS * DURATION):
            writer.stdin.write(frame(backdrop, strings, i / FPS).tobytes())
    if writer.wait():
        raise RuntimeError(f"FFmpeg could not render {lang}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--lang", choices=TEXT.keys(), action="append")
    args = parser.parse_args()
    backdrop = display_backdrop()
    for language in args.lang or TEXT:
        render(args.ffmpeg, language, backdrop)
