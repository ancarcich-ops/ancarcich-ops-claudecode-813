#!/usr/bin/env python3
"""Server re-tests for Nines player count, Hammer sides and Both-round
teams, on disposable demo rounds that are deleted afterwards."""
import datetime, json, os
exec(open(os.path.join(os.path.dirname(__file__), "hammer_probe.py")).read().split('if sys.argv[1] == "delete"')[0])
course = call("GET", "/courses?q=park", t=tok)[1]["courses"][0]["name"]
_, o = call("GET", "/round-options", t=tok)
print("options:", [(g["kind"], g.get("requiresPlayers", "ABSENT"), g.get("requires18")) for g in o["sideGames"] if g["kind"] in ("NINES", "SIXES", "HAMMER")])

def make(fmt, games, teams=None):
    names = ["Alpha", "Bravo", "Charlie", "Delta"]
    ps = [{"displayName": n, "handicap": 5} for n in names]
    ps[0]["userId"] = "cmrw4ewmj000014jg6h7a0u8c"
    for p, t in zip(ps, teams or []): p["team"] = t
    c, r = call("POST", "/matches", {"courseName": course, "holes": 18, "startingHole": 1,
        "scheduledAt": (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=1)).isoformat(),
        "scoringMode": "GROSS", "format": fmt, "players": ps, "sideGames": games}, t=tok)
    return (r.get("match") or r)["id"]

for fmt, games, teams in (("INDIVIDUAL", ["HAMMER"], None), ("BOTH", ["HAMMER"], [1, 0, 1, 0])):
    mid = make(fmt, games, teams)
    try:
        d = call("GET", f"/matches/{mid}", t=tok)[1]
        p = d["match"]["players"]
        name = {x["id"]: x["displayName"] for x in p}
        s = d.get("hammerSides")
        print(f"\n== {fmt} teams:", [(x["displayName"], x["team"], x.get("seatTeam")) for x in p])
        print("sides:", s and {"a": [name[i] for i in s["a"]], "b": [name[i] for i in s["b"]], "fromConfig": s["fromConfig"]})
        def throw(i):
            c, r = call("POST", f"/matches/{mid}/hammer", {"action": "THROW", "hole": 1, "matchPlayerId": p[i]["id"], "response": "ACCEPTED"}, t=tok)
            print(" throw", p[i]["displayName"], c, r.get("problem") or "", r.get("error") or "")
        if fmt == "INDIVIDUAL":
            throw(2); throw(0); throw(2); throw(0)
        else:
            throw(0); throw(2); throw(1)
        d = call("GET", f"/matches/{mid}", t=tok)[1]
        print("holes:", d["hammerHoles"])
        g = call("GET", f"/matches/{mid}/side-games", t=tok)[1]["games"]
        print("picker:", [(x["kind"], x.get("requiresPlayers", "ABSENT"), x["eligible"], x.get("ineligibleReason")) for x in g if x["kind"] in ("NINES", "SIXES")])
    finally:
        print("delete", call("DELETE", f"/matches/{mid}", t=tok)[0])
