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
| Clean test scorecard | **503** — "Scorecard reading is unavailable right now. You can still enter the scores by hand." (~0.8–1.5 s, twice) |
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

## Re-run after the key is configured

```sh
python3 docs/scorecard-import-test/make_test_scorecard.py
TOKEN=<demo token>
curl -X POST -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: image/jpeg' \
  --data-binary @docs/scorecard-import-test/test-scorecard.jpg \
  https://sticks-golf.vercel.app/api/mobile/imports/scorecard
```

Then diff the response against `test-scorecard.ground-truth.json`:
course name, each par, and every player's strokes per hole. Only
after the clean card reads perfectly is a harder photo (skewed
paper, handwriting) a fair test.
