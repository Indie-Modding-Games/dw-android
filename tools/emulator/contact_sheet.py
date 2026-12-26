#!/usr/bin/env python3
"""Joins the shots of every emulator case into one picture per case and one of all of them.

Usage: contact_sheet.py <folder with one folder per case> <out folder>
Each case's folder holds the PNG files and the result.json that run_case.sh writes.
"""
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

CELL_WIDTH = 300
CELL_HEIGHT = 420
TITLE_HEIGHT = 34
LABEL_HEIGHT = 22
GAP = 10
COLUMNS = 8
OVERVIEW_SHOTS = ("launcher-home", "launcher-games", "launcher-settings", "test-scene",
                  "test-scene-resumed", "ui-demo")
BACKGROUND = "#f4f4f2"
INK = "#1c1c1c"
WRONG = "#b3261e"
RIGHT = "#1b6e3c"


def font(size):
    return ImageFont.load_default(size)


def failures(case):
    file = case / "result.json"
    if not file.exists():
        return ["no result.json"]
    return [f"{key}: {value}" for key, value in json.loads(file.read_text()).items()
            if value.startswith("FAILED")]


def title(case):
    wrong = failures(case)
    if wrong:
        return f"{case.name}  -  {'; '.join(wrong)}"[:220], WRONG
    return f"{case.name}  -  ok", RIGHT


def cell(sheet, draw, shot, left, top):
    draw.text((left, top), shot.stem, INK, font(14))
    box = (CELL_WIDTH, CELL_HEIGHT - LABEL_HEIGHT)
    try:
        with Image.open(shot) as picture:
            small = picture.convert("RGB")
            small.thumbnail(box)
    except OSError:
        draw.text((left, top + LABEL_HEIGHT), "unreadable", WRONG, font(14))
        return
    sheet.paste(small, (left, top + LABEL_HEIGHT))


def draw_sheet(rows, target):
    """rows: (title, colour, shots) with at most COLUMNS shots each."""
    width = GAP + COLUMNS * (CELL_WIDTH + GAP)
    height = GAP + sum((TITLE_HEIGHT if text else 0) + (CELL_HEIGHT + GAP if shots else 0)
                       for text, _, shots in rows)
    sheet = Image.new("RGB", (width, height), BACKGROUND)
    draw = ImageDraw.Draw(sheet)
    top = GAP
    for text, colour, shots in rows:
        if text:
            draw.text((GAP, top), text, colour, font(20))
            top += TITLE_HEIGHT
        for column, shot in enumerate(shots):
            cell(sheet, draw, shot, GAP + column * (CELL_WIDTH + GAP), top)
        if shots:
            top += CELL_HEIGHT + GAP
    sheet.save(target)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, out = Path(sys.argv[1]), Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    cases = sorted(folder for folder in source.iterdir() if folder.is_dir())
    if not cases:
        sys.exit(f"contact_sheet: no cases in {source}")
    overview = []
    for case in cases:
        shots = sorted(case.glob("*.png"))
        text, colour = title(case)
        overview.append((text, colour, [shot for name in OVERVIEW_SHOTS for shot in shots if shot.stem == name]))
        if shots:
            rows = [(text if start == 0 else "", colour, shots[start:start + COLUMNS])
                    for start in range(0, len(shots), COLUMNS)]
            draw_sheet(rows, out / f"{case.name}.png")
    draw_sheet(overview, out / "all.png")


if __name__ == "__main__":
    main()
