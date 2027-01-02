Hey — users are asking for comments on rounds, so I need a comments
API on the server. The iOS side is already built against the contract
below and ships gated off: the app only shows comments when the round
payload carries a `comments` key, so you control the launch by when
you start sending it. Full spec is also attached/inline below.

## What to build

### 1. Detail payload — GET /matches/:id

Add a `comments` object, keyed by target, same addressing as reactions:

- `"round"` — comments on the whole round
- `"hole:<matchPlayerId>:<hole>"` — comments on one player's scored
  hole (the same key highlights already use as `reactionKey`)

Each list oldest first (the app renders as sent). One key per target
that has comments. Send `"comments": {}` when shipped-but-empty — that
empty object is the app's on-switch. Omit the key entirely to keep it
off. Per-caller `mine` flag like reactions:

```json
"comments": {
  "round": [
    {
      "id": "cm...",
      "target": "round",
      "matchPlayerId": null,
      "hole": null,
      "authorUserId": "<user id>",
      "displayName": "Seuss.md",
      "handle": "seuss.md",
      "avatarUrl": "https://...",
      "text": "great round today",
      "createdAt": "2027-01-02T21:40:00.000Z",
      "mine": false
    }
  ]
}
```

### 2. POST /matches/:id/comments

Body mirrors the reactions POST pairing rule:

```json
{ "text": "great round" }
{ "text": "that chip-in was obscene", "matchPlayerId": "...", "hole": 7 }
```

- Auth required; anyone who can view the match may comment
  (spectators included), same gate as reactions.
- `matchPlayerId` + `hole` together or neither — 400 otherwise, and
  400 for an unscored hole or a player not in the match.
- Trim `text`; 400 when empty or over 500 characters.
- Suggested rate limit ~30/min/user (429 beyond).
- Respond `{ "ok": true, "comments": [...] }` with the target's FULL
  post-write list, oldest first — the app reconciles from it exactly
  like reaction tallies.

### 3. DELETE /matches/:id/comments/:commentId

- Author or the round's creator; 403 anyone else, 404 unknown id.
- Respond `{ "ok": true, "comments": [...] }` with the target's
  remaining list, oldest first.

## Rollout note — please read

Don't send the `comments` key until report/block (and ideally a
profanity filter) exists. Comments are user-generated content, so the
App Store requires reporting/blocking/filtering around them
(guideline 1.2) before this can go in a submitted build. The app
hides everything while the key is absent, so there's no rush and no
risk in shipping the endpoints dark first.

## Quick acceptance checks

1. POST a round comment as one user → it appears in
   GET /matches/:id under `comments.round`, and a second user's
   fetch of the same match shows it with `mine: false` (author sees
   `mine: true`).
2. POST with `matchPlayerId` + a scored hole → appears under that
   hole's key in the same payload.
3. POST empty text, 501-char text, and hole-without-player → 400s.
4. DELETE as author → gone, response carries the updated list.
   DELETE as a third user → 403.

Not in v1: push notifications for new comments (happy to reuse the
reactions push path later), edits, and replies/nesting.

Thanks!
