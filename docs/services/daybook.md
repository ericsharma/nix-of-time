# Daybook

One searchable page per day, built from services already running on trigkey: where you were (Dawarich), what you heard (Koito), how you moved (Endurain), what you saw (Immich) and what you read or wrote (nam-shub). Plan: `plans/014-life-timeline.md`. Code: `github.com/ericsharma/daybook` (private).

| | |
|---|---|
| LAN | https://daybook.local |
| Away | https://daybook.ericsharma.xyz (Pangolin SSO on every path) |
| Module | `hosts/nixos/optional/daybook.nix` |
| Data | Postgres database `daybook`, role `daybook` (peer auth) |
| Backup | `databases` restic job (pg_dumpall) |

## Pages

- `/`: a year of days as a heatmap; darker means more kinds of things happened.
- `/day/YYYY-MM-DD`: totals, a sketch of the route (runs on top), photos, and a timeline of places, runs, listening sessions and notes. ← and → move between days.
- `/search?q=`: full-text search over every event.
- `/on-this-day`: the same date in every year.

## Operate

```bash
systemctl status daybook daybook-ingest.timer
journalctl -u daybook-ingest -n 50          # one line per source per run
sudo systemctl start daybook-ingest         # import the last 3 h now
sudo systemctl start daybook-backfill       # all history, ~10 min; safe to repeat
sudo -u daybook psql daybook                # the data
```

An import that fails for one source logs `<source>: FAILED: …` and the other sources still run. The unit then tries again after 2 minutes, 3 tries at most, because a deploy can stop a source for some seconds. The alert **Daybook import failing** fires when a source has not imported without error for 6 h.

## Sources

How each source is read, and its quirks, live in the repo's `SOURCES.md`. In short: Koito and nam-shub need no key; Dawarich and Immich use read-only keys in sops (`daybook/*`); Endurain is read from its `.fit` files, because its API keys can only upload.

## Privacy

- No route without Pangolin SSO. Daybook has no login of its own.
- No map tiles and no outside scripts: the route is drawn on the server, so no third party learns where a day happened. The content security policy blocks any other origin.
- Thumbnails go through Daybook, so the Immich key never reaches a browser.
- Summaries (plan 014 phase 3) will come from the local model on m1-mini only.

## Rebuild from scratch

Every row is derived from the sources. `sudo -u postgres dropdb daybook`, redeploy (the service recreates the schema), then `sudo systemctl start daybook-backfill`.
