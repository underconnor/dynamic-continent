"""Compare Esc, pointer, foreground and screen-frame timestamps on the Mach clock."""

import argparse
import csv
import json
from pathlib import Path


def summarize(input_path, frame_path):
    lines = input_path.read_text().splitlines()
    timebase = next(line.split("=", 1)[1] for line in lines if line.startswith("race_timebase="))
    numerator, denominator = map(int, timebase.split("/"))

    def milliseconds(ticks):
        return round(ticks * numerator / denominator / 1_000_000, 2)

    start = lines.index("race_mach_time,step,front")
    inputs = [
        row for row in csv.DictReader(lines[start:])
        if (row.get("race_mach_time") or "").isdigit()
    ]
    stamps = {row["step"]: int(row["race_mach_time"]) for row in inputs}
    escape = stamps["escape_down"]
    settled = stamps["settled"]
    restored = next((int(row["race_mach_time"]) for row in inputs if row["step"] == "front_change"
                     and row["front"] == "finder"), None)

    with frame_path.open(newline="") as file:
        frames = [
            (int(row["mach_time"]), float(row["bottom_pt"]) - float(row["top_pt"])
             if row["top_pt"] and row["bottom_pt"] else 0.0)
            for row in csv.DictReader(file) if row["status"] == "complete"
        ]
    frames.sort()
    baseline = next((height for time, height in reversed(frames) if time < escape and height > 0), 0)
    race = [(time, height) for time, height in frames if escape <= time <= settled]
    if not baseline or not race:
        raise ValueError("The trace needs a visible baseline and complete frames after Escape.")
    minimum = min(race, key=lambda frame: frame[1])
    shrink = next((time for time, height in race if height < baseline - 2), None)
    reopened = next((time for time, height in race if time > minimum[0] and height > minimum[1] + 2), None)

    return {
        "exit_after_escape_ms": milliseconds(stamps["trigger_exit"] - escape),
        "reenter_after_escape_ms": milliseconds(stamps["trigger_reenter"] - escape),
        "outside_ms": milliseconds(stamps["trigger_reenter"] - stamps["trigger_exit"]),
        "finder_foreground_after_escape_ms": milliseconds(restored - escape) if restored is not None else None,
        "first_smaller_frame_after_escape_ms": milliseconds(shrink - escape) if shrink is not None else None,
        "first_growing_frame_after_escape_ms": milliseconds(reopened - escape) if reopened is not None else None,
        "visible_height_before_escape_pt": baseline,
        "minimum_height_after_escape_pt": minimum[1],
        "minimum_height_after_escape_ms": milliseconds(minimum[0] - escape),
        "complete_frames_after_escape": len(race),
    }


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("input_trace", type=Path)
    cli.add_argument("frame_trace", type=Path)
    options = cli.parse_args()
    print(json.dumps(summarize(options.input_trace, options.frame_trace), indent=2))
