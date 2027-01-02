#!/usr/bin/env python3
"""Creates a 4-player Hammer round on the demo account, prints the
throw/undo payload shapes, then deletes it."""
import datetime, json, os, sys
src = open(os.path.join(os.path.dirname(__file__), "hammer_probe.py")).read()
exec(src.split('if sys.argv[1] == "delete"')[0])
_, cat = call("GET", "/courses?q=park", t=tok)
sched = (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=1)).isoformat()
players = [{"displayName": "Alpha", "handicap": 5, "userId": "cmrw4ewmj000014jg6h7a0u8c"}] + [
    {"displayName": n, "handicap": 9} for n in ("Bravo", "Charlie", "Delta")]
code, created = call("POST", "/matches", {
    "courseName": cat["courses"][0]["name"], "holes": 18, "startingHole": 1,
    "scheduledAt": sched, "scoringMode": "GROSS", "format": "INDIVIDUAL",
    "players": players, "sideGames": ["HAMMER"], "sideGameConfigs": {"HAMMER": {"stake": 5}},
}, t=tok)
mid = (created.get("match") or created)["id"]
def show(label):
    _, d = call("GET", f"/matches/{mid}", t=tok)
    m = d["match"]
    print(label, "top:", {k: d[k] for k in d if k.startswith("hammer")},
          "match:", {k: m[k] for k in m if k.startswith("hammer")}, "commentsKey:", "comments" in d or "comments" in m)
    return d
try:
    d = show("before")
    ps = d["match"]["players"]
    print("players:", [{k: v for k, v in p.items() if k in ("id", "displayName", "team", "side", "seat", "teamNumber")} for p in ps], list(ps[0]))
    for i in (0, 1, 2):
        print("throw", i, call("POST", f"/matches/{mid}/hammer", {"action": "THROW", "hole": 1 + i, "matchPlayerId": ps[i]["id"], "response": "ACCEPTED"}, t=tok))
    print("same side?", call("POST", f"/matches/{mid}/hammer", {"action": "THROW", "hole": 1, "matchPlayerId": ps[2]["id"], "response": "ACCEPTED"}, t=tok))
    show("after")
    print("undo", call("POST", f"/matches/{mid}/hammer", {"action": "UNDO", "hole": 1}, t=tok))
    print("undo again", call("POST", f"/matches/{mid}/hammer", {"action": "UNDO", "hole": 1}, t=tok))
    _, pk = call("GET", f"/matches/{mid}/side-games", t=tok)
    print([(g["kind"], g.get("requiresPlayers"), g.get("requires4Players")) for g in pk.get("games", [])])
finally:
    print("delete", call("DELETE", f"/matches/{mid}", t=tok))
