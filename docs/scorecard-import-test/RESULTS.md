# Scorecard import test fixture + results

## Fixture

`make_test_scorecard.py` renders `test-scorecard.jpg`: a clean, flat,
front-on 18-hole card (no skew, blur, or handwriting) so a bad read
indicts the reader, not the photo. Ground truth lives in
`test-scorecard.ground-truth.json` — Quivira Golf Club, 2026-11-10,
pars for 18 holes, two players (Mike S. 79, Jordan L. 81). Note the
printed per-nine TOT cells read 40/39 and 41/40, so a returned
`players[].total` of a per-nine value is the printed total, not an
error.

## Results (2026-12-12, live server, demo account user123)

Sent exactly as the app sends it: raw JPEG, `Content-Type:
image/jpeg`, `Authorization: Bearer <demo token>`,
`POST /api/mobile/imports/scorecard`.

| Case | Result |
| --- | --- |
| Clean test scorecard (first runs) | **503** — "Scorecard reading is unavailable right now" + `"reason":"gateway_rejected"` (~0.8–1.5 s) |
| Clean test scorecard (later, 2026-12-12) | **200, perfect read** — see "Pass" below |
| 0 bytes | 400 — "That file isn't an image." |
| No auth | 401 — "Not signed in" |

The validation and auth paths match the spec. The 503 arrives in
under two seconds, well before any model timeout, which points at
the reader not being configured (no AI key on the server, per the
spec's 503 row) rather than a slow or failing model call — from the
client side that distinction can't be proven, only timed.

## Host check (2026-12-12, follow-up)

The test POSTs went to the **production** host, not a preview or
staging deployment:

- URL: `https://sticks-golf.vercel.app/api/mobile/imports/scorecard`
  — the same base URL hardcoded in the app (`APIClient.swift`,
  `baseURL = https://sticks-golf.vercel.app/api/mobile`).
  `sticks-golf.vercel.app` is the project's production domain alias;
  preview deployments get hashed deployment domains, and none was
  used.
- The custom domain `sticks-golf.app` serves the same deployment:
  same 8-key push-prefs and the same 503 on the import path.
- Same host, same minute: `GET /me/push-prefs` returned all eight
  keys including `addedToRound`, while the authenticated import
  POST returned 503. So the deployment has the new database column
  but the import still fails there — the per-environment-variable
  (preview vs production) explanation does not fit, since the
  request demonstrably landed on production.
- Later responses also carry `"reason": "gateway_rejected"` in the
  503 body (consistent across repeats; the first run's body had no
  `reason` field). That suggests the server reaches its AI gateway
  call and the gateway rejects it — e.g. missing/invalid key on the
  server, unknown model id, or a host allowlist — rather than the
  request never leaving the server. Server-side logs for the
  `x-vercel-id` on a rejected request will say which.

Example rejected request (2026-12-12 11:47 UTC):
`x-vercel-id: pdx1::iad1::vs9jk-1797076048171-0bc46e7381de`,
`x-matched-path: /api/mobile/imports/scorecard`, body
`{"error":"Scorecard reading is unavailable right now. You can still enter the scores by hand.","reason":"gateway_rejected"}`.

Later the same day the endpoint returned **200 with a perfect
read** — course "Quivira Golf Club" matched to
`quivira-golf-club`, date 2026-11-10, roundHoles 18, all 18 pars
correct, Mike S. 79 and Jordan L. 81 with every one of the 36
scores matching ground truth, no warnings, no uncertain flags.
`source` came back `"other"` for the rendered card, which is
display-only. The diff is automated: `check_import.py` replays
the POST and reports PASS/FAIL per cell (see below).

**Cause of the 503s (corrected record):** nothing was wrong with
the server-side gateway configuration, and no config change fixed
it. The config was correct from the moment `AI_GATEWAY_MODEL`
was set. The model, `anthropic/claude-sonnet-5`, is paid, and
the gateway account was on the free tier — the gateway's own
error was "Free tier users do not have access to this model."
Adding $15 of gateway credit unblocked it. For the next 403:
check the billing page before hunting for a config change that
never happened. That error also only surfaced once a real
inference call was made rather than a catalogue read, which is
why a catalogue check and the live endpoint disagreed for most
of a day while both told the truth.

**Next test (skewed/handwritten card):** judge calibration, not
just accuracy. Cells the reader can't read must come back `null`
with `uncertain: true`, never a plausible guess — the app
pre-fills an editable grid, and a confidently wrong 5 is far
harder to catch than a blank. 34/36 with the two misses flagged
beats 36/36 unflagged on an easy card. Run that fixture with
`--uncertain info` so flags are reported, not failed; wrong values
and invented players still fail.

## Re-run

```sh
python3 docs/scorecard-import-test/make_test_scorecard.py   # regenerate image + ground truth
STICKS_TOKEN=<demo token> python3 docs/scorecard-import-test/check_import.py
# or: --token @path/to/token-file   (avoid a raw token in argv: shell history, ps)
# other host: --endpoint https://<preview>/api/mobile/imports/scorecard
# handwritten fixtures: --uncertain info
# real cards (see below): --image real/<card>.jpg --truth real/<card>.ground-truth.json --uncertain info
```

`check_import.py` POSTs the fixture exactly as the app does (raw
JPEG, demo bearer token, production host) and diffs every cell
against `test-scorecard.ground-truth.json`: course name and
match, date, roundHoles, pars 1–18, each player's 18 strokes,
printed totals, uncertain flags, and that no player was returned
who isn't on the card. Uncertain flags are failures by default
(this card is machine-printed, so any doubt is a reader problem).
It exits non-zero on any mismatch, invented player or non-200
response, so it can gate directly.

Re-verified 2026-12-12 after the review fixes: env token +
`--endpoint` only → HTTP 200, PASS (previously that form sent the
URL as the token and got 401). A synthetic payload with a third
player and one uncertain cell fails both checks in default mode;
in `info` mode only the invented player fails. Only
after the clean card reads perfectly is a harder photo (skewed
paper, handwriting) a fair test.

## Real cards, 2026-12-12 (user-supplied)

Ground truth was read by eye from enlarged crops before any
upload (`real/*.ground-truth.json`). Full responses are saved
beside each fixture in `real/`.

**18Birdies screenshot — Griffith Park (Harding), 2023-08-19:**
perfect read, three runs, 72/72 scores, pars, totals; date and
`source:"18birdies"` correct. One run returned the course name
in ALL CAPS as printed on the card (checker now compares
case-insensitively). `matchedCourseId` was null on every run —
the name is right but no course match, so check the course list
for this one. No uncertain flags.

**Paper card — Chester Washington, photo taken sideways on the
cart steering wheel, EZGO holder over the top edge:**

- As uploaded (4032×3024, 2.9 MB): HTTP 502 `gateway_error`,
  three times. Also 502 upright at 2048px and as a whole frame
  at 1600px (4 failures total).
- Cropped to the card (1600px): HTTP 200 twice, and a perfect
  read both times — every legible cell correct (front nine
  41/56/47/52, back nine through hole 15), holes 16–18 null +
  `uncertain: true` (blank on the card, round stopped at 15),
  pars correct using the first value where the card shows 4/5,
  course matched to `chester-washington`, date null (blank on
  card), totals null (IN/TOT blank). The putt/other rows under
  Par were correctly not transcribed as strokes.
- Calibration was exactly right: the three scribbled-over cells
  (AC 11, AA 9, AA 12) came back flagged `uncertain: true` —
  AA 12 read 7, which I could not confirm by eye, so flagged
  and agreed between us. No confidently wrong cells, no
  invented players.

**The finding:** resolution is not the discriminator — framing
is. Whole-frame photos that include the steering wheel and
clutter fail at the gateway (twice-confirmed at two sizes);
the same card cropped reads perfectly. The app downscales to
2400px and sends the whole frame, so a real cart photo like
this one would hit the same 502 in the app today. Options for
the server owner: downscale/crop server-side before the model
call, raise the gateway timeout, or find why the cluttered
frame errors. The reader itself, when it gets the card, is
flawless on this test.

**Third card, same day — upright paper card in a car (T/A/N/E):**
four single-letter players, complete rounds, dashboard and
windshield in frame at the top, no course name or date visible.
Ground truth read by eye first (`real/tane.ground-truth.json`).

- As uploaded (4032×3024): HTTP 200 once — all 72 scores
  correct, printed totals 86/84/79 matched — then HTTP 502
  `gateway_error` on the identical second attempt. Intermittent,
  not deterministic.
- At the app's own preparation (whole frame, 2400px): HTTP 422
  `unreadable` — "That image couldn't be read as a scorecard."
  So in the app today this legible card would most likely show
  the couldn't-read message, not the scores.
- Cropped to the card (1600px): HTTP 200, perfect read again,
  saved as `tane-crop.response.json`.
- Calibration notes: pars on holes 10 and 12 are printed
  '4/5' and '5/4' — the reader returned null for both with a
  warning (correct; neither combination is knowable from the
  card, unlike Chester where it picked the first value).
  Player E's total came back null because OUT/IN/TOT are blank
  on the card even though all 18 cells are legible (cells sum
  to 108; the app's review grid computes totals from cells
  anyway). No course name or date invented — both null, with a
  warning that neither is visible. The AT/NE rows under Par
  were correctly excluded. No uncertain flags needed: every
  cell was legible.

**Updated finding:** across two real car/golf-cart photos, the
reader's accuracy is perfect whenever it answers (144/144
legible cells across Chester-cropped and T/A/N/E), and its
calibration (null + uncertain on blanks, scribbles and
ambiguous print) is right every time. The failure mode is
framing-dependent availability: whole-frame photos including
car/cart clutter fail at the gateway or as unreadable —
Chester 4/4 whole-frame failures, T/A/N/E 1 success, 1× 502,
1× 422 at app size — while the same cards cropped succeed
every time (3/3). Server-side crop/downscale before the model
call remains the fix to prioritise; a retry would also have
saved the T/A/N/E 502.

