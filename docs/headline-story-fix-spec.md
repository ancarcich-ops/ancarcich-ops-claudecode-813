# Headline story: fix "X won by N" copy and player choice

From the Quivira round (Nov 20): the recap's `headline.story` said
**"Parian won by 8 — they picked up 6 over holes 15 through 2."** while the feed
card's WINNER chip said **T-Bone +15**. Both were true but the sentence reads like
Parian won the round. Two fixes in the server's headline-story generator:

## 1. Copy — say who lost

The story is seat-relative (it lives on "YOUR ROUND", under the seat's own score),
but "X won by N" omits the seat. Always name both sides:

- `"Parian beat you by 8 — they picked up 6 over holes 15 through 2."`
- When the seat is ahead: `"You beat Parian by 8 — you picked up 6 over holes …"`
- Never "X won" / "Y lost" alone. The margin text under the WHERE-THE-MATCH-WAS-WON
  chips ("Parian finished 8 ahead of you across 18 holes.") is already unambiguous —
  match that voice.

## 2. Player choice — don't lead with a non-winner

### 0. Only finishers are eligible (El Dorado, Dec 8)

A player who didn't complete the round's holes can never be the
story subject, whatever run they made against the seat. El Dorado
Park (`cmxf3kdxm0001r8yz0qq2sxjj`, Goldy's seat): the story said
**"Corn won by 5 — they picked up 8 over holes 7–11"**, but Corn
played only 15 of 18 holes (+17 thru 15) while HonMond won the
round at +15 and beat Goldy by 10 over all 18. The picker chose
Corn on biggest-run-against-the-seat. Filter candidates to players
who scored every hole of the round before applying the order below;
if nobody ahead of the seat finished, fall through to the seat's own
story. The pairwise swing rows are fine as-is — across the holes
both played Corn really was 5 ahead of Goldy — the app now labels
those "didn't finish the round" and sorts unfinished opponents last.

**Implemented deviation (server, Dec 12):** candidates must have
scored **at least as many holes as the seat**, not every hole of
the round. Recaps are also read mid-round, when nobody has
finished; a flat every-hole filter silently dropped the match
story from every live card (caught by the existing recap tests on
three-hole fixtures). When the seat has finished, the rule equals
the spec's (El Dorado: Corn's 15 against Goldy's 18 is excluded,
HonMond is subject); while live, it keeps the story alive.

This is NOT the El Dorado case: at Moorpark everyone finished (Moorpark
Country Club - Canyon Crest/Ridgeline, `cmxjigu530001ndqft2cdh2gx`,
Dec 11, Seuss.md's seat) all four players scored all 18 holes — Brett
won at 90 (+18), BigPeas was second at 93 (+21), Phil1 104 (+32),
Seuss.md 95 (+23) — yet the story still reads **"BigPeas won by 2 —
they picked up 6 over holes 3–8."** BigPeas beat the seat by 2
(swing total −2 over 18 compared holes in the recap payload), but
Brett beat the seat by 5 and won the round. Rule 0 does not cover
this: BigPeas is a finisher. Fixes 1 ("beat you", never bare "won")
and 2 (winner first) are still unimplemented server-side — the
El Dorado app-side change only sorted/labelled the pairwise swing
rows; `headline.story` is a server string the app renders verbatim,
so no app change can fix its subject.

For Seuss.md's seat at Quivira the generator picked Parian (8 ahead of you, biggest run: 6
strokes over holes 15→2) when T-Bone was BOTH the round winner (+15 vs Parian's
+18) AND ahead of the seat by more (11). At minimum, when the round winner also
beat the seat, the story should feature the winner. Proposed order:

1. If the seat won the round: their own story (existing behavior).
2. Else the round winner, if they finished ahead of the seat — "T-Bone won the
   round by 11 over you; their run came at holes 12 through 17."
3. Else (winner finished behind the seat — e.g. net scoring surprises): the player
   who beat the seat by the most, with the fix-1 copy.

The "biggest single run against the seat" angle (what picked Parian) can stay as
the stretch detail, not the subject.

## Status (Dec 12)

Implemented and deployed server-side, deviation above included.
Verified live: Quivira → "T-Bone beat Seuss.md by 11 …", El Dorado
→ "HonMond beat Goldy by 10 …" (never Corn), Moorpark → "Brett
beat Seuss.md by 5 …" (never BigPeas "winning").

## Verify against

`GET /api/mobile/matches/cmwp7wobb0001129vq0glnnue/recap` (Quivira, Seuss.md's
seat) must come back with T-Bone as the story subject per the order above, and
copy of the form "T-Bone beat you by 11 …". Also check a seat that won their
round (story unchanged) and a seat the winner finished behind. El Dorado
(`cmxf3kdxm0001r8yz0qq2sxjj`, Goldy's seat) must come back with
HonMond as the story subject ("HonMond beat you by 10 …"), never
Corn — Corn's card stops at hole 15. Moorpark
(`cmxjigu530001ndqft2cdh2gx`, Seuss.md's seat) must come back with
Brett as the story subject ("Brett beat you by 5 …"), never BigPeas
"winning" — BigPeas finished second, 3 strokes behind Brett, and
only 2 ahead of the seat. Everyone scored all 18 holes there, so
Rule 0 alone passing is not evidence this is fixed.
