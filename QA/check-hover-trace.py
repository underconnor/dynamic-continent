#!/usr/bin/env python3
"""Compare actual compositor frames with the pointer sequence on the same clock."""

import csv
import json
import sys


def read_rows(path):
    with open(path, newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def extent(row):
    if not row["top_pt"]:
        return None
    return tuple(float(row[key]) for key in ("top_pt", "bottom_pt", "left_pt", "right_pt"))


def shrank(rect, baseline):
    if rect is None:
        return True
    top, bottom, left, right = rect
    b_top, b_bottom, b_left, b_right = baseline
    return bottom - top < b_bottom - b_top - 1 or right - left < b_right - b_left - 1


def report(frames, inputs, timebase):
    numerator, denominator = map(int, timebase.split("/"))
    ticks_to_ms = numerator / denominator / 1_000_000
    axis = sorted((int(row["mach_time"]), row["status"], extent(row)) for row in frames)
    steps = {row["step"]: int(row["mach_time"]) for row in inputs}
    assert len(axis) > 1 and "under_band" in steps

    def interval(start, end):
        return [frame for frame in axis if steps[start] <= frame[0] < steps[end]]

    def ms(ticks):
        return round(ticks * ticks_to_ms, 1)

    def within(start, end, predicate):
        first = next((row for row in interval(start, end) if predicate(row[2])), None)
        return ms(first[0] - steps[start]) if first is not None else None

    def baseline(step):
        before = [row[2] for row in axis if row[0] < steps[step]]
        return before[-1] if before else None

    result = {
        "band_frames_with_shelf": sum(row[2] is not None for row in interval("system_band", "away_after_band")),
        "initial_visible_ms": within("under_band", "short_side_exit", lambda rect: rect is not None),
    }
    for side in ("side", "lower"):
        start, end = f"short_{side}_exit", f"return_from_{side}"
        base = baseline(start)
        interval_rows = interval(start, end)
        result[f"short_{side}"] = {
            "pointer_away_ms": ms(steps[end] - steps[start]),
            "observed_frames": len(interval_rows),
            "complete_frames": sum(row[1] == "complete" for row in interval_rows),
            "smaller_frames": sum(shrank(row[2], base) for row in interval_rows) if base is not None else None,
            "pre_exit_extent_pt": base,
        }
        start = f"long_{side}_exit"
        base = baseline(start)
        result[f"{side}_close_visible_ms"] = (
            within(start, f"reopen_after_{side}", lambda rect: shrank(rect, base)) if base else None
        )
    base = baseline("far_exit")
    result["far_close_visible_ms"] = next(
        (ms(tick - steps["far_exit"]) for tick, _, rect in axis if tick >= steps["far_exit"] and shrank(rect, base)),
        None,
    ) if base else None
    result["complete_frames_total"] = sum(row[1] == "complete" for row in axis)
    result["unchanged_frame_reports_total"] = sum(row[1] == "idle" for row in axis)
    return result


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("Usage: check-hover-trace.py FRAME_TRACE.csv POINTER_TRACE.csv MACH_NUMER/MACH_DENOM")
    print(json.dumps(report(read_rows(sys.argv[1]), read_rows(sys.argv[2]), sys.argv[3]), ensure_ascii=False, indent=2))