## 2026-12-12 — app crop-first path (build with crop UI / camera guide)

- Pixel math on point 2 ("crop before the 2400 downscale"): in the
  whole-frame T/A/N/E upload the card already occupied ~2279×1583 of
  the 2400×1800 image; crop-first gives 2400×1667. Card resolution
  barely changes, so crop order does not explain that 422 — the
  clutter (dash, windshield) is the likelier cause. Crop-first still
  matters for small-in-frame cards like Chester.
- Live server, exactly what the app now sends (crop box
  0.04,0.10,0.99,0.98 at full resolution → 2400×1667, 592 KB):
  200, 200, 200, 200, then 422 on a fifth identical upload. Reads
  that succeeded took 54.9 s and 56.5 s; the 422 took 70.3 s. The
  reader is not deterministic on identical input.
- Simulator end-to-end (pick photo → Prepare → CROP → READ): first
  attempt failed client-side at 60 s ("Can't reach Sticks") — the
  app's import timeout was 60 s and reads take ~55 s plus any server
  retry. TRY AGAIN then returned the grid; every visible cell matched
  ground truth, totals 86/84/79/108. Fixed: import timeout now 180 s,
  loading copy says paper cards can take up to a minute.
- Server ask: ~55 s per paper-card read is long; anything that cuts
  model latency (smaller image to the model, faster model for the
  first pass) directly cuts failures and wait.

