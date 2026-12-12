#!/usr/bin/env python3
"""Run the clean fixture against the live import endpoint and diff cells.

Usage:
    python3 check_import.py [token-or-@file] [--endpoint URL]

Defaults: token from the environment (STICKS_TOKEN) or /tmp/sticks-token;
endpoint https://sticks-golf.vercel.app/api/mobile/imports/scorecard.
Prints a cell-by-cell diff against test-scorecard.ground-truth.json and
exits 1 on any mismatch, error, or missing cells.
"""
import json
import os
import sys
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
IMAGE = os.path.join(HERE, "test-scorecard.jpg")
TRUTH = os.path.join(HERE, "test-scorecard.ground-truth.json")
DEFAULT_ENDPOINT = "https://sticks-golf.vercel.app/api/mobile/imports/scorecard"


def load_token(arg):
    if arg:
        return open(arg[1:]).read().strip() if arg.startswith("@") else arg
    env = os.environ.get("STICKS_TOKEN")
    if env:
        return env
    with open("/tmp/sticks-token") as fh:
        return fh.read().strip()


def post(token, endpoint):
    data = open(IMAGE, "rb").read()
    req = urllib.request.Request(endpoint, data=data, method="POST")
    req.add_header("Authorization", f"Bearer {token}")
    req.add_header("Content-Type", "image/jpeg")
    try:
        with urllib.request.urlopen(req, timeout=120) as resp:
            return resp.status, resp.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def diff(got, truth):
    """Yield (label, status, detail) rows for every expected cell."""
    rows = []
    course = (got.get("course") or {})
    rows.append(("course.name", "OK" if course.get("name") == truth["course"]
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
            rows.append((f"{tp['name']} uncertain", "INFO",
                         f"flagged holes: {uncertain}"))
        rows.append((f"{tp['name']} total", "OK" if gp.get("total") == tp["total"]
                     else "MISS", f"got {gp.get('total')!r} want {tp['total']}"))
    if got.get("warnings"):
        rows.append(("warnings", "INFO", "; ".join(got["warnings"])))
    return rows


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("-")]
    endpoint = DEFAULT_ENDPOINT
    for i, a in enumerate(sys.argv):
        if a == "--endpoint" and i + 1 < len(sys.argv):
            endpoint = sys.argv[i + 1]
    token = load_token(args[0] if args else None)
    status, body = post(token, endpoint)
    print(f"HTTP {status}")
    try:
        payload = json.loads(body)
    except json.JSONDecodeError:
        print(body[:500])
        return 1
    if status != 200:
        print(json.dumps(payload, indent=2))
        return 1

    truth = json.load(open(TRUTH))
    rows = diff(payload, truth)
    failed = 0
    for label, mark, detail in rows:
        if mark == "MISS":
            failed += 1
        print(f"[{mark}] {label}: {detail}")
    print(f"\n{'FAIL' if failed else 'PASS'}: {failed} mismatched checks")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
