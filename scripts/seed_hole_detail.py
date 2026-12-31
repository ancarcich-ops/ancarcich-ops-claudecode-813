#!/usr/bin/env python3
"""Seed/remove a disposable demo-account round with hole detail, to check the
career summary card. Usage: seed_hole_detail.py summary|seed|delete <matchId>"""
import json, sys, urllib.request
B = "https://sticks-golf.vercel.app/api/mobile"
UID = "cmrw4ewmj000014jg6h7a0u8c"

def call(m, p, body=None, tok=None):
    h = {"Content-Type": "application/json"}
    if tok: h["Authorization"] = "Bearer " + tok
    r = urllib.request.Request(B + p, method=m, headers=h, data=json.dumps(body).encode() if body else None)
    return json.load(urllib.request.urlopen(r))

tok = call("POST", "/auth/login", {"identifier": "user123", "password": "user1234"})["token"]
cmd = sys.argv[1]
if cmd == "delete":
    print(call("DELETE", "/matches/" + sys.argv[2], tok=tok))
elif cmd == "seed":
    m = call("POST", "/matches", {"courseName": "Brookside Golf Club - Course #2", "scoringMode": "GROSS",
        "format": "INDIVIDUAL", "holes": 18, "players": [{"displayName": "user123", "handicap": 0, "userId": UID}]}, tok)
    mid = m.get("id") or m.get("match", {}).get("id") or m.get("matchId")
    d = call("GET", "/matches/" + mid, tok=tok); d = d.get("match", d)
    pid = d["players"][0]["id"]
    holes = []
    for h in range(1, 19):
        call("POST", f"/matches/{mid}/score", {"matchPlayerId": pid, "hole": h, "strokes": 4 + h % 2}, tok)
        row = {"hole": h, "gir": h % 2 == 0, "putts": 2 if h % 3 else 1, "penalties": 1 if h % 9 == 0 else 0}
        if h <= 14:
            row["fairwayHit"] = h <= 9
            if h > 9: row["fairwayMiss"] = "LEFT" if h < 13 else "RIGHT"
        if h % 2: row["greenMiss"] = "SHORT_RIGHT"
        if h in (3, 7): row["sandShots"] = 1
        holes.append(row)
    print(call("POST", f"/matches/{mid}/hole-detail", {"holes": holes}, tok))
    call("POST", f"/matches/{mid}/complete", tok=tok)
    print("match", mid)
print(json.dumps(call("GET", "/me/hole-detail", tok=tok)))
