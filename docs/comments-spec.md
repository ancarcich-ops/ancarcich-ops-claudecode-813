# Comments spec (server handoff)

Status: iOS built against this contract, gated off. The iOS comments UI
appears only when the detail payload carries a `comments` key, so the
server controls rollout: send `comments: {}` to turn it on, omit the key
to keep it off. Do not ship the key until report/block + a profanity
filter (or equivalent UGC handling) exists — App Store guideline 1.2
applies to user comments.

## Targets (same addressing as reactions)

- `"round"` — the whole round.
- `"hole:<matchPlayerId>:<hole>"` — one player's scored hole (highlight
  rows: eagles, snowmen, blow-ups). The `MatchHighlight.reactionKey`
  value works as-is.

## Detail payload

`GET /matches/:id` adds:

```json
"comments": {
  "round": [ <Comment>, ... ],
  "hole:<matchPlayerId>:<hole>": [ <Comment>, ... ]
}
```

- One key per target that has comments; `{}` when shipped-but-empty.
- Each list is **oldest first** — the client renders as sent.
- `<Comment>`:

```json
{
  "id": "cm...",
  "target": "hole:<matchPlayerId>:<hole>",
  "matchPlayerId": "<author seat id or null>",
  "hole": 7,
  "authorUserId": "<user id>",
  "displayName": "Seuss.md",
  "handle": "seuss.md",
  "avatarUrl": "https://...",
  "text": "that chip-in was obscene",
  "createdAt": "2027-01-02T21:40:00.000Z",
  "mine": false
}
```

`mine` is per-caller (true when the requesting user authored it), like
reaction tallies. `matchPlayerId`/`hole` are null on round comments.

## POST /matches/:id/comments

Body mirrors the reactions POST pairing rule:

```json
{ "text": "great round", "matchPlayerId": "...", "hole": 7 }
```

Round-level sends `text` alone. Rules:

- Auth required; anyone who can view the match may comment (spectators
  included), same gate as reactions.
- `matchPlayerId` + `hole` together or neither — 400 otherwise, and 400
  for an unscored hole or a player not in the match.
- `text` trimmed server-side; 400 when empty or over 500 characters.
- Suggested rate limit: ~30 comments/min/user (429 beyond).
- Response: `{ "ok": true, "comments": [ ... ] }` — the target's FULL
  post-write list, oldest first (same reconcile pattern as reactions).

## DELETE /matches/:id/comments/:commentId

- Author or the round's creator; 403 for anyone else, 404 unknown id.
- Response: `{ "ok": true, "comments": [ ... ] }` — the deleted-from
  target's remaining list, oldest first.

## Not in v1

- Push notifications for new comments (reactions push exists; comments
  can reuse that path later).
- Edits, nesting/replies, and a standalone comments feed.
- Report/block — required before the `comments` key ships (see top).
