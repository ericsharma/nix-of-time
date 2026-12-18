# Plan 014: Daybook, a searchable daily timeline of your life, built from services you already run

> **Executor instructions**: Follow this plan phase by phase. Run every
> verification and confirm the expected result before moving on. If a STOP
> condition occurs, stop and report; do not improvise. When a phase is done,
> update the status row for this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 0c3030b..HEAD -- hosts/nixos/docker-services/services/{dawarich,koito,endurain}.nix hosts/nixos/trigkey/immich.nix hosts/nixos/optional/nam-shub.nix hosts/darwin/m1-mini/llama-server.nix inventory.nix`
> If any changed, re-check the "Current state" facts below against the live files.

## Status

- **Priority**: P3 (a feature, not a fix)
- **Effort**: L (about one week: 0.5 + 1.5 + 1.5 + 0.5 + 1 days)
- **Risk**: LOW for the fleet (reads other services through read-only API keys and writes only to its own database). HIGH for privacy: this combines location, photos and notes in one place. See "Privacy rules".
- **Depends on**: none
- **Category**: feature
- **Planned at**: commit `0c3030b`, 2026-12-18

## Goal

Open `daybook.local` (or `daybook.ericsharma.xyz` behind Pangolin SSO), pick a day, and see it in one place:

- where you went: a map of Dawarich points and visits
- what you listened to: Koito listens, grouped into sessions
- how you moved: Endurain activities (distance, time, route)
- what you saw: Immich photos taken that day, as thumbnails
- what you thought: nam-shub highlights and captures from that day
- a one-paragraph summary of the day, written by the **local** model on m1-mini

Search across every day: "the day I ran over the Queensboro Bridge", "when did I last hear Coltrane", a place name, a song, a note.

The name "Daybook" is a working name. Changing it before Phase 1 costs nothing.

## Privacy rules (non-negotiable)

1. No route without SSO. `daybook.ericsharma.xyz` sits behind Pangolin SSO for every path, like nam-shub. There is no public endpoint.
2. Summaries use the **local** model only (m1-mini llama-server). Never Hermes, xAI or any cloud API. Day data never leaves the house.
3. Every source is read through a **read-only** key or role. Daybook never writes to a source.
4. Immich images are proxied through Daybook's backend with the API key held on the server. The key never reaches the browser.

## Current state (verified 2026-12-18)

| Source | Where | How to read it |
|---|---|---|
| Dawarich 1.11.0 | docker-services LXC, port 3000; LAN proxy at trigkey:3030 (`optional/dawarich.nix`) | REST API with a per-user `api_key` (`/api/v1/points`, visits, places). Verify the exact routes in Phase 0 |
| Koito (digest-pinned image) | docker-services, port 4110, own Postgres 16 (`/srv/koito/db`) | Web API to be confirmed in Phase 0. Fallback: a read-only Postgres role on `koito-db` |
| Endurain v0.18.3 | docker-services, port 8080, own Postgres 18 | REST API with a token, to be confirmed in Phase 0. Dreeve already pulls Endurain files every 15 min into `/srv/strava/` (`optional/dreeve.nix`), which is a second option |
| Immich | trigkey, port 2283 (`trigkey/immich.nix`), media at `/mnt/immich-data/immich` | `POST /api/search/metadata` with `takenAfter`/`takenBefore`, header `x-api-key`; thumbnails at `/api/assets/{id}/thumbnail` |
| nam-shub | trigkey, port 4220, `127.0.0.1` only (`optional/nam-shub.nix`), private repo `~/nam-shub` | Its own API. Read the repo's routes in Phase 0 |
| Local LLM | m1-mini, `llama-server`, qwen3.5-9b, OpenAI-compatible chat at `http://192.168.0.5:8223` | The same endpoint E.T. summaries use (`optional/et-summary.nix`). About 9 tok/s generation, so one summary takes 20 to 40 s. Fine overnight |

Conventions to copy:
- **A new app lives in its own repo** and reaches nixos-config as a flake input, like `pirousync` (`optional/pirousync.nix`) and nam-shub.
- **Database:** trigkey's shared PostgreSQL already serves Immich, PiroueSync and EternaTV. Add a `daybook` database and role there. The nightly `pg_dumpall` in `trigkey/backup.nix` then backs it up with no extra work.
- **LAN name:** a `portlessAliases` entry in `inventory.nix` (see the nam-shub entry at ~line 41).
- **Public name:** a blueprint in `pangolin/blueprints/`, applied with the `pangolin-expose` skill, with SSO on.
- **Module shape:** `optional/nam-shub.nix` (a localhost-bound service, a sync timer, SSO-only exposure).

## Phase 0: confirm every source (0.5 day)

1. For each of the five sources, make one real read-only call for 2026-11-01 and save the raw response under `~/daybook/spikes/<source>.json`.
2. Write `~/daybook/SOURCES.md`, one section per source with: auth method, endpoint, pagination, timezone handling, and the fields Daybook keeps.
3. Create read-only credentials and store them in sops under `daybook/*` (`secrets.yaml`, trigkey-readable):
   - Dawarich: the user's API key.
   - Immich: an API key with only `asset.read`, `asset.view` and `asset.download` (or the narrowest set that serves thumbnails).
   - Koito, Endurain and nam-shub: tokens, or read-only Postgres roles where no API exists.

**STOP** if a source has neither an API nor a database Daybook can reach from trigkey with a read-only role. Report which one, and leave it out rather than working around it.

**Verify**: five spike files exist, each with at least one record from 2026-11-01. If a source had nothing that day (for example, no run), pick another day and note it.

## Phase 1: ingest (1.5 days)