## 2026-12-14 — #707 live; paper cards now time out every time

- #707 fields are live: a non-image upload returned
  `502 {"reason":"gateway_error","detail":"the gateway returned HTTP 400","upstream":400}`.
  That should be a 400 "That file isn't an image." — the server is
  passing a provider 4xx through as a 502.
- Paper cards: `chester-cropped-card.jpg` (read fine before at ~55 s)
  now returns `502 detail:"the gateway timed out"` at **40.7 s**, every
  time. Simulator: 4/4 attempts (incl. a tighter crop) timed out the
  same way. A ~40 s gateway timeout is shorter than a paper-card read
  (~55 s, measured 54.9 / 56.5 s on 12-12), so paper cards cannot
  succeed at the moment. Screenshots are unaffected: Griffith 200 in
  19.3 s.
- App side: auto-retry only on `upstream` 5xx; a timeout gets a button
  with "The reader took too long on that photo. Try again in a moment,
  or enter the scores by hand." (no longer suggests cropping, which
  doesn't help a timeout).

## 2026-12-14 — full simulator pass before 2.1.1

- Griffith screenshot → review grid → course pick → ME → SAVE ROUND: saved round `cmxnlfh5c000lwhkdnnflye5o` was COMPLETED, 19 Aug 2023, Griffith Park - Harding Course, 18 holes, totals 95/92/122/89, holes 1 and 18 matching the grid. Deleted afterwards (DELETE 200, gone from stats). An earlier pass's round `cmxnkrl6q0001g0nb0c64nk7d` was also verified and deleted.
- Fixed: switching 18 HOLES / FRONT 9 / BACK 9 used to throw away the hidden holes (grid went blank). Hidden holes are now kept and come back. Verified in the simulator, edits included.
- Fixed: tapping a score cell selects its digits, so one Delete clears it.
- Blank holes still block SAVE ("N scores missing"); the note under the grid says so.
- Still open on the server: paper cards hit the gateway timeout at about 40 s (they need about 55 s). A non-image upload returns 502 `upstream:400` instead of 400.

