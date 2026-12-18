# Green polygon mix-up (FRONT/BACK yardages wildly off)

## Symptom
On-course GPS panel showed CENTER 396 with FRONT 782 / BACK 817 for the
same hole. FRONT/BACK must be within roughly a green's depth (~±20 yd)
of CENTER, so at least one of the three numbers came from a different
point on the course than the others.

## Root cause (server data, not app math)
The app computes CENTER from `greenLat/greenLng` and FRONT/BACK as the
min/max distance to the vertices of `greenPolygon`. For the affected
course those two fields describe different greens hundreds of yards
apart.

Proof, using test rounds created and deleted via the mobile API
(demo account, no data left behind), measuring each `greenPolygon`
vertex's distance to its own hole's `greenLat/greenLng`:

- Healthy courses (Wilshire, Rancho Park, Rio Hondo, LA Country Club,
  DeBell): every vertex sits 2–32 yd from its green center.
- Brookside Golf Club - Course #1: every hole's vertices sit
  221–1,645 yd from that hole's green center. Each hole's polygon
  centroid lands within 0–6 yd of a Course #2 green:
  hole n carries Course #2 hole n+9's outline (wrapping 18 → 1).
- Brookside Golf Club - Course #2: holes 1–12 and 14–18 are likewise
  far off (39–1,341 yd). Each polygon centroid lands within 1–7 yd of
  a Course #1 green: hole n carries Course #1 hole n's outline,
  except holes 3 and 9, whose outlines are swapped with each other.

So the two Brookside courses exchange outlines, Course #1 additionally
rotated by 9 holes. This looks like the geo lookup joins polygons by
hole number (and a shared facility/complex id) without distinguishing
the sibling course, with an ordering/offset slip on one side.

Reproducing the screenshot: Brookside Course #2 hole 7's polygon
belongs to Course #1 hole 7's green. A player ~396 yd from the
Course #2 green, on the tee line, measures FRONT 782 / BACK 818
against the misassigned outline — the screenshot's 782/817 within
rounding. (Hole/course identification is inferred from the numbers;
the data mix-up itself is measured directly.)

Also noticed, unrelated: Rio Hondo hole 2's outline sits 101–129 yd
from its green center (centroid ~114 yd off), and Oakmont Country
Club (Glendale) hole 9's tee is ~42,565 yd from its green.

## Fix needed server-side
Assign each hole the polygon that belongs to its own course + hole
(Brookside #1/#2 especially), then re-check the other courses above.
A cheap integrity check at ingest/serve time: polygon centroid within
~40 yd of the hole's green center, else drop/repair the polygon.

## App-side guard (already in the app, unshipped)
The app now drops polygon vertices more than 60 yd from the green
center before computing FRONT/BACK or drawing/framing the outline.
With Brookside's data that leaves no vertices, so the panel falls
back to greenFront/greenBack points or CENTER ± 8, and the map frames
the green center point instead of a faraway outline. The server data
fix is still required for correct outlines on those courses.