New private repo `ericsharma/daybook`, checked out at `~/daybook` on trigkey. Stack: TypeScript, Hono, Drizzle and Postgres, the same as PiroueSync's server, so nothing new to learn.

Schema (one table holds everything; sources differ only in `kind` and `data`):

```sql
create table event (
  id          bigserial primary key,
  source      text not null,          -- dawarich | koito | endurain | immich | namshub
  source_id   text not null,          -- the id in that source, for idempotent upserts
  kind        text not null,          -- visit | listen | activity | photo | highlight | ...
  starts_at   timestamptz not null,
  ends_at     timestamptz,
  day         date not null,          -- local day, America/New_York; a 2 a.m. event belongs to that date
  title       text not null,          -- "Prospect Park", "A Love Supreme — John Coltrane", "10.2 km run"
  data        jsonb not null,         -- source fields kept for rendering (never full images)
  geom        geography,              -- optional point or line (requires PostGIS; else a jsonb GeoJSON column)
  search      tsvector generated always as (to_tsvector('english', title || ' ' || coalesce(data->>'text',''))) stored,
  unique (source, source_id)
);
create index on event (day);
create index on event using gin (search);

create table day_summary (
  day date primary key,
  summary text not null,
  model text not null,
  events_hash text not null,          -- regenerate when the day's events change
  created_at timestamptz not null default now()
);
```

1. One ingester per source: `ingest/<source>.ts`. Each takes `(from, to)` and upserts on `(source, source_id)`, so running it twice changes nothing.
2. Group raw Dawarich points into visits (use Dawarich's own visits if Phase 0 found them) and store one route line per day. Do not copy every point.
3. Group Koito listens into listening sessions (a gap of more than 30 minutes ends a session) and keep individual tracks in `data`.
4. `daybook ingest --since 2h` runs hourly. `daybook backfill --from <first date>` loads history one month at a time.

**Verify**: `select source, count(*), min(day), max(day) from event group by source;` shows all five sources. Running `daybook ingest --since 48h` twice leaves the counts unchanged.

## Phase 2: the day page and search (1.5 days)

1. `/day/2026-11-01`: a vertical timeline in time order, a MapLibre map of the route and visits (the same library as Liberty GIFs), and photo thumbnails proxied through `/api/photo/:id/thumb`. Arrow keys move to the previous and next day.
2. `/search?q=`: Postgres full-text search over `event.search` and `day_summary.summary`. Results are days, each with its matching lines.
3. `/on-this-day`: the same date in every past year.
4. A calendar heatmap on `/`: a year of days, colored by how much happened.

**Verify**: open three days chosen at random. Each shows its listens, photos and route, and the photo count matches Immich's own count for that date.

## Phase 3: nightly summaries with the local model (0.5 day)

1. At 04:30 (after backups), summarize yesterday, plus any day whose `events_hash` changed.
2. Prompt: a compact fact list of places, times, distances, top artists and note titles. Never raw coordinates or image bytes. Ask for 2 to 4 plain sentences, second person, no invented facts.
3. POST to `http://192.168.0.5:8223/v1/chat/completions`. If m1-mini is unreachable, skip without failing and retry the next night. A missing summary is not an error.
4. `daybook summarize --from <date>` backfills history slowly: one day per minute, at night only.

**Verify**: yesterday has a summary. Every fact in it appears on that day's page.

## Phase 4: deploy, expose, monitor (1 day)

1. Add flake input `daybook` and module `hosts/nixos/optional/daybook.nix`, imported in `hosts/nixos/trigkey/default.nix`. Copy the shape of `optional/nam-shub.nix`:
   - bind 127.0.0.1 on a free port (check `docs/services/README.md` for collisions; 4240 is a candidate)
   - add the `daybook` database and role to `services.postgresql`
   - `daybook-ingest.timer` hourly, `daybook-summarize.timer` at 04:30
   - systemd hardening, the same block nam-shub uses
2. Add `daybook.local` to `portlessAliases` in `inventory.nix`.
3. Run `pangolin-expose` for `daybook.ericsharma.xyz` with SSO on every path. Commit the blueprint as `pangolin/blueprints/daybook.yaml`.
4. Monitoring: each ingester writes `daybook_last_ingest_timestamp_seconds{source="…"}` as a node-exporter textfile (copy the pattern in plan 013, "Metric pattern"). Add one `monitoring.nix` alert: any source stale for more than 12 h.
5. Add a row to `docs/services/README.md` and write `docs/services/daybook.md` with: what it reads, the privacy rules, how to backfill, how to rebuild from scratch (drop the database, then backfill: every row except the summaries is derived).
6. Deploy: `deploy` on trigkey (the module) and `deploy docker-services` only if Phase 0 added read-only Postgres roles there.

**Verify**: `fleet-ro trigkey systemctl --failed` is empty. `daybook.local` loads. `daybook.ericsharma.xyz` asks for SSO in a private browser window. `fleet-prom 'daybook_last_ingest_timestamp_seconds'` returns five series.

## Done criteria

- [ ] All five sources ingest hourly and backfill to their first record
- [ ] The day page, search, on-this-day and the heatmap work
- [ ] Nightly summaries come from the local model only
- [ ] No unauthenticated route exists (checked in a private window)
- [ ] The staleness alert exists. Stop one ingester for 13 h on purpose, then confirm the alert fires
- [ ] `plans/README.md` status row updated

## Later (not in this plan)

- A weekly digest pushed to the phone on Sunday mornings: top places, miles run, most-played album, one photo.
- Ask questions in plain words ("how many times did I go to the Met this year?") through the local model, with SQL tools over `event`.
- Karakeep bookmarks and Kavita reading progress as extra sources.