## 2026-12-16 — server sets gateway 55 s / function 60 s; paper cards still miss

- Server now declares both numbers together (gateway waits 55 s,
  function `maxDuration` 60 s), with a test holding gateway timeout
  below the declared function lifetime.
- Live verification after that change:
  - `chester-cropped-card.jpg`: first attempt 422 `unreadable` at
    73.6 s; second attempt **504 `FUNCTION_INVOCATION_TIMEOUT` at
    60.3 s** (plain-text Vercel body, no `detail`/`reason` fields).
  - `tane-cropped-card.jpg`: **504 at 60.3 s**, same timeout body.
- So the 60 s function limit is live, but paper reads measured
  54.9–70.3 s on 2026-12-12 and can exceed 60 s, and no clean 502
  `detail:"the gateway timed out"` came back before the function was
  killed. Paper cards still cannot be relied on; a slower read is
  killed by the platform, not by the gateway handler.
- Screenshots unaffected: Griffith `griffith-18birdies.png` 200 in
  23.9 s.
- Non-image upload still 502 `gateway_error`,
  `detail:"the gateway returned HTTP 400"`, `upstream:400` (2.0 s) —
  should be 400 "That file isn't an image."
- App Store 2.1.1 (build 52) was already submitted before this server
  change landed.

### Same day, later — re-check after the per-request budget fix (#714)

- Server owner found the morning's 73.6 s Chester read was two
  attempts (read + retry), each with its own timeout, so the true
  worst case was double the constant — and past the 60 s lifetime.
  #714 makes the timeout a per-request budget (50 s against the
  60 s lifetime, no retry started when too little time remains),
  and maps a gateway 400 to 422 instead of 502.
- Live re-check:
  - Non-image upload: **422 `reason:"not_a_scorecard"`** in 1.4 s
    (was 502 `upstream:400`). The app treats any 422 as unreadable
    and shows the server message, so the new reason is fine.
  - `tane-cropped-card.jpg`: **clean 502 `detail:"the gateway timed
    out"` at 40.6 s** (was bare 504 at 60.3 s). The app shows "The
    reader took too long on that photo…" with manual entry.
  - `chester-cropped-card.jpg`: intermittent — one attempt still
    **504 `FUNCTION_INVOCATION_TIMEOUT` at 60.2 s**, the next a
    clean **422 `unreadable` at 38.9 s**. So Chester's retry path
    can still overrun the budget sometimes; when it does, the app
    shows the generic "reader didn't answer" retry screen.
  - Griffith screenshot: 200 in 23.0 s, unaffected.

