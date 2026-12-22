# Stroke index missing for many courses (server data gap)

Date sampled: 2026-12-18 (America/Los_Angeles). Method: took the distinct
courses from the 50 most recent matches in GET /api/mobile/matches, then
fetched GET /api/mobile/matches/:id for one match per course and checked
the `strokeIndex` field. No data was modified.

## Finding

For 10 of the 28 sampled courses the server returns `strokeIndex: null`
on the match detail, even for NET rounds. Courses with a real scorecard
(Griffith Park - Harding, Angeles National, Moorpark Canyon
Crest/Ridgeline) return the full 18-value array.

App impact: the iOS GPS panel cannot show the true "HCP n" (hole handicap
rank) for these courses, and net scoring falls back to the even-spread
allocation (handicap strokes spread over the opening holes) instead of
the real stroke index. The scorecard, hole rail and GPS panel all use that
same fallback, so they agree with each other — but the allocation differs
from the course's real stroke index, which changes who gets a stroke on
which hole.

## Courses returning strokeIndex: null (10 of 28 sampled)

- Brookside Golf Club - Course #2
- Navy Golf Course Seal Beach - Cruiser Course
- Oakmont Country Club (Glendale)
- Pebble Beach Golf Links
- Round Hill Golf & Country Club
- Rustic Canyon Golf Course
- San Clemente Municipal Golf Course
- San Juan Hills Golf Club
- Solmar Golf Links
- The Oregon Golf Club

## Courses returning a full stroke index (18)

- Angeles National Golf Club
- Boundary Oak Golf Course
- Costa Mesa CC - Mesa Linda
- Diablo Creek Golf Course
- El Dorado Park Golf Course
- Goose Creek Golf Club
- Moffett Field Golf Club
- Moorpark Country Club - Canyon Crest/Ridgeline
- Oak Quarry Golf Club
- Quivira Golf Club
- Rancho San Joaquin Golf Course
- Sand Canyon CC - Desert/Mountain
- Sand Canyon CC - Valley/Desert
- Simi Hills Golf Course
- Skylinks at Long Beach
- TPC Colorado
- Talega Golf Club
- Willowick Golf Course


## Update 2026-12-22

Re-checked live: Brookside Golf Club - Course #2 and Oakmont Country
Club (Glendale) now return a full stroke index (the app correctly
suppresses its photo prompt for them). Still returning null: Navy Golf
Course Seal Beach - Cruiser Course, Pebble Beach Golf Links (not in
recent matches; not re-checked), Round Hill Golf & Country Club,
Rustic Canyon Golf Course, San Clemente Municipal Golf Course, San
Juan Hills Golf Club, Solmar Golf Links, The Oregon Golf Club (not
re-checked). The app-side prompt is built and verified against San
Juan Hills.

## Ask

Populate `strokeIndex` in the course catalog for the missing courses
(the published hole handicaps from each course's scorecard), keeping it
in round order as today (e.g. Griffith sends indexes aligned to the
round's hole order). Once the server sends real values, the app shows
"HCP n" on the GPS panel and allocates net strokes by the real indexes
with no app change needed.
