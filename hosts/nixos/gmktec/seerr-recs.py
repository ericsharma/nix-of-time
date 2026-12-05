"""Weekly AI recommendations into Seerr, without requesting anything.

Reads the Jellyfin watch history and the Seerr requests, asks Claude (through
`claude -p`, on the Claude subscription logged in for eric) for picks and a few
taste-matched keyword rows, then writes them into Seerr:

  - picks go on the Seerr watchlist, which Discover shows as "Your Watchlist";
  - rows become custom TMDB keyword sliders titled "For you: ...", placed right
    after the watchlist row.

Nothing is requested. Requesting a pick is a click in Seerr.

Feedback, given in Seerr itself and read back on every run:

  - Blocklist a title (the eye-slash button) = "not for me". Works on any
    title anywhere in Seerr. Seerr's Blocklist is the source of truth, so
    unblocking it in Settings -> Blocklist takes the feedback back.
  - Remove a pick from the watchlist = "already seen". Kept in state.json.

Only what this script created is ever removed: state.json keeps the watchlist
entries it added and the slider IDs it owns. Entries added by hand, or picks
that were already on the watchlist, are left alone.
"""

import json
import os
import pathlib
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

SEERR = "http://127.0.0.1:5055/api/v1"
JELLYFIN = "http://127.0.0.1:8096"
ROW_PREFIX = "For you: "
WATCHLIST_SLIDER = 3  # DiscoverSliderType.PLEX_WATCHLIST; shows Seerr's own watchlist for Jellyfin users
KEYWORD_SLIDER = {"movie": 13, "tv": 15}  # TMDB_MOVIE_KEYWORD, TMDB_TV_KEYWORD
# A row needs enough titles to be worth a row. Seerr joins keyword IDs with ","
# which TMDB reads as AND, so two keywords can narrow a row to nothing.
MIN_ROW_RESULTS = 20

settings = json.loads(
    (pathlib.Path(os.environ["CREDENTIALS_DIRECTORY"]) / "seerr-settings").read_text()
)
SEERR_KEY = settings["main"]["apiKey"]
JELLYFIN_KEY = settings["jellyfin"]["apiKey"]
STATE = pathlib.Path(os.environ["STATE_DIRECTORY"]) / "state.json"
CLAUDE = os.environ["CLAUDE_BIN"]
MODEL = os.environ.get("RECS_MODEL", "claude-opus-5-5")
PICKS = int(os.environ.get("RECS_PICKS", "15"))
ROWS = int(os.environ.get("RECS_ROWS", "3"))
TASTE = pathlib.Path(os.environ["RECS_TASTE_FILE"]).read_text().strip()