### Same day, final — body-arrival clock merged (144c5dd)

- Server fix: the budget clock keeps running while the response
  body arrives, instead of stopping at the headers, so an overrun
  returns a clean 502 inside the 50 s budget instead of a bare 504.
- Live re-check, all as predicted:
  - `chester-cropped-card.jpg` twice: clean 502 `gateway timed out`
    at 40.6 s, then 422 `unreadable` at 38.2 s. No bare 504.
  - `tane-cropped-card.jpg`: clean 502 at 50.2 s (the full budget).
  - Griffith screenshot: 200 in 21.1 s.
  - Non-image upload: 422 `not_a_scorecard` in 1.1 s.
- Paper cards that genuinely need 55–70 s still cannot succeed
  inside a 60 s function lifetime; they now fail cleanly with the
  timeout message and manual entry. Closing that gap needs a
  longer-lived plan or a faster read (client crop).
- Lesson recorded by the server owner: a first regression test
  passed against the very bug it targeted (a hang in Node exits 0).
  Caught only by reintroducing the bug to watch the test fail —
  for anything time-related, a test never seen to fail hasn't been
  shown to work.

### Same day, later — compact-format measurement blocked by preview protection

- Ran the harness against the #717 preview
  (`sticks-app-git-claude-golfbert-414b74-...vercel.app/api/mobile/imports/scorecard`):
  every request returned HTTP 200 HTML in under a second — the Vercel
  SSO login page, after urllib followed the 302. No fixture reached the
  API, so no timing or accuracy measurement exists yet.
- `curl -i` confirms it: the preview answers 302 to
  `vercel.com/sso-api` ("Protected by Vercel Authentication") for both
  GET and POST. Production (`sticks-golf.vercel.app`) is unaffected and
  still answers the non-image probe with 422 `not_a_scorecard`.
- Needed to measure: the preview protection turned off for that
  deployment, or a protection-bypass secret to send as
  `x-vercel-protection-bypass`. Once either exists, run:
  `check_import.py --endpoint <preview>/api/mobile/imports/scorecard`
  on chester/tane cropped cards (3 runs each, `--uncertain info`),
  Griffith (1 run), and a non-image probe.
- Harness now prints elapsed seconds and can save the raw response
  (`--response-out`).

### 2026-12-16 — compact format measured (abb42bb, header `x-sticks-format: compact`)

Every 200 body carried `format: "compact"` (checked by the harness, which
aborts otherwise). Raw logs: `compact-preview/measurement.log`.

- Non-image: 422 in 2.7 s (was ~1.1 s).
- Griffith screenshot: 200 in **10.3 s**, PASS, all cells match
  (was 21-24 s on verbose) — the saving on a screenshot is real, ~55%.
- T/A/N/E: 200 in 35.4 s PASS, 200 in 34.6 s PASS, then 502 gateway
  timeout at 40.1 s. 2 of 3 read, both cell-perfect.
- Chester: 502 at 40.1 s, 502 at 40.4 s, 422 `unreadable` at 40.0 s.
  0 of 3 read.
- Paper cards overall: 2 of 6 succeed. Every failure ends at ~40 s,
  not the 50 s budget — the same 40 s ceiling seen on 2026-12-14.
- Accuracy where it answered: no wrong cell (3 of 3 successes PASS).
  Sample is small; this is not yet 144/144 across runs.

### 2026-12-16 — compact re-run after d6a328a (attempt cap = full budget)

Raw: `compact-preview2/measurement.log`. Header `x-sticks-format: compact`;
every 200 body had `format: "compact"`.

