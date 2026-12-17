#!/usr/bin/env python3
"""Run the clean fixture against the live import endpoint and diff cells.

Usage:
    STICKS_TOKEN=... python3 check_import.py [--endpoint URL] [--uncertain miss|info]
    python3 check_import.py --token @path/to/token-file

Token: --token @file, else $STICKS_TOKEN, else /tmp/sticks-token. A raw
token can be passed as --token <value>, but that lands in shell history and
the process list, so prefer the env var or a file.
Endpoint defaults to https://sticks-golf.vercel.app/api/mobile/imports/scorecard.

--uncertain decides how cells the reader flags as uncertain are judged:
  miss (default) - this rendered fixture is machine-legible, so any
                   uncertain flag is a failure.
  info           - for handwritten/skewed fixtures, where flagging a
                   hard cell is the correct behaviour.

Prints a cell-by-cell diff against test-scorecard.ground-truth.json and
exits 1 on any mismatch, error, missing or invented player.
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
IMAGE = os.path.join(HERE, "test-scorecard.jpg")
TRUTH = os.path.join(HERE, "test-scorecard.ground-truth.json")
DEFAULT_ENDPOINT = "https://sticks-golf.vercel.app/api/mobile/imports/scorecard"


def load_token(arg):
    if arg:
        if arg.startswith("@"):
            with open(arg[1:]) as fh:
                return fh.read().strip()
        return arg
    env = os.environ.get("STICKS_TOKEN")
    if env:
        return env
    with open("/tmp/sticks-token") as fh:
        return fh.read().strip()


def post(token, endpoint, image=IMAGE, fmt=None):
    data = open(image, "rb").read()
    req = urllib.request.Request(endpoint, data=data, method="POST")
    req.add_header("Authorization", f"Bearer {token}")
    if fmt:
        req.add_header("x-sticks-format", fmt)
    ctype = "image/png" if image.lower().endswith(".png") else "image/jpeg"
    req.add_header("Content-Type", ctype)
    try:
        with urllib.request.urlopen(req, timeout=120) as resp:
            return resp.status, resp.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def diff(got, truth, uncertain_mode="miss"):
    """Return (label, status, detail) rows for every expected cell."""
    rows = []
    course = (got.get("course") or {})
    def norm(s):
        return " ".join((s or "").split()).casefold()
    rows.append(("course.name", "OK" if norm(course.get("name")) == norm(truth["course"])
                 else "MISS", f"got {course.get('name')!r} want {truth['course']!r}"))
    rows.append(("course.matched", "INFO",
                 f"id={course.get('matchedCourseId')!r} name={course.get('matchedCourseName')!r}"))
    rows.append(("date", "OK" if got.get("date") == truth["date"]
                 else "MISS", f"got {got.get('date')!r} want {truth['date']!r}"))
    rows.append(("roundHoles", "OK" if got.get("roundHoles") == 18
                 else "MISS", f"got {got.get('roundHoles')!r} want 18"))

    pars_got = {h.get("number"): h.get("par") for h in got.get("holes") or []}
    wrong = [(n, pars_got.get(int(n)), p) for n, p in truth["pars"].items()
             if pars_got.get(int(n)) != p]
    rows.append(("pars 1-18", "OK" if not wrong else "MISS",
                 "all match" if not wrong else f"wrong: {wrong}"))

    by_name = {}
    for p in got.get("players") or []:
        by_name[(p.get("name") or "").strip().lower()] = p
    for tp in truth["players"]:
        gp = by_name.get(tp["name"].lower())
        if gp is None:
            rows.append((f"{tp['name']} present", "MISS",
                         f"players returned: {sorted(by_name)}"))
            continue
        scores = {s.get("hole"): s.get("strokes") for s in gp.get("scores") or []}
        bad = [(h, scores.get(int(h)), v) for h, v in tp["scores"].items()
               if scores.get(int(h)) != v]
        uncertain = [s.get("hole") for s in gp.get("scores") or []
                     if s.get("uncertain")]
        rows.append((f"{tp['name']} scores",
                     "OK" if not bad else "MISS",
                     "all 18 match" if not bad else f"wrong (hole, got, want): {bad}"))
        if uncertain:
            rows.append((f"{tp['name']} uncertain",
                         "MISS" if uncertain_mode == "miss" else "INFO",
                         f"flagged holes: {uncertain}"))
        rows.append((f"{tp['name']} total", "OK" if gp.get("total") == tp["total"]
                     else "MISS", f"got {gp.get('total')!r} want {tp['total']}"))
    expected = {tp["name"].lower() for tp in truth["players"]}
    extra = sorted(set(by_name) - expected)
    rows.append(("no invented players", "OK" if not extra else "MISS",
                 "none" if not extra else f"unexpected: {extra}"))
    if got.get("warnings"):
        rows.append(("warnings", "INFO", "; ".join(got["warnings"])))
    return rows


def main():
    ap = argparse.ArgumentParser(description="Diff the scorecard import against ground truth.")
    ap.add_argument("--token", help="@file (preferred) or raw token; default $STICKS_TOKEN or /tmp/sticks-token")
    ap.add_argument("--endpoint", default=DEFAULT_ENDPOINT)
    ap.add_argument("--uncertain", choices=["miss", "info"], default="miss",
                    help="miss for machine-legible fixtures (default), info for handwritten")
    ap.add_argument("--image", default=IMAGE, help="scorecard image (default: clean fixture)")
    ap.add_argument("--truth", default=TRUTH, help="ground-truth JSON (default: clean fixture)")
    ap.add_argument("--format", default="", help="value for x-sticks-format header (e.g. compact)")
    ap.add_argument("--response-out", default="", help="save raw response body to this path")
    args = ap.parse_args()
    token = load_token(args.token)
    started = time.monotonic()
    status, body = post(token, args.endpoint, args.image, args.format)
    print(f"HTTP {status} in {time.monotonic() - started:.1f}s")
    out = args.response_out
    if out:
        open(out, "w").write(body)
    try:
        payload = json.loads(body)
    except json.JSONDecodeError:
        print(body[:500])
        return 1
    if status != 200:
        print(json.dumps(payload, indent=2))
        return 1

    print(f"format field: {payload.get('format')!r}")
    if args.format and payload.get("format") != args.format:
        print("ABORT: format field does not match header; numbers are meaningless")
        return 1
    truth = json.load(open(args.truth))
    rows = diff(payload, truth, args.uncertain)
    failed = 0
    for label, mark, detail in rows:
        if mark == "MISS":
            failed += 1
        print(f"[{mark}] {label}: {detail}")
    print(f"\n{'FAIL' if failed else 'PASS'}: {failed} mismatched checks")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