def http(method, url, headers, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method=method,
        headers={**headers, "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        raise HttpError(e.code, f"{method} {url} -> HTTP {e.code}: {e.read()[:300]!r}")


class HttpError(Exception):
    def __init__(self, code, msg):
        super().__init__(msg)
        self.code = code


def seerr(method, path, body=None):
    return http(method, SEERR + path, {"X-Api-Key": SEERR_KEY}, body)


def jellyfin(path):
    # Jellyfin 10.11 rejects the api_key query and X-Emby-Token for this key.
    return http("GET", JELLYFIN + path, {"Authorization": f'MediaBrowser Token="{JELLYFIN_KEY}"'})


def q(params):
    # Seerr rejects "+" for spaces and any unescaped reserved character.
    return urllib.parse.urlencode(params, quote_via=urllib.parse.quote, safe="")


def title_of(kind, tmdb):
    detail = seerr("GET", f"/{kind}/{tmdb}")
    return detail.get("title") or detail.get("name"), detail


def year_of(date):
    return int(date[:4]) if date and date[:4].isdigit() else None


# ── Gather signals ─────────────────────────────────────────────────────────────


def gather():
    me = seerr("GET", "/auth/me")
    items = jellyfin(
        f"/Users/{me['jellyfinUserId']}/Items?Recursive=true"
        "&IncludeItemTypes=Movie,Series&Fields=ProviderIds,Genres&Limit=5000"
    )["Items"]

    owned = set()
    library = []
    for it in items:
        kind = "movie" if it["Type"] == "Movie" else "tv"
        tmdb = it.get("ProviderIds", {}).get("Tmdb")
        if tmdb:
            owned.add((kind, int(tmdb)))
        ud = it.get("UserData", {})
        library.append(
            {
                "title": it["Name"],
                "year": it.get("ProductionYear"),
                "type": kind,
                "genres": it.get("Genres", []),
                "watched": bool(ud.get("Played")),
                "percentWatched": round(ud.get("PlayedPercentage", 100 if ud.get("Played") else 0)),
                "playCount": ud.get("PlayCount", 0),
                "favorite": ud.get("IsFavorite", False),
                "lastPlayed": (ud.get("LastPlayedDate") or "")[:10] or None,
            }
        )

    requested = []
    for r in seerr("GET", "/request?take=500")["results"]:
        kind, tmdb = r["type"], r["media"]["tmdbId"]
        owned.add((kind, tmdb))
        title, detail = title_of(kind, tmdb)
        requested.append(
            {
                "title": title,
                "year": year_of(detail.get("releaseDate") or detail.get("firstAirDate")),
                "type": kind,
                "declined": r["status"] == 3,
            }
        )

    watchlist = []
    page = 1
    while True:
        res = seerr("GET", f"/discover/watchlist?page={page}")
        watchlist += res["results"]
        if page >= res.get("totalPages", 1):
            break
        page += 1

    # Manual blocks only: tag-based auto-blocks say nothing about taste.
    blocklist = []
    while True:
        res = seerr("GET", f"/blocklist?take=100&skip={len(blocklist)}&filter=manual")
        blocklist += res["results"]
        if not res["results"] or len(blocklist) >= res["pageInfo"]["results"]:
            break

    return library, requested, watchlist, blocklist, owned


# ── Ask Claude ─────────────────────────────────────────────────────────────────

SCHEMA = {
    "type": "object",
    "additionalProperties": False,
    "required": ["picks", "rows"],
    "properties": {
        "picks": {
            "type": "array",
            "items": {
                "type": "object",
                "additionalProperties": False,
                "required": ["title", "year", "type", "reason"],
                "properties": {
                    "title": {"type": "string"},
                    "year": {"type": "integer"},
                    "type": {"type": "string", "enum": ["movie", "tv"]},
                    "reason": {"type": "string"},
                },
            },
        },
        "rows": {
            "type": "array",
            "items": {
                "type": "object",
                "additionalProperties": False,
                "required": ["title", "type", "keywords"],
                "properties": {
                    "title": {"type": "string"},
                    "type": {"type": "string", "enum": ["movie", "tv"]},
                    "keywords": {"type": "array", "items": {"type": "string"}},
                },
            },
        },
    },
}


def ask_claude(library, requested, ai_watchlist, user_watchlist, not_for_me, seen):
    prompt = f"""You are choosing film and TV recommendations for one person who finds
mainstream recommendation engines too basic. Popularity is not a reason to pick
something. Prefer titles that match the specific tone, themes, craft and
sensibility of what they actually watch: deep cuts, international and older
work, auteur films, cult and critically loved series. A well-known title is
fine only when it is a strong, specific fit.

Signals (JSON):
- library: everything in their Jellyfin, with how much they watched.
  Finished, rewatched and favourites weigh most; barely started weighs little.
- requested: what they asked for in Seerr. "declined" means it was refused,
  not that they disliked it.
- onWatchlist: titles they saved themselves.
- lastWeeksPicks: your picks last week that they did not request. Do not
  repeat them.
- notForMe: titles they blocked as not for them. Strong negative signal:
  avoid titles that share what these have in common, not only these titles.
- seen: your earlier picks they had already watched. They chose to watch
  these, so treat them as a mild positive, and a sign of which obvious picks
  to skip.

library = {json.dumps(library)}
requested = {json.dumps(requested)}
onWatchlist = {json.dumps(user_watchlist)}
lastWeeksPicks = {json.dumps(ai_watchlist)}
notForMe = {json.dumps(not_for_me)}
seen = {json.dumps(seen)}

Their own notes on their taste (may be empty):
{TASTE or "(none)"}

Return:
1. picks: exactly {PICKS} titles, a mix of films and series, none of which are
   in library, requested, onWatchlist, lastWeeksPicks, notForMe or seen. Use the original
   release year and the title as TMDB lists it. reason: one sentence naming
   what in their history it connects to.
2. rows: exactly {ROWS} Discover rows that capture distinct parts of their
   taste. title: at most 30 characters, no "For you" prefix. type: movie or tv.
   keywords: 1 or 2 TMDB keyword names (lowercase, as TMDB spells them, e.g.
   "neo-noir", "slow burn", "folk horror"); two keywords are combined with AND,
   so use a second one only when the pair is still broad."""

    proc = subprocess.run(
        [
            CLAUDE,
            "-p",
            "--model",
            MODEL,
            "--tools",
            "",
            "--no-session-persistence",
            "--strict-mcp-config",
            "--setting-sources",
            "",
            "--output-format",
            "json",
            "--json-schema",
            json.dumps(SCHEMA),
        ],
        input=prompt,
        capture_output=True,
        text=True,
        timeout=900,
        cwd=STATE.parent,
    )
    if proc.returncode != 0:
        sys.exit(f"claude exited {proc.returncode}: {proc.stderr[-1000:] or proc.stdout[-1000:]}")
    out = json.loads(proc.stdout)
    if out.get("is_error") or not out.get("structured_output"):
        sys.exit(f"claude returned no structured output: {proc.stdout[-1000:]}")
    return out["structured_output"]


# ── Resolve against TMDB (through Seerr) ───────────────────────────────────────


def resolve_pick(pick, skip):
    query = q({"query": pick["title"], "page": 1})
    for r in seerr("GET", f"/search?{query}")["results"]:
        if r.get("mediaType") != pick["type"]:
            continue
        y = year_of(r.get("releaseDate") or r.get("firstAirDate"))
        if y and abs(y - pick["year"]) > 1:
            continue
        if (pick["type"], r["id"]) in skip:
            return None
        # mediaInfo.status 2+ is pending, processing, partly or fully available.
        if (r.get("mediaInfo") or {}).get("status", 1) >= 2:
            return None
        return r
    return None


def resolve_row(row):
    ids = []
    for name in row["keywords"][:2]:
        query = q({"query": name})
        results = seerr("GET", f"/search/keyword?{query}")["results"]
        exact = [k for k in results if k["name"].lower() == name.lower()]
        hit = (exact or results or [None])[0]
        if hit:
            ids.append(str(hit["id"]))
    kind = "movies" if row["type"] == "movie" else "tv"
    while ids:
        total = seerr("GET", f"/discover/{kind}?keywords={','.join(ids)}")["totalResults"]
        if total >= MIN_ROW_RESULTS:
            return ",".join(ids)
        ids.pop()
    return None


# ── Write to Seerr ─────────────────────────────────────────────────────────────


def main():
    state = json.loads(STATE.read_text()) if STATE.exists() else {"watchlist": [], "sliders": []}
    ours = {(w["mediaType"], w["tmdbId"]) for w in state["watchlist"]}

    library, requested, watchlist, blocklist, owned = gather()
    on_watchlist = {(w["mediaType"], w["tmdbId"]) for w in watchlist}
    blocked = {(b["mediaType"], b["tmdbId"]) for b in blocklist}

    # A pick of ours that left the watchlist without being requested or
    # blocked was removed by hand: already seen.
    seen = state.get("seen", [])
    seen_keys = {(s["type"], s["tmdbId"]) for s in seen}
    for w in state["watchlist"]:
        key = (w["mediaType"], w["tmdbId"])
        if key in on_watchlist or key in owned or key in blocked or key in seen_keys:
            continue
        title = w.get("title") or title_of(*key)[0]
        seen.append({"title": title, "type": key[0], "tmdbId": key[1]})
        print(f"feedback: already seen: {title}")
    for b in blocklist:
        if (b["mediaType"], b["tmdbId"]) in ours:
            print(f"feedback: not for me: {b['title']}")

    ai_watchlist = [
        {"title": w["title"], "type": w["mediaType"]}
        for w in watchlist
        if (w["mediaType"], w["tmdbId"]) in ours
    ]
    user_watchlist = [
        {"title": w["title"], "type": w["mediaType"]}
        for w in watchlist
        if (w["mediaType"], w["tmdbId"]) not in ours
    ]

    recs = ask_claude(
        library,
        requested,
        ai_watchlist,
        user_watchlist,
        [{"title": b["title"], "type": b["mediaType"]} for b in blocklist],
        [{"title": s["title"], "type": s["type"]} for s in seen],
    )

    # Picks: resolve first, so a failed run leaves last week's picks in place.
    picks = []
    for p in recs["picks"]:
        r = resolve_pick(p, owned | blocked | seen_keys | (on_watchlist - ours))
        if r is None:
            print(f"skip pick (not found, owned or requested): {p['title']} ({p['year']})")
            continue
        picks.append((p, r))

    new = {(p["type"], r["id"]) for p, r in picks}
    for kind, tmdb in ours - new:
        try:
            seerr("DELETE", f"/watchlist/{tmdb}?mediaType={kind}")
        except HttpError as e:
            if e.code != 404:
                raise
    added = []
    for p, r in picks:
        print(f"pick: {p['title']} ({p['year']}, {p['type']}) — {p['reason']}")
        key = (p["type"], r["id"])
        entry = {"mediaType": key[0], "tmdbId": key[1], "title": r.get("title") or r.get("name")}
        if key in ours:
            added.append(entry)
            continue
        try:
            seerr(
                "POST",
                "/watchlist",
                {"tmdbId": r["id"], "mediaType": p["type"], "title": r.get("title") or r.get("name")},
            )
            added.append(entry)
        except HttpError as e:
            if e.code != 409:  # already on the watchlist by hand: not ours to remove later
                raise

    # Rows: replace this script's sliders, then place them after the watchlist row.
    rows = []
    for row in recs["rows"]:
        data = resolve_row(row)
        if data is None:
            print(f"skip row (keywords too narrow or unknown): {row['title']} {row['keywords']}")
            continue
        rows.append((row, data))

    for sid in state["sliders"]:
        try:
            seerr("DELETE", f"/settings/discover/{sid}")
        except HttpError as e:
            if e.code != 404:
                raise
    created = []
    for row, data in rows:
        s = seerr(
            "POST",
            "/settings/discover/add",
            {"type": KEYWORD_SLIDER[row["type"]], "title": ROW_PREFIX + row["title"], "data": data},
        )
        created.append(s)
        print(f"row: {ROW_PREFIX}{row['title']} ({row['type']}, keywords {data})")

    created_ids = {s["id"] for s in created}
    existing = [s for s in seerr("GET", "/settings/discover") if s["id"] not in created_ids]
    existing.sort(key=lambda s: s["order"])
    at = next((i + 1 for i, s in enumerate(existing) if s["type"] == WATCHLIST_SLIDER), 0)
    for s in created:
        s["enabled"] = True
    ordered = existing[:at] + created + existing[at:]
    seerr("POST", "/settings/discover", ordered)

    STATE.write_text(json.dumps({"watchlist": added, "sliders": sorted(created_ids), "seen": seen}, indent=2))
    print(f"done: {len(added)} picks on the watchlist, {len(created)} rows")


if __name__ == "__main__":
    main()