- chester: 502 gateway timed out at **40.2 s**; 422 unreadable 43.0 s;
  422 unreadable 49.3 s. 0 of 3 read.
- tane: 200 PASS 25.7 s; 422 unreadable 39.4 s; 200 PASS 23.8 s.
  2 of 3 read, both cell-perfect.
- Paper cards: 2 of 6 again. Successful reads got faster (24-26 s, was
  ~35 s). Failure timings are no longer a single wall (39.4, 40.2, 43.0,
  49.3 s), but one clean timeout still landed at 40.2 s, so the cap
  fix may not be live on every instance yet or another 40 s limit exists.
- Three 422 `unreadable` answers at 39-49 s are model answers that the
  server could not use, not aborts - the photo-blame case is not proven
  for or against by these runs. The 422s need their raw reason from the
  server to tell "model returned garbage" from "model gave up".

### 2026-12-16 — build 19baf46: compact re-run with 422 detail

Build stamp `19baf46` confirmed on every response. Raw:
`compact-preview3/`, `verbose-control/`.

- Chester x3 (compact): 422 `unreadable`, **detail "the response was not
  an object"**, `attempts: 2`, at 43.9 / 42.5 / 40.1 s. The model
  answers in prose both times; the retry ran and ate the time.
- T/A/N/E x3 (compact): 200 in 23.4 s, 31.7 s, 49.1 s.
  **Run 1 had a wrong row**: N holes 14-18 read 5,4,5,6,4, truth
  4,5,4,5,6 - the row rotated one place, with nothing flagged
  `uncertain` and N's total still 79 (same digits, same sum). Runs 2
  and 3 PASS. This is the silent shift keyed output was meant to
  prevent, and it was keyed.
- Verbose control, T/A/N/E x4 (parallel): 422 not-an-object attempts 2
  at 39.5 s; 502 timeout 50.1 s; 200 PASS 49.9 s; 502 timeout 50.9 s.
  1 of 4 read, PASS.
- Reading: Chester's 422s are model-side (prose), same cause on verbose,
  not the expander. Compact reads are 2x faster but one of three
  successes was silently wrong; verbose's one success was right (n=1).

### 2026-12-17 — paired accuracy runs, build 7a3320f

Raw: `paired-7a3320f/` (tane-compact.log, tane-verbose.log, chester.log).
Build `7a3320f` confirmed live before running. Sequential runs.
Metric: wrong cells per successful read.

- T/A/N/E compact x6: 6/6 HTTP 200, format "compact", all PASS
  cell-by-cell (72 cells each, 432 total, 0 wrong). Times:
  22.2, 37.5, 31.8, 21.7, 30.3, 35.4 s.
- T/A/N/E verbose x6: 0/6 succeeded - no accuracy rate is computable.
  1x 422 "the response was not an object", attempts 2, 38.3 s;
  5x 502 "the gateway timed out" at 50.1 s.
- Chester compact x3: 0/3 - all 422 "the response was not an object",
  attempts 2, 43.0-43.9 s. Chester verbose x3: 0/3 - 2x same 422
  (41.5, 42.4 s), 1x 502 timeout 50.2 s.
- No shifted row in any successful read this batch. The earlier
  19baf46 compact shift (N holes 14-18) did not recur in 6 reads.
- totalMismatch: never fired. No mismatch warning in any of the 6
  correct compact reads (no false positives observed). Note the
  player objects in these responses carry no totalMismatch key at
  all (name/scores/total/isLikelyMe only), so presence-when-false
  could not be confirmed, and with zero wrong reads this batch
  there is no true-positive case either.

### 2026-12-17 — deploy check after #721 (build 01b69f2), no header

One T/A/N/E read, default request (no `x-sticks-format`): 200 in 29.4 s,
`format: "compact"`, PASS 72/72 cells. `totalMismatch`: T false, A false,
N false (check ran and passed), E absent (no printed total - correct,
not checkable). The app never sent the header (no match in `ios/`).
Raw: `paired-7a3320f/deploy-check-tane.json`.
