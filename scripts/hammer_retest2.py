#!/usr/bin/env python3
"""Re-tests for Hammer ROUND_TEAMS resolution (server reply 2027-01-02).
Disposable demo rounds, deleted afterwards."""
import datetime, os
exec(open(os.path.join(os.path.dirname(__file__), "hammer_probe.py")).read().split('if sys.argv[1] == "delete"')[0])
course = call("GET", "/courses?q=park", t=tok)[1]["courses"][0]["name"]

def make(players, fmt="BOTH"):
    c, r = call("POST", "/matches", {"courseName": course, "holes": 18, "startingHole": 1,
        "scheduledAt": (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=1)).isoformat(),
        "scoringMode": "GROSS", "format": fmt, "players": players, "sideGames": ["HAMMER"]}, t=tok)
    mid = (r.get("match") or r).get("id")
    print(" create", fmt, c, mid or r)
    return mid

def pl(names, teams=None):
    ps = []
    for i, n in enumerate(names):
        p = {"displayName": n, "handicap": 5}
        if i == 0: p["userId"] = "cmrw4ewmj000014jg6h7a0u8c"
        if teams and teams[i] is not None: p["team"] = teams[i]
        ps.append(p)
    return ps

def probe(label, mid, throw_idx=None):
    d = call("GET", f"/matches/{mid}", t=tok)[1]
    p = d["match"]["players"]; nm = {x["id"]: x["displayName"] for x in p}
    s = d.get("hammerSides") or {}
    print(f"{label}: teams={[(x['displayName'], x.get('team')) for x in p]}")
    print(f"  sides a={[nm.get(i,i) for i in s.get('a',[])]} b={[nm.get(i,i) for i in s.get('b',[])]} source={s.get('source')} fromConfig={s.get('fromConfig')}")
    if throw_idx is not None:
        c, r = call("POST", f"/matches/{mid}/hammer", {"action": "THROW", "hole": 1, "matchPlayerId": p[throw_idx]["id"], "response": "ACCEPTED"}, t=tok)
        d2 = call("GET", f"/matches/{mid}", t=tok)[1]
        print(f"  throw {p[throw_idx]['displayName']}: {c} {r.get('problem','')} {r.get('error','')} holes={d2.get('hammerHoles')}")
        # board rows: look anywhere in payload for side-name rows
        for g in d2.get("sideGames", []):
            if g.get("kind") == "HAMMER":
                print("  HAMMER game:", {k: g[k] for k in g if k not in ("settings",)})
    return d

tests = [
 ("1+2 Both A+C vs B+D, Charlie throws", pl(["Alpha","Bravo","Charlie","Delta"],[1,0,1,0]), "BOTH", 2),
 ("3 Partners in seats 1-2", pl(["Alpha","Charlie","Bravo","Delta"],[1,1,0,0]), "BOTH", 1),
 ("4 Player in neither team", pl(["Alpha","Bravo","Charlie","Delta","Eve"],[1,0,1,0,None]), "BOTH", 4),
 ("5 Twosome no teams", pl(["Alpha","Bravo"]), "INDIVIDUAL", 0),
]
for label, players, fmt, ti in tests:
    print("\n==", label)
    mid = make(players, fmt)
    if not mid: continue
    try: probe(label, mid, ti)
    finally: print(" delete", call("DELETE", f"/matches/{mid}", t=tok)[0])
