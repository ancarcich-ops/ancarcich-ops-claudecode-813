#!/usr/bin/env python3
"""Disposable Hammer test round on the demo account.
Usage: hammer_probe.py create|delete <matchId>"""
import datetime, json, sys, urllib.request, urllib.error
B = "https://sticks-golf.vercel.app/api/mobile"
def call(m, p, b=None, t=None):
    h = {"Content-Type": "application/json"}
    if t: h["Authorization"] = "Bearer " + t
    r = urllib.request.Request(B + p, method=m, headers=h, data=json.dumps(b).encode() if b is not None else None)
    try:
        with urllib.request.urlopen(r, timeout=30) as x:
            raw = x.read().decode(); return x.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        raw = e.read().decode()
        try: return e.code, json.loads(raw)
        except Exception: return e.code, {"raw": raw}
tok = call("POST", "/auth/login", {"identifier": "user123", "password": "user1234"})[1]["token"]
if sys.argv[1] == "delete":
    print(call("DELETE", f"/matches/{sys.argv[2]}", t=tok)); sys.exit(0)
_, cat = call("GET", "/courses?q=park", t=tok)
sched = (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=1)).isoformat()
code, created = call("POST", "/matches", {
    "courseName": cat["courses"][0]["name"], "holes": 18, "startingHole": 1,
    "scheduledAt": sched, "scoringMode": "GROSS", "format": "INDIVIDUAL",
    # Alpha is the demo account (user123), linked by userId so the
    # app treats the caller as seated and score entry opens.
    "players": [{"displayName": "Alpha", "handicap": 5, "userId": "cmrw4ewmj000014jg6h7a0u8c"}, {"displayName": "Bravo", "handicap": 9}],
    "sideGames": ["HAMMER"], "sideGameConfigs": {"HAMMER": {"stake": 5}},
}, t=tok)
mid = (created.get("match") or created).get("id")
print(code, mid)
