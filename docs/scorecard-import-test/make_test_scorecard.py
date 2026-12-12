#!/usr/bin/env python3
"""Render a clean, flat test scorecard JPEG with known ground truth.

First-pass fixture for POST /api/mobile/imports/scorecard: printed,
front-on, no skew or blur, so a bad read means the reader — not the
photo. Ground truth is written next to the image as JSON for diffing
against the endpoint response.

Usage: python3 make_test_scorecard.py [output.jpg]
"""
import json
import os
import sys

from PIL import Image, ImageDraw, ImageFont

COURSE = "Quivira Golf Club"
DATE = "2026-11-10"
PARS = [4, 4, 3, 5, 4, 4, 3, 5, 4, 4, 3, 4, 5, 4, 5, 3, 4, 4]
PLAYERS = [
    ("Mike S.", [5, 4, 4, 5, 4, 5, 3, 6, 4, 4, 3, 5, 5, 4, 4, 4, 5, 5]),
    ("Jordan L.", [4, 5, 3, 6, 5, 4, 4, 5, 5, 5, 4, 4, 6, 5, 5, 3, 4, 4]),
]

FONT_DIR = "/usr/share/fonts/truetype/dejavu"


def font(name, size):
    return ImageFont.truetype(os.path.join(FONT_DIR, name), size)


def centered(draw, box, text, fnt, fill=(20, 20, 20)):
    x0, y0, x1, y1 = box
    bbox = draw.textbbox((0, 0), text, font=fnt)
    w, h = bbox[2] - bbox[0], bbox[3] - bbox[1]
    draw.text((x0 + (x1 - x0 - w) / 2 - bbox[0], y0 + (y1 - y0 - h) / 2 - bbox[1]),
              text, font=fnt, fill=fill)


def nine_block(draw, top, holes, title, f_head, f_cell, f_name):
    """One nine: title row, HOLE/PAR rows, one row per player, TOT column."""
    name_w, hole_w, tot_w = 320, 150, 170
    x0 = 60
    row_h = 84
    xs = [x0 + name_w + i * hole_w for i in range(10)]  # 9 holes + TOT edge
    tot_x1 = xs[-1] + tot_w

    def row(y, label, values, fnt, bold_fill=(20, 20, 20)):
        draw.rectangle([x0, y, tot_x1, y + row_h], outline=(120, 120, 120), width=2)
        draw.rectangle([x0 + name_w, y, x0 + name_w, y + row_h], outline=(120, 120, 120), width=2)
        draw.text((x0 + 18, y + row_h // 2 - 22), label, font=f_name, fill=bold_fill)
        for x, v in zip(xs, values):
            draw.line([x, y, x, y + row_h], fill=(120, 120, 120), width=2)
            centered(draw, (x, y, x + hole_w, y + row_h), str(v), fnt)
        draw.line([xs[-1] + tot_w, y, xs[-1] + tot_w, y + row_h], fill=(120, 120, 120), width=2)

    draw.text((x0, top), title, font=f_head, fill=(20, 20, 20))
    y = top + 70
    row(y, "HOLE", holes, f_head)
    row(y + row_h, "PAR", [PARS[h - 1] for h in holes], f_head)
    for name, scores in PLAYERS:
        vals = [scores[h - 1] for h in holes]
        yr = y + row_h * (2 + PLAYERS.index((name, scores)))
        draw.rectangle([x0, yr, tot_x1, yr + row_h], outline=(120, 120, 120), width=2)
        draw.text((x0 + 18, yr + row_h // 2 - 22), name, font=f_name, fill=(20, 20, 20))
        for x, v in zip(xs, vals):
            draw.line([x, yr, x, yr + row_h], fill=(120, 120, 120), width=2)
            centered(draw, (x, yr, x + hole_w, yr + row_h), str(v), f_cell)
        centered(draw, (xs[-1], yr, tot_x1, yr + row_h), str(sum(vals)), f_cell)
        draw.line([tot_x1, yr, tot_x1, yr + row_h], fill=(120, 120, 120), width=2)
    # TOT header
    centered(draw, (xs[-1], y, tot_x1, y + row_h), "TOT", f_head)
    return y + row_h * 4


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "test-scorecard.jpg")
    img = Image.new("RGB", (2400, 1560), (250, 248, 240))
    d = ImageDraw.Draw(img)
    f_course = font("DejaVuSans-Bold.ttf", 72)
    f_date = font("DejaVuSans.ttf", 44)
    f_title = font("DejaVuSans-Bold.ttf", 40)
    f_head = font("DejaVuSans-Bold.ttf", 42)
    f_cell = font("DejaVuSans.ttf", 48)
    f_name = font("DejaVuSans-Bold.ttf", 40)

    d.text((60, 40), COURSE, font=f_course, fill=(20, 20, 20))
    d.text((60, 130), DATE, font=f_date, fill=(80, 80, 80))

    bottom = nine_block(d, 230, list(range(1, 10)), "FRONT NINE", f_head, f_cell, f_name)
    # Fix the front-nine TOT column to front totals, then draw back nine.
    nine_block(d, bottom + 60, list(range(10, 19)), "BACK NINE", f_head, f_cell, f_name)

    img.save(out, "JPEG", quality=88)
    truth = {
        "course": COURSE,
        "date": DATE,
        "pars": {str(i + 1): p for i, p in enumerate(PARS)},
        "players": [
            {"name": n, "scores": {str(i + 1): s for i, s in enumerate(scores)}, "total": sum(scores)}
            for n, scores in PLAYERS
        ],
    }
    with open(os.path.splitext(out)[0] + ".ground-truth.json", "w") as fh:
        json.dump(truth, fh, indent=2)
    print(out, os.path.getsize(out), "bytes")


if __name__ == "__main__":
    main()
